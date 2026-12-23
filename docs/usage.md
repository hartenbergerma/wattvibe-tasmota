# Using WattVibe

To connect the lamp to your WiFi and install WattVibe follow the steps in [WiFi Setup, Installation, and Update](install.md).

## Connecting a training device

1. Open `http://wattvibe/` on a phone or computer in the same WiFi.
2. Switch the trainer, rower or heart-rate monitor on.
3. **Connection** → **Scan**, choose the device from the list → **Restart & Connect**.

The lamp reconnects to this device whenever it is switched on again. To change devices, scan
again.

### Tested Devices
Wattvibe has been tested with the following devices:
- Wahoo Kickr Core 1
- Garmin HRM-Pro Plus
- Concept2 rower with PM5 (hardware revision 134, firmware v459.069)

## Settings

- **FTP** (bike), **Max HR** (heart-rate monitor) or **2k pace** (rower, your 500 m split at
  2000 m race pace in seconds, e.g. 130 = 2:10 /500 m): the reference for the zones.
- **Zones**: the upper limit of each zone, in % of the reference.
- **Brightness**: the lamp's brightness.
- **Color Temp**: the white the lamp shows while no device is connected.
- **Zone Colors**: one color per zone. **Preview colors** shows each one on the lamp for a moment.
  **Equal brightness** on: all zone colors at the same perceived brightness; off (default): each at
  full brightness.

Default zones:

| Zone | Bike (% FTP) | Heart rate (% max HR) | Rower (% of 2k pace speed) | Color |
|---|---|---|---|---|
| 0 | Recovery, < 60 | Rest, < 50 | Recovery, < 75 | white |
| 1 | Endurance, 60–76 | Aerobic, 50–60 | Endurance, 75–85 | blue |
| 2 | Tempo, 76–90 | Aerobic+, 60–70 | Tempo, 85–95 | green |
| 3 | Threshold, 90–105 | Threshold, 70–80 | Threshold, 95–100 | yellow |
| 4 | VO2 Max, 105–118 | VO2 Max, 80–90 | VO2 Max, 100–110 | orange |
| 5 | Max, ≥ 118 | Max, ≥ 90 | Max, ≥ 110 | red |

## Pages

- `http://wattvibe/`: the WattVibe page.
- `http://wattvibe/tasmota`: Tasmota's menu (danger zone).
- `http://wattvibe/app/logs`: debug logs, collected by the browser while a WattVibe page is open;
  **Download** saves them as a text file.

<p align="center">
  <img src="images/logs.png" width="600" alt="Debug log page with download button and log lines">
</p>
