# How WattVibe works

WattVibe is a Berry application on Tasmota. Tasmota provides WiFi, the web server, the light
driver and, through its MI32 driver, a Berry `BLE` module on top of NimBLE. The WattVibe scripts
live on the lamp's file system; the firmware carries a copy and installs it on first start.

```mermaid
flowchart LR
    dev["Trainer / rower / HR monitor"] -- "BLE notifications" --> mi32["Tasmota MI32 driver<br/>(NimBLE, Berry BLE module)"]
    mi32 --> ble["BLEHandler<br/>wattvibe_ble.be"]
    ble --> drv["WattVibeDriver<br/>wattvibe.be"]
    drv --> lc["LightController<br/>wattvibe_light.be"]
    lc --> led["Tasmota light<br/>(RGB + CW PWM)"]
    drv <--> web["WebHandler<br/>wattvibe_web.be"]
    web <-- "/app/status, /app/cmd" --> page["WattVibe page<br/>(phone browser)"]
```

## Start-up: `autoexec.be`

The ESP32-C3 has one 2.4 GHz radio for WiFi and Bluetooth. Tasmota's WiFi setup portal (its own
access point) barely works while Bluetooth is on. Tasmota opens the portal itself when no WiFi is
set: on a new lamp and after a reset by 7 quick power cycles, both with Bluetooth
(`SetOption115`) off, its firmware default. `autoexec.be`:

| Bluetooth | WiFi | Lamp | Action |
|---|---|---|---|
| off | setup portal open | red | wait for a WiFi saved in the portal |
| off | joined | orange | `WifiConfig 4`, switch Bluetooth on, restart |
| on | any | green | load the WattVibe scripts |

"Joined" means the station interface has an address from the router (`tasmota.wifi()['ip']`),
checked every second until it does. `tasmota.wifi()['up']` and `tasmota.when_network_up` also
count the portal's own address (192.168.4.1), so they report the network up while the portal is
open.

Without WiFi the lamp keeps retrying (`WifiConfig 4`, the firmware default) and WattVibe keeps
running on Bluetooth. While the portal tests new credentials, Tasmota holds `WifiConfig 2`; the
orange step stores `WifiConfig 4` with its restart. With `WifiConfig 2` stored, every short WiFi
dropout would open the portal for 3 minutes and then restart the lamp.

## `WattVibeDriver` (`wattvibe.be`)

The driver owns the connection state machine, the settings and the log.

```mermaid
stateDiagram-v2
    [*] --> auto_disconnected: device saved
    [*] --> disconnected: no device saved
    auto_disconnected --> connecting: retry (2 s, 10 s after a failure)
    connecting --> connected: data subscription confirmed
    connecting --> auto_disconnected: connect failed
    connected --> auto_disconnected: link lost
    disconnected --> scanning: Scan
    connected --> disconnecting: Scan
    disconnecting --> scanning
    scanning --> disconnected: scan done
```

A device chosen from the scan list is saved; "Restart & Connect" restarts the lamp, which then
starts in `auto_disconnected` and connects.

A supervision timer runs every 2 s:

- reconnects from `auto_disconnected`,
- restarts the lamp when a connect attempt gives no result within 120 s, a disconnect within
  20 s, or the BLE stack keeps refusing jobs (the stack is wedged; a second attempt would race
  the first inside NimBLE),
- watches free heap: below 16 kB it logs and runs a garbage collection,
- writes settings changed during a connection once no connection is up (`persist`,
  `_persist.json`), so a BLE connection never waits for a flash write.

The lamp keeps the last 60 log lines. The WattVibe pages copy new lines into the browser's
`localStorage` (up to 3000), where they survive lamp restarts.

## `BLEHandler` (`wattvibe_ble.be`)

- **Scan**: an advertisement callback lists named devices (up to 24, or 32 if the extra ones are
  fitness devices) and detects their kind from the advertised 16-bit service UUIDs and the FTMS service data (machine type
  flags). A Concept2 PM5 is detected by its name (`PM5 …`): not every PM5 supports FTMS.
- **Connect**: discovers only the one service it needs and subscribes to one characteristic:

  | Kind | Service | Characteristic | Value used |
  |---|---|---|---|
  | Indoor bike | FTMS `0x1826` | Indoor Bike Data `0x2AD2` | instantaneous power |
  | Rower | FTMS `0x1826` | Rower Data `0x2AD1` | instantaneous pace |
  | Rower, Concept2 PM5 | Concept2 rowing `CE060030-…` | Additional status 1 `CE060032-…` | current pace |
  | Heart rate | Heart Rate `0x180D` | Heart Rate Measurement `0x2A37` | heart rate |

- The two Berry callbacks (connection, advertisement) are created once: `tasmota.gen_cb()` takes
  one of 20 global slots, which are never released.

## `LightController` (`wattvibe_light.be`)

- **Zones**: the value divided by its reference (FTP, max HR, or for the rower 2k pace / current
  pace) is compared with five upper limits, giving zone 0–5. A rower at rest (pace 0) is in
  zone 0.
- **Equal perceived brightness**: each zone color is dimmed to the perceived luminance of the
  dimmest zone color, so changing zones does not look brighter or dimmer. The master brightness
  scales all of them. Off by default (`/app/cmd?eq=1|0`, stored as `wattvibe_eq`): every zone
  color is then shown at the master brightness.
- **White**: zone colors, white included, come from the RGB LEDs. The white LEDs, at the chosen
  color temperature and the master brightness, light the lamp while no device is connected.
- **Saving zone colors** shows the current zone's new color at once.
- **Preview**: steps once through a set of (unsaved) colors, equalized against that set;
  `peq=1|0` gives it the (unsaved) Equal brightness setting.

## `WebHandler` (`wattvibe_web.be`)

| Path | Answer |
|---|---|
| `/` | redirects to `/app` (Tasmota's own pages keep their menu) |
| `/app` | the WattVibe page (`wattvibe_page.html`) |
| `/app/status` | JSON: state, values, settings, scan results, version |
| `/app/defaults` | JSON: zone names, default zone colors and limits (`LightController`), the limits of the number settings (`NUM_SETTINGS`) |
| `/app/cmd?<setting>=<value>` | changes a setting or starts an action (`scan`, `mac`, `restart`, …) |
| `/app/logs`, `/app/log.js` | debug log page and the log collector script |
| `/app/logtail?since=<n>` | log lines after line `n` |
| `/tasmota` | Tasmota's menu (`/?tasmota=1`) |

Pages are streamed from flash in 1 kB pieces, so their text never occupies Berry memory. BLE
commands are rate-limited to one per second. The page polls `/app/status` every 2 s.

## Firmware build

`pio-tools/wattvibe_embed.py` runs before each build. It packs the files listed in
`custom_files_upload` (`platformio_override.ini`) and the commands from
`wattvibe/wattvibe_settings.txt` into `tasmota/include/wattvibe_files.h` (generated, not in git),
together with a hash of all of them. On start, `WattVibeInstall()` in `xdrv_52_9_berry.ino`
compares that hash with `/wattvibe.ver` on the lamp; if they differ it writes the files, runs
the settings as one `Backlog` and restarts.

The same commands become the firmware's defaults, which a new lamp, or one reset by 7 quick
power cycles, starts with: the script writes them as defines into
`tasmota/include/wattvibe_defaults.h` (generated, not in git), which `user_config_override.h`
includes. `FIRMWARE_DEFAULTS` in the script names the define of each command.

## Changes to Tasmota

Each change is marked with a `WattVibe` comment in the source.

| File | Change |
|---|---|
| `tasmota/tasmota_xsns_sensor/xsns_62_esp32_mi.ino`, `tasmota/include/xsns_62_esp32_mi.h` | MI32 BLE driver: connection events through a FreeRTOS queue instead of one shared slot (events were lost or overwritten between tasks); one byte per flag instead of bit fields written from several tasks; a connection job is refused while a connect attempt is in flight; no use of a deleted NimBLE client; each job reports its own error; a link lost while it is being set up is reported as a failed connect; leftover notifications dropped; scan duty cycle limited (20 % background, 60 % discovery, 30 % while connecting) so WiFi keeps working; stopping BLE before a restart gives up after 2 s |
| `tasmota/tasmota_xdrv_driver/xdrv_52_9_berry.ino` | `WattVibeInstall()`: installs the embedded WattVibe files and settings (`WATTVIBE_EMBED`) |
| `tasmota/tasmota_xdrv_driver/xdrv_01_9_webserver.ino` | `/` opens the WattVibe page unless called with `tasmota=1` or from a Tasmota page; firmware upgrade by file: the safeboot switch arms `EspArmForcedReset`, and the answer reaches the browser before the restart; firmware upgrade by OTA url: the page asks the user to wait and opens the WattVibe page when the lamp has restarted with it, instead of showing safeboot |
| `tasmota/tasmota_support/support_esp32.ino` | `EspArmForcedReset()`: a timer outside the main loop resets the chip if the restart after the safeboot switch has not happened within 10 s |
| `tasmota/tasmota_support/support_tasmota.ino` | firmware upgrade by OTA url: requests the url first and switches to safeboot only if it serves a firmware (HTTP 200, first byte 0xE9), otherwise the upgrade fails without leaving WattVibe (safeboot would stay in safeboot); arms `EspArmForcedReset` and switches to safeboot before saving and restarting |
| `tasmota/html_uncompressed/HTTP_HEAD_LAST_SCRIPT32.h` (+ compressed) | upgrade page: requests time out after 5 s and any unexpected answer is retried |
| `tasmota/include/tasmota_configurations.h` | `WATTVIBE_TRIM`: removes unused drivers to free RAM for WiFi and BLE |
| `tasmota/include/tasmota.h` | smaller log buffer (3096 bytes) on the ESP32-C3 BLE build |
| `tasmota/include/tasmota_configurations_ESP32.h` | keeps `MODULE USER_MODULE` when `USER_TEMPLATE` is set |
| `tasmota/user_config_override.h`, `platformio_override.ini` | WattVibe configuration and build environment |
| `pio-tools/wattvibe_embed.py` | packs the WattVibe files into the firmware |
