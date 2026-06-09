import light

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

tasmota.when_network_up(def ()
    var wifi = tasmota.wifi()
    var ip = wifi.find('ip', '')
    if wifi.find('up', false) == true && ip != '' && ip != '192.168.4.1'
        # Device connected to network
        if tasmota.get_option(115) == 0
            # Orange: BLE disabled -> enable & restart
            light.set({"power": true, "hue": 23, "sat": 255})
            tasmota.set_timer(500, /-> toggleBLE(1))
        else
            # Green: BLE ready
            light.set({"power": true, "hue": 120, "sat": 255})
            tasmota.set_timer(2000, /-> loadWattvibe())
        end
    else
        # Device in AP/captive portal mode
        if tasmota.get_option(115) == 1
            # Purple: BLE enabled -> disable & restart
            light.set({"power": true, "hue": 270, "sat": 255})
            tasmota.set_timer(500, /-> toggleBLE(0))
        else
            light.set({"power": true, "hue": 0, "sat": 255})
        end
    end
end)
