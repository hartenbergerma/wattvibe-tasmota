import persist
import string

class WattVibeDriver
	var ble
	var light
	var web
	var connected
	var connecting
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
	var brightness
	var mock_active
	var mock_step
	var profile_name
	var logs
	var log_limit

	def init()
		self.connected      = false
		self.connecting     = false
		self.desired        = true
		self.status         = "idle"
		self.current_power  = 0
		self.current_hr     = 0
		self.current_pace   = 0
		self.retry_timer_id = "wv_retry"
		self.mock_active    = false
		self.mock_step      = 0
		self.profile_name   = "ftms-bike"
		self.logs           = []
		self.log_limit      = 120

		self.ftp          = int(persist.find("wattvibe_ftp",        300))
		self.max_hr       = int(persist.find("wattvibe_maxhr",      190))
		self.pace_2k      = int(persist.find("wattvibe_pace2k",     130))
		self.brightness   = int(persist.find("wattvibe_brightness", 180))
		self.trainer_mac  = persist.find("wattvibe_mac",  "")
		self.trainer_name = persist.find("wattvibe_name", "")
		self.trainer_type = int(persist.find("wattvibe_type", 0))
		self.device_kind  = int(persist.find("wattvibe_kind", 0))

		self.light = LightController()
		self.web   = WebHandler(self)

		# Apply any persisted custom zone thresholds
		self.apply_saved_thresholds()

		# Start with white light
		self.light.set_color(0, 0, self.brightness)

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
		if self.desired && !self.connected && !self.connecting && self.ble.valid_mac(self.trainer_mac)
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
			self.profile_name = "heart-rate"
		elif self.device_kind == 1
			self.profile_name = "ftms-rower"
		else
			self.profile_name = "ftms-bike"
		end
		self.status = "connecting"
		self.add_log("connect: " + self.trainer_mac + " type=" + str(self.trainer_type) + " kind=" + str(self.device_kind))
		self.ble.connect(self.trainer_mac, self.trainer_type, self.device_kind)
	end

	def disconnect()
		self.desired = false
		self.add_log("disconnect: requested")
		if self.connected || self.connecting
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
		self.light.set_power_bri(true, self.brightness)
	end

	def on_disconnected()
		var was_connected  = self.connected
		self.connected     = false
		self.connecting    = false
		self.current_power = 0
		self.current_hr    = 0
		self.current_pace  = 0
		self.add_log("state: disconnected")
		if was_connected
			self.light.set_color(0, 0, self.brightness)
		end
		if self.ble == nil || !self.ble.scan_active
			self.status = "disconnected"
		end
	end

	def on_power(power)
		self.current_power = power
		if !self.mock_active
			var z = self.light.zone_for(power, self.ftp)
			self.add_log("on_power: " + str(power) + "W -> hue=" + str(z[0]) + " sat=" + str(z[1]))
			self.light.set_color(z[0], z[1], self.brightness)
		end
	end

	def on_hr(hr)
		self.current_hr = hr
		if !self.mock_active
			var z = self.light.zone_for_hr(hr, self.max_hr)
			self.add_log("on_hr: " + str(hr) + "bpm -> hue=" + str(z[0]) + " sat=" + str(z[1]))
			self.light.set_color(z[0], z[1], self.brightness)
		end
	end

	def on_pace(pace)
		self.current_pace = pace
		if !self.mock_active
			var z = self.light.zone_for_pace(pace, self.pace_2k)
			self.add_log("on_pace: " + str(pace) + "s/500m -> hue=" + str(z[0]) + " sat=" + str(z[1]))
			self.light.set_color(z[0], z[1], self.brightness)
		end
	end

	def on_ble_error(error)
		self.connecting = false
		self.status     = "error " + str(error)
	end

	def on_scan_done()
		if self.ble != nil && size(self.trainer_mac) == 12
			var dev = self.ble.scanned[self.trainer_mac]
			if dev != nil && size(dev["name"]) > 0
				self.save_trainer_name(dev["name"])
			end
		end
		var n = 0
		for mac: self.ble.scanned_order
			var name = self.ble.scanned[mac]["name"]
			if size(name) < 7 || name[0..6] != "Device "
				n += 1
			end
		end
		self.add_log("scan: done, named devices=" + str(n))
		self.status = "scan done: " + str(n) + " device(s)"
	end

	# --- Scan ---

	def start_scan()
		self.add_log("scan: start")
		self.status = "scanning"
		self.ble.start_scan()
	end

	# --- Mock demo ---

	def start_mock_cycle()
		self.mock_active = true
		self.mock_step   = 0
		self.status      = "mock demo"
		self.light.set_power_bri(true, self.brightness)
		self.mock_cycle_step()
	end

	def stop_mock_cycle()
		self.mock_active = false
		self.mock_step   = 0
		if self.connected
			self.status = "connected"
		elif self.connecting
			self.status = "connecting"
		else
			self.status = "disconnected"
		end
	end

	def mock_cycle_step()
		if !self.mock_active
			return
		end
		var colors = LightController.ZONE_COLORS
		if self.mock_step >= size(colors)
			self.stop_mock_cycle()
			if self.connected
				if self.device_kind == 2
					self.light.apply_hr_zone(self.current_hr, self.max_hr, self.brightness)
				elif self.device_kind == 1
					self.light.apply_pace_zone(self.current_pace, self.pace_2k, self.brightness)
				else
					self.light.apply_zone(self.current_power, self.ftp, self.brightness)
				end
			end
			return
		end
		var c = colors[self.mock_step]
		self.light.set_color(c[0], c[1], self.brightness)
		self.mock_step += 1
		tasmota.set_timer(900, / -> self.mock_cycle_step(), "wv_mock")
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

	def set_brightness(v)
		var n = int(v)
		if n < 0    n = 0    end
		if n > 255  n = 255  end
		self.brightness = n
		persist.wattvibe_brightness = n
		persist.save()
	end

	def set_brightness_pct(v)
		var pct = int(v)
		if pct < 0    pct = 0    end
		if pct > 100  pct = 100  end
		var bri = int((pct * 255 + 50) / 100)
		if bri < 0    bri = 0    end
		if bri > 255  bri = 255  end
		self.set_brightness(bri)
	end

	def brightness_pct()
		return int((self.brightness * 100 + 127) / 255)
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
		if atype == nil
			if self.ble.scanned[mac] != nil
				atype = self.ble.scanned[mac]["type"]
			else
				atype = self.trainer_type
			end
		end
		if kind == nil
			kind = self.device_kind
		end
		var new_mac  = string.toupper(mac)
		var new_type = int(atype)
		var new_kind = int(kind)
		self.add_log("select: " + new_mac + " type=" + str(new_type) + " kind=" + str(new_kind))
		if self.ble.scanned[new_mac] != nil
			self.save_trainer_name(self.ble.scanned[new_mac]["name"])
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
				var d = self.ble.scanned[mac]
				devs.push({"mac": d["mac"], "name": d["name"], "type": d["type"], "rssi": d["rssi"]})
			end
			scan_active = self.ble.scan_active
		end
		if size(self.trainer_mac) == 12 && size(self.trainer_name) > 0
			var already_listed = false
			for d: devs
				if d["mac"] == self.trainer_mac  already_listed = true  end
			end
			if !already_listed
				devs.push({"mac": self.trainer_mac, "name": self.trainer_name, "type": self.trainer_type, "rssi": 0})
			end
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
			"brightness":   self.brightness,
			"device_kind":  self.device_kind,
			"mock_active":  self.mock_active,
			"trainer_mac":  self.trainer_mac,
			"trainer_type": self.trainer_type,
			"scan_active":  scan_active,
			"devices":      devs,
			"zones_pwr":    self.light.pwr_thresholds,
			"zones_hr":     self.light.hr_thresholds,
			"zones_pace":   self.light.pace_thresholds
		}
	end

	def add_log(msg)
		self.logs.push(msg)
		if size(self.logs) > self.log_limit
			self.logs.remove(0)
		end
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
	end
end

if persist.find("wattvibe_ftp")        == nil  persist.wattvibe_ftp        = 300   end
if persist.find("wattvibe_brightness") == nil  persist.wattvibe_brightness = 180   end
if persist.find("wattvibe_mac")        == nil  persist.wattvibe_mac        = ""    end
if persist.find("wattvibe_name")       == nil  persist.wattvibe_name       = ""    end
if persist.find("wattvibe_type")       == nil  persist.wattvibe_type       = 0     end
if persist.find("wattvibe_kind")       == nil  persist.wattvibe_kind       = 0     end
if persist.find("wattvibe_maxhr")      == nil  persist.wattvibe_maxhr      = 190   end
if persist.find("wattvibe_pace2k")     == nil  persist.wattvibe_pace2k     = 130   end

var wattvibe_driver = WattVibeDriver()
tasmota.add_driver(wattvibe_driver)
