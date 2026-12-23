# Copyright (C) 2026 Martin Hartenberger
# SPDX-License-Identifier: GPL-3.0-only

import string

class BLEHandler
	# Scan result caps (the heap is small). Fitness devices are still accepted up to MAX_FIT_DEVICES.
	static MAX_DEVICES     = 24
	static MAX_FIT_DEVICES = 32
	# Concept2 PM5: rowing service, and its "additional status 1" characteristic with the pace
	static C2_SVC = "CE060030-43E5-11E4-916C-0800200C9A66"
	static C2_CHR = "CE060032-43E5-11E4-916C-0800200C9A66"

	var driver
	var cbuf
	var abuf
	var scanned
	var scanned_order
	var scan_active
	var scan_end_ms
	var conn_cbp
	var adv_cbp
	var last_notify_ms
	var disc_retry_cnt
	var last_err_ms
	var c2             # true: connected (or connecting) through the Concept2 service

	def init(driver)
		import BLE
		self.driver         = driver
		# The BLE driver copies each notification here as length byte + data, up to 1 + 253 bytes with
		# the 256-byte MTU, and does not know the buffer's size: 128 could overflow into the heap.
		self.cbuf           = bytes(-256)
		self.abuf           = bytes(-96)
		self.scanned        = {}
		self.scanned_order  = []
		self.scan_active    = false
		self.scan_end_ms    = 0
		self.last_notify_ms = 0
		self.disc_retry_cnt = 0
		self.last_err_ms    = 0
		self.c2             = false
		# tasmota.gen_cb() pins the closure (it can never be garbage-collected) and takes one of only
		# 20 global callback slots, which are never given back. So both callbacks are created exactly
		# once, here. (Creating one per scan used up a slot each time until scanning failed.)
		self.conn_cbp = tasmota.gen_cb(/e,o,u,h -> self.conn_cb(e,o,u,h))
		self.adv_cbp  = tasmota.gen_cb(/svc,manu -> self.adv_cb(svc,manu))
		BLE.conn_cb(self.conn_cbp, self.cbuf)
		self._log("init: cbuf=" + str(size(self.cbuf)) + "B abuf=" + str(size(self.abuf)) + "B")
	end

	def _log(msg)
		self.driver.add_log("ble: " + msg)
	end

	# Log a caught exception. rate_limited: at most one entry per 5 s, for errors that can repeat
	# at notification/advertisement rate (logging every one would itself cause GC pressure).
	def _log_err(where, e, m, rate_limited)
		if rate_limited
			var now = tasmota.millis()
			if now - self.last_err_ms < 5000  return  end
			self.last_err_ms = now
		end
		self._log("ERROR in " + where + ": " + str(e) + ": " + str(m))
	end

	def valid_mac(mac)
		return mac != nil && size(mac) == 12
	end

	# Returns false if the BLE stack refused the job: BLE.run() raises "ble_error", e.g. while a
	# previous connect attempt is still in flight. No callback follows in that case.
	# name: a PM5 used as a rower is read through Concept2's own service, which every PM5 has; FTMS
	# depends on its generation and firmware.
	def connect(mac, atype, kind, name)
		import BLE
		self.c2 = kind == 1 && self.pm5_kind(name) != nil
		self._log("connect: " + str(mac) + " atype=" + str(atype) + " kind=" + str(kind) + (self.c2 ? " (Concept2 service)" : ""))
		try
			BLE.set_MAC(bytes(mac), atype)
			# false: only this service is discovered, not the trainer's whole GATT table
			# (NimBLE keeps what it discovers in RAM for as long as the link is up).
			if kind == 2
				BLE.set_svc("180D", false)
				BLE.set_chr("2A37")
			elif self.c2
				BLE.set_svc(self.C2_SVC, false)
				BLE.set_chr(self.C2_CHR)
			elif kind == 1
				BLE.set_svc("1826", false)
				BLE.set_chr("2AD1")
			else
				BLE.set_svc("1826", false)
				BLE.set_chr("2AD2")
			end
			BLE.run(3)
			return true
		except .. as e, m
			self._log("connect: refused (" + str(e) + ": " + str(m) + ")")
			return false
		end
	end

	# Returns false if the BLE stack refused the job; no callback follows in that case.
	def disconnect()
		import BLE
		self._log("disconnect: BLE.run(5)")
		self.disc_retry_cnt = 0
		try
			BLE.run(5)
			return true
		except .. as e, m
			self._log("disconnect: refused (" + str(e) + ": " + str(m) + ")")
			return false
		end
	end

	def _retry_disc()
		import BLE
		if self.driver.state != "disconnecting"
			self._log("retry_disc: state=" + self.driver.state + ", skipping")
			self.disc_retry_cnt = 0
			return
		end
		self._log("retry disconnect #" + str(self.disc_retry_cnt))
		try
			BLE.run(5)
		except .. as e, m
			self._log("retry disconnect refused (" + str(e) + ": " + str(m) + "), treating as done")
			self.disc_retry_cnt = 0
			self.driver.on_disconnected()
		end
	end

	# Entry point for all GATT client events (called from C through conn_cbp). Errors are caught and
	# written to the WattVibe log; the driver's watchdogs recover from a half-finished transition.
	def conn_cb(error, op, uuid, handle)
		try
			self._conn_cb(error, op, uuid, handle)
		except .. as e, m
			self._log_err("conn_cb op=" + str(op), e, m, op == 103)
		end
	end

	def _conn_cb(error, op, uuid, handle)
		# Throttle GATT notifications to 200ms to prevent Berry GC pressure from burst traffic
		if op == 103 && error == 0
			var now = tasmota.millis()
			if now - self.last_notify_ms < 200  return  end
			self.last_notify_ms = now
			self.handle_notify()
			return
		end
		self._log("conn_cb: err=" + str(error) + " op=" + str(op) + " uuid=" + str(uuid))
		if op == 3
			self.disc_retry_cnt = 0
			if error == 0
				self.driver.on_connected()
			else
				self.driver.on_connect_failed(error)
			end
		elif op == 5
			if error == 0
				self.disc_retry_cnt = 0
				self.driver.on_disconnected()
			else
				# op=5 with error while connected = remote device lost (powered off, out of range, etc.)
				if self.driver.state == "connected"
					self._log("conn_cb: remote disconnect err=" + str(error) + ", triggering reconnect")
					self.disc_retry_cnt = 0
					self.driver.on_disconnected()
					return
				end
				# Stray op=5 error in any other non-disconnecting state (e.g. NimBLE sends a second
				# error callback 70ms after a clean disconnect success). Ignore it — calling BLE.run(5)
				# again on an already-idle NimBLE causes BLE.run(3) to fail with err=6 indefinitely.
				if self.driver.state != "disconnecting"
					self._log("conn_cb: stray op=5 err=" + str(error) + " in state=" + self.driver.state + ", ignoring")
					self.disc_retry_cnt = 0
					return
				end
				# BLE.run(5) failed while still disconnecting: NimBLE still holds the connection entry.
				# Retry before forwarding; skipping this causes a crash on the next BLE.run(3).
				self.disc_retry_cnt += 1
				if self.disc_retry_cnt <= 3
					var delay = self.disc_retry_cnt * 500
					self._log("disconnect failed err=" + str(error) + ", retry " + str(self.disc_retry_cnt) + " in " + str(delay) + "ms")
					tasmota.set_timer(delay, /-> self._retry_disc(), "wv_disc_retry")
				else
					self._log("disconnect still failing after " + str(self.disc_retry_cnt - 1) + " retries, treating as done")
					self.disc_retry_cnt = 0
					self.driver.on_disconnected()
				end
			end
		else
			self._log("conn_cb: unhandled op=" + str(op))
		end
	end

	def handle_notify()
		var kind = self.driver.device_kind
		if kind == 2
			var hr = self.parse_hr_measurement()
			if hr != nil  self.driver.on_hr(hr)  end
		elif kind == 1
			var pace = self.c2 ? self.parse_pace_c2() : self.parse_pace_rower()
			if pace != nil  self.driver.on_pace(pace)  end
		else
			var power = self.parse_power_indoor_bike()
			if power != nil  self.driver.on_power(power)  end
		end
	end

	# Indoor Bike Data (chr 0x2AD2) - FTMS spec §4.9, Table 4.10
	# Flags are 2 bytes at cbuf[1..2]; data fields follow in order gated by flag bits.
	# Bits 0 and 2 are inverted: 0 means the field IS present.
	def parse_power_indoor_bike()
		var dlen = self.cbuf[0]
		if dlen < 2  return nil  end
		var flags = self.cbuf[1] | (self.cbuf[2] << 8)
		var pos   = 3  # first data byte after 2-byte flags

		if (flags & 0x0001) == 0  pos += 2  end  # Instantaneous Speed (present when bit 0 = 0)
		if (flags & 0x0002) != 0  pos += 2  end  # Average Speed
		if (flags & 0x0004) == 0
			pos += 2  # Instantaneous Cadence present (bit 2 = 0 per spec)
		else
			# Some trainers set bit 2=1 (cadence "absent") but still transmit the cadence field.
			# Detect by checking if dlen is exactly 2 bytes more than all declared fields account for.
			var exp = 2  # Instantaneous Power (SINT16)
			if (flags & 0x0008) != 0  exp += 2  end  # Average Cadence
			if (flags & 0x0010) != 0  exp += 3  end  # Total Distance (UINT24)
			if (flags & 0x0020) != 0  exp += 2  end  # Resistance Level
			if (flags & 0x0080) != 0  exp += 2  end  # Average Power
			if (flags & 0x0100) != 0  exp += 5  end  # Expended Energy (total UINT16 + /hr UINT16 + /min UINT8)
			if (flags & 0x0200) != 0  exp += 1  end  # Heart Rate
			if (flags & 0x0400) != 0  exp += 1  end  # Metabolic Equivalent
			if (flags & 0x0800) != 0  exp += 2  end  # Elapsed Time
			if (flags & 0x1000) != 0  exp += 2  end  # Remaining Time
			if dlen == pos + exp + 1  pos += 2  end   # skip the undeclared cadence field
		end
		if (flags & 0x0008) != 0  pos += 2  end  # Average Cadence
		if (flags & 0x0010) != 0  pos += 3  end  # Total Distance (UINT24)
		if (flags & 0x0020) != 0  pos += 2  end  # Resistance Level

		if (flags & 0x0040) == 0  return nil  end  # Instantaneous Power not present
		if pos + 1 > dlen         return nil  end  # buffer too short
		return self.cbuf.geti(pos, 2)              # SINT16, Watts
	end

	# Rower Instantaneous Pace (chr 0x2AD1) - FTMS spec §4.8, Table 4.9
	# Bit 0 is inverted: 0 means Stroke Rate + Stroke Count are present.
	# Pace field is at flag bit 3 (1 = present), UINT16, seconds per 500m.
	def parse_pace_rower()
		var dlen = self.cbuf[0]
		if dlen < 2  return nil  end
		var flags = self.cbuf[1] | (self.cbuf[2] << 8)
		var pos   = 3

		if (flags & 0x0001) == 0  pos += 3  end  # Stroke Rate (UINT8) + Stroke Count (UINT16)
		if (flags & 0x0002) != 0  pos += 1  end  # Average Stroke Rate
		if (flags & 0x0004) != 0  pos += 3  end  # Total Distance

		if (flags & 0x0008) == 0  return nil  end  # Instantaneous Pace not present
		if pos + 1 > dlen         return nil  end
		return self.cbuf[pos] | (self.cbuf[pos+1] << 8)  # UINT16, seconds per 500m
	end

	# Concept2 "additional status 1" (chr CE060032) - PM CSAFE Communication Definition, Table 14
	# Data bytes 3-4: speed (0.001 m/s), 7-8: current pace (0.01 s per 500 m), little endian.
	# Data byte n is cbuf[n+1]. Returns seconds per 500 m, 0 = not moving.
	def parse_pace_c2()
		if self.cbuf[0] < 9  return nil  end
		if self.cbuf.get(4, 2) == 0  return 0  end
		return (self.cbuf.get(8, 2) + 50) / 100
	end

	# Heart Rate Measurement (chr 0x2A37) - Bluetooth GATT assigned numbers
	# Bit 0 of flags selects 8-bit vs 16-bit HR value format.
	def parse_hr_measurement()
		var dlen = self.cbuf[0]
		if dlen < 2  return nil  end
		var flags = self.cbuf[1]
		if (flags & 0x01) != 0
			if dlen < 3  return nil  end
			return self.cbuf[2] | (self.cbuf[3] << 8)  # UINT16
		else
			return self.cbuf[2]                         # UINT8
		end
	end

	def start_scan()
		import BLE
		self.scanned       = {}
		self.scanned_order = []
		# scan_active is set before the BLE calls: every_second() then ends the scan (and the
		# "scanning" state) after 8 s even if one of the calls below raises.
		self.scan_active   = true
		self.scan_end_ms   = tasmota.millis() + 8000
		self._log("start_scan: registering adv callback, end_ms=" + str(self.scan_end_ms))
		BLE.serv_cb(nil)
		BLE.adv_cb(self.adv_cbp, self.abuf)   # adv_cbp is created once, in init()
	end

	def stop_scan()
		import BLE
		if !self.scan_active  return  end
		self._log("stop_scan: found=" + str(size(self.scanned_order)) + " devices")
		self.scan_active = false
		# Unregister only: adv_cbp stays allocated and is registered again by the next start_scan().
		try BLE.adv_cb(nil) except .. end
		self.driver.on_scan_done()
	end

	# Called from C (through adv_cbp) for one advertisement at a time, up to ~40x per second.
	def adv_cb(svc, manu)
		try
			self._adv_cb()
		except .. as e, m
			self._log_err("adv_cb", e, m, true)
		end
	end

	# Merge rank of the device kinds seen in different packets of the same device:
	# unknown(-1) < unsupported(-2) < bike(0) < rower(1) < heart rate(2)
	def _kind_rank(k)
		return k == -1 ? -3 : k
	end

	def _adv_cb()
		var plen = self.abuf[8]
		if plen < 1  return  end
		var mac  = self.abuf[0..5].tohex()   # uppercase hex like before, 2 allocations instead of ~25
		var rssi = self.abuf.geti(7, 1)
		var name = self.parse_name(9, plen)
		var kind = self.parse_kind(9, plen)
		var entry = self.scanned.find(mac)
		if entry != nil
			# Known device: update in place. Advertisements and scan responses carry different fields,
			# so a packet without a name or service list must not erase what is already known (that
			# made devices flicker out of the list, or come back with the wrong kind).
			entry["rssi"] = rssi
			if size(name) > size(entry["name"])  entry["name"] = name  end
			if self._kind_rank(kind) > self._kind_rank(entry["kind"])  entry["kind"] = kind  end
			var pk = self.pm5_kind(entry["name"])
			if pk != nil  entry["kind"] = pk  end
			return
		end
		# The UI only lists named devices. Storing every anonymous advertiser (phones, beacons, rotating
		# random addresses) costs heap and status JSON for nothing, which adds up in crowded places.
		if name == ""  return  end
		var pk = self.pm5_kind(name)
		if pk != nil  kind = pk  end
		var n = size(self.scanned_order)
		if n >= self.MAX_FIT_DEVICES || (n >= self.MAX_DEVICES && kind < 0)  return  end
		self.scanned[mac] = {"mac": mac, "name": name, "type": self.abuf[6], "rssi": rssi, "kind": kind}
		self.scanned_order.push(mac)
		self.driver.add_log("adv: " + mac + " rssi=" + str(rssi) + " name=" + name + " kind=" + str(kind))
	end

	# Device kind of a Concept2 PM5 by its name ("PM5 430000000 Row"), nil for any other device.
	# A PM5 does not always advertise FTMS, so its service UUIDs can not tell.
	def pm5_kind(name)
		if name == nil || string.find(name, "PM5 ") != 0  return nil  end
		return string.find(string.toupper(name), " BIKE") > 0 ? 0 : 1
	end

	# Parse BLE advertisement AD records to detect device kind.
	# Returns: 0=indoor bike, 1=rower, 2=heart rate,
	#          -1=no service UUID info (unknown – try anyway),
	#          -2=has service UUIDs but none are supported fitness types.
	# Uses 16-bit service UUID ADs (0x02/0x03) and FTMS service data (AD 0x16, UUID 0x1826).
	# FTMS service data: UUID (2 bytes), Flags (1), Machine Type (2; bit 4 = rower, bit 5 = indoor bike).
	# Shorter, non-standard service data is read as Machine Type without the Flags byte.
	def parse_kind(start, plen)
		var i          = start
		var end_i      = start + plen - 1
		var has_hr     = false
		var has_ftms   = false
		var has_any    = false
		var ftms_flags = -1

		while i <= end_i
			var alen = self.abuf[i]
			if alen < 1  break  end
			if i + alen > end_i  break  end
			var typ = self.abuf[i + 1]

			if typ == 0x02 || typ == 0x03  # 16-bit Service Class UUIDs
				if alen >= 3
					has_any = true
					var j = i + 2
					while j + 1 <= i + alen
						var uuid = self.abuf[j] | (self.abuf[j+1] << 8)
						if uuid == 0x180D  has_hr   = true  end
						if uuid == 0x1826  has_ftms  = true  end
						j += 2
					end
				end
			elif typ == 0x16 && alen >= 3  # Service Data – 16-bit UUID
				var uuid = self.abuf[i+2] | (self.abuf[i+3] << 8)
				if uuid == 0x1826 && alen >= 4
					var t = alen >= 6 ? i + 5 : i + 4
					ftms_flags = self.abuf[t]
					if alen >= 5  ftms_flags = ftms_flags | (self.abuf[t+1] << 8)  end
				end
			end
			i += (alen + 1)
		end

		if has_hr  return 2  end
		if has_ftms
			if ftms_flags >= 0
				if (ftms_flags & 0x20) != 0  return 0  end  # indoor bike (also if it reports both)
				if (ftms_flags & 0x10) != 0  return 1  end  # rower
			end
			return 0  # FTMS without machine-type data → default indoor bike
		end
		if has_any  return -2  end  # advertises services, but none are supported
		return -1  # no service UUID info at all
	end

	def parse_name(start, plen)
		var i     = start
		var end_i = start + plen - 1
		while i <= end_i
			var alen = self.abuf[i]
			if alen < 2  break  end
			if i + alen > end_i  break  end
			var typ = self.abuf[i + 1]
			if typ == 0x09 || typ == 0x08
				var nlen = alen - 1
				if nlen < 1  return ""  end
				return self.abuf[(i + 2)..(i + 1 + nlen)].asstring()
			end
			i += (alen + 1)
		end
		return ""
	end

	def loop()
		import BLE
		try BLE.loop() except .. end
	end
end
