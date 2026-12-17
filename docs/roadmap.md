# Roadmap

## Ideas

- Heart-rate monitor connected, two modes:
  - HR zone mode (default, as now).
  - Target zone mode: choose a target zone; the hue shows where you are relative to it, with a
    smooth transition from too low (blue) through on target (green) to too high (orange, red).
- Trainer connected, three modes:
  - Power zone mode (default, as now).
  - Target power mode.
  - Target cadence mode (for trainers that send cadence).

## Known issues

- While a device is connected, the zone 0 color setting is not applied consistently: color
  changes for zone 0 are ignored, while color temperature changes do change its color. The
  brightness equalization (`lum_for`) also seems to be missing for zone 0.
- Check the "not all channels at 100 %" requirement.
- Zone Colors → Reset on the page sets Threshold to hue 54 and VO2 Max to hue 28
  (`wattvibe_page.html`, `DC`); the lamp's defaults are hue 45 and 18
  (`wattvibe_light.be`, `DEFAULT_ZONE_COLORS`).
