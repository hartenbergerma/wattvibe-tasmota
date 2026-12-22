# WattVibe

[![Firmware](https://github.com/hartenbergerma/wattvibe-tasmota/actions/workflows/firmware.yml/badge.svg)](https://github.com/hartenbergerma/wattvibe-tasmota/actions/workflows/firmware.yml)
[![Release](https://img.shields.io/github/v/release/hartenbergerma/wattvibe-tasmota)](https://github.com/hartenbergerma/wattvibe-tasmota/releases/latest)
[![License: GPL-3.0-only](https://img.shields.io/badge/license-GPL--3.0--only-blue)](LICENSE.txt)

WattVibe allows your Tasmota lightbulb to act as a workout intensity indicator. You can connect the bulb directly with your smart bike trainer, rower or heart-rate monitor via Bluetooth, allowing it to adjust to your metrics in real-time. Setup works via the browser of any device, and **everything runs locally on the bulb needing no app, cloud or hub.**

<p align="center">
  <img src="docs/images/zones.svg" width="760" alt="Default zone colors from easy to all-out, by power, heart rate or pace: zone 0 white, 1 blue, 2 green, 3 yellow, 4 orange, 5 red">
</p>

<p align="center">
  <img src="docs/images/page-bike.png" width="260" alt="WattVibe page with a bike trainer connected: 245 W, FTP 250, light settings">
  <img src="docs/images/page-zone-colors.png" width="260" alt="Zone colors panel with one color per zone and a preview button">
  <img src="docs/images/page-hr.png" width="260" alt="WattVibe page with a heart-rate monitor connected: 156 BPM, max HR 190">
</p>

## Features

- **Bikes, rowers, heart rate**: Connect indoor bike trainers, heart-rate (HR) monitors, and rowers.
- **Six training zones** determined from your [FTP](https://www.trainerroad.com/blog/what-ftp-really-means-to-cyclists/) (bike), max heart rate (HR monitor) or 2k pace (rower), with editable limits.
- **Your colors**: Change the zone colors to what suits you.
- **Automatic reconnect**: The lamp connects to your configured training device.
- **Acts like a regular light** when your training device is not connected.
- **Local web interface** for setup and configuring all your settings under `http://wattvibe/`.
- **Easy installation and updates** using Tasmota's OTA update process.

## Hardware Support

- **Lamps**: [IoTorero RGBCW bulbs with Tasmota (ESP32-C3)](https://de.athom.tech/tasmota).
- **Fitness devices** that use the standard Bluetooth profiles: Fitness Machine Service (FTMS)
  for indoor bikes and rowers, Heart Rate Service for heart-rate monitors. (See also: [Tested devices](docs/usage.md#tested-devices))

## Getting Started

First connect your light to your WiFi: [WiFi setup](docs/install.md#wifi-setup).
If it does not yet have WattVibe installed, continue with the [Installation](docs/install.md#installation).
After that, you can start to [use WattVibe](docs/usage.md), or [update](docs/install.md#update) it to the newest version.

**New router, WiFi name or password?** Connect the light again: [WiFi setup](docs/install.md#wifi-setup).

## Documentation

- [WiFi Setup, Installation, and Update](docs/install.md)
- [Using WattVibe](docs/usage.md): connecting a device, settings, pages
- [How it works](docs/architecture.md), including the changes to Tasmota
- [Development](docs/development.md): building, deploying scripts, releases, updating Tasmota
- [Roadmap and known issues](docs/roadmap.md)
- [Changelog](docs/CHANGELOG.md)

## Firmware

WattVibe is built on [Tasmota](https://github.com/arendst/Tasmota) by Theo Arends and its
contributors. This repository is based on Tasmota's `development` branch. Tasmota's documentation can be found at
[tasmota.github.io/docs](https://tasmota.github.io/docs).

## License

GPL-3.0-only, like Tasmota. See [LICENSE.txt](LICENSE.txt). Licenses of the libraries in the
firmware: [THIRD_PARTY_NOTICES.txt](THIRD_PARTY_NOTICES.txt).
