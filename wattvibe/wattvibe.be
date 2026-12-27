# Copyright (C) 2026 Martin Hartenberger
# SPDX-License-Identifier: GPL-3.0-only

import persist
import string

class WattVibeDriver
	static VERSION = "0.3.5"   # release version; the release tag is v + VERSION

	static SCAN_STATUS = "scanning (about 10 s)..."   # the scan itself takes 8 s

	# A connect attempt always reports back (success or failure) well within this time: NimBLE's
	# 30 s connect timeout + 10 s + service discovery. No result means the BLE stack is wedged.
	static CONNECT_WATCHDOG_MS    = 120000
	static DISCONNECT_WATCHDOG_MS = 20000
	# Free heap (kB) below MEM_LOW_KB is logged and triggers a Berry GC; MEM_OK_KB ends the episode.
	# Below ~10 kB the network stack can no longer buffer packets and the web page stops answering.
	static MEM_LOW_KB = 16
	static MEM_OK_KB  = 24
	static LOG_LINES  = 60   # debug log lines kept in memory (~70 B each)

	# Numeric settings: [default, lowest, highest], stored as persist "wattvibe_<key>"; the key is
	# also the /app/cmd parameter. The page gets the limits from /app/defaults.
	static NUM_SETTINGS = {
		"ftp":    [300,  50, 600],   # W
		"maxhr":  [190, 100, 220],   # bpm
		"pace2k": [130,  60, 600],   # rower: 500 m split at 2k race pace, seconds
		"bri":    [100,   0, 100],   # master brightness, %
		"ct":     [250, 153, 500]    # default white, mireds (153 = cool .. 500 = warm)
	}
	# Stored zone thresholds per device kind (0 = bike, 1 = rower, 2 = heart rate)
	static ZONE_KEYS = ["wattvibe_zones_pwr", "wattvibe_zones_pace", "wattvibe_zones_hr"]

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

		self.ftp          = self._stored_num("ftp")
		self.max_hr       = self._stored_num("maxhr")
		self.pace_2k      = self._stored_num("pace2k")
		self.trainer_mac  = persist.find("wattvibe_mac",  "")
		self.trainer_name = persist.find("wattvibe_name", "")
		self.trainer_type = int(persist.find("wattvibe_type", 0))
		self.device_kind  = int(persist.find("wattvibe_kind", 0))
		if self.device_kind < 0 || self.device_kind > 2  self.device_kind = 0  end

		self.light = LightController(self._stored_num("bri"), self._stored_num("ct"))
		self.light.equalize = persist.find("wattvibe_eq", self.light.equalize) ? true : false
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

	# --- Numeric settings (NUM_SETTINGS) ---

	# v as an integer within the limits of setting `key`
	def _num(key, v)
		var s = self.NUM_SETTINGS[key]
		var n = int(v)
		if n < s[1]  n = s[1]  end
		if n > s[2]  n = s[2]  end
		return n
	end

	def _stored_num(key)
		return self._num(key, persist.find("wattvibe_" + key, self.NUM_SETTINGS[key][0]))
	end

	def _store_num(key, n)
		persist.setmember("wattvibe_" + key, n)
		self.save_settings()
	end

	# --- Zone thresholds and colors as text ---
	# Thresholds: "t1,t2,t3,t4,t5", integer percent (stored, and /app/cmd zones=<kind>:<list>).
	# Colors: "h0,s0,h1,s1,...,h5,s5" (stored, and /app/cmd zcolors= / preview=).

	# sep: "," for storage, "/" for log lines
	def fmt_thresholds(t_list, sep)
		var s = ""
		for f: t_list
			if size(s) > 0  s += sep  end
			s += str(int(f * 100 + 0.5))
		end
		return s
	end

	# Five ratios from "t1,...,t5", or nil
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

	# Six [hue, sat] pairs from "h0,s0,...,h5,s5", or nil
	def colors_from_str(s)
		try
			var parts = string.split(s, ",")
			if size(parts) != 12  return nil  end
			var colors = []
			for i: 0..5
				colors.push([int(parts[i*2]), int(parts[i*2+1])])
			end
			return colors
		except ..
			return nil
		end
	end

	def colors_to_str(colors)
		var s = ""
		for c: colors
			if size(s) > 0  s += ","  end
			s += str(int(c[0])) + "," + str(int(c[1]))
		end
		return s
	end

	def apply_saved_thresholds()
		for k: 0..2
			var s = persist.find(self.ZONE_KEYS[k], nil)
			var t = (s != nil) ? self.thresholds_from_str(s) : nil
			if t != nil  self.light.thresholds[k] = t  end
		end
	end

	def apply_saved_colors(s)
		var c = self.colors_from_str(s)
		if c != nil  self.light.zone_colors = c  end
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
		var names = self.light.ZONE_NAMES[self.device_kind]
		var changes = ""
		for i: 0..5
			if old == nil || int(old[i][0]) != int(pairs[i][0]) || int(old[i][1]) != int(pairs[i][1])
				if size(changes) > 0  changes += "; "  end
				changes += names[i] + " " + (old != nil ? self._fmt_color(old[i]) + " \u2192 " : "") + self._fmt_color(pairs[i])
			end
		end
		self.light.zone_colors = pairs
		self.light.recompute_lum()
		persist.wattvibe_zcolors = self.colors_to_str(pairs)
		self.save_settings()
		if size(changes) > 0  self.add_log("zone colors: " + changes)  end
		# Show the new color of the current zone now, not only with the device's next reading
		if self.state == "connected" && !self.preview_active  self.apply_current()  end
	end

	# t: five ratios (thresholds_from_str) for device kind 0..2
	def set_zone_thresholds(kind, t)
		if kind < 0 || kind > 2 || size(t) != 5  return  end
		self._log_change(self.ZONE_KINDS[kind], self.fmt_thresholds(self.light.thresholds[kind], "/"), self.fmt_thresholds(t, "/"), "")
		self.light.thresholds[kind] = t
		persist.setmember(self.ZONE_KEYS[kind], self.fmt_thresholds(t, ","))
		self.save_settings()
	end

	# --- Color preview ---

	# Zone color [hue, sat] of the current reading of the selected device kind
	def current_zone()
		var k = self.device_kind
		if k == 2  return self.light.zone_for(k, self.current_hr, self.max_hr)  end
		if k == 1  return self.light.zone_for(k, self.current_pace, self.pace_2k)  end
		return self.light.zone_for(0, self.current_power, self.ftp)
	end

	# Show the current zone color, unless a preview is running
	def _show_zone()
		if self.preview_active  return  end
		var z = self.current_zone()
		self.light.set_color(z[0], z[1])
	end

	# Apply the light that should currently be showing (zone color if connected,
	# otherwise the default white). Used to restore after a preview cycle.
	def apply_current()
		if self.state == "connected"
			var z = self.current_zone()
			self.light.set_color(z[0], z[1])
		else
			self.light.set_default()
		end
	end

	# Cycle once through a set of (possibly unsaved) zone colors so the user can
	# evaluate them. Live light updates are blocked via preview_active until done.
	# A fresh click always restarts cleanly (cancels any in-flight cycle), and a
	# generation guard + watchdog (every_second) guarantee it can never get stuck.
	# eq: equal brightness for the preview (true/false), nil = the saved setting.
	def start_preview(colors, eq)
		if size(colors) != 6  return  end
		self.preview_gen += 1                    # invalidate pending step callbacks
		try  tasmota.remove_timer(self.preview_timer_id)  except ..  end
		self.preview_colors     = colors
		self.preview_idx        = 0
		self.preview_active      = true
		self.preview_started_ms = tasmota.millis()
		self.light.set_preview_target(colors, eq)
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
			self.status = "connected (" + self._kind_name(self.device_kind) + ")"
		elif s == "disconnecting"
			self.status = "disconnecting..."
			self.disconnect_started_ms = tasmota.millis()
		elif s == "auto_disconnected"
			self.status = "not connected, retrying..."
			self.auto_disconnected_at = tasmota.millis()
		elif s == "scanning"
			self.status = self.SCAN_STATUS
		end
	end

	def _do_connect()
		self.add_log("connect: " + self.trainer_mac + " type=" + str(self.trainer_type) + " kind=" + str(self.device_kind))
		self._set_state("connecting")
		if self.ble.connect(self.trainer_mac, self.trainer_type, self.device_kind, self.trainer_name)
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
			if entry == nil && self.ble.valid_mac(self.trainer_mac)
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

	# The link is down: default white (unless a preview runs), and the scan list emptied
	def _link_down()
		if !self.preview_active  self.light.set_default()  end
		if self.ble != nil
			self.ble.scanned       = {}
			self.ble.scanned_order = []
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
			self._link_down()
			self._begin_scan()
			return
		end
		if self.state == "disconnecting" && retry
			self.add_log("on_disconnected: link closed after failed setup, will auto-retry in 10s")
			self._link_down()
			self.connect_retry_ms = 10000
			self._set_state("auto_disconnected")
		elif self.state == "disconnecting"
			self.add_log("on_disconnected: user-initiated, going to disconnected")
			self._link_down()
			self._set_state("disconnected")
		elif self.state == "connecting" || self.state == "connected"
			self.add_log("on_disconnected: unexpected loss in state=" + self.state + ", will auto-retry")
			self._link_down()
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
			self._begin_scan()
			return
		end
		self.add_log("on_connect_failed: error=" + str(error) + ", will auto-retry in 10s")
		self.connect_retry_ms = 10000  # give NimBLE time to clean up before next attempt
		self._set_state("auto_disconnected")
	end

	# Readings, by device kind (BLEHandler.handle_notify)
	def on_power(power)
		self.current_power = power
		self._show_zone()
	end

	def on_hr(hr)
		self.current_hr = hr
		self._show_zone()
	end

	def on_pace(pace)
		self.current_pace = pace
		self._show_zone()
	end

	def on_scan_done()
		if self.state != "scanning"
			self.add_log("on_scan_done: unexpected in state=" + self.state + ", ignoring")
			return
		end
		if self.ble != nil && self.ble.valid_mac(self.trainer_mac)
			var dev = self.ble.scanned.find(self.trainer_mac)
			if dev != nil && size(dev["name"]) > 0
				self.save_trainer_name(dev["name"])
			end
		end
		# The scan list holds named devices only (BLEHandler._adv_cb)
		var n = (self.ble != nil) ? size(self.ble.scanned_order) : 0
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
		if self.state == "disconnected" || self.state == "auto_disconnected"
			# No active BLE operation — start immediately
			self._begin_scan()
		elif self.state == "disconnecting"
			# Already disconnecting — don't send a second BLE.run(5); wait for the
			# existing disconnect to complete and start scan from on_disconnected().
			self.add_log("scan: deferred, awaiting disconnect")
			self.scan_pending = true
		elif self.state == "connecting"
			# BLE.run(3) is in flight — issuing BLE.run(5) concurrently corrupts NimBLE.
			# Keep state as "connecting" so the connect watchdog still applies; the pending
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

	# The saved device is cleared only here, not when a deferred scan is requested: if the lamp
	# restarts before the scan starts, it still knows its device and connects to it again.
	def _begin_scan()
		self.add_log("scan: clearing saved device")
		self.trainer_mac  = ""
		self.trainer_name = ""
		self.trainer_type = 0
		persist.wattvibe_mac  = ""
		persist.wattvibe_name = ""
		persist.wattvibe_type = 0
		self._set_state("scanning")
		self.ble.start_scan()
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

	# Master LED brightness (NUM_SETTINGS "bri"). Applies live; default when no device is connected.
	def set_brightness(v)
		var old = self.light.master_bri
		var n = self._num("bri", v)
		self.light.set_brightness(n)
		self._log_change("brightness", old, n, " %")
		self._store_num("bri", n)
	end

	# Equal perceived brightness of the zone colors: v "1" on, "0" off (persist wattvibe_eq).
	# Applies live.
	def set_equalize(v)
		var on = int(v) != 0
		self._log_change("equal brightness", self.light.equalize ? "on" : "off", on ? "on" : "off", "")
		self.light.set_equalize(on)
		persist.wattvibe_eq = on
		self.save_settings()
	end

	# Default white color temperature in mireds (NUM_SETTINGS "ct").
	# Only affects the light shown when no device is connected.
	def set_ct(v)
		var old = self.light.default_ct
		var n = self._num("ct", v)
		self.light.set_default_ct(n)
		if old != n
			self._log_change("white color temperature", int(1000000.0 / old + 0.5), int(1000000.0 / n + 0.5), " K")
		end
		self._store_num("ct", n)
		# Live preview only while showing the default white (no device color active)
		if !self.preview_active && !self.light.last_eq
			self.light.set_default()
		end
	end

	def set_ftp(v)
		var n = self._num("ftp", v)
		self._log_change("FTP", self.ftp, n, " W")
		self.ftp = n
		self._store_num("ftp", n)
	end

	def set_max_hr(v)
		var n = self._num("maxhr", v)
		self._log_change("max heart rate", self.max_hr, n, " bpm")
		self.max_hr = n
		self._store_num("maxhr", n)
	end

	def set_pace_2k(v)
		var n = self._num("pace2k", v)
		if n != self.pace_2k  self._log_change("2k pace", self._fmt_pace(self.pace_2k), self._fmt_pace(n), " /500 m")  end
		self.pace_2k = n
		self._store_num("pace2k", n)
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
		# A requested scan shows as scanning at once, although it only starts when the running connect
		# or disconnect has ended (see start_scan()).
		var scan_active = self.scan_pending
		var status = self.status
		if self.scan_pending
			# The running connect attempt can take about 40 s (see CONNECT_WATCHDOG_MS), then the scan 8 s
			status = (self.state == "connecting") ? "scanning (up to 60 s)..." : self.SCAN_STATUS
		end
		if self.ble != nil && !self.scan_pending
			for mac: self.ble.scanned_order
				var d = self.ble.scanned.find(mac)
				if d != nil
					devs.push({"mac": d["mac"], "name": d["name"], "type": d["type"], "rssi": d["rssi"], "kind": d["kind"]})
				end
			end
			scan_active = self.ble.scan_active
		end
		var z = self.current_zone()
		return {
			"status":       status,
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
			"zones":        self.light.thresholds,
			"zone_hue":     z[0],
			"zone_sat":     z[1],
			"zone_colors":  self.light.zone_colors,
			"brightness":   self.light.master_bri,
			"default_ct":   self.light.default_ct,
			"equalize":     self.light.equalize,
			"preview_active": self.preview_active,
			"version":      self.VERSION
		}
	end

	# Defaults and limits for the page (/app/defaults), keys and units as in get_status_map.
	# Lists per device kind are indexed by it (0 = bike, 1 = rower, 2 = heart rate).
	def get_defaults_map()
		var limits = {}
		for k: self.NUM_SETTINGS.keys()
			var s = self.NUM_SETTINGS[k]
			limits[k] = [s[1], s[2]]
		end
		return {
			"zone_colors": self.light.DEFAULT_ZONE_COLORS,
			"equalize":    self.light.DEFAULT_EQUALIZE,
			"zones":       self.light.DEFAULT_THRESHOLDS,
			"zone_names":  self.light.ZONE_NAMES,
			"limits":      limits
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
	# Tasmota calls this when it creates its web server, once the lamp has joined the WiFi. If the
	# driver was loaded before that, webserver.on() did nothing: add the routes (again).
	def web_add_handler()
		self.web.handlers_added = false
		self.web.ensure_handlers()
	end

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

var wattvibe_driver = WattVibeDriver()
tasmota.add_driver(wattvibe_driver)
