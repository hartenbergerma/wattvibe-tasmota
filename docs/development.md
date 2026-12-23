# Development

## Repository layout

| Path | Contents |
|---|---|
| `wattvibe/` | The lamp's files, the `deploy.sh` / `flash.sh` tools and the tests ([file list](../wattvibe/README.md)) |
| `pio-tools/wattvibe_embed.py` | Build step that packs the lamp files into the firmware |
| `platformio_override.ini` | The WattVibe build environment `tasmota32c3-bluetooth` |
| `tasmota/user_config_override.h` | WattVibe build options: lamp template, trimmed drivers, settings defaults |
| `tasmota/`, `lib/`, … | Tasmota, with the changes listed in [architecture.md](architecture.md#changes-to-tasmota) |
| `docs/` | This documentation |

## Building the firmware

Requirements: [PlatformIO](https://platformio.org/install/cli) (Core 6.1 or newer) and Python 3.

```sh
pio run
```

This builds the `tasmota32c3-bluetooth` environment. The output is in `build_output/firmware/`:

- `tasmota32c3-bluetooth.bin`: for **Firmware Upgrade** on the lamp
- `tasmota32c3-bluetooth.factory.bin`: full image for serial flashing at offset 0

A new lamp file goes into `custom_files_upload` (`platformio_override.ini`). A new command in
`wattvibe/wattvibe_settings.txt` needs an entry in `FIRMWARE_DEFAULTS`
(`pio-tools/wattvibe_embed.py`). How the build uses them:
[architecture.md](architecture.md#firmware-build).

## Trying script changes on a lamp

```sh
wattvibe/deploy.sh            # lamp at http://wattvibe
wattvibe/deploy.sh <IP>
```

`deploy.sh` uploads all `.be`, `.html` and `.js` files in `wattvibe/`, applies
`wattvibe_settings.txt` and restarts the lamp. The uploaded files stay until the next firmware
with different WattVibe files.

## Checks and tests

Requirements: Node.js, and the native Berry built from this repository:

```sh
make -C lib/libesp32/berry
lib/libesp32/berry/berry wattvibe/test/check.be
lib/libesp32/berry/berry wattvibe/test/driver.be
lib/libesp32/berry/berry wattvibe/test/ble.be
node wattvibe/test/pages.js
```

- `check.be` compiles every `.be` file in `wattvibe/` and reports syntax errors and undeclared
  names.
- `driver.be` tests `wattvibe.be`, `wattvibe_light.be` and `wattvibe_web.be` with mock Tasmota
  modules (`test/mock/`).
- `ble.be` tests `wattvibe_ble.be`: device kinds in the scan, the services used to connect and the
  parsing of the readings.
- `pages.js` tests the WattVibe page, the log page and the wait page of an upgrade with a fake
  browser and lamp; the lamp's `/app/defaults` answer comes from `driver.be`.

CI runs all of them on every push.

## CI and releases

[`.github/workflows/firmware.yml`](../.github/workflows/firmware.yml) runs the checks and tests
and builds the firmware on every push to `main` and on pull requests; the firmware files are
attached to the run as an artifact.

To publish a release:

1. Set `static VERSION` in `wattvibe/wattvibe.be` (e.g. `"0.4.0"`).
2. Add a section `## v0.4.0 - <date>` at the top of [CHANGELOG.md](CHANGELOG.md).
3. Commit, then tag and push:

   ```sh
   git tag -a v0.4.0 -m "WattVibe v0.4.0"
   git push origin main v0.4.0
   ```

The tag build checks that the tag matches `VERSION` and that the changelog has the section, then
creates the GitHub release with `wattvibe-v0.4.0.bin`, `wattvibe-v0.4.0.factory.bin`,
`wattvibe.bin` (a copy of `wattvibe-v0.4.0.bin` for the **OTA Url**), `LICENSE.txt`,
`THIRD_PARTY_NOTICES.txt` and `sha256sums.txt`, with the changelog section and the source links as
release notes.

The factory image contains the safeboot of the Tasmota release set by `SAFEBOOT_TAG` and
`SAFEBOOT_SHA256` in `firmware.yml`. A library added to the firmware needs an entry in
[THIRD_PARTY_NOTICES.txt](../THIRD_PARTY_NOTICES.txt).

## Updating Tasmota

The repository is Tasmota's `development` branch with WattVibe on top. The original repository
is the remote `upstream`:

```sh
git remote add upstream https://github.com/arendst/Tasmota.git   # once
git fetch upstream
git merge upstream/development
```

On conflicts, keep this repository's `README.md` and the removed Tasmota workflows in
`.github/` (`git rm` them again). The files with WattVibe changes are listed in
[architecture.md](architecture.md#changes-to-tasmota); search them for `WattVibe` to find each
change. After the merge, build and test on a lamp before releasing.
