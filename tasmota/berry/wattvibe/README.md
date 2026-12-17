## New lamp

1. Find the lamp's IP address in the router's device list.
2. Open `http://<IP>/` (the vendor's Tasmota), Firmware Upgrade → Use file upload, choose the
   newest `.bin` in `firmwares/`, Start upgrade.
3. Wait about a minute. The lamp installs the WattVibe files and settings, restarts once more and
   is then at `http://wattvibe/`.

If the upgrade page hangs: close it, power-cycle the lamp once, then run
`./flash.sh ../../../firmwares/<file>.bin <IP>` in this folder.

## Updates

- Firmware: `http://wattvibe/tasmota`, Firmware Upgrade, as above. A firmware with different
  WattVibe files writes them to the lamp and applies `wattvibe_settings.txt` (one extra restart).
- Scripts only: `./deploy.sh` (or `./deploy.sh <IP>`). It uploads all `.be`, `.html` and `.js`
  files in this folder, applies `wattvibe_settings.txt` and restarts the lamp. The uploaded files
  stay until the next firmware with different WattVibe files.
- Building the firmware (`pio run -e tasmota32c3-bluetooth`) packs the files listed in
  `custom_files_upload` (`platformio_override.ini`) and `wattvibe_settings.txt` into it. A new
  file goes into that list.

## Pages

- `http://wattvibe/`: the WattVibe page.
- `http://wattvibe/tasmota`: Tasmota's menu. On a lamp with WattVibe firmware whose WattVibe
  files are missing: `http://<IP>/?tasmota=1`.
- `http://wattvibe/app/logs`: debug logs. While a WattVibe page is open, the browser keeps the
  log (up to 3000 lines, also across lamp restarts); Download saves it as a text file. Each
  browser and each address (`wattvibe` or the IP) keeps its own log.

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

## Ideas

- when HR is connected two modes
    - HR zone mode (defult, like now)
    - Target zone mode (select target zone, light hue indicates if you are in the zone: smooth transition from too low (blue) to good (green) to too high (orange, red))
- when trainer is connected three modes
    - Watt zone mode (default, like now)
    - Target watt mode

    - Target cadence mode (if trainer transmits cadence)

- when a device is connected the zone 0 color setting is not applied consistently. Also the bthightness equalization doesnt seem to be applied (lum_for). color changes for zone zero are ignored but color temperature changes affect the color

- check "not all channels on 100%" requirement