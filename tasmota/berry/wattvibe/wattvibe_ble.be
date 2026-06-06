import string

class BLEHandler
	var driver
	var cbuf
	var abuf
	var scanned
	var scanned_order
	var scan_active
	var scan_pending  # true while waiting for disconnect before starting BLE scan
	var conn_cbp      # keep alive: prevents GC from freeing the conn callback closure
	var adv_cbp       # keep alive: prevents GC from freeing the adv callback closure

	def init(driver)
		import BLE
		self.driver        = driver
		self.cbuf          = bytes(-128)
		self.abuf          = bytes(-96)
		self.scanned       = {}
		self.scanned_order = []
		self.scan_active   = false
		self.scan_pending  = false
		self.conn_cbp = tasmota.gen_cb(/e,o,u,h -> self.conn_cb(e,o,u,h))
		BLE.conn_cb(self.conn_cbp, self.cbuf)
	end

	def connect(mac, atype, kind)
		import BLE
		BLE.set_MAC(bytes(mac), atype)
		if kind == 2
			BLE.set_svc("180D", true)
			BLE.set_chr("2A37")
		elif kind == 1
			BLE.set_svc("1826", true)
			BLE.set_chr("2AD1")
		else
			BLE.set_svc("1826", true)
			BLE.set_chr("2AD2")
		end
		BLE.run(3)
	end

	def disconnect()
		import BLE
		self.scan_pending = false  # cancel any scan that was waiting for this disconnect
		BLE.run(5)
	end

	def valid_mac(mac)
		if mac == nil
			return false
		end
		return size(mac) == 12
	end

	def conn_cb(error, op, uuid, handle)
		if error != 0
			self.driver.add_log("conn_cb error=" + str(error) + " op=" + str(op))
			if op == 5 || op == 3
				self.driver.on_disconnected()
				# Defer _do_scan() so it runs after BLE.loop() returns.
				# Calling BLE.adv_cb() from inside a BLE callback corrupts NimBLE state.
				if self.scan_pending  self.scan_pending = false  tasmota.set_timer(100, /-> self._do_scan(), "wv_doscan")  end
			else
				self.driver.on_ble_error(error)
			end
			return
		end

		if op == 3 || op == 5
			self.driver.add_log("conn_cb ok op=" + str(op) + " uuid=" + str(uuid) + " handle=" + str(handle))
		end

		if op == 3
			self.driver.on_connected()
		elif op == 5
			self.driver.on_disconnected()
			if self.scan_pending  self.scan_pending = false  tasmota.set_timer(100, /-> self._do_scan(), "wv_doscan")  end
		elif op == 103
			self.handle_notify()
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
		if (flags & 0x0004) == 0  pos += 2  end  # Instantaneous Cadence (present when bit 2 = 0)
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
		self.driver.desired = false
		self.scanned       = {}
		self.scanned_order = []
		self.scan_active   = true   # set now so on_disconnected() knows a scan is coming
		# Fallback: if _do_scan() is never reached (e.g. disconnect callback doesn't fire),
		# this timer ensures stop_scan() still runs. _do_scan() replaces it with its own timer.
		tasmota.set_timer(12000, / -> self.stop_scan(), "wv_scan")
		if self.driver.connected || self.driver.connecting
			# Defer starting the BLE scan until the disconnect callback fires.
			# Calling BLE.adv_cb while still connected races with BLE.run(5) and
			# leaves the BLE stack in a bad state for the next connection attempt.
			self.scan_pending = true
			BLE.run(5)
		else
			self._do_scan()
		end
	end

	def _do_scan()
		import BLE
		self.scan_pending = false
		BLE.serv_cb(nil)
		BLE.adv_cb(nil)
		self.adv_cbp = tasmota.gen_cb(/svc,manu -> self.adv_cb(svc,manu))
		BLE.adv_cb(self.adv_cbp, self.abuf)
		tasmota.set_timer(8000, / -> self.stop_scan(), "wv_scan")  # replaces the 12s fallback
	end

	def stop_scan()
		import BLE
		if !self.scan_active  return  end
		self.scan_active = false  # clear first so any exception below doesn't leave us stuck
		self.adv_cbp     = nil    # release closure so GC can reclaim it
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
