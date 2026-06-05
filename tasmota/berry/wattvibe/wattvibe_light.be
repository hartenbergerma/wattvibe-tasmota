import light

class LightController
	# Six zones, same color scheme for all device types
	static ZONE_NAMES  = ["Recovery","Endurance","Tempo","Threshold","VO2 Max","Max"]
	static ZONE_COLORS = [
		[0,   0  ],   # Recovery:  white (sat=0 → CT mode)
		[210, 255],   # Endurance: blue
		[120, 255],   # Tempo:     green
		[54,  255],   # Threshold: yellow
		[28,  255],   # VO2 Max:   orange
		[0,   255]    # Max:       red
	]

	# Default zone upper-bound thresholds (ratio to reference value)
	# Power: ratio to FTP; HR: ratio to max HR; Pace: pace_2k/current_pace (inverted, so higher = faster = harder)
	static DEFAULT_PWR_THRESHOLDS  = [0.60, 0.76, 0.90, 1.05, 1.18]
	static DEFAULT_HR_THRESHOLDS   = [0.50, 0.60, 0.70, 0.80, 0.90]
	static DEFAULT_PACE_THRESHOLDS = [0.75, 0.85, 0.95, 1.00, 1.10]

	var pwr_thresholds
	var hr_thresholds
	var pace_thresholds
	var last_power
	var last_hue
	var last_sat
	var last_bri

	def init()
		self.pwr_thresholds  = self.DEFAULT_PWR_THRESHOLDS
		self.hr_thresholds   = self.DEFAULT_HR_THRESHOLDS
		self.pace_thresholds = self.DEFAULT_PACE_THRESHOLDS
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
		if sat == 0
			# Use CT mode to engage the white LED channel instead of RGB mixing
			light.set({"power": true, "ct": 250, "bri": bri})
		else
			light.set({"power": true, "hue": hue, "sat": sat, "bri": bri})
		end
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

	# Returns zone index 0-5 for a ratio vs 5 upper-bound thresholds
	def zone_idx(ratio, thresholds)
		for i: 0..4
			if ratio < thresholds[i]
				return i
			end
		end
		return 5
	end

	def zone_for(power, ftp)
		if ftp < 1  ftp = 1  end
		var idx = self.zone_idx(power * 1.0 / ftp, self.pwr_thresholds)
		return self.ZONE_COLORS[idx]
	end

	# HR zones: ratio = hr / max_hr (higher = harder, same direction as power)
	def zone_for_hr(hr, max_hr)
		if max_hr < 1  max_hr = 1  end
		var idx = self.zone_idx(hr * 1.0 / max_hr, self.hr_thresholds)
		return self.ZONE_COLORS[idx]
	end

	# Pace zones: pace is seconds/500m; LOWER pace = FASTER = HARDER
	# ratio = pace_2k / current_pace  →  higher ratio = faster = harder
	def zone_for_pace(pace, pace_2k)
		if pace < 1  return self.ZONE_COLORS[5]  end
		var idx = self.zone_idx(pace_2k * 1.0 / pace, self.pace_thresholds)
		return self.ZONE_COLORS[idx]
	end

	def apply_zone(power, ftp, bri)
		var z = self.zone_for(power, ftp)
		self.set_color(z[0], z[1], bri)
	end

	def apply_hr_zone(hr, max_hr, bri)
		var z = self.zone_for_hr(hr, max_hr)
		self.set_color(z[0], z[1], bri)
	end

	def apply_pace_zone(pace, pace_2k, bri)
		var z = self.zone_for_pace(pace, pace_2k)
		self.set_color(z[0], z[1], bri)
	end
end
