# Copyright (C) 2026 Martin Hartenberger
# SPDX-License-Identifier: GPL-3.0-only

import light

# WiFi / BLE bootstrap.
#
# The ESP32-C3 has a single 2.4 GHz radio shared by WiFi and BLE. With BLE enabled, Tasmota's
# WiFi setup portal (its own access point) is close to unusable. Tasmota opens the portal itself
# when no WiFi is set: on a new lamp and after a reset by 7 quick power cycles. Both start with BLE
# (SetOption115) off, its firmware default:
#   red     BLE off, setup portal open  -> wait: a WiFi saved in the portal joins it
#   orange  BLE off, joined WiFi        -> enable BLE and restart
#   green   BLE on                      -> start WattVibe, with or without WiFi
#
# Without WiFi, Tasmota keeps retrying (WifiConfig 4) while WattVibe keeps running on BLE.

var WV_POLL_MS = 1000   # how often to check whether the lamp has joined a WiFi network

def loadWattvibe()
    load('wattvibe_light.be')
    load('wattvibe_ble.be')
    load('wattvibe_web.be')
    load('wattvibe.be')
end

# Joined a WiFi network: the station interface has an address from the router. tasmota.wifi()['up']
# and tasmota.when_network_up cannot tell this apart from setup mode: they also count the setup
# portal's own address (192.168.4.1) as up.
def wv_joined()
    return tasmota.wifi().find('ip') != nil
end

# The setup portal (access point) is open: up, but not joined.
def wv_portal_open()
    return tasmota.wifi().find('up', false) == true && !wv_joined()
end

# WifiConfig 4 (keep retrying) is stored with the restart: while the portal tests new credentials,
# Tasmota holds WifiConfig 2, and a restart in that window would store it.
def wv_enable_ble()
    tasmota.cmd("WifiConfig 4")
    tasmota.cmd("SetOption115 1")
    tasmota.cmd("Restart 1")
end

var wv_red = false

# Polls until the lamp has joined a WiFi network, showing red while the setup portal is open.
def wv_poll_joined()
    if wv_joined()
        light.set({"power": true, "hue": 23, "sat": 255})
        tasmota.set_timer(500, wv_enable_ble)
        return
    end
    if !wv_red && wv_portal_open()
        wv_red = true
        light.set({"power": true, "hue": 0, "sat": 255})
    end
    tasmota.set_timer(WV_POLL_MS, wv_poll_joined)
end

if tasmota.get_option(115) == 1
    light.set({"power": true, "hue": 120, "sat": 255})
    tasmota.set_timer(2000, loadWattvibe)
else
    wv_poll_joined()
end
