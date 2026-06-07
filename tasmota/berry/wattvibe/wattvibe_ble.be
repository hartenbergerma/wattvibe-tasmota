import string

class BLEHandler
	var driver
	var cbuf
	var abuf
	var scanned
	var scanned_order
	var scan_active
	var scan_pending   # true while waiting for disconnect before starting BLE scan
	var scan_end_ms    # millis() deadline; every_second() calls stop_scan() once exceeded
	var conn_cbp        # keep alive: prevents GC from freeing the conn callback closure
	var adv_cbp         # keep alive: prevents GC from freeing the adv callback closure
	var last_notify_ms  # rate-limit: millis() of last processed notification
	var disc_retry_cnt  # retries of BLE.run(5) when disconnect fails before scan

	def init(driver)
		import BLE
		self.driver          = driver
		self.cbuf            = bytes(-128)
		self.abuf            = bytes(-96)
		self.scanned         = {}
		self.scanned_order   = []
		self.scan_active     = false
		self.scan_pending    = false
		self.scan_end_ms     = 0
		self.last_notify_ms  = 0
		self.disc_retry_cnt  = 0
		self.conn_cbp = tasmota.gen_cb(/e,o,u,h -> self.conn_cb(e,o,u,h))
		BLE.conn_cb(self.conn_cbp, self.cbuf)
		self._log("BLEHandler init: conn_cb registered cbuf=" + str(size(self.cbuf)) + "B abuf=" + str(size(self.abuf)) + "B")
	end

	def _log(msg)
		self.driver.add_log(msg)
	end

	def _vlog(msg)
		self.driver.add_vlog(msg)
	end

	def connect(mac, atype, kind)
		import BLE
		self._log("BLE connect: mac=" + str(mac) + " atype=" + str(atype) + " kind=" + str(kind))
		BLE.set_MAC(bytes(mac), atype)
		if kind == 2
			self._log("BLE connect: svc=180D chr=2A37 (heart rate)")
			BLE.set_svc("180D", true)
			BLE.set_chr("2A37")
		elif kind == 1
			self._log("BLE connect: svc=1826 chr=2AD1 (rower)")
			BLE.set_svc("1826", true)
			BLE.set_chr("2AD1")
		else
			self._log("BLE connect: svc=1826 chr=2AD2 (indoor bike)")
			BLE.set_svc("1826", true)
			BLE.set_chr("2AD2")
		end
		self._log("BLE connect: calling BLE.run(3)")
		BLE.run(3)
	end

	def disconnect()
		import BLE
		self._log("BLE disconnect: scan_pending=" + str(self.scan_pending) + " -> clearing, calling BLE.run(5)")
		self.scan_pending = false  # cancel any scan that was waiting for this disconnect
		BLE.run(5)
	end

	def valid_mac(mac)
		if mac == nil
			return false
		end
		return size(mac) == 12
	end

	def _retry_disc()
		import BLE
		BLE.run(5)
	end

	def conn_cb(error, op, uuid, handle)
		# op=103 (NOTIFY): throttle to 200ms (5Hz max) to prevent Berry GC pressure
		# from burst notifications; cbuf always holds the latest value so nothing is lost
		if op == 103 && error == 0
			var now = tasmota.millis()
			if now - self.last_notify_ms < 200
				return
			end
			self.last_notify_ms = now
			self.handle_notify()
			return
		end
		# All other ops are rare (connect, disconnect, errors) — full logging is safe
		self._log("conn_cb: err=" + str(error) + " op=" + str(op) + " uuid=" + str(uuid) + " handle=" + str(handle) + " scan_pending=" + str(self.scan_pending))
		if error != 0
			self._log("conn_cb: ERROR on op=" + str(op) + " err=" + str(error))
			if op == 5 || op == 3
				# Stray error: already idle and no scan queued — NimBLE draining old state, ignore.
				# Acting on these would call on_disconnected() redundantly and, more importantly,
				# their presence means a previous disconnect failed, leaving a NimBLE zombie.
				if !self.driver.connected && !self.driver.connecting && !self.scan_pending
					self._log("conn_cb: stray error, already idle, ignoring")
					return
				end
				self._log("conn_cb: error on connect/disconnect op -> on_disconnected")
				self.driver.on_disconnected()
				if self.scan_pending
					if op == 5
						# BLE.run(5) failed: NimBLE still has a live connection entry.
						# Retry the disconnect (up to 3×) before starting the scan;
						# skipping this causes a NimBLE crash on the next BLE.run(3).
						self.disc_retry_cnt += 1
						if self.disc_retry_cnt <= 3
							var delay = self.disc_retry_cnt * 500
							self._log("conn_cb: disconnect failed, retry " + str(self.disc_retry_cnt) + " in " + str(delay) + "ms")
							tasmota.set_timer(delay, /-> self._retry_disc(), "wv_disc_retry")
						else
							self._log("conn_cb: disconnect still failing after 3 retries, forcing scan")
							self.disc_retry_cnt = 0
							self.scan_pending = false
							tasmota.set_timer(1000, /-> self._do_scan(), "wv_doscan")
						end
					else
						# op==3 connect failed while scan was waiting — proceed to scan
						self._log("conn_cb: connect failed with scan pending -> _do_scan in 100ms")
						self.disc_retry_cnt = 0
						self.scan_pending = false
						tasmota.set_timer(100, /-> self._do_scan(), "wv_doscan")
					end
				end
			else
				self._log("conn_cb: error on unexpected op=" + str(op) + " -> on_ble_error")
				self.driver.on_ble_error(error)
			end
			return
		end

		if op == 3
			self.disc_retry_cnt = 0
			self._log("conn_cb: op=3 CONNECTED -> on_connected")
			self.driver.on_connected()
		elif op == 5
			self.disc_retry_cnt = 0
			self._log("conn_cb: op=5 DISCONNECTED -> on_disconnected")
			# Stray clean disconnect while already idle — ignore
			if !self.driver.connected && !self.driver.connecting && !self.scan_pending
				self._log("conn_cb: stray disconnect, already idle, ignoring")
				return
			end
			self.driver.on_disconnected()
			if self.scan_pending
				self._log("conn_cb: scan_pending -> scheduling _do_scan in 100ms")
				self.scan_pending = false
				tasmota.set_timer(100, /-> self._do_scan(), "wv_doscan")
			end
		else
			self._log("conn_cb: unhandled op=" + str(op) + " uuid=" + str(uuid) + " handle=" + str(handle))
		end
	end

	def handle_notify()
		var kind = self.driver.device_kind
		if kind == 2
			var hr = self.parse_hr_measurement()
			if hr != nil  self.driver.on_hr(hr)  end
		elif kind == 1
			var pace = self.parse_pace_rower()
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
			# exp = bytes from pos to end if cadence were truly absent (power + any later declared fields).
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

	# Rower Data (chr 0x2AD1) - FTMS spec §4.8, Table 4.9
	# Bit 0 is inverted: 0 means Stroke Rate + Stroke Count are present.
	def parse_power_rower()
		var dlen = self.cbuf[0]
		if dlen < 2  return nil  end
		var flags = self.cbuf[1] | (self.cbuf[2] << 8)
		var pos   = 3

		if (flags & 0x0001) == 0  pos += 3  end  # Stroke Rate (UINT8) + Stroke Count (UINT16), present when bit 0 = 0
		if (flags & 0x0002) != 0  pos += 1  end  # Average Stroke Rate (UINT8)
		if (flags & 0x0004) != 0  pos += 3  end  # Total Distance (UINT24)
		if (flags & 0x0008) != 0  pos += 2  end  # Instantaneous Pace
		if (flags & 0x0010) != 0  pos += 2  end  # Average Pace

		if (flags & 0x0020) == 0  return nil  end  # Instantaneous Power not present
		if pos + 1 > dlen         return nil  end
		return self.cbuf.geti(pos, 2)              # SINT16, Watts
	end

	# Rower Instantaneous Pace (chr 0x2AD1) - FTMS spec §4.8, Table 4.9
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
		self._log("BLE start_scan: connected=" + str(self.driver.connected) + " connecting=" + str(self.driver.connecting) + " scan_active=" + str(self.scan_active))
		self.driver.desired = false
		self.scanned       = {}
		self.scanned_order = []
		self.scan_active   = true  # set now so on_disconnected() knows a scan is coming
		self.scan_end_ms   = tasmota.millis() + 12000  # fallback deadline; _do_scan() tightens to 8s
		if self.driver.connected || self.driver.connecting
			# Defer starting the BLE scan until the disconnect callback fires.
			# Calling BLE.adv_cb while still connected races with BLE.run(5) and
			# leaves the BLE stack in a bad state for the next connection attempt.
			self._log("BLE start_scan: must disconnect first -> scan_pending=true BLE.run(5)")
			self.scan_pending = true
			BLE.run(5)
		else
			self._log("BLE start_scan: not connected -> _do_scan directly")
			self._do_scan()
		end
	end

	def _do_scan()
		import BLE
		self.scan_pending = false
		self.scan_end_ms  = tasmota.millis() + 8000  # 8s from when BLE scan actually starts
		self._log("_do_scan: registering adv callback end_ms=" + str(self.scan_end_ms))
		BLE.serv_cb(nil)
		BLE.adv_cb(nil)
		self.adv_cbp = tasmota.gen_cb(/svc,manu -> self.adv_cb(svc,manu))
		BLE.adv_cb(self.adv_cbp, self.abuf)
		self._log("_do_scan: BLE advertisement scan running")
		# No timer here — every_second() in the driver calls stop_scan() once scan_end_ms passes.
		# Timers called from inside BLE callbacks are unreliable on this platform.
	end

	def stop_scan()
		import BLE
		if !self.scan_active
			self._log("stop_scan: already inactive, skip")
			return
		end
		self._log("stop_scan: stopping scan found=" + str(size(self.scanned_order)) + " devices")
		self.scan_active = false  # clear first so any exception below doesn't leave us stuck
		# Do NOT null adv_cbp here. BLE.adv_cb(nil) is best-effort and may silently fail,
		# leaving NimBLE with a C-level pointer to the closure. If Berry GC then collects
		# it (because adv_cbp = nil), NimBLE calls into freed memory on the next BLE
		# operation (BLE.run(3)) → crash. Keep the closure alive until _do_scan()
		# overwrites it on the next scan (at which point BLE.adv_cb(nil) has already run).
		try BLE.adv_cb(nil) except .. end  # best-effort; BLE may be in a bad state
		# Leave driver.desired as-is: if the user clicked Connect during the scan,
		# that intent is preserved and ensure_connection() will pick it up.
		self.driver.on_scan_done()
	end

	def adv_cb(svc, manu)
		var plen = self.abuf[8]
		if plen < 1
			return
		end
		var mac   = self.mac_from_adv()
		var atype = self.abuf[6]
		var rssi  = self.abuf.geti(7, 1)
		var name  = self.parse_name(9, plen)
		if name == ""
			name = "Device " + mac
		end
		var kind = self.parse_kind(9, plen)
		self.scanned[mac] = {"mac": mac, "name": name, "type": atype, "rssi": rssi, "kind": kind}
		if self.scanned_order.find(mac) == nil
			self.scanned_order.push(mac)
			self.driver.add_log("adv: " + mac + " type=" + str(atype) + " rssi=" + str(rssi) + " name=" + name + " kind=" + str(kind))
		end
	end

	# Parse BLE advertisement AD records to detect device kind.
	# Returns: 0=indoor bike, 1=rower, 2=heart rate,
	#          -1=no service UUID info (unknown – try anyway),
	#          -2=has service UUIDs but none are supported fitness types.
	# Uses 16-bit service UUID ADs (0x02/0x03) and FTMS service data (AD 0x16, UUID 0x1826).
	# FTMS Machine Type flags: bit 4 = rower, bit 5 = indoor bike.
	def parse_kind(start, plen)
		var i          = start
		var end_i      = start + plen - 1
		var has_hr     = false
		var has_ftms   = false
		var has_any    = false   # any 16-bit service UUID AD seen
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
					ftms_flags = self.abuf[i+4]
					if alen >= 5  ftms_flags = ftms_flags | (self.abuf[i+5] << 8)  end
				end
			end
			i += (alen + 1)
		end

		if has_hr  return 2  end
		if has_ftms
			if ftms_flags >= 0
				if (ftms_flags & 0x10) != 0  return 1  end  # rower
				if (ftms_flags & 0x20) != 0  return 0  end  # indoor bike
			end
			return 0  # FTMS without machine-type data → default indoor bike
		end
		if has_any  return -2  end  # advertises services, but none are supported
		return -1  # no service UUID info at all
	end

	def mac_from_adv()
		var s = ""
		for i: 0..5
			var b = self.abuf[i]
			if b < 16
				s += "0"
			end
			s += string.toupper(format("%x", b))
		end
		return s
	end

	def parse_name(start, plen)
		var i     = start
		var end_i = start + plen - 1
		while i <= end_i
			var alen = self.abuf[i]
			if alen < 2
				break
			end
			if i + alen > end_i
				break
			end
			var typ = self.abuf[i + 1]
			if typ == 0x09 || typ == 0x08
				var nlen = alen - 1
				if nlen < 1
					return ""
				end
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
