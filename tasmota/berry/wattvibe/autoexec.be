import light

tasmota.when_network_up(def ()
    var wifi = tasmota.wifi()
    var ip = wifi.find('ip', '')
    if wifi.find('up', false) == true && ip != '' && ip != '192.168.4.1'
        if tasmota.get_option(115) == 0
            # Orange: BLE being enabled, restart coming
            light.set({"power": true, "hue": 23, "sat": 255})
            tasmota.set_timer(2000, def ()
                print("[WV] enabling BLE, restarting...")
                tasmota.cmd("SetOption115 1")
                tasmota.cmd("Restart 1")
            end)
        else
            # Green: BLE ready, loading scripts
            light.set({"power": true, "hue": 120, "sat": 255})
            tasmota.set_timer(2000, def ()
                print("[WV] connected to router, loading scripts")
                load('wattvibe_light.be')
                load('wattvibe_ble.be')
                load('wattvibe_web.be')
                load('wattvibe.be')
            end)
        end
    else
        # Red: AP/captive portal mode
        light.set({"power": true, "hue": 0, "sat": 255})
        tasmota.set_timer(2000, def ()
            print("[WV] AP/captive portal mode, skipping scripts")
            if tasmota.get_option(115) == 1
                # Purple: disabling BLE, restart coming
                light.set({"power": true, "hue": 270, "sat": 255})
                tasmota.set_timer(2000, def ()
                    tasmota.cmd("SetOption115 0")
                    tasmota.cmd("Restart 1")
                end)
            end
        end)
    end
end)
