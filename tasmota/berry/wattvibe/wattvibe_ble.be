import string

class BLEHandler
	var driver
	var cbuf
	var abuf
	var scanned
	var scanned_order
	var scan_active
	var scan_prev_desired

	def init(driver)
		import BLE
		self.driver            = driver
		self.cbuf              = bytes(-128)
		self.abuf              = bytes(-96)
		self.scanned           = {}
		self.scanned_order     = []
		self.scan_active       = false
		self.scan_prev_desired = true
		var cbp = tasmota.gen_cb(/e,o,u,h -> self.conn_cb(e,o,u,h))
		BLE.conn_cb(cbp, self.cbuf)
	end

	def connect(mac, atype)
		import BLE
		BLE.set_MAC(bytes(mac), atype)
		BLE.set_svc("1826", true)
		BLE.set_chr("2AD2")
		BLE.run(3)
	end

	def disconnect()
		import BLE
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
		elif op == 103
			self.handle_power_notify()
		end
	end

	def handle_power_notify()
		# cbuf[0] = data length; layout assumes FTMS flags=0x0044 (Speed+Cadence+Power)
		# power is at data offset 6 (cbuf offset 7). Breaks for trainers with different flags.
		var dlen = self.cbuf[0]
		if dlen < 8
			self.driver.add_log("notify: cbuf too short (" + str(dlen) + " bytes)")
			return
		end
		var power = self.cbuf.geti(7, 2)
		self.driver.add_log("notify: dlen=" + str(dlen) + " power=" + str(power) + "W")
		self.driver.on_power(power)
	end

	def start_scan()
		import BLE
		self.scan_prev_desired  = self.driver.desired
		self.driver.desired     = false
		if self.driver.connected || self.driver.connecting
			BLE.run(5)
		end
		BLE.serv_cb(nil)
		BLE.adv_cb(nil)
		self.scanned       = {}
		self.scanned_order = []
		self.scan_active   = true
		var cbp = tasmota.gen_cb(/svc,manu -> self.adv_cb(svc,manu))
		BLE.adv_cb(cbp, self.abuf)
		tasmota.set_timer(8000, / -> self.stop_scan(), "wv_scan")
	end

	def stop_scan()
		import BLE
		BLE.adv_cb(nil)
		self.scan_active    = false
		self.driver.desired = self.scan_prev_desired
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
		self.scanned[mac] = {"mac": mac, "name": name, "type": atype, "rssi": rssi}
		if self.scanned_order.find(mac) == nil
			self.scanned_order.push(mac)
			self.driver.add_log("adv: " + mac + " type=" + str(atype) + " rssi=" + str(rssi) + " name=" + name)
		end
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
