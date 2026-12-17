# WattVibe

[![Firmware](https://github.com/hartenbergerma/wattvibe-tasmota/actions/workflows/firmware.yml/badge.svg)](https://github.com/hartenbergerma/wattvibe-tasmota/actions/workflows/firmware.yml)
[![Release](https://img.shields.io/github/v/release/hartenbergerma/wattvibe-tasmota)](https://github.com/hartenbergerma/wattvibe-tasmota/releases/latest)
[![License: GPL-3.0](https://img.shields.io/badge/license-GPL--3.0-blue)](LICENSE.txt)

**A smart bulb that shows your training zone.** WattVibe connects a Tasmota bulb to your smart
trainer, rower or heart-rate monitor over Bluetooth and sets the light color to your current
zone: blue for endurance, yellow at threshold, red when you go all out. You set it up from your
phone, and the bulb needs no app, cloud or hub.

<p align="center">
  <img src="docs/images/page-bike.png" width="260" alt="WattVibe page with a bike trainer connected: 245 W, FTP 250, light settings">
  <img src="docs/images/page-zone-colors.png" width="260" alt="Zone colors panel with one color per zone and a preview button">
  <img src="docs/images/page-hr.png" width="260" alt="WattVibe page with a heart-rate monitor connected: 156 BPM, max HR 190">
</p>

<p align="center">
  <img src="docs/images/zones.svg" width="760" alt="Default zones: Recovery white, Endurance blue, Tempo green, Threshold yellow, VO2 Max orange, Max red">
</p>

## Features

- **Bikes, rowers, heart rate**: FTMS indoor bikes and smart trainers (power), FTMS rowers
  (pace) and Bluetooth heart-rate monitors (heart rate).
- **Six training zones** from your FTP, max heart rate or 2k pace, with editable limits.
- **Your colors**: one color per zone, with a preview on the lamp. Every zone appears equally
  bright.
- **Brightness and color temperature** for the lamp, and a white light while no device is
  connected.
- **Automatic reconnect**: the lamp connects to your trainer, rower or heart-rate monitor
  whenever you switch that device on.
- **Web page on the lamp** at `http://wattvibe/`, for phone or computer, plus Tasmota's own menu at
  `http://wattvibe/tasmota`.
- **WiFi setup from the phone**: without WiFi, the lamp turns red and opens a `wattvibe` network
  with a setup page.
- **One-file install**: the firmware installs the WattVibe app and settings on its first start.
- **Debug logs** in the browser, kept across lamp restarts, with download.

## Hardware

- **Lamp**: IoTorero RGBCW bulb with Tasmota (ESP32-C3). The firmware contains its LED
  template (RGB + cold/warm white).
- **Fitness devices** that use the standard Bluetooth profiles: Fitness Machine Service (FTMS)
  for indoor bikes and rowers, Heart Rate Service for heart-rate monitors.

## Install

1. Download `wattvibe-vX.Y.Z.bin` from the
   [latest release](https://github.com/hartenbergerma/wattvibe-tasmota/releases/latest).
2. Open the lamp's Tasmota page (`http://<IP>/`), Firmware Upgrade → Use file upload, choose the
   file, Start upgrade.
3. After about a minute the lamp is at `http://wattvibe/`. Scan, choose your device, Restart &
   Connect.

WiFi setup, updates, serial flashing and all pages: [docs/install.md](docs/install.md).

## Documentation

- [Installing and using WattVibe](docs/install.md)
- [How it works](docs/architecture.md), including the changes to Tasmota
- [Development](docs/development.md): building, deploying scripts, releases, updating Tasmota
- [Roadmap and known issues](docs/roadmap.md)
- [Changelog](docs/CHANGELOG.md)

<p align="center">
  <img src="docs/images/logs.png" width="600" alt="Debug log page with download button and log lines">
</p>

## Building

```sh
pio run
```

builds the firmware into `build_output/firmware/`. Details: [docs/development.md](docs/development.md).

## Based on Tasmota

WattVibe is built on [Tasmota](https://github.com/arendst/Tasmota) by Theo Arends and its
contributors. This repository is Tasmota's `development` branch with the WattVibe app in
[`wattvibe/`](wattvibe/), a few fixes to the Tasmota BLE driver and the web server, and a build
configuration for the lamp. Tasmota's documentation is at
[tasmota.github.io/docs](https://tasmota.github.io/docs).

## License

GPL-3.0, like Tasmota. See [LICENSE.txt](LICENSE.txt).
