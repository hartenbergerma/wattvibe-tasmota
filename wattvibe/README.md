# wattvibe/

The WattVibe app: these files run on the lamp's file system. The firmware build packs them in
(list: `custom_files_upload` in [`platformio_override.ini`](../platformio_override.ini)).

| File | Contents |
|---|---|
| `autoexec.be` | Start-up: WiFi/Bluetooth bootstrap with status colors, loads the other scripts |
| `wattvibe.be` | `WattVibeDriver`: connection state machine, settings, watchdogs, log |
| `wattvibe_ble.be` | `BLEHandler`: scan, connect, FTMS / heart-rate data parsing |
| `wattvibe_light.be` | `LightController`: zones, colors, equal perceived brightness |
| `wattvibe_web.be` | `WebHandler`: `/app` endpoints |
| `wattvibe_page.html` | The WattVibe page |
| `wattvibe_logs.html`, `wattvibe_log.js` | Debug log page and the browser-side log collector |
| `wattvibe_settings.txt` | Tasmota commands: the firmware's defaults, applied on install and by `deploy.sh` |
| `deploy.sh` | Uploads the scripts and pages to a lamp and applies the settings |
| `flash.sh` | Uploads a firmware through the safeboot partition |
| `test/` | Compile check and tests ([development.md](../docs/development.md#checks-and-tests)) |

Installation: [docs/install.md](../docs/install.md). Usage: [docs/usage.md](../docs/usage.md).
Development: [docs/development.md](../docs/development.md).
How it works: [docs/architecture.md](../docs/architecture.md).
