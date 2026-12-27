# Changelog

## v0.3.5 - 2026-12-27

**Install and update**:
[docs/install.md](https://github.com/hartenbergerma/wattvibe-tasmota/blob/main/docs/install.md).

Changes:

- Fixed: when the connection dropped while it was being set up, the lamp stayed at "connecting..."
  for 2 minutes and then restarted. It now tries again after 10 seconds.
- Fixed: Connection → Scan while the lamp was connecting could lose the saved device without a scan.

## v0.3.4 - 2026-12-23

**Install and update**:
[docs/install.md](https://github.com/hartenbergerma/wattvibe-tasmota/blob/main/docs/install.md).

Changes:

- **Firmware Upgrade** → **Use web server**: a page asks to wait and opens the WattVibe page when the update
  is finished, instead of showing the lamp's safeboot menu. It appears for updates started from this
  version or later.
- Concept2 rowers with a PM5 monitor connect and show their pace, also those without FTMS. Scan again
  to select the PM5.
- Fixed: FTMS rowers were listed as "(Bike)" after a scan.
- **2k pace** is entered as min:s, e.g. 2:10, instead of seconds.

## v0.3.3 - 2026-12-23

**Install and update**:
[docs/install.md](https://github.com/hartenbergerma/wattvibe-tasmota/blob/main/docs/install.md).

Changes:

- Fixed: the WattVibe and Tasmota pages could be missing (error 404) after the lamp was switched on
  or restarted.
- Connection → Scan while the lamp is connecting shows "scanning" at once, with the expected
  waiting time.
- The dots of "scanning...", "connecting..." and similar states move while the lamp answers.
- Fixed: the device list still showed "Scanning…" after a scan that found no device.

## v0.3.2 - 2026-12-22

**Install and update**:
[docs/install.md](https://github.com/hartenbergerma/wattvibe-tasmota/blob/main/docs/install.md).

Changes:

- WiFi setup: to connect the lamp to another WiFi, reset it by switching it off and on 7 times in
  a row. It then turns red and opens the `wattvibe` setup network, without a time limit. The lamp
  no longer opens it by itself when the WiFi is missing.
- WattVibe also starts without WiFi: the light follows the training device while the router is
  down.
- Zone Colors → Equal brightness: switches the equal perceived brightness of the zone colors on or
  off. It is now off by default.
- Zone 0's default color is a warm white. A lamp with saved zone colors gets it by Zone Colors →
  Reset → Save.
- Links to the license, the source code and Tasmota at the bottom of the WattVibe page.

Licenses:

- `LICENSE.txt` and `THIRD_PARTY_NOTICES.txt` are part of each release.
- The factory image contains the safeboot of a fixed Tasmota release (v16.1.0).

## v0.3.1 - 2026-12-19

**Install and update**:
[docs/install.md](https://github.com/hartenbergerma/wattvibe-tasmota/blob/main/docs/install.md).

Fixes:

- Firmware Upgrade by OTA Url: the lamp checks the url first and keeps running WattVibe if it
  gets no firmware there, instead of stopping in safeboot (#2).
- Zone colors come from the RGB channels, white included: zone 0's color and brightness now
  apply while a device is connected. Color Temp changes the lamp only while no device is connected.
- A rower at rest (pace 0) shows zone 0.
- Saving zone colors shows the current zone's new color at once.
- Zone Colors → Reset on the page sets the lamp's default colors.

Development:

- Tests for the scripts and pages; CI runs them.
- `flash.sh` also works on a lamp that is in safeboot already.

## v0.3.0 - 2026-12-18

First public release.

**Install and update**:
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
- Updates from GitHub: Firmware Upgrade → Use web server installs the newest release.

Since v0.2:

- Tasmota BLE driver (MI32): fixes for lost connection events, races between tasks, use of a
  deleted client, repeated errors after one failed job, and a hang when stopping BLE before a
  restart. Lower Bluetooth scan duty so WiFi stays responsive.
- Watchdogs restart the lamp when the BLE stack stops answering.
- More free RAM: unused Tasmota drivers removed, smaller log buffer.
- Firmware upgrade always restarts after switching to safeboot, by file upload and by OTA Url.
- Version shown in the page footer.

Files:

- `wattvibe-v0.3.0.bin`: Firmware Upgrade on the lamp.
- `wattvibe.bin`: the same file, for the OTA Url.
- `wattvibe-v0.3.0.factory.bin`: full image for serial flashing at offset 0.
