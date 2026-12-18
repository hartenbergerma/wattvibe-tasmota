# Changelog

## v0.3.0 - 2026-12-18

First public release.

**Install**: on a new lamp, Firmware Upgrade → Use file upload with `wattvibe-v0.3.0.bin`; the
lamp installs the WattVibe files and settings and is then at `http://wattvibe/`. See
[docs/install.md](https://github.com/hartenbergerma/wattvibe-tasmota/blob/main/docs/install.md).

Features:

- Light color by training zone for FTMS indoor bikes (power), FTMS rowers (pace) and Bluetooth
  heart-rate monitors (heart rate).
- Six zones with editable limits; FTP, max HR or 2k pace as reference.
- Zone colors to choose, with a preview on the lamp; all zones at the same perceived brightness.
- Brightness and white color temperature.
- Automatic reconnect to the chosen device.
- WiFi setup with status colors (green, orange, purple, red) and an open `wattvibe` setup network.
- The WattVibe page at `http://wattvibe/`, Tasmota's menu at `http://wattvibe/tasmota`, debug
  logs with download at `http://wattvibe/app/logs`.
- The firmware installs its WattVibe files and settings on first start.

Since v0.2:

- Tasmota BLE driver (MI32): fixes for lost connection events, races between tasks, use of a
  deleted client, repeated errors after one failed job, and a hang when stopping BLE before a
  restart. Lower Bluetooth scan duty so WiFi stays responsive.
- Watchdogs restart the lamp when the BLE stack stops answering.
- More free RAM: unused Tasmota drivers removed, smaller log buffer.
- Firmware upgrade always restarts after switching to safeboot.
- Version shown in the page footer.

Files:

- `wattvibe-v0.3.0.bin`: Firmware Upgrade on the lamp.
- `wattvibe-v0.3.0.factory.bin`: full image for serial flashing at offset 0.
