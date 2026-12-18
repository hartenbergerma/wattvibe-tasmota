import light
import math

class LightController
	# Six zones, same color scheme for all device types
	static ZONE_NAMES         = ["Recovery","Endurance","Tempo","Threshold","VO2 Max","Max"]
	static DEFAULT_ZONE_COLORS = [
		[0,   0  ],   # Recovery:  white (RGB channels, like every zone color)
		[210, 255],   # Endurance: blue
		[120, 255],   # Tempo:     green
		[45,  255],   # Threshold: yellow
		[18,  255],   # VO2 Max:   orange
		[0,   255]    # Max:       red
	]

	# Default zone upper-bound thresholds (ratio to reference value)
	# Power: ratio to FTP; HR: ratio to max HR; Pace: pace_2k/current_pace (inverted, so higher = faster = harder)
	static DEFAULT_PWR_THRESHOLDS  = [0.60, 0.76, 0.90, 1.05, 1.18]
	static DEFAULT_HR_THRESHOLDS   = [0.50, 0.60, 0.70, 0.80, 0.90]
	static DEFAULT_PACE_THRESHOLDS = [0.75, 0.85, 0.95, 1.00, 1.10]

	static DEFAULT_CT  = 250    # mireds: default white color temperature (153=cool .. 500=warm)
	static DEFAULT_BRI = 100    # master brightness 0..100

	var zone_colors
	var pwr_thresholds
	var hr_thresholds
	var pace_thresholds
	var last_power
	var default_ct      # mireds for CT/white mode (shown when no device is connected)
	var master_bri      # user master brightness 0..100
	var lum_target      # min relative luminance across zone colors (equalization target)
	var lum_preview     # temp equalization target while previewing unsaved colors (nil = inactive)
	var last_hue        # last applied hue   (remembered for re-render on brightness change)
	var last_sat        # last applied sat; nil = nothing shown yet
	var last_eq         # whether the current color is equalized (zone) or plain (default white)

	def init()
		self.zone_colors = []
		for c: self.DEFAULT_ZONE_COLORS  self.zone_colors.push([c[0], c[1]])  end
		self.pwr_thresholds  = self.DEFAULT_PWR_THRESHOLDS
		self.hr_thresholds   = self.DEFAULT_HR_THRESHOLDS
		self.pace_thresholds = self.DEFAULT_PACE_THRESHOLDS
		self.last_power = nil
		self.default_ct = self.DEFAULT_CT
		self.master_bri = self.DEFAULT_BRI
		self.last_hue   = 0
		self.last_sat   = nil
		self.last_eq    = false
		self.lum_preview = nil
		self.recompute_lum()
	end

	# Relative luminance (sRGB coefficients) of a fully-bright HSV color, range 0..1.
	# RGB channel duty is treated as linear light output, which is reasonable for an
	# additive RGB LED (no display gamma applies to the emitter itself).
	def lum_for(hue, sat)
		if sat <= 0  return 1.0  end          # white: all channels at full
		var h  = hue % 360
		var s  = sat / 255.0
		var hh = h / 60.0
		var i  = int(hh)
		var f  = hh - i
		var p  = 1.0 - s
		var q  = 1.0 - s * f
		var t  = 1.0 - s * (1.0 - f)
		var r, g, b
		if   i == 0  r = 1.0  g = t    b = p
		elif i == 1  r = q    g = 1.0  b = p
		elif i == 2  r = p    g = 1.0  b = t
		elif i == 3  r = p    g = q    b = 1.0
		elif i == 4  r = t    g = p    b = 1.0
		else         r = 1.0  g = p    b = q
		end

		# 1. Compute standard linear relative luminance (sRGB)
		var raw_lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
		
		# 2. Prevent division by zero for absolute black
		var channel_sum = r + g + b
		if channel_sum <= 0.01  return 0.0  end
		
		# 3. Apply the max-bound balancing factor. 
		# By multiplying by (3.0 / channel_sum), we dynamically give more headroom 
		# to dual-channel colors (Yellow/Orange) so your system doesn't over-dim them.
		var balanced_lum = raw_lum * (3.0 / channel_sum)
		
		# 4. Clamp the value between 0.0 and 1.0 to fit your expected return range
		if balanced_lum > 1.0  balanced_lum = 1.0  end
		
		# 5. Apply Stevens' Power Law (square root) for human brightness perception
		return math.sqrt(balanced_lum)
	end

	# Equalization target = luminance of the dimmest zone color at full brightness.
	# Every zone is scaled down to this so they all appear equally bright.
	def recompute_lum()
		var m = 1.0
		for c: self.zone_colors
			var l = self.lum_for(c[0], c[1])
			if l < m  m = l  end
		end
		if m < 0.01  m = 0.01  end
		self.lum_target = m
	end

	# While previewing a set of (possibly unsaved) colors, equalize against that set
	# instead of the saved zone colors, so each preview step looks like the real zone.
	def set_preview_target(colors)
		var m = 1.0
		for c: colors
			var l = self.lum_for(c[0], c[1])
			if l < m  m = l  end
		end
		if m < 0.01  m = 0.01  end
		self.lum_preview = m
	end

	def clear_preview_target()
		self.lum_preview = nil
	end

	# Brightness 0..255 for an equalized zone color: master scaled so that this
	# color's luminance matches the dimmest zone's luminance.
	def bri_for(hue, sat)
		var target = self.lum_target
		if self.lum_preview != nil  target = self.lum_preview  end
		var base  = self.master_bri * 2.55
		var l     = self.lum_for(hue, sat)
		if l < 0.0001  l = 0.0001  end
		var scale = target / l
		if scale > 1.0  scale = 1.0  end
		var b = int(base * scale + 0.5)
		if b < 0    b = 0    end
		if b > 255  b = 255  end
		return b
	end

	# Apply a color. eq=true → equalized zone brightness; eq=false → plain master brightness.
	def _apply(hue, sat, eq)
		self.last_hue = hue
		self.last_sat = sat
		self.last_eq  = eq
		var bri
		if eq
			bri = self.bri_for(hue, sat)
		else
			bri = int(self.master_bri * 2.55 + 0.5)
		end
		if eq
			# Zone colors, white included, from the RGB channels: the color chosen for the zone,
			# and the luminance model of lum_for (white = R, G and B at full) applies.
			light.set({"power": true, "hue": hue, "sat": sat, "bri": bri})
		else
			# Default light: the white LEDs at the chosen color temperature
			light.set({"power": true, "ct": self.default_ct, "bri": bri})
		end
		self.last_power = true
	end

	# Zone color while a device is connected: equalized perceived brightness
	def set_color(hue, sat)
		self._apply(hue, sat, true)
	end

	# Default light shown when no device is connected (boot / disconnect):
	# plain white at the chosen color temperature and master brightness, not equalized.
	def set_default()
		self._apply(0, 0, false)
	end

	# Re-apply the current color at a new master brightness (0..100)
	def set_brightness(v)
		var n = int(v)
		if n < 0    n = 0    end
		if n > 100  n = 100  end
		self.master_bri = n
		if self.last_sat != nil
			self._apply(self.last_hue, self.last_sat, self.last_eq)
		end
	end

	# Set the default white color temperature in mireds (153=cool .. 500=warm)
	def set_default_ct(v)
		var n = int(v)
		if n < 153  n = 153  end
		if n > 500  n = 500  end
		self.default_ct = n
	end

	def set_power(power)
		if self.last_power == power
			return
		end
		light.set({"power": power})
		self.last_power = power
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
		return self.zone_colors[idx]
	end

	# HR zones: ratio = hr / max_hr (higher = harder, same direction as power)
	def zone_for_hr(hr, max_hr)
		if max_hr < 1  max_hr = 1  end
		var idx = self.zone_idx(hr * 1.0 / max_hr, self.hr_thresholds)
		return self.zone_colors[idx]
	end

	# Pace zones: pace is seconds/500m; LOWER pace = FASTER = HARDER
	# ratio = pace_2k / current_pace  →  higher ratio = faster = harder
	# Pace 0 = no stroke (rower at rest) → zone 0
	def zone_for_pace(pace, pace_2k)
		if pace < 1  return self.zone_colors[0]  end
		var idx = self.zone_idx(pace_2k * 1.0 / pace, self.pace_thresholds)
		return self.zone_colors[idx]
	end

	def apply_zone(power, ftp)
		var z = self.zone_for(power, ftp)
		self.set_color(z[0], z[1])
	end

	def apply_hr_zone(hr, max_hr)
		var z = self.zone_for_hr(hr, max_hr)
		self.set_color(z[0], z[1])
	end

	def apply_pace_zone(pace, pace_2k)
		var z = self.zone_for_pace(pace, pace_2k)
		self.set_color(z[0], z[1])
	end
end
