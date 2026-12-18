# Development

## Repository layout

| Path | Contents |
|---|---|
| `wattvibe/` | Everything that runs on the lamp's file system: Berry scripts, web pages, settings, and the `deploy.sh` / `flash.sh` tools |
| `wattvibe/test/check.be` | Compile check for the Berry scripts |
| `pio-tools/wattvibe_embed.py` | Build step that packs the lamp files into the firmware |
| `platformio_override.ini` | The WattVibe build environment `tasmota32c3-bluetooth` |
| `tasmota/user_config_override.h` | WattVibe defaults: lamp template, hostname, trimmed drivers |
| `tasmota/`, `lib/`, … | Tasmota, with the changes listed in [architecture.md](architecture.md#changes-to-tasmota) |
| `docs/` | This documentation |

## Building the firmware

Requirements: [PlatformIO](https://platformio.org/install/cli) (Core 6.1 or newer) and Python 3.

```sh
pio run
```

This builds the `tasmota32c3-bluetooth` environment. The output is in `build_output/firmware/`:

- `tasmota32c3-bluetooth.bin`: for Firmware Upgrade on the lamp
- `tasmota32c3-bluetooth.factory.bin`: full image for serial flashing at offset 0

The build packs the files listed in `custom_files_upload` (`platformio_override.ini`) and the
commands in `wattvibe/wattvibe_settings.txt` into the firmware. A new lamp file goes into that
list. A new command in `wattvibe_settings.txt` needs an entry in `FIRMWARE_DEFAULTS`
(`pio-tools/wattvibe_embed.py`).

## Trying script changes on a lamp

```sh
wattvibe/deploy.sh            # lamp at http://wattvibe
wattvibe/deploy.sh <IP>
```

`deploy.sh` uploads all `.be`, `.html` and `.js` files in `wattvibe/`, applies
`wattvibe_settings.txt` and restarts the lamp. The uploaded files stay until the next firmware
with different WattVibe files.

`wattvibe/flash.sh <firmware.bin> [host]` uploads a firmware through Tasmota's safeboot
partition, for lamps whose Firmware Upgrade page hangs.

## Berry compile check

```sh
make -C lib/libesp32/berry
lib/libesp32/berry/berry wattvibe/test/check.be
```

It compiles every `.be` file in `wattvibe/` with the native Berry built from this repository and
reports syntax errors and undeclared names. CI runs it on every push.

## CI and releases

[`.github/workflows/firmware.yml`](../.github/workflows/firmware.yml) runs the compile check and
builds the firmware on every push to `main` and on pull requests; the firmware files are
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
`wattvibe.bin` (a copy of `wattvibe-v0.4.0.bin` for the OTA Url) and `sha256sums.txt`, with the
changelog section as release notes.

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
