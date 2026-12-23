# WiFi Setup, Installation, and Update

## WiFi setup

1. For a new lamp: switch it on. For a lamp that previously connected to another WiFi network (or the password changed): reset it by switching it off and on 7
   times in a row, each time on for 2 to 5 seconds and off for about 2 seconds; leave it on after
   the 7th time.
2. Wait for the lamp to open a WiFi network. For a lamp with WattVibe installed the network will be called `wattvibe` (and the lamp should turn red).
3. Join that network with the device of your choice. If the setup page does not open by itself within 30s,
   open `http://192.168.4.1` in your browser.
4. Choose your home WiFi, enter its password and then save. The lamp will restart and join the home WiFi. (A
   lamp with WattVibe installed should turn orange, restart once more, and then turn green.)
5. For a lamp without WattVibe installation write down the IP address the WiFi setup portal shows after successful setup.
6. Close the WiFi setup portal and reconnect to your home WiFi.

## Installation

For a Tasmota lamp without previous WattVibe installation:

1. Connect the lamp to your WiFi: [WiFi setup](#wifi-setup).
2. Download `wattvibe-vX.Y.Z.bin` from the
   [latest release](https://github.com/hartenbergerma/wattvibe-tasmota/releases/latest).
3. If you skipped step 5 in the WiFi setup: Find the lamp's IP address in your WiFi router's device list.
4. Open `http://<IP>/` → **Firmware Upgrade** → **Use file upload**: choose
   `wattvibe-vX.Y.Z.bin` → **Start upgrade**.
5. Wait one to two minutes. The lamp restarts a few times and is then reachable under `http://wattvibe/`.

### Serial flashing

For a lamp with an open serial port (TX, RX, GND, GPIO9 to GND at power-on), write the full
image `wattvibe-vX.Y.Z.factory.bin` at offset 0:

```sh
esptool.py --chip esp32c3 --port /dev/ttyUSB0 write_flash 0x0 wattvibe-vX.Y.Z.factory.bin
```

Then connect the lamp to your WiFi: [WiFi setup](#wifi-setup).

## Update

For a lamp with WattVibe installed:

1. Open `http://wattvibe/tasmota` → **Firmware Upgrade**, then one of:
   - **Use web server**: the **OTA Url** field already contains the WattVibe firmware address → **Start upgrade**. (If
     the lamp does not restart, it found no firmware at the **OTA Url** and keeps the installed
     version; **Tools** → **Console** shows `OTA: No firmware at …`.)
   - **Use file upload**: download `wattvibe-vX.Y.Z.bin` from the
     [latest release](https://github.com/hartenbergerma/wattvibe-tasmota/releases/latest), choose
     it → **Start upgrade**.
2. Wait one to two minutes. The lamp restarts a few times and is then reachable under
   `http://wattvibe/`. (After an update with **Use web server**, the page opens by itself. The footer of `http://wattvibe/tasmota` should show the new firmware version number.)
