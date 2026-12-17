import light

# WiFi / BLE bootstrap.
#
# The ESP32-C3 has a single 2.4 GHz radio shared by WiFi and BLE. With BLE enabled, Tasmota's
# WiFi setup portal (its own access point) is close to unusable, so BLE (SetOption115) is only
# kept on while the device is actually joined to a WiFi network:
#   orange  joined WiFi, BLE off  -> enable BLE and restart
#   green   joined WiFi, BLE on   -> start WattVibe
#   purple  no WiFi,     BLE on   -> disable BLE and restart, so the setup portal works
#   red     no WiFi,     BLE off  -> open the WiFi setup portal (WifiConfig 2): join the device's
#                                    access point to configure
#
# The stored WiFi fallback stays WifiConfig 4 (keep retrying, as the vendor ships the lamps). With
# WifiConfig 2 stored, every WiFi dropout of ~15-30 s (router restart, interference) would open the
# portal for 3 minutes and then restart the lamp, so the web page would vanish for minutes and a
# trainer connection would drop. The portal is opened here instead, only when there is no WiFi at
# boot, and WifiConfig 4 is restored once the lamp is back on a network.

var WV_NO_WIFI_MS = 45000   # no WiFi after this long -> assume the device is (about to be) in setup mode
var WV_WIFI_RETRY = 4       # WifiConfig 4: keep retrying on WiFi loss

def toggleBLE(state)
    tasmota.cmd("SetOption115 " + str(state))
    tasmota.cmd("Restart 1")
end

def loadWattvibe()
    load('wattvibe_light.be')
    load('wattvibe_ble.be')
    load('wattvibe_web.be')
    load('wattvibe.be')
end

def wv_wifi_up()
    return tasmota.wifi().find('up', false) == true
end

# Runs once, as soon as the device has an IP address on a WiFi network. It never runs while the
# device is in setup (access point) mode: Tasmota only reports the network "up" in station mode,
# which is why the no-WiFi case is handled by the timer below.
def wv_restore_wifi_retry()
    var r = tasmota.cmd("WifiConfig")
    var cfg = (r != nil) ? r.find("WifiConfig") : nil
    if classname(cfg) == "map" && cfg.contains(str(WV_WIFI_RETRY))  return  end
    tasmota.cmd("WifiConfig " + str(WV_WIFI_RETRY))
end

tasmota.when_network_up(def ()
    wv_restore_wifi_retry()
    if tasmota.get_option(115) == 0
        light.set({"power": true, "hue": 23, "sat": 255})
        tasmota.set_timer(500, /-> toggleBLE(1))
    else
        light.set({"power": true, "hue": 120, "sat": 255})
        tasmota.set_timer(2000, /-> loadWattvibe())
    end
end)

tasmota.set_timer(WV_NO_WIFI_MS, def ()
    if wv_wifi_up()  return  end
    if tasmota.get_option(115) == 1
        light.set({"power": true, "hue": 270, "sat": 255})
        tasmota.set_timer(500, /-> toggleBLE(0))
    else
        light.set({"power": true, "hue": 0, "sat": 255})
        tasmota.cmd("WifiConfig 2")   # opens the setup portal now; restarts after 3 minutes
    end
end)
