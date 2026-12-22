# Copyright (C) 2026 Martin Hartenberger
# SPDX-License-Identifier: GPL-3.0-only

import light
import math

class LightController
	# Lists per device kind are indexed by it: 0 = indoor bike, 1 = rower, 2 = heart rate.
	# The page gets the names, default colors and default thresholds from /app/defaults.
	static ZONE_NAMES = [
		["Recovery","Endurance","Tempo","Threshold","VO2 Max","Max"],
		["Recovery","Endurance","Tempo","Threshold","VO2 Max","Max"],
		["Rest","Aerobic","Aerobic+","Threshold","VO2 Max","Max"]
	]
	# Six zones, same colors for all device kinds
	static DEFAULT_ZONE_COLORS = [
		[30,  90 ],   # Recovery:  white (warm tint: R = G = B looks blue on the RGB LEDs)
		[210, 255],   # Endurance: blue
		[120, 255],   # Tempo:     green
		[45,  255],   # Threshold: yellow
		[18,  255],   # VO2 Max:   orange
		[0,   255]    # Max:       red
	]

	static DEFAULT_EQUALIZE = false   # equal perceived brightness of the zone colors

	# Default zone upper-bound thresholds per device kind (ratio to the reference value):
	# bike: power / FTP; rower: 2k pace / current pace (inverted, so higher = faster = harder);
	# heart rate: HR / max HR
	static DEFAULT_THRESHOLDS = [
		[0.60, 0.76, 0.90, 1.05, 1.18],
		[0.75, 0.85, 0.95, 1.00, 1.10],
		[0.50, 0.60, 0.70, 0.80, 0.90]
	]

	var zone_colors
	var thresholds      # per device kind, like DEFAULT_THRESHOLDS
	var last_power
	var default_ct      # mireds for CT/white mode (shown when no device is connected)
	var master_bri      # user master brightness 0..100
	var equalize        # true: zone colors at equal perceived brightness; false: all at master_bri
	var lum_target      # min relative luminance across zone colors (equalization target)
	var lum_preview     # temp equalization target while previewing unsaved colors (nil = inactive)
	var eq_preview      # equalize while previewing (nil = equalize)
	var last_hue        # last applied hue   (remembered for re-render on brightness change)
	var last_sat        # last applied sat; nil = nothing shown yet
	var last_eq         # whether the current color is a zone color (true) or the default white

	# bri: master brightness 0..100, ct: default white in mireds (WattVibeDriver.NUM_SETTINGS)
	def init(bri, ct)
		self.zone_colors = []
		for c: self.DEFAULT_ZONE_COLORS  self.zone_colors.push([c[0], c[1]])  end
		self.thresholds = []
		for t: self.DEFAULT_THRESHOLDS  self.thresholds.push(t)  end
		self.last_power = nil
		self.default_ct = ct
		self.master_bri = bri
		self.equalize   = self.DEFAULT_EQUALIZE
		self.last_hue   = 0
		self.last_sat   = nil
		self.last_eq    = false
		self.lum_preview = nil
		self.eq_preview  = nil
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

	# Luminance of the dimmest color in a list, at full brightness (at least 0.01)
	def min_lum(colors)
		var m = 1.0
		for c: colors
			var l = self.lum_for(c[0], c[1])
			if l < m  m = l  end
		end
		if m < 0.01  m = 0.01  end
		return m
	end

	# Equalization target = luminance of the dimmest zone color at full brightness.
	# Every zone is scaled down to this so they all appear equally bright.
	def recompute_lum()
		self.lum_target = self.min_lum(self.zone_colors)
	end

	# While previewing a set of (possibly unsaved) colors, equalize against that set
	# instead of the saved zone colors, so each preview step looks like the real zone.
	# eq: the (possibly unsaved) equalize setting for the preview; nil = equalize.
	def set_preview_target(colors, eq)
		self.lum_preview = self.min_lum(colors)
		self.eq_preview  = eq
	end

	def clear_preview_target()
		self.lum_preview = nil
		self.eq_preview  = nil
	end

	# Brightness 0..255 for a zone color: master scaled so that this color's luminance
	# matches the dimmest zone's luminance; with equalize off, the master brightness.
	def bri_for(hue, sat)
		var base  = self.master_bri * 2.55
		var eq    = (self.eq_preview != nil) ? self.eq_preview : self.equalize
		if !eq  return int(base + 0.5)  end
		var target = self.lum_target
		if self.lum_preview != nil  target = self.lum_preview  end
		var l     = self.lum_for(hue, sat)
		if l < 0.0001  l = 0.0001  end
		var scale = target / l
		if scale > 1.0  scale = 1.0  end
		var b = int(base * scale + 0.5)
		if b < 0    b = 0    end
		if b > 255  b = 255  end
		return b
	end

	# Apply a color. eq=true → zone color at bri_for; eq=false → default white at master brightness.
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

	# Zone color while a device is connected, at bri_for
	def set_color(hue, sat)
		self._apply(hue, sat, true)
	end

	# Default light shown when no device is connected (boot / disconnect):
	# plain white at the chosen color temperature and master brightness, not equalized.
	def set_default()
		self._apply(0, 0, false)
	end

	# Re-apply the current color at a new master brightness (0..100, checked by the driver)
	def set_brightness(n)
		self.master_bri = n
		if self.last_sat != nil
			self._apply(self.last_hue, self.last_sat, self.last_eq)
		end
	end

	# Equal perceived brightness of the zone colors on or off; re-applies a shown zone color
	def set_equalize(on)
		self.equalize = on
		if self.last_sat != nil && self.last_eq
			self._apply(self.last_hue, self.last_sat, true)
		end
	end

	# Set the default white color temperature in mireds (checked by the driver)
	def set_default_ct(n)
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

	# Zone color [hue, sat] of a reading of device kind `kind` against its reference `ref`:
	# bike: power / FTP, heart rate: HR / max HR (higher = harder).
	# Rower: pace is seconds/500m, LOWER pace = FASTER = HARDER, so ratio = 2k pace / current pace;
	# pace 0 = no stroke (rower at rest) → zone 0.
	def zone_for(kind, value, ref)
		var ratio
		if kind == 1
			if value < 1  return self.zone_colors[0]  end
			ratio = ref * 1.0 / value
		else
			if ref < 1  ref = 1  end
			ratio = value * 1.0 / ref
		end
		return self.zone_colors[self.zone_idx(ratio, self.thresholds[kind])]
	end
end
