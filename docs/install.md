# WiFi Setup, Installation, and Update

The lamp and the fitness devices WattVibe works with: [Hardware](../README.md#hardware).

## WiFi setup

Connecting the lamp to a WiFi: before installation, and again after a change to the home WiFi
(new router, new WiFi name or password, new place). The same steps for a lamp with the vendor's
Tasmota and a lamp with WattVibe.

1. New lamp: switch it on. Lamp that was on a WiFi before: reset it by switching it off and on 7
   times in a row, each time on for 2 to 5 seconds and off for about 2 seconds; leave it on after
   the 7th time.
2. Wait for the lamp's open WiFi network, a few seconds:
   - lamp with WattVibe: `wattvibe`; the lamp turns red.
   - lamp with the vendor's Tasmota: `IoTorero-…`.
3. Join that network with the device of your choice. If the setup page does not open by itself,
   open `http://192.168.4.1` in your browser.
4. Choose the home WiFi, enter its password, Save. The lamp restarts and joins the home WiFi. A
   lamp with WattVibe turns orange, restarts once more, turns green and is at `http://wattvibe/`.

The network stays open until a WiFi is saved. The reset clears the WiFi and the Tasmota settings;
WattVibe and its settings stay installed.

## Installation

For a lamp with the vendor's Tasmota.

1. Connect the lamp to your WiFi: [WiFi setup](#wifi-setup).
2. Download `wattvibe-vX.Y.Z.bin` from the
   [latest release](https://github.com/hartenbergerma/wattvibe-tasmota/releases/latest).
3. Find the lamp's IP address in the router's device list.
4. Open `http://<IP>/` (the vendor's Tasmota) → Firmware Upgrade → Use file upload: choose
   `wattvibe-vX.Y.Z.bin`, Start upgrade.
5. Wait one to two minutes. The lamp restarts a few times and is then at `http://wattvibe/`.

If the upgrade page hangs: close it, power-cycle the lamp once, then run
`wattvibe/flash.sh wattvibe-vX.Y.Z.bin <IP>` from a clone of this repository.

### Serial flashing

For a lamp with an open serial port (TX, RX, GND, GPIO9 to GND at power-on), write the full
image `wattvibe-vX.Y.Z.factory.bin` at offset 0:

```sh
esptool.py --chip esp32c3 --port /dev/ttyUSB0 write_flash 0x0 wattvibe-vX.Y.Z.factory.bin
```

Then connect the lamp to your WiFi: [WiFi setup](#wifi-setup).

## Update

For a lamp with WattVibe: `http://wattvibe/tasmota` → Firmware Upgrade, then one of:

- Use web server: the OTA Url field already has the WattVibe address; click Start upgrade. If the
  lamp does not restart, it got no firmware from the OTA Url (Tools → Console:
  `OTA: No firmware at …`) and keeps the installed version.
- Use file upload: choose the new `wattvibe-vX.Y.Z.bin`, Start upgrade.

Wait one to two minutes. The page footer shows the installed version.
