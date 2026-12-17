## Deploying

After each step, wait until the lamp's web page loads again.

1. Flash the firmware over the air (when it changed): open `http://wattvibe/?tasmota`, Firmware
   Upgrade → Use file upload, choose the newest `.bin` in `firmwares/`, Start upgrade.
2. Run `./deploy.sh 192.168.178.39` with the lamp's IP address. It uploads all `.be`, `.html` and
   `.js` files in this folder, sets the hostname and settings, and restarts the lamp. Once the lamp
   is set up, run `./deploy.sh` to reach it as `wattvibe`.

`http://wattvibe/` opens the WattVibe page. Tasmota's menu is at `http://wattvibe/?tasmota`
(or `http://<IP>/?tasmota`).

When the lamp finds no WiFi at startup (in a new place, or after a reset by 7 quick power cycles),
it turns red after about 2 minutes and opens a WiFi network named `wattvibe`. Join it, open
`http://192.168.4.1`, and enter the home WiFi.

Ideas:

- when HR is connected two modes
    - HR zone mode (defult, like now)
    - Target zone mode (select target zone, light hue indicates if you are in the zone: smooth transition from too low (blue) to good (green) to too high (orange, red))
- when trainer is connected three modes
    - Watt zone mode (default, like now)
    - Target watt mode

    - Target cadence mode (if trainer transmits cadence)

- when a device is connected the zone 0 color setting is not applied consistently. Also the bthightness equalization doesnt seem to be applied (lum_for). color changes for zone zero are ignored but color temperature changes affect the color

- check "not all channels on 100%" requirement