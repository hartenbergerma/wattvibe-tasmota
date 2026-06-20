import persist
import string

class WattVibeDriver
	var ble
	var light
	var web
	var state         # "disconnected" | "connecting" | "connected" | "disconnecting" | "auto_disconnected" | "scanning"
	var status
	var current_power
	var current_hr
	var current_pace
	var retry_timer_id
	var connect_started_ms
	var auto_disconnected_at
	var connect_retry_ms
	var scan_pending
	var trainer_mac
	var trainer_name
	var trainer_type
	var device_kind   # 0=indoor bike (FTMS 2AD2), 1=rower (FTMS 2AD1), 2=heart rate (0x2A37)
	var ftp
	var max_hr
	var pace_2k
	var profile_name
	var logs
	var settings_dirty   # deferred persist.save() pending (avoid flash writes while BLE active)

	def init()
		self.state          = "disconnected"
		self.status         = "starting"
		self.current_power  = 0
		self.current_hr     = 0
		self.current_pace   = 0
		self.retry_timer_id    = "wv_retry"
		self.connect_started_ms  = 0
		self.auto_disconnected_at = 0
		self.connect_retry_ms    = 2000
		self.scan_pending        = false
		self.profile_name   = "ftms-bike"
		self.logs           = []
		self.settings_dirty = false

		self.ftp          = int(persist.find("wattvibe_ftp",    300))
		self.max_hr       = int(persist.find("wattvibe_maxhr",  190))
		self.pace_2k      = int(persist.find("wattvibe_pace2k", 130))
		self.trainer_mac  = persist.find("wattvibe_mac",  "")
		self.trainer_name = persist.find("wattvibe_name", "")
		self.trainer_type = int(persist.find("wattvibe_type", 0))
		self.device_kind  = int(persist.find("wattvibe_kind", 0))

		self.light = LightController()
		self.light.master_bri = int(persist.find("wattvibe_bri", 100))
		self.light.default_ct = int(persist.find("wattvibe_ct",  250))
		self.web   = WebHandler(self)
		self.web.ensure_handlers()
		self.apply_saved_thresholds()
		var cs = persist.find("wattvibe_zcolors", nil)
		if cs != nil  self.apply_saved_colors(cs)  end
		self.light.recompute_lum()
		self.light.set_default()

		self.add_log("init: driver loaded")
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
		self.light.recompute_lum()
		var s = ""
		for i: 0..5
			if i > 0  s += ","  end
			s += str(int(pairs[i][0])) + "," + str(int(pairs[i][1]))
		end
		persist.wattvibe_zcolors = s
		self.save_settings()
		self.add_log("zone colors saved")
	end

	def set_zone_thresholds(kind, int_list)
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

	# --- State machine ---

	def _set_state(s)
		self.add_log("state: " + self.state + " -> " + s)
		self.state = s
		if s == "disconnected"
			if self.ble != nil && self.ble.valid_mac(self.trainer_mac)
				self.status = "device selected"
			else
				self.status = "no device selected"
			end
		elif s == "connecting"
			self.status = "connecting..."
			self.connect_started_ms = tasmota.millis()
		elif s == "connected"
			self.status = "connected (" + self.profile_name + ")"
		elif s == "disconnecting"
			self.status = "disconnecting..."
		elif s == "auto_disconnected"
			self.status = "reconnecting..."
			self.auto_disconnected_at = tasmota.millis()
		elif s == "scanning"
			self.status = "scanning..."
		end
	end

	def _do_connect()
		if self.device_kind == 2
			self.profile_name = "heart rate"
		elif self.device_kind == 1
			self.profile_name = "rower"
		else
			self.profile_name = "bike trainer"
		end
		self.add_log("connect: " + self.trainer_mac + " type=" + str(self.trainer_type) + " kind=" + str(self.device_kind))
		self._set_state("connecting")
		self.ble.connect(self.trainer_mac, self.trainer_type, self.device_kind)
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
			self.add_log("init: BLE ready, saved_mac=" + self.trainer_mac)
			# Start recurring auto-retry timer
			tasmota.set_timer(2000, /-> self.ensure_connection(), self.retry_timer_id)
			# Immediately enter auto_disconnected if a device is saved so ensure_connection picks it up
			if self.ble.valid_mac(self.trainer_mac)
				self._set_state("auto_disconnected")
			else
				self._set_state("disconnected")
			end
		except .. as e, m
			self.ble = nil
			self.add_log("init: BLE init failed (" + str(e) + ": " + str(m) + ") retrying in 3s")
			self.status = "BLE init failed"
			tasmota.set_timer(3000, /-> self.start_ble())
		end
	end

	# Recurring 2s timer: fires auto-retry connect when in auto_disconnected state.
	# After a connection failure connect_retry_ms is 10000 to give NimBLE time to clean up.
	# A 60-second watchdog recovers from the case where BLE.run(3) hangs with no callback.
	def ensure_connection()
		# Flush any settings changed while BLE was active, now that the radio is idle.
		if self.settings_dirty && self.state == "disconnected"
			self.settings_dirty = false
			persist.save()
			self.add_log("settings: flushed deferred save")
		end
		if self.state == "auto_disconnected" && self.ble != nil
			if tasmota.millis() - self.auto_disconnected_at >= self.connect_retry_ms
				if self.ble.valid_mac(self.trainer_mac)
					self._do_connect()
				else
					self.add_log("ensure_connection: no valid MAC in auto_disconnected, going disconnected")
					self._set_state("disconnected")
				end
			end
		elif self.state == "connecting"
			if tasmota.millis() - self.connect_started_ms >= 60000
				self.add_log("ensure_connection: connect watchdog fired (60s), forcing retry")
				self.connect_retry_ms = 10000
				self.on_connect_failed(99)
			end
		end
		tasmota.set_timer(2000, /-> self.ensure_connection(), self.retry_timer_id)
	end

	# User-initiated connect: only valid in "disconnected" state
	def connect()
		if self.state != "disconnected"
			self.add_log("connect: rejected, state=" + self.state)
			return
		end
		if self.ble == nil
			self.add_log("connect: BLE not ready")
			return
		end
		if !self.ble.valid_mac(self.trainer_mac)
			self.add_log("connect: no device selected")
			self.status = "no device selected"
			return
		end
		self._do_connect()
	end

	# User-initiated disconnect: only valid in "connected" state
	def disconnect()
		if self.state != "connected"
			self.add_log("disconnect: rejected, state=" + self.state)
			return
		end
		self.add_log("disconnect: user requested")
		self._set_state("disconnecting")
		self.ble.disconnect()
	end

	# --- BLE callbacks ---

	def on_connected()
		if self.state != "connecting"
			self.add_log("on_connected: unexpected in state=" + self.state + ", ignoring")
			return
		end
		if self.scan_pending
			# Scan was requested while BLE.run(3) was in flight; now that we're fully
			# connected it is safe to call BLE.run(5) — on_disconnected() starts the scan.
			self.add_log("on_connected: scan pending, disconnecting")
			self._set_state("disconnecting")
			self.ble.disconnect()
			return
		end
		self.connect_retry_ms = 2000  # reset for any future reconnect after unexpected loss
		self._set_state("connected")
		self.light.set_power(true)
		# Trim scanned list to just the connected device for a clean UI
		if self.ble != nil
			var entry = self.ble.scanned.find(self.trainer_mac)
			if entry == nil && size(self.trainer_mac) == 12
				entry = {"mac": self.trainer_mac, "name": self.trainer_name, "type": self.trainer_type, "rssi": 0, "kind": self.device_kind}
			end
			self.ble.scanned       = {}
			self.ble.scanned_order = []
			if entry != nil
				self.ble.scanned[self.trainer_mac] = entry
				self.ble.scanned_order.push(self.trainer_mac)
			end
		end
	end

	def on_disconnected()
		self.current_power = 0
		self.current_hr    = 0
		self.current_pace  = 0
		if self.scan_pending
			self.scan_pending = false
			self.add_log("on_disconnected: starting deferred scan")
			self.light.set_default()
			if self.ble != nil
				self.ble.scanned       = {}
				self.ble.scanned_order = []
			end
			self._set_state("scanning")
			self.ble.start_scan()
			return
		end
		if self.state == "disconnecting"
			self.add_log("on_disconnected: user-initiated, going to disconnected")
			self.light.set_default()
			if self.ble != nil
				self.ble.scanned       = {}
				self.ble.scanned_order = []
			end
			self._set_state("disconnected")
		elif self.state == "connecting" || self.state == "connected"
			self.add_log("on_disconnected: unexpected loss in state=" + self.state + ", will auto-retry")
			self.light.set_default()
			if self.ble != nil
				self.ble.scanned       = {}
				self.ble.scanned_order = []
			end
			self._set_state("auto_disconnected")
		else
			self.add_log("on_disconnected: stray in state=" + self.state + ", ignoring")
		end
	end

	def on_connect_failed(error)
		if self.state != "connecting"
			self.add_log("on_connect_failed: stray in state=" + self.state + ", ignoring")
			return
		end
		if self.scan_pending
			self.scan_pending = false
			self.add_log("on_connect_failed: starting deferred scan (err=" + str(error) + ")")
			self._set_state("scanning")
			self.ble.start_scan()
			return
		end
		self.add_log("on_connect_failed: error=" + str(error) + ", will auto-retry in 10s")
		self.connect_retry_ms = 10000  # give NimBLE time to clean up before next attempt
		self._set_state("auto_disconnected")
	end

	def on_power(power)
		self.current_power = power
		var z = self.light.zone_for(power, self.ftp)
		self.light.set_color(z[0], z[1])
	end

	def on_hr(hr)
		self.current_hr = hr
		var z = self.light.zone_for_hr(hr, self.max_hr)
		self.light.set_color(z[0], z[1])
	end

	def on_pace(pace)
		self.current_pace = pace
		var z = self.light.zone_for_pace(pace, self.pace_2k)
		self.light.set_color(z[0], z[1])
	end

	def on_scan_done()
		if self.state != "scanning"
			self.add_log("on_scan_done: unexpected in state=" + self.state + ", ignoring")
			return
		end
		if self.ble != nil && size(self.trainer_mac) == 12
			var dev = self.ble.scanned.find(self.trainer_mac)
			if dev != nil && size(dev["name"]) > 0
				self.save_trainer_name(dev["name"])
			end
		end
		var n = 0
		if self.ble != nil
			for mac: self.ble.scanned_order
				var entry = self.ble.scanned.find(mac)
				if entry != nil
					var name = entry["name"]
					if size(name) < 7 || name[0..6] != "Device "
						n += 1
					end
				end
			end
		end
		self.add_log("scan done: " + str(n) + " named device(s)")
		self._set_state("disconnected")
		self.status = "found " + str(n) + " device(s)"
		persist.save()
	end

	# --- Scan / Restart ---

	def start_scan()
		if self.ble == nil
			self.add_log("start_scan: BLE not ready")
			return
		end
		if self.state == "scanning"
			self.add_log("start_scan: already scanning, ignoring")
			return
		end
		# Always clear the saved device immediately
		self.add_log("scan: clearing saved device")
		self.trainer_mac  = ""
		self.trainer_name = ""
		self.trainer_type = 0
		persist.wattvibe_mac  = ""
		persist.wattvibe_name = ""
		persist.wattvibe_type = 0
		if self.state == "disconnected" || self.state == "auto_disconnected"
			# No active BLE operation — start immediately
			self._set_state("scanning")
			self.ble.start_scan()
		elif self.state == "disconnecting"
			# Already disconnecting — don't send a second BLE.run(5); wait for the
			# existing disconnect to complete and start scan from on_disconnected().
			self.add_log("scan: deferred, awaiting disconnect")
			self.scan_pending = true
		elif self.state == "connecting"
			# BLE.run(3) is in flight — issuing BLE.run(5) concurrently corrupts NimBLE.
			# Keep state as "connecting" so the 60s watchdog still applies; the pending
			# flag is picked up by on_connected / on_connect_failed / on_disconnected.
			self.add_log("scan: deferred, awaiting connect result")
			self.scan_pending = true
		else
			# "connected" — safe to disconnect now
			self.add_log("scan: disconnecting before scan")
			self.scan_pending = true
			self._set_state("disconnecting")
			self.ble.disconnect()
		end
	end

	def do_restart()
		self.add_log("restart: rebooting")
		tasmota.set_timer(500, /-> tasmota.cmd("Restart 1"))
	end

	# --- Settings ---

	# Persist settings, deferring the flash write if BLE is active (ESP32-C3 flash/BLE
	# DMA conflict). The value is already in the persist map; only save() touches flash.
	def save_settings()
		if self.ble == nil || self.state == "disconnected"
			self.settings_dirty = false
			persist.save()
		else
			self.settings_dirty = true
		end
	end

	# Master LED brightness 0..100. Applies live; default when no device is connected.
	def set_brightness(v)
		self.light.set_brightness(v)
		persist.wattvibe_bri = self.light.master_bri
		self.save_settings()
	end

	# Default white color temperature in mireds (153=cool .. 500=warm).
	# Only affects the light shown when no device is connected.
	def set_ct(v)
		self.light.set_default_ct(v)
		persist.wattvibe_ct = self.light.default_ct
		self.save_settings()
		# Live preview only while showing the default white (no device color active)
		if !self.light.last_eq
			self.light.set_default()
		end
	end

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
		if n < 60   n = 60   end
		if n > 600  n = 600  end
		self.pace_2k = n
		persist.wattvibe_pace2k = n
		persist.save()
	end

	# Device kind change: only valid in "disconnected" state
	def set_device_kind(k)
		if self.state != "disconnected"
			self.add_log("set_device_kind: rejected, state=" + self.state)
			return
		end
		var n = int(k)
		if n < 0 || n > 2  return  end
		if n == self.device_kind  return  end
		self.device_kind = n
		persist.wattvibe_kind = n
		persist.save()
		self.add_log("kind: " + str(n))
	end

	def save_trainer_name(name)
		if name == self.trainer_name  return  end
		self.trainer_name = name
		persist.wattvibe_name = name
		persist.save()
		self.add_log("trainer name saved: " + name)
	end

	# Device selection: only valid in "disconnected" state (post-scan)
	def select_trainer(mac, atype, kind)
		if self.state != "disconnected"
			self.add_log("select_trainer: rejected, state=" + self.state)
			self.status = "disconnect first to change device"
			return false
		end
		if self.ble == nil || !self.ble.valid_mac(mac)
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
		if scanned_dev != nil && scanned_dev["kind"] == -2
			self.status = "Unsupported Device Type"
			self.add_log("select: unsupported device " + mac)
			return false
		end
		var new_mac  = string.toupper(mac)
		var new_type = int(atype)
		var new_kind = int(kind)
		self.add_log("select: " + new_mac + " type=" + str(new_type) + " kind=" + str(new_kind))
		var new_entry = self.ble.scanned.find(new_mac)
		if new_entry != nil  self.save_trainer_name(new_entry["name"])  end
		self.trainer_mac  = new_mac
		self.trainer_type = new_type
		self.device_kind  = new_kind
		persist.wattvibe_mac  = self.trainer_mac
		persist.wattvibe_type = self.trainer_type
		persist.wattvibe_kind = self.device_kind
		persist.save()
		self.status = "device selected"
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
			"state":        self.state,
			"connected":    self.state == "connected",
			"connecting":   self.state == "connecting" || self.state == "auto_disconnected",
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
			"zone_colors":  self.light.zone_colors,
			"brightness":   self.light.master_bri,
			"default_ct":   self.light.default_ct
		}
	end

	# --- Logging (console + in-memory ring buffer for web UI) ---

	def add_log(msg)
		print("[WV +" + str(tasmota.millis()) + "ms] " + msg)
		self.logs.push(msg)
		if size(self.logs) > 120
			self.logs.remove(0)
		end
	end

	# --- Tasmota driver interface ---

	def web_add_main_button()  self.web.web_add_main_button()  end
	def web_add_handler()      self.web.ensure_handlers()      end

	def every_50ms()
		if self.ble != nil  self.ble.loop()  end
	end

	def every_second()
		if self.ble != nil && self.ble.scan_active && tasmota.millis() >= self.ble.scan_end_ms
			self.ble.stop_scan()
		end
	end
end

if persist.find("wattvibe_ftp")        == nil  persist.wattvibe_ftp        = 300  end
if persist.find("wattvibe_mac")        == nil  persist.wattvibe_mac        = ""   end
if persist.find("wattvibe_name")       == nil  persist.wattvibe_name       = ""   end
if persist.find("wattvibe_type")       == nil  persist.wattvibe_type       = 0    end
if persist.find("wattvibe_kind")       == nil  persist.wattvibe_kind       = 0    end
if persist.find("wattvibe_maxhr")      == nil  persist.wattvibe_maxhr      = 190  end
if persist.find("wattvibe_pace2k")     == nil  persist.wattvibe_pace2k     = 130  end
if persist.find("wattvibe_bri")        == nil  persist.wattvibe_bri        = 100  end
if persist.find("wattvibe_ct")         == nil  persist.wattvibe_ct         = 250  end

var wattvibe_driver = WattVibeDriver()
tasmota.add_driver(wattvibe_driver)
