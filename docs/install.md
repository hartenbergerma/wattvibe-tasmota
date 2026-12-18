# Installing and using WattVibe

The lamp and the fitness devices WattVibe works with: [Hardware](../README.md#hardware).

## Install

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

Then connect the lamp to your WiFi as described below.

## Update

For a lamp with WattVibe: `http://wattvibe/tasmota` → Firmware Upgrade, then one of:

- Use web server: Start upgrade. The OTA Url field shows
  `https://github.com/hartenbergerma/wattvibe-tasmota/releases/latest/download/wattvibe.bin`,
  the newest WattVibe release.
- Use file upload: choose the new `wattvibe-vX.Y.Z.bin`, Start upgrade.

A firmware with different WattVibe files writes them to the lamp and applies the WattVibe settings
(one extra restart). The page footer shows the installed version.

## Connecting a device

1. Open `http://wattvibe/` on a phone or computer in the same WiFi.
2. Switch the trainer, rower or heart-rate monitor on.
3. Connection → Scan, choose the device from the list, Restart & Connect.

The lamp reconnects to this device whenever it is switched on again. To change devices, scan
again.

## Settings

- **FTP** (bike), **Max HR** (heart-rate monitor) or **2k pace** (rower, your 500 m split at
  2000 m race pace in seconds, e.g. 130 = 2:10 /500 m): the reference for the zones.
- **Zones**: the upper limit of each zone, in % of the reference.
- **Brightness**: the lamp's brightness. All zone colors are shown at the same perceived
  brightness.
- **Color Temp**: the white the lamp shows while no device is connected.
- **Zone Colors**: one color per zone. Preview colors shows each one on the lamp for a moment.

Default zones:

| Zone | Bike (% FTP) | Heart rate (% max HR) | Rower (% of 2k pace speed) | Color |
|---|---|---|---|---|
| 0 | Recovery, < 60 | Rest, < 50 | Recovery, < 75 | white |
| 1 | Endurance, 60–76 | Aerobic, 50–60 | Endurance, 75–85 | blue |
| 2 | Tempo, 76–90 | Aerobic+, 60–70 | Tempo, 85–95 | green |
| 3 | Threshold, 90–105 | Threshold, 70–80 | Threshold, 95–100 | yellow |
| 4 | VO2 Max, 105–118 | VO2 Max, 80–90 | VO2 Max, 100–110 | orange |
| 5 | Max, ≥ 118 | Max, ≥ 90 | Max, ≥ 110 | red |

## WiFi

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

## Pages

- `http://wattvibe/`: the WattVibe page.
- `http://wattvibe/tasmota`: Tasmota's menu. On a lamp with WattVibe firmware whose WattVibe
  files are missing: `http://<IP>/?tasmota=1`.
- `http://wattvibe/app/logs`: debug logs. While a WattVibe page is open, the browser keeps the
  log (up to 3000 lines, also across lamp restarts); Download saves it as a text file. Each
  browser and each address (`wattvibe` or the IP) keeps its own log.
