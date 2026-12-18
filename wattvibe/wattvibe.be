import persist
import string

class WattVibeDriver
	static VERSION = "0.3.0"   # release version; the release tag is v + VERSION

	# A connect attempt always reports back (success or failure) well within this time: NimBLE's
	# 30 s connect timeout + 10 s + service discovery. No result means the BLE stack is wedged.
	static CONNECT_WATCHDOG_MS    = 120000
	static DISCONNECT_WATCHDOG_MS = 20000
	# Free heap (kB) below MEM_LOW_KB is logged and triggers a Berry GC; MEM_OK_KB ends the episode.
	# Below ~10 kB the network stack can no longer buffer packets and the web page stops answering.
	static MEM_LOW_KB = 16
	static MEM_OK_KB  = 24
	static LOG_LINES  = 60   # debug log lines kept in memory (~70 B each)

	var ble
	var light
	var web
	var heap_free        # free heap in kB at the last check (-1 = not measured yet)
	var heap_min         # lowest free heap in kB since start
	var mem_low          # true while free heap is below MEM_LOW_KB (until it is back above MEM_OK_KB)
	var state         # "disconnected" | "connecting" | "connected" | "disconnecting" | "auto_disconnected" | "scanning"
	var status
	var current_power
	var current_hr
	var current_pace
	var retry_timer_id
	var connect_started_ms
	var disconnect_started_ms
	var busy_since_ms    # first time the BLE stack refused a connect job (0 = not refusing)
	var restart_pending
	var retry_after_disc # closing a link after a failed setup: auto-retry once it is down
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
	var log_ms         # tasmota.millis() of each line in logs
	var log_seq        # number of lines logged since start; the last line in logs is number log_seq
	var settings_dirty   # deferred persist.save() pending (avoid flash writes while BLE active)
	var preview_active   # cycling through zone colors for evaluation (blocks live light updates)
	var preview_colors
	var preview_idx
	var preview_timer_id
	var preview_started_ms
	var preview_gen      # generation counter so stale timer callbacks self-cancel

	def init()
		self.state          = "disconnected"
		self.status         = "starting"
		self.current_power  = 0
		self.current_hr     = 0
		self.current_pace   = 0
		self.retry_timer_id    = "wv_retry"
		self.connect_started_ms  = 0
		self.disconnect_started_ms = 0
		self.busy_since_ms       = 0
		self.restart_pending     = false
		self.retry_after_disc    = false
		self.auto_disconnected_at = 0
		self.connect_retry_ms    = 2000
		self.scan_pending        = false
		self.profile_name   = "ftms-bike"
		self.logs           = []
		self.log_ms         = []
		self.log_seq        = 0
		self.heap_free      = -1
		self.heap_min       = -1
		self.mem_low        = false
		self.settings_dirty = false
		self.preview_active = false
		self.preview_colors = []
		self.preview_idx    = 0
		self.preview_timer_id = "wv_preview"
		self.preview_started_ms = 0
		self.preview_gen    = 0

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

	# --- Readable log lines for settings changes ---

	static KIND_NAMES = ["bike trainer", "rower", "heart rate monitor"]
	static ZONE_KINDS = ["power zones (% of FTP)", "pace zones (% of 2k pace)", "heart rate zones (% of max heart rate)"]

	def _kind_name(k)
		return (k >= 0 && k < size(self.KIND_NAMES)) ? self.KIND_NAMES[k] : str(k)
	end

	def _fmt_pace(sec)
		return str(sec / 60) + ":" + string.format("%02d", sec % 60)
	end

	def _fmt_zones(floats)
		var s = ""
		for f: floats
			if size(s) > 0  s += "/"  end
			s += str(int(f * 100 + 0.5))
		end
		return s
	end

	def _fmt_color(c)
		if int(c[1]) == 0  return "white"  end
		return "hue " + str(int(c[0])) + "\u00b0, saturation " + str(int(c[1] * 100 / 255.0 + 0.5)) + " %"
	end

	# Logs "<what>: <old> → <new><unit>", only if the value changed.
	def _log_change(what, old, new, unit)
		if old == new  return  end
		self.add_log(what + ": " + str(old) + " \u2192 " + str(new) + unit)
	end

	def set_zone_colors(pairs)
		if size(pairs) != 6  return  end
		var old = self.light.zone_colors
		var changes = ""
		for i: 0..5
			if old == nil || int(old[i][0]) != int(pairs[i][0]) || int(old[i][1]) != int(pairs[i][1])
				if size(changes) > 0  changes += "; "  end
				changes += self.light.ZONE_NAMES[i] + " " + (old != nil ? self._fmt_color(old[i]) + " \u2192 " : "") + self._fmt_color(pairs[i])
			end
		end
		self.light.zone_colors = pairs
		self.light.recompute_lum()
		var s = ""
		for i: 0..5
			if i > 0  s += ","  end
			s += str(int(pairs[i][0])) + "," + str(int(pairs[i][1]))
		end
		persist.wattvibe_zcolors = s
		self.save_settings()
		if size(changes) > 0  self.add_log("zone colors: " + changes)  end
		# Show the new color of the current zone now, not only with the device's next reading
		if self.state == "connected" && !self.preview_active  self.apply_current()  end
	end

	def set_zone_thresholds(kind, int_list)
		if size(int_list) != 5  return  end
		var floats = []
		for v: int_list
			floats.push(int(v) * 0.01)
		end
		var old = (kind == 2) ? self.light.hr_thresholds : (kind == 1) ? self.light.pace_thresholds : self.light.pwr_thresholds
		var kname = (kind >= 0 && kind <= 2) ? self.ZONE_KINDS[kind] : "zones kind " + str(kind)
		self._log_change(kname, old != nil ? self._fmt_zones(old) : "-", self._fmt_zones(floats), "")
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
		self.save_settings()
	end

	# --- Color preview ---

	# Apply the light that should currently be showing (zone color if connected,
	# otherwise the default white). Used to restore after a preview cycle.
	def apply_current()
		if self.state == "connected"
			var z
			if self.device_kind == 2
				z = self.light.zone_for_hr(self.current_hr, self.max_hr)
			elif self.device_kind == 1
				z = self.light.zone_for_pace(self.current_pace, self.pace_2k)
			else
				z = self.light.zone_for(self.current_power, self.ftp)
			end
			self.light.set_color(z[0], z[1])
		else
			self.light.set_default()
		end
	end

	# Cycle once through a set of (possibly unsaved) zone colors so the user can
	# evaluate them. Live light updates are blocked via preview_active until done.
	# A fresh click always restarts cleanly (cancels any in-flight cycle), and a
	# generation guard + watchdog (every_second) guarantee it can never get stuck.
	def start_preview(colors)
		if size(colors) != 6  return  end
		self.preview_gen += 1                    # invalidate pending step callbacks
		try  tasmota.remove_timer(self.preview_timer_id)  except ..  end
		self.preview_colors     = colors
		self.preview_idx        = 0
		self.preview_active      = true
		self.preview_started_ms = tasmota.millis()
		self.light.set_preview_target(colors)
		self.add_log("color preview started")
		self._preview_step(self.preview_gen)
	end

	def _preview_step(gen)
		# Ignore stale callbacks from a previous (cancelled/restarted) cycle.
		if gen != self.preview_gen || !self.preview_active  return  end
		if self.preview_idx >= size(self.preview_colors)
			self._end_preview()
			return
		end
		try
			var c = self.preview_colors[self.preview_idx]
			self.light.set_color(c[0], c[1])
		except .. as e, m
			self.add_log("preview: step error " + str(e) + ": " + str(m))
			self._end_preview()
			return
		end
		self.preview_idx += 1
		tasmota.set_timer(1000, /-> self._preview_step(gen), self.preview_timer_id)
	end

	def _end_preview()
		if !self.preview_active  return  end
		self.preview_active = false
		self.preview_gen += 1                    # invalidate any pending callback
		try  tasmota.remove_timer(self.preview_timer_id)  except ..  end
		self.light.clear_preview_target()
		self.add_log("preview: done")
		self.apply_current()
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
			self.disconnect_started_ms = tasmota.millis()
		elif s == "auto_disconnected"
			self.status = "not connected, retrying..."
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
		if self.ble.connect(self.trainer_mac, self.trainer_type, self.device_kind)
			self.busy_since_ms = 0
			return
		end
		# Refused by the BLE stack (an earlier attempt is still in flight): no callback will come.
		# If it keeps refusing, the stack is wedged and only a restart recovers it.
		var now = tasmota.millis()
		if self.busy_since_ms == 0  self.busy_since_ms = now  end
		if now - self.busy_since_ms >= self.CONNECT_WATCHDOG_MS
			self.add_log("watchdog: BLE refused connects for " + str((now - self.busy_since_ms) / 1000) + "s, restarting")
			self.do_restart()
		end
		self.on_connect_failed(-1)
	end

	# Start a BLE disconnect; on_disconnected() follows from the BLE callback. If the stack refuses
	# the job no callback will come, so finish the transition right away.
	def _begin_disconnect()
		self._set_state("disconnecting")
		if !self.ble.disconnect()
			self.add_log("disconnect: refused by BLE stack, treating as disconnected")
			self.on_disconnected()
		end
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

	# Recurring 2s supervision timer: auto-retry connect, connection watchdogs, deferred settings save.
	# After a connection failure connect_retry_ms is 10000 to give NimBLE time to clean up.
	def ensure_connection()
		# Re-arm first: if anything below raises, this loop must keep running (otherwise
		# auto-reconnect, the watchdogs and deferred saves silently stop until a reboot).
		tasmota.set_timer(2000, /-> self.ensure_connection(), self.retry_timer_id)
		try
			self._supervise()
		except .. as e, m
			self.add_log("ensure_connection ERROR: " + str(e) + ": " + str(m))
		end
	end

	def _check_memory()
		var m = tasmota.memory()
		var free = m.find("heap_free", -1)
		if free < 0  return  end
		self.heap_free = free
		if self.heap_min < 0 || free < self.heap_min  self.heap_min = free  end
		if !self.mem_low && free < self.MEM_LOW_KB
			self.mem_low = true
			tasmota.gc()
			self.add_log("memory low: " + str(free) + " kB free (frag " + str(m.find("frag", 0)) + "%), state=" + self.state)
		elif self.mem_low && free >= self.MEM_OK_KB
			self.mem_low = false
			self.add_log("memory ok again: " + str(free) + " kB free")
		end
	end

	def _supervise()
		self._check_memory()
		if self.restart_pending  return  end
		var now = tasmota.millis()
		# Flush settings changed while a BLE connection was active, now that it is idle.
		if self.settings_dirty && self._flash_ok()
			self.settings_dirty = false
			persist.save()
			self.add_log("settings: flushed deferred save")
		end
		if self.state == "auto_disconnected" && self.ble != nil
			if now - self.auto_disconnected_at >= self.connect_retry_ms
				if self.ble.valid_mac(self.trainer_mac)
					self._do_connect()
				else
					self.add_log("ensure_connection: no valid MAC in auto_disconnected, going disconnected")
					self._set_state("disconnected")
				end
			end
		elif self.state == "connecting"
			# No result at all: the BLE stack is wedged. Issuing another BLE.run(3) now would start a
			# second connection task racing the first one inside NimBLE, so restart instead.
			if now - self.connect_started_ms >= self.CONNECT_WATCHDOG_MS
				self.add_log("watchdog: no connect result after " + str((now - self.connect_started_ms) / 1000) + "s, restarting")
				self.do_restart()
			end
		elif self.state == "disconnecting"
			if now - self.disconnect_started_ms >= self.DISCONNECT_WATCHDOG_MS
				self.add_log("watchdog: no disconnect result after " + str((now - self.disconnect_started_ms) / 1000) + "s, restarting")
				self.do_restart()
			end
		end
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
		self._begin_disconnect()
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
			self._begin_disconnect()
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
		var retry = self.retry_after_disc
		self.retry_after_disc = false
		self.current_power = 0
		self.current_hr    = 0
		self.current_pace  = 0
		if self.scan_pending
			self.scan_pending = false
			self.add_log("on_disconnected: starting deferred scan")
			if !self.preview_active  self.light.set_default()  end
			if self.ble != nil
				self.ble.scanned       = {}
				self.ble.scanned_order = []
			end
			self._set_state("scanning")
			self.ble.start_scan()
			return
		end
		if self.state == "disconnecting" && retry
			self.add_log("on_disconnected: link closed after failed setup, will auto-retry in 10s")
			if !self.preview_active  self.light.set_default()  end
			if self.ble != nil
				self.ble.scanned       = {}
				self.ble.scanned_order = []
			end
			self.connect_retry_ms = 10000
			self._set_state("auto_disconnected")
		elif self.state == "disconnecting"
			self.add_log("on_disconnected: user-initiated, going to disconnected")
			if !self.preview_active  self.light.set_default()  end
			if self.ble != nil
				self.ble.scanned       = {}
				self.ble.scanned_order = []
			end
			self._set_state("disconnected")
		elif self.state == "connecting" || self.state == "connected"
			self.add_log("on_disconnected: unexpected loss in state=" + self.state + ", will auto-retry")
			if !self.preview_active  self.light.set_default()  end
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
		# Errors 3..9 (no service, no characteristic, can not read/notify/write, ...) come with the
		# link up: only setting up the notification failed, and NimBLE keeps the link open, waiting
		# for the next job. Close it first. Otherwise every retry reuses it and fails the same way,
		# and a scan finds nothing (the BLE driver does not scan while a link is up). A deferred scan
		# starts from on_disconnected().
		if error >= 3 && error <= 9
			self.add_log("on_connect_failed: error=" + str(error) + " with the link up, closing it first")
			self.retry_after_disc = true
			self._begin_disconnect()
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
		if self.preview_active  return  end
		var z = self.light.zone_for(power, self.ftp)
		self.light.set_color(z[0], z[1])
	end

	def on_hr(hr)
		self.current_hr = hr
		if self.preview_active  return  end
		var z = self.light.zone_for_hr(hr, self.max_hr)
		self.light.set_color(z[0], z[1])
	end

	def on_pace(pace)
		self.current_pace = pace
		if self.preview_active  return  end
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
		self.save_settings()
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
			self._begin_disconnect()
		end
	end

	def do_restart()
		if self.restart_pending  return  end
		self.restart_pending = true
		self.add_log("restart: rebooting")
		tasmota.set_timer(500, /-> tasmota.cmd("Restart 1"))
	end

	# --- Settings ---

	# Flash writes are deferred while a BLE connection is being set up, is up, or is being torn
	# down (ESP32-C3 flash/BLE conflict). In every other state they happen at once, including
	# auto_disconnected, where a lamp whose saved trainer is switched off spends most of its time;
	# deferring there meant changes were never written and a power cut lost them. Pending changes
	# are also written by Tasmota before any restart.
	def _flash_ok()
		var s = self.state
		return self.ble == nil || (s != "connecting" && s != "connected" && s != "disconnecting")
	end

	# Persist settings (the value is already in the persist map; only save() touches flash).
	def save_settings()
		if self._flash_ok()
			self.settings_dirty = false
			persist.save()
		else
			self.settings_dirty = true
		end
	end

	# Master LED brightness 0..100. Applies live; default when no device is connected.
	def set_brightness(v)
		var old = self.light.master_bri
		self.light.set_brightness(v)
		self._log_change("brightness", old, self.light.master_bri, " %")
		persist.wattvibe_bri = self.light.master_bri
		self.save_settings()
	end

	# Default white color temperature in mireds (153=cool .. 500=warm).
	# Only affects the light shown when no device is connected.
	def set_ct(v)
		var old = self.light.default_ct
		self.light.set_default_ct(v)
		if old != self.light.default_ct
			self._log_change("white color temperature", int(1000000.0 / old + 0.5), int(1000000.0 / self.light.default_ct + 0.5), " K")
		end
		persist.wattvibe_ct = self.light.default_ct
		self.save_settings()
		# Live preview only while showing the default white (no device color active)
		if !self.preview_active && !self.light.last_eq
			self.light.set_default()
		end
	end

	def set_ftp(v)
		var n = int(v)
		if n < 50   n = 50   end
		if n > 600  n = 600  end
		self._log_change("FTP", self.ftp, n, " W")
		self.ftp = n
		persist.wattvibe_ftp = n
		self.save_settings()
	end

	def set_max_hr(v)
		var n = int(v)
		if n < 100  n = 100  end
		if n > 220  n = 220  end
		self._log_change("max heart rate", self.max_hr, n, " bpm")
		self.max_hr = n
		persist.wattvibe_maxhr = n
		self.save_settings()
	end

	def set_pace_2k(v)
		var n = int(v)
		if n < 60   n = 60   end
		if n > 600  n = 600  end
		if n != self.pace_2k  self._log_change("2k pace", self._fmt_pace(self.pace_2k), self._fmt_pace(n), " /500 m")  end
		self.pace_2k = n
		persist.wattvibe_pace2k = n
		self.save_settings()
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
		self.add_log("device type: " + self._kind_name(self.device_kind) + " \u2192 " + self._kind_name(n))
		self.device_kind = n
		persist.wattvibe_kind = n
		self.save_settings()
	end

	# defer=true: only update the persist map; the caller saves once afterwards.
	def save_trainer_name(name, defer)
		if name == self.trainer_name  return  end
		self.trainer_name = name
		persist.wattvibe_name = name
		if !defer  self.save_settings()  end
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
		if new_entry != nil  self.save_trainer_name(new_entry["name"], true)  end
		self.trainer_mac  = new_mac
		self.trainer_type = new_type
		self.device_kind  = new_kind
		persist.wattvibe_mac  = self.trainer_mac
		persist.wattvibe_type = self.trainer_type
		persist.wattvibe_kind = self.device_kind
		self.save_settings()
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
			"heap_free":    self.heap_free,
			"heap_min":     self.heap_min,
			"log_seq":      self.log_seq,
			"up":           tasmota.millis(),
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
			"default_ct":   self.light.default_ct,
			"preview_active": self.preview_active,
			"version":      self.VERSION
		}
	end

	# --- Logging (console + in-memory ring buffer for web UI) ---

	# The lamp keeps the last LOG_LINES lines. An open WattVibe page copies new lines into the
	# browser (wattvibe_log.js via /app/logtail), where the history is kept across lamp restarts.
	def add_log(msg)
		var now = tasmota.millis()
		print("[WV +" + str(now) + "ms] " + msg)
		self.logs.push(msg)
		self.log_ms.push(now)
		self.log_seq += 1
		if size(self.logs) > self.LOG_LINES
			self.logs.remove(0)
			self.log_ms.remove(0)
		end
	end

	def clear_logs()
		self.logs = []
		self.log_ms = []
		self.add_log("logs: cleared")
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
		# Watchdog: a preview cycle should finish in ~6s; never let it stay stuck.
		if self.preview_active && tasmota.millis() - self.preview_started_ms > 12000
			self.add_log("preview: watchdog timeout, ending")
			self._end_preview()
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
