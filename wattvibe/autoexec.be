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
var WV_POLL_MS    = 1000    # how often to check whether the device has joined a WiFi network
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

def wv_restore_wifi_retry()
    var r = tasmota.cmd("WifiConfig")
    var cfg = (r != nil) ? r.find("WifiConfig") : nil
    if classname(cfg) == "map" && cfg.contains(str(WV_WIFI_RETRY))  return  end
    tasmota.cmd("WifiConfig " + str(WV_WIFI_RETRY))
end

def wv_on_joined()
    wv_restore_wifi_retry()
    if tasmota.get_option(115) == 0
        light.set({"power": true, "hue": 23, "sat": 255})
        tasmota.set_timer(500, /-> toggleBLE(1))
    else
        light.set({"power": true, "hue": 120, "sat": 255})
        tasmota.set_timer(2000, /-> loadWattvibe())
    end
end

def wv_on_no_wifi()
    if tasmota.get_option(115) == 1
        light.set({"power": true, "hue": 270, "sat": 255})
        tasmota.set_timer(500, /-> toggleBLE(0))
    else
        light.set({"power": true, "hue": 0, "sat": 255})
        # Tasmota opens the portal itself when no SSID is set. WifiConfig 2 while it is open
        # restarts the lamp.
        if !wv_portal_open()
            tasmota.cmd("WifiConfig 2")   # opens the setup portal now; restarts after 3 minutes
        end
    end
end

# Keeps polling while the setup portal is open: saving a WiFi in the portal joins it (Tasmota tests
# the new credentials), and the lamp then switches BLE on and restarts.
def wv_poll_joined()
    if wv_joined()
        wv_on_joined()
    else
        tasmota.set_timer(WV_POLL_MS, wv_poll_joined)
    end
end

wv_poll_joined()

tasmota.set_timer(WV_NO_WIFI_MS, def ()
    if wv_joined()  return  end   # wv_poll_joined takes it within a second
    wv_on_no_wifi()
end)
