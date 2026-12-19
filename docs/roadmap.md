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

- Check the "not all channels at 100 %" requirement.
- First installation by OTA Url from the vendor's Tasmota: if the lamp cannot download the
  firmware (no internet, no release), it stays in safeboot, because the vendor's firmware does not
  check the url before the switch. A file upload on the safeboot page installs WattVibe.
