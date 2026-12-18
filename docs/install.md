# Installation, Setup, and Update

The lamp and the fitness devices WattVibe works with: [Hardware](../README.md#hardware).

## Installation

For a lamp with the vendor's Tasmota, connected to your WiFi. The OTA Url needs internet access
in the lamp's WiFi; for a file upload, download `wattvibe-vX.Y.Z.bin` from the
[latest release](https://github.com/hartenbergerma/wattvibe-tasmota/releases/latest).

1. Find the lamp's IP address in the router's device list.
2. Open `http://<IP>/` (the vendor's Tasmota) → Firmware Upgrade, then one of:
   - Use web server: replace the OTA Url with
     `https://github.com/hartenbergerma/wattvibe-tasmota/releases/latest/download/wattvibe.bin`,
     Start upgrade. The lamp downloads the newest release from GitHub.
   - Use file upload: choose `wattvibe-vX.Y.Z.bin`, Start upgrade.
3. Wait one to two minutes. The lamp installs the WattVibe files and settings, restarts once more
   and is then at `http://wattvibe/`.

If the upgrade page hangs: close it, power-cycle the lamp once, then run
`wattvibe/flash.sh wattvibe-vX.Y.Z.bin <IP>` from a clone of this repository.

### Serial flashing

For a lamp with an open serial port (TX, RX, GND, GPIO9 to GND at power-on), write the full
image `wattvibe-vX.Y.Z.factory.bin` at offset 0:

```sh
esptool.py --chip esp32c3 --port /dev/ttyUSB0 write_flash 0x0 wattvibe-vX.Y.Z.factory.bin
```

Then connect the lamp to your WiFi: [Setup](#setup).

## Setup

Connecting the lamp to a WiFi (first time, new place, new router, changed WiFi password):

1. Switch the lamp on. If it is already on, switch it off and on again once.
2. Wait until it turns red (about 2 minutes). It then opens an open WiFi network named `wattvibe`.
3. Join `wattvibe` with a phone. If the setup page does not open by itself, open
   `http://192.168.4.1`.
4. Choose the home WiFi, enter its password, Save. The lamp restarts, turns green and is at
   `http://wattvibe/`.

The `wattvibe` network stays open for 3 minutes. Then the lamp restarts and opens it again about
a minute later.

Light colors while starting:

- green: on the WiFi, WattVibe running
- orange (briefly): WiFi found, the lamp switches Bluetooth on and restarts
- purple (briefly): no WiFi, the lamp switches Bluetooth off and restarts
- red: no WiFi, the `wattvibe` network is open

A reset by 7 quick power cycles also clears the WiFi; then connect it as above.

## Update

For a lamp with WattVibe: `http://wattvibe/tasmota` → Firmware Upgrade, then one of:

- Use web server: Start upgrade. The OTA Url field shows
  `https://github.com/hartenbergerma/wattvibe-tasmota/releases/latest/download/wattvibe.bin`,
  the newest WattVibe release. If the lamp does not restart, it got no firmware from the OTA Url
  (Tools → Console: `OTA: No firmware at …`) and keeps the installed version.
- Use file upload: choose the new `wattvibe-vX.Y.Z.bin`, Start upgrade.

A firmware with different WattVibe files writes them to the lamp and applies the WattVibe settings
(one extra restart). The page footer shows the installed version.
