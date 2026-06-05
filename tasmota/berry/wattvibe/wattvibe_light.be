import light

class LightController
	static ZONES = [
		{"name":"Recovery",  "upper":0.60, "hue":0,   "sat":0},
		{"name":"Endurance", "upper":0.76, "hue":210, "sat":255},
		{"name":"Tempo",     "upper":0.90, "hue":120, "sat":255},
		{"name":"Threshold", "upper":1.05, "hue":54,  "sat":255},
		{"name":"VO2 Max",   "upper":1.18, "hue":28,  "sat":255},
		{"name":"Anaerobic", "upper":999.0,"hue":0,   "sat":255}
	]

	var last_power
	var last_hue
	var last_sat
	var last_bri
	var saved_state

	def init()
		self.last_power  = nil
		self.last_hue    = nil
		self.last_sat    = nil
		self.last_bri    = nil
		self.saved_state = nil
	end

	def save_state()
		self.saved_state = light.get()
	end

	def restore_state()
		if self.saved_state != nil
			light.set(self.saved_state)
			self.saved_state = nil
		else
			light.set({"power": false})
		end
		self.last_power = nil
		self.last_hue   = nil
		self.last_sat   = nil
		self.last_bri   = nil
	end

	def set_power_bri(power, bri)
		if self.last_power == power && self.last_bri == bri
			return
		end
		light.set({"power": power, "bri": bri})
		self.last_power = power
		self.last_bri   = bri
	end

	def set_color(hue, sat, bri)
		if self.last_power == true && self.last_hue == hue && self.last_sat == sat && self.last_bri == bri
			return
		end
		light.set({"power": true, "hue": hue, "sat": sat, "bri": bri})
		self.last_power = true
		self.last_hue   = hue
		self.last_sat   = sat
		self.last_bri   = bri
	end

	def set_power(power)
		if self.last_power == power
			return
		end
		light.set({"power": power})
		self.last_power = power
		if power == false
			self.last_hue = nil
			self.last_sat = nil
		end
	end

	def zone_for(power, ftp)
		if ftp < 1
			ftp = 1
		end
		var pct = power * 1.0 / ftp
		for z: self.ZONES
			if pct < z["upper"]
				return [z["hue"], z["sat"]]
			end
		end
		return [self.ZONES[-1]["hue"], self.ZONES[-1]["sat"]]
	end

	def apply_zone(power, ftp, bri)
		var z = self.zone_for(power, ftp)
		self.set_color(z[0], z[1], bri)
	end
end
