import persist
import string

class WattVibeDriver
	var ble
	var light
	var web
	var connected
	var connecting
	var disconnecting   # true while BLE.run(5) is in flight for a user-requested disconnect
	var desired
	var status
	var current_power
	var current_hr
	var current_pace
	var retry_timer_id
	var trainer_mac
	var trainer_name
	var trainer_type
	var device_kind     # 0 = indoor bike (FTMS 2AD2), 1 = rower (FTMS 2AD1), 2 = heart rate (0x2A37)
	var ftp
	var max_hr
	var pace_2k         # reference 500m split in seconds (e.g. 130 = 2:10/500m)
	var profile_name
	var logs
	var prev_logs
	var log_limit
	var log_dirty
	var log_flush_ctr

	def init()
		self.connected      = false
		self.connecting     = false
		self.disconnecting  = false
		self.desired        = true
		self.status         = "idle"
		self.current_power  = 0
		self.current_hr     = 0
		self.current_pace   = 0
		self.retry_timer_id = "wv_retry"
		self.profile_name   = "ftms-bike"
		self.logs           = []
		self.prev_logs      = []
		self.log_limit      = 120
		self.log_dirty      = false
		self.log_flush_ctr  = 0

		# Load previous session logs from flash into a separate list
		try
			var f = open("wattvibe.log", "r")
			var prev = f.read()
			f.close()
			if size(prev) > 0
				print("[WV] loaded " + str(size(prev)) + " bytes from previous session log")
				for line: string.split(prev, "\n")
					if size(line) > 0  self.prev_logs.push(line)  end
				end
			else
				print("[WV] previous session log file is empty")
			end
		except .. as e, m
			print("[WV] no previous session log (" + str(e) + ": " + str(m) + ")")
		end

		self.ftp          = int(persist.find("wattvibe_ftp",    300))
		self.max_hr       = int(persist.find("wattvibe_maxhr",  190))
		self.pace_2k      = int(persist.find("wattvibe_pace2k", 130))
		self.trainer_mac  = persist.find("wattvibe_mac",  "")
		self.trainer_name = persist.find("wattvibe_name", "")
		self.trainer_type = int(persist.find("wattvibe_type", 0))
		self.device_kind  = int(persist.find("wattvibe_kind", 0))

		self.light = LightController()
		self.web   = WebHandler(self)

		# Apply any persisted custom zone thresholds and colors
		self.apply_saved_thresholds()
		var cs = persist.find("wattvibe_zcolors", nil)
		if cs != nil  self.apply_saved_colors(cs)  end

		# Start with white light
		self.light.set_color(0, 0)

		self.add_log("init: driver loaded")
		self.status = "starting"
		tasmota.set_timer(1000, /-> self.start_ble())
	end

	# --- Zone threshold helpers ---

	def fmt_thresholds(t_list)
		var s = ""
		for i: 0..4
			if i > 0  s += ","  end
			s += str(int(t_list[i] * 100 + 0.5))
		end
		return s
	end

	def thresholds_from_str(s)
		try
			var parts = string.split(s, ",")
			if size(parts) != 5  return nil  end
			var t = []
			for p: parts
				t.push(int(p) * 0.01)
			end
			return t
		except ..
			return nil
		end
	end

	def apply_saved_thresholds()
		var s
		s = persist.find("wattvibe_zones_pwr", nil)
		if s != nil
			var t = self.thresholds_from_str(s)
			if t != nil  self.light.pwr_thresholds = t  end
		end
		s = persist.find("wattvibe_zones_hr", nil)
		if s != nil
			var t = self.thresholds_from_str(s)
			if t != nil  self.light.hr_thresholds = t  end
		end
		s = persist.find("wattvibe_zones_pace", nil)
		if s != nil
			var t = self.thresholds_from_str(s)
			if t != nil  self.light.pace_thresholds = t  end
		end
	end

	def apply_saved_colors(s)
		try
			var parts = string.split(s, ",")
			if size(parts) != 12  return  end
			var colors = []
			for i: 0..5
				colors.push([int(parts[i*2]), int(parts[i*2+1])])
			end
			self.light.zone_colors = colors
		except ..
		end
	end

	def set_zone_colors(pairs)
		if size(pairs) != 6  return  end
		self.light.zone_colors = pairs
		var s = ""
		for i: 0..5
			if i > 0  s += ","  end
			s += str(int(pairs[i][0])) + "," + str(int(pairs[i][1]))
		end
		persist.wattvibe_zcolors = s
		persist.save()
		self.add_log("zone colors saved")
	end

	def set_zone_thresholds(kind, int_list)
		# int_list: 5 integers representing percentages (e.g. [60,76,90,105,118])
		if size(int_list) != 5  return  end
		var floats = []
		for v: int_list
			floats.push(int(v) * 0.01)
		end
		if kind == 2
			self.light.hr_thresholds = floats
			persist.wattvibe_zones_hr = self.fmt_thresholds(floats)
		elif kind == 1
			self.light.pace_thresholds = floats
			persist.wattvibe_zones_pace = self.fmt_thresholds(floats)
		else
			self.light.pwr_thresholds = floats
			persist.wattvibe_zones_pwr = self.fmt_thresholds(floats)
		end
		persist.save()
		self.add_log("zones kind=" + str(kind) + " saved")
	end

	# --- BLE lifecycle ---

	def start_ble()
		var ms = tasmota.millis()
		if ms < 8000
			self.add_log("init: waiting for BLE (" + str(ms) + "ms)")
			tasmota.set_timer(8000 - ms + 500, /-> self.start_ble())
			return
		end
		try
			self.ble = BLEHandler(self)
			self.add_log("init: BLE ready")
			self.status = "ready"
			tasmota.set_timer(2000, /-> self.ensure_connection(), self.retry_timer_id)
		except .. as e, m
			self.ble = nil
			self.add_log("init: BLE init failed (" + str(e) + ": " + str(m) + ") retrying in 3s")
			self.status = "BLE init failed"
			tasmota.set_timer(3000, /-> self.start_ble())
		end
	end

	def ensure_connection()
		if self.desired && !self.connected && !self.connecting && !self.ble.scan_active && !self.ble.scan_pending && self.ble.valid_mac(self.trainer_mac)
			self.add_log("ensure_connection: triggering connect to " + self.trainer_mac)
			self.connect()
		end
		tasmota.set_timer(2000, / -> self.ensure_connection(), self.retry_timer_id)
	end

	def connect()
		if !self.ble.valid_mac(self.trainer_mac)
			self.status = "no trainer selected"
			self.add_log("connect: no device selected")
			return
		end
		self.connecting = true
		if self.device_kind == 2
			self.profile_name = "heart rate"
		elif self.device_kind == 1
			self.profile_name = "rower"
		else
			self.profile_name = "bike trainer"
		end
		self.status = "connecting"
		self.add_log("connect: " + self.trainer_mac + " type=" + str(self.trainer_type) + " kind=" + str(self.device_kind))
		# Flush and clear the ring buffer before BLE.run(3): writing to flash is safe here
		# (BLE is idle between scan-stop and connect-start), and clearing frees Berry heap
		# so NimBLE connection allocation doesn't OOM.
		self.flush_logs()
		self.logs = []
		self.log_dirty = false
		self.ble.connect(self.trainer_mac, self.trainer_type, self.device_kind)
	end

	def disconnect()
		self.desired = false
		if self.disconnecting
			self.add_log("disconnect: already in progress, ignoring")
			return
		end
		self.add_log("disconnect: requested")
		if self.connected || self.connecting
			self.disconnecting = true
			self.status = "disconnecting"
			self.ble.disconnect()
		else
			self.on_disconnected()
		end
	end

	def enable()
		self.desired = true
		self.ensure_connection()
	end

	# --- BLE callbacks ---

	def on_connected()
		self.connected  = true
		self.connecting = false
		self.status     = "connected (" + self.profile_name + ")"
		self.add_log("state: connected")
		self.light.set_power(true)
		# Reduce scanned list to only the connected device so the UI shows one entry
		if self.ble != nil
			var entry = self.ble.scanned.find(self.trainer_mac)
			if entry == nil && size(self.trainer_mac) == 12
				self.add_log("on_connected: no scan entry for " + self.trainer_mac + " -> synthetic")
				entry = {"mac": self.trainer_mac, "name": self.trainer_name, "type": self.trainer_type, "rssi": 0, "kind": self.device_kind}
			end
			self.ble.scanned       = {}
			self.ble.scanned_order = []
			if entry != nil
				self.ble.scanned[self.trainer_mac] = entry
				self.ble.scanned_order.push(self.trainer_mac)
				self.add_log("on_connected: scanned trimmed to [" + self.trainer_mac + "]")
			end
		end
	end

	def on_disconnected()
		var was_connected  = self.connected
		self.connected     = false
		self.connecting    = false
		self.disconnecting = false
		self.current_power = 0
		self.current_hr    = 0
		self.current_pace  = 0
		self.add_log("state: disconnected was_connected=" + str(was_connected) + " desired=" + str(self.desired))
		if was_connected
			self.light.set_color(0, 0)
		end
		# Clear scanned list so UI shows nothing; user must scan to see devices again
		if self.ble != nil && !self.ble.scan_active
			self.ble.scanned       = {}
			self.ble.scanned_order = []
			self.add_log("on_disconnected: scanned cleared")
		elif self.ble != nil
			self.add_log("on_disconnected: scan in progress, keeping scanned list")
		end
		if self.ble == nil || !self.ble.scan_active
			if !self.desired && self.ble != nil && self.ble.valid_mac(self.trainer_mac)
				self.status = "device selected"
			else
				self.status = "disconnected"
			end
		end
	end

	def on_power(power)
		self.current_power = power
		var z = self.light.zone_for(power, self.ftp)
		self.add_vlog("on_power: " + str(power) + "W -> hue=" + str(z[0]) + " sat=" + str(z[1]))
		self.light.set_color(z[0], z[1])
	end

	def on_hr(hr)
		self.current_hr = hr
		var z = self.light.zone_for_hr(hr, self.max_hr)
		self.add_vlog("on_hr: " + str(hr) + "bpm -> hue=" + str(z[0]) + " sat=" + str(z[1]))
		self.light.set_color(z[0], z[1])
	end

	def on_pace(pace)
		self.current_pace = pace
		var z = self.light.zone_for_pace(pace, self.pace_2k)
		self.add_vlog("on_pace: " + str(pace) + "s/500m -> hue=" + str(z[0]) + " sat=" + str(z[1]))
		self.light.set_color(z[0], z[1])
	end

	def on_ble_error(error)
		self.connecting = false
		self.status     = "error " + str(error)
		self.add_log("ble_error: code=" + str(error))
	end

	def on_scan_done()
		if self.ble != nil && size(self.trainer_mac) == 12
			var dev = self.ble.scanned.find(self.trainer_mac)
			if dev != nil && size(dev["name"]) > 0
				self.save_trainer_name(dev["name"])
			end
		end
		var n = 0
		for mac: self.ble.scanned_order
			var entry = self.ble.scanned.find(mac)
			if entry != nil
				var name = entry["name"]
				if size(name) < 7 || name[0..6] != "Device "
					n += 1
				end
			end
		end
		self.add_log("scan: done, named devices=" + str(n))
		self.status = "scan done: " + str(n) + " device(s)"
		persist.save()
	end

	# --- Scan ---

	def start_scan()
		if self.ble == nil
			self.add_log("start_scan: BLE not ready, ignoring")
			return
		end
		if self.ble.scan_active || self.ble.scan_pending
			self.add_log("start_scan: scan already in progress, ignoring")
			return
		end
		self.add_log("scan: start forgetting mac=" + self.trainer_mac + " connected=" + str(self.connected) + " connecting=" + str(self.connecting))
		self.status = "scanning"
		# Forget the previously saved device; persist.save() is deferred to on_scan_done()
		# to avoid flash writes while BLE is starting (ESP32 flash/BLE conflict causes crashes)
		self.trainer_mac  = ""
		self.trainer_name = ""
		self.trainer_type = 0
		persist.wattvibe_mac  = ""
		persist.wattvibe_name = ""
		persist.wattvibe_type = 0
		self.ble.start_scan()
	end

	# --- Settings ---

	def set_ftp(v)
		var n = int(v)
		if n < 50   n = 50   end
		if n > 600  n = 600  end
		self.ftp = n
		persist.wattvibe_ftp = n
		persist.save()
	end

	def set_max_hr(v)
		var n = int(v)
		if n < 100  n = 100  end
		if n > 220  n = 220  end
		self.max_hr = n
		persist.wattvibe_maxhr = n
		persist.save()
	end

	def set_pace_2k(v)
		var n = int(v)
		if n < 60   n = 60   end  # 1:00/500m = blazing fast
		if n > 600  n = 600  end  # 10:00/500m = very slow
		self.pace_2k = n
		persist.wattvibe_pace2k = n
		persist.save()
	end

	def set_device_kind(k)
		var n = int(k)
		if n < 0 || n > 2  return  end
		if n == self.device_kind  return  end
		self.device_kind = n
		persist.wattvibe_kind = n
		persist.save()
		self.add_log("kind: " + str(n))
		self.desired = false
		if self.connected || self.connecting
			self.status = "device selected"
			self.ble.disconnect()
		end
	end

	def save_trainer_name(name)
		if name == self.trainer_name  return  end
		self.trainer_name = name
		persist.wattvibe_name = name
		persist.save()
		self.add_log("trainer name saved: " + name)
	end

	def select_trainer(mac, atype, kind)
		if !self.ble.valid_mac(mac)
			self.add_log("select: invalid mac " + str(mac))
			return false
		end
		var scanned_dev = self.ble.scanned.find(mac)
		if atype == nil
			if scanned_dev != nil
				atype = scanned_dev["type"]
			else
				atype = self.trainer_type
			end
		end
		if kind == nil
			if scanned_dev != nil
				var dk = scanned_dev["kind"]
				if dk != nil && dk >= 0
					kind = dk
				else
					kind = self.device_kind
				end
			else
				kind = self.device_kind
			end
		end
		# Reject devices that advertise non-fitness service UUIDs
		if scanned_dev != nil && scanned_dev["kind"] == -2
			self.status = "Unsupported Device Type"
			self.add_log("select: unsupported device " + mac)
			return false
		end
		var new_mac  = string.toupper(mac)
		var new_type = int(atype)
		var new_kind = int(kind)
		self.add_log("select: " + new_mac + " type=" + str(new_type) + " kind=" + str(new_kind))
		self.flush_logs()
		var new_entry = self.ble.scanned.find(new_mac)
		if new_entry != nil
			self.save_trainer_name(new_entry["name"])
		end
		var same = (new_mac == self.trainer_mac && new_kind == self.device_kind)
		if same && (self.connected || self.connecting)
			return true
		end
		self.trainer_mac  = new_mac
		self.trainer_type = new_type
		self.device_kind  = new_kind
		persist.wattvibe_mac  = self.trainer_mac
		persist.wattvibe_type = self.trainer_type
		persist.wattvibe_kind = self.device_kind
		persist.save()
		self.desired = false
		if self.connected || self.connecting
			self.status = "device selected"
			self.ble.disconnect()
		else
			self.status = "device selected"
		end
		return true
	end

	# --- Status ---

	def get_status_map()
		var devs = []
		var scan_active = false
		if self.ble != nil
			for mac: self.ble.scanned_order
				var d = self.ble.scanned.find(mac)
				if d != nil
					devs.push({"mac": d["mac"], "name": d["name"], "type": d["type"], "rssi": d["rssi"], "kind": d["kind"]})
				end
			end
			scan_active = self.ble.scan_active
		end
		var z
		if self.device_kind == 2
			z = self.light.zone_for_hr(self.current_hr, self.max_hr)
		elif self.device_kind == 1
			z = self.light.zone_for_pace(self.current_pace, self.pace_2k)
		else
			z = self.light.zone_for(self.current_power, self.ftp)
		end
		return {
			"status":       self.status,
			"connected":    self.connected,
			"connecting":   self.connecting,
			"power":        self.current_power,
			"current_hr":   self.current_hr,
			"current_pace": self.current_pace,
			"ftp":          self.ftp,
			"max_hr":       self.max_hr,
			"pace_2k":      self.pace_2k,
			"device_kind":  self.device_kind,
			"trainer_mac":  self.trainer_mac,
			"trainer_type": self.trainer_type,
			"scan_active":  scan_active,
			"devices":      devs,
			"zones_pwr":    self.light.pwr_thresholds,
			"zones_hr":     self.light.hr_thresholds,
			"zones_pace":   self.light.pace_thresholds,
			"zone_hue":     z[0],
			"zone_sat":     z[1],
			"zone_colors":  self.light.zone_colors
		}
	end

	def flush_logs()
		if !self.log_dirty  return  end
		self.log_dirty = false
		try
			var f = open("wattvibe.log", "w")
			for line: self.logs
				f.write(line + "\n")
			end
			f.close()
			print("[WV] flushed " + str(size(self.logs)) + " log lines to flash")
		except .. as e, m
			print("[WV] flush_logs ERROR: " + str(e) + ": " + str(m))
		end
	end

	# Important events: stored in ring buffer AND printed to Berry console
	def add_log(msg)
		self.logs.push(msg)
		if size(self.logs) > self.log_limit
			self.logs.remove(0)
		end
		self.log_dirty = true
		print("[WV +" + str(tasmota.millis()) + "ms] " + msg)
	end

	# High-frequency events (notifications): ring buffer only, no print
	# Calling print() at ~5x per second causes Berry watchdog crashes
	def add_vlog(msg)
		self.logs.push(msg)
		if size(self.logs) > self.log_limit
			self.logs.remove(0)
		end
		self.log_dirty = true
	end

	# --- Tasmota driver interface ---

	def web_add_main_button()
		self.web.web_add_main_button()
	end

	def web_add_handler()
		self.web.ensure_handlers()
	end

	def every_50ms()
		if self.ble != nil
			self.ble.loop()
		end
	end

	def every_second()
		if self.ble != nil && self.ble.scan_active && tasmota.millis() >= self.ble.scan_end_ms
			self.ble.stop_scan()
		end
		self.log_flush_ctr += 1
		if self.log_flush_ctr >= 5
			self.log_flush_ctr = 0
			# ESP32-C3 flash/BLE DMA conflict: skip periodic flush while BLE radio is active.
			# Flushing while scanning or connected causes interference that can crash BLE.run(3).
			# The explicit flush in connect() still runs (BLE not yet started at that point).
			var ble_idle = self.ble == nil || (!self.ble.scan_active && !self.ble.scan_pending && !self.connected && !self.connecting)
			if ble_idle  self.flush_logs()  end
		end
	end
end

if persist.find("wattvibe_ftp")  == nil  persist.wattvibe_ftp  = 300  end
if persist.find("wattvibe_mac")  == nil  persist.wattvibe_mac  = ""   end
if persist.find("wattvibe_name")       == nil  persist.wattvibe_name       = ""    end
if persist.find("wattvibe_type")       == nil  persist.wattvibe_type       = 0     end
if persist.find("wattvibe_kind")       == nil  persist.wattvibe_kind       = 0     end
if persist.find("wattvibe_maxhr")      == nil  persist.wattvibe_maxhr      = 190   end
if persist.find("wattvibe_pace2k")     == nil  persist.wattvibe_pace2k     = 130   end

var wattvibe_driver = WattVibeDriver()
tasmota.add_driver(wattvibe_driver)
