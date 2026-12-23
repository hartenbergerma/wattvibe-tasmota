# Copyright (C) 2026 Martin Hartenberger
# SPDX-License-Identifier: GPL-3.0-only

# Tests for wattvibe.be, wattvibe_light.be and wattvibe_web.be, with the native Berry built from this
# repo and the mock Tasmota modules in test/mock:
#   lib/libesp32/berry/berry wattvibe/test/driver.be [dir]
# dir: the wattvibe directory (default: wattvibe). With --defaults, prints the lamp's /app/defaults
# answer instead of running the tests (used by test/pages.js).
import sys
import os
import global

var dir = "wattvibe"
var defaults_only = false
for i: 1 .. size(_argv) - 1
  if _argv[i] == "--defaults"  defaults_only = true  else  dir = _argv[i]  end
end
sys.path().push(dir + "/test/mock")

import json
import string
import persist
import light
import webserver

class TasmotaMock
  var now, timers, drivers
  def init() self.now = 10000 self.timers = [] self.drivers = [] end
  def millis() return self.now end
  def set_timer(ms, f, id) self.timers.push([ms, f, id]) end
  def remove_timer(id) end
  def add_driver(d) self.drivers.push(d) end
  def memory() return {"heap_free": 50} end
  def gc() end
  def cmd(c) end
  def gen_cb(f) return f end
end
tasmota = TasmotaMock()

# Stands in for BLEHandler (wattvibe_ble.be needs the BLE module); the driver creates it in
# start_ble(), which the tests never run.
class BLEMock
  var scanned, scanned_order, scan_active
  def init() self.scanned = {} self.scanned_order = [] self.scan_active = false end
  def valid_mac(m) return m != nil && size(m) == 12 end
  def start_scan() end
end
global.BLEHandler = BLEMock

for f: ["wattvibe_light.be", "wattvibe_web.be", "wattvibe.be"]
  compile(dir + "/" + f, "file")()
end

def answer(path, args)
  webserver.args = args
  webserver.routes[path]()
  webserver.args = {}
  return webserver.out.concat()
end

var d = tasmota.drivers[0]
if defaults_only
  print(answer("/app/defaults", {}))
  return
end

var R = [0, 0]   # checks, failures
def check(name, cond)
  R[0] += 1
  if !cond  R[1] += 1  print("FAIL " + name)  end
end
def thr(t) return d.fmt_thresholds(t, ",") end
var NUM = d.NUM_SETTINGS   # key: [default, min, max]

# --- 1. nothing stored: the defaults
check("default ftp", d.ftp == NUM["ftp"][0])
check("default maxhr", d.max_hr == NUM["maxhr"][0])
check("default pace2k", d.pace_2k == NUM["pace2k"][0])
check("default bri", d.light.master_bri == NUM["bri"][0])
check("default ct", d.light.default_ct == NUM["ct"][0])
check("default equal brightness off", d.light.equalize == false)
check("default thresholds", thr(d.light.thresholds[1]) == thr(d.light.DEFAULT_THRESHOLDS[1]))

# --- 2. stored values: clamped to the limits; an unknown device kind is 0; zones and colors loaded
persist.setmember("wattvibe_ftp", NUM["ftp"][2] + 100)
persist.setmember("wattvibe_ct", NUM["ct"][1] - 10)
persist.setmember("wattvibe_kind", 7)
persist.setmember("wattvibe_zones_pace", "70,80,90,100,105")
persist.setmember("wattvibe_zcolors", "1,2,3,4,5,6,7,8,9,10,11,12")
persist.setmember("wattvibe_eq", true)
d = global.WattVibeDriver()
check("stored ftp clamped", d.ftp == NUM["ftp"][2])
check("stored ct clamped", d.light.default_ct == NUM["ct"][1])
check("unknown kind -> 0", d.device_kind == 0)
check("stored pace zones", thr(d.light.thresholds[1]) == "70,80,90,100,105")
check("other kinds keep the defaults", thr(d.light.thresholds[0]) == thr(d.light.DEFAULT_THRESHOLDS[0]))
check("stored colors", d.colors_to_str(d.light.zone_colors) == "1,2,3,4,5,6,7,8,9,10,11,12")
check("stored equal brightness on", d.light.equalize == true)
persist.clear()
d = global.WattVibeDriver()

# --- 3. setters: clamped and stored
var saves = persist.saves
d.set_ftp(str(NUM["ftp"][1] - 5))
check("set_ftp clamped", d.ftp == NUM["ftp"][1] && persist.find("wattvibe_ftp") == NUM["ftp"][1])
check("set_ftp saves", persist.saves == saves + 1)
d.set_brightness(NUM["bri"][2] + 50)
check("set_brightness clamped", d.light.master_bri == NUM["bri"][2] && persist.find("wattvibe_bri") == NUM["bri"][2])
d.set_ct("abc")
check("set_ct not a number", d.light.default_ct == NUM["ct"][1] && persist.find("wattvibe_ct") == NUM["ct"][1])
d.set_max_hr(NUM["maxhr"][2] + 1)
check("set_max_hr clamped", d.max_hr == NUM["maxhr"][2])
d.set_pace_2k(NUM["pace2k"][1] - 1)
check("set_pace_2k clamped", d.pace_2k == NUM["pace2k"][1])

# --- 4. /app/cmd: zones, zcolors, preview, eq
answer("/app/cmd", {"zones": "2:40,50,60,70,80"})
check("zones kind 2", thr(d.light.thresholds[2]) == "40,50,60,70,80")
check("zones stored", persist.find("wattvibe_zones_hr") == "40,50,60,70,80")
answer("/app/cmd", {"zones": "5:40,50,60,70,80"})
check("zones: unknown kind ignored", persist.find("wattvibe_zones_pwr") == nil)
answer("/app/cmd", {"zones": "0:40,50,60"})
check("zones: wrong count ignored", thr(d.light.thresholds[0]) == thr(d.light.DEFAULT_THRESHOLDS[0]))
answer("/app/cmd", {"zcolors": "0,0,210,255,120,255,45,255,18,255,0,200"})
check("zcolors applied", d.colors_to_str(d.light.zone_colors) == "0,0,210,255,120,255,45,255,18,255,0,200")
check("zcolors stored", persist.find("wattvibe_zcolors") == "0,0,210,255,120,255,45,255,18,255,0,200")
answer("/app/cmd", {"zcolors": "1,2,3"})
check("zcolors: wrong count ignored", d.light.zone_colors[5][1] == 200)
answer("/app/cmd", {"preview": "0,0,210,255,120,255,45,255,18,255,0,255"})
check("preview started", d.preview_active)
check("preview: saved equal brightness", d.light.eq_preview == nil && d.light.bri_for(120, 255) == 255)
answer("/app/cmd", {"preview": "0,0,210,255,120,255,45,255,18,255,0,255", "peq": "1"})
check("preview with peq=1: equalized, setting unchanged", d.light.bri_for(120, 255) < 255 && d.light.equalize == false)
d._end_preview()
check("preview ended", !d.preview_active && d.light.eq_preview == nil && d.light.bri_for(120, 255) == 255)
# eq: off shows the zone color at the master brightness (100 %), on dims it to the dimmest zone (red)
light.calls = []
d.light.set_color(120, 255)
check("eq off: zone color at full brightness", light.calls[-1]["bri"] == 255)
answer("/app/cmd", {"eq": "1"})
check("eq=1: on and stored", d.light.equalize == true && persist.find("wattvibe_eq") == true)
check("eq=1: shown zone color dimmed", size(light.calls) == 2 && light.calls[-1]["bri"] < 255)
check("eq=1: logged", string.find(d.logs[-1], "equal brightness: off") >= 0)
answer("/app/cmd", {"eq": "0"})
check("eq=0: off again, full brightness again", d.light.equalize == false && light.calls[-1]["bri"] == 255)

# --- 5. the current zone, per device kind (thresholds and colors set here; color i has hue i)
d.light.zone_colors = [[0,0],[1,1],[2,2],[3,3],[4,4],[5,5]]
d.light.thresholds = [[0.60,0.76,0.90,1.05,1.18], [0.75,0.85,0.95,1.00,1.10], [0.50,0.60,0.70,0.80,0.90]]
d.device_kind = 0  d.ftp = 250  d.current_power = 250
check("bike at FTP -> zone 3", d.current_zone()[0] == 3)
d.current_power = 0
check("bike 0 W -> zone 0", d.current_zone()[0] == 0)
d.device_kind = 1  d.pace_2k = 130  d.current_pace = 130
check("rower at 2k pace -> zone 4", d.current_zone()[0] == 4)
d.current_pace = 0
check("rower at rest -> zone 0", d.current_zone()[0] == 0)
d.current_pace = 200
check("rower slow -> zone 0", d.current_zone()[0] == 0)
d.device_kind = 2  d.max_hr = 190  d.current_hr = 150
check("hr 79 % -> zone 3", d.current_zone()[0] == 3)
d.current_hr = 190
check("hr max -> zone 5", d.current_zone()[0] == 5)
check("reference 0 counts as 1", d.light.zone_for(0, 100, 0)[0] == 5)

# readings set the light, except during a preview
light.calls = []
d.device_kind = 0
d.on_power(250)
check("reading sets the zone color", size(light.calls) == 1 && light.calls[0]["hue"] == 3)
d.preview_active = true
d.on_power(0)
check("reading during a preview: no change", size(light.calls) == 1)
d.preview_active = false

# --- 6. /app/status, /app/defaults, /app/logtail
var st = json.load(answer("/app/status", {}))
check("status: zones per device kind", size(st["zones"]) == 3 && !st.contains("zones_pwr"))
check("status: equal brightness", st["equalize"] == false)
var df = json.load(answer("/app/defaults", {}))
check("defaults: zone colors", json.dump(df["zone_colors"]) == json.dump(d.light.DEFAULT_ZONE_COLORS))
check("defaults: equal brightness off", df["equalize"] == false && d.light.DEFAULT_EQUALIZE == false)
check("defaults: thresholds", json.dump(df["zones"]) == json.dump(d.light.DEFAULT_THRESHOLDS))
check("defaults: zone names", json.dump(df["zone_names"]) == json.dump(d.light.ZONE_NAMES))
var lim_ok = size(df["limits"]) == size(NUM)
for k: NUM.keys()
  lim_ok = lim_ok && df["limits"][k][0] == NUM[k][1] && df["limits"][k][1] == NUM[k][2]
end
check("defaults: limits", lim_ok)
var lt = json.load(answer("/app/logtail", {"since": "0"}))
check("logtail: keep", lt["keep"] == d.LOG_LINES && size(lt["lines"]) > 0)

# --- 7. connection: status text, link down, scan count
d.ble = BLEMock()
d.device_kind = 2
d.state = "connecting"
d._set_state("connected")
check("status names the device kind", d.status == "connected (heart rate monitor)")
d.ble.scanned = {"AABBCCDDEEFF": {"name": "x"}}
d.ble.scanned_order = ["AABBCCDDEEFF"]
light.calls = []
d.on_disconnected()
check("link lost: auto_disconnected", d.state == "auto_disconnected")
check("link lost: scan list emptied", size(d.ble.scanned_order) == 0)
check("link lost: default white", size(light.calls) == 1 && light.calls[0].contains("ct"))
d.state = "scanning"
d.trainer_mac = ""
d.ble.scanned = {"A": {"name": "Device 1"}, "B": {"name": "HRM"}}
d.ble.scanned_order = ["A", "B"]
d.on_scan_done()
check("scan count: every listed device", d.status == "found 2 device(s)")

# Scan while connecting: shown as scanning at once, started when the connect attempt has ended
d.ble.scanned = {"A": {"mac": "A", "name": "Device 1", "type": 0, "rssi": -60, "kind": 0}}
d.ble.scanned_order = ["A"]
d.trainer_mac = "EF3D96C6380C"
persist.wattvibe_mac = d.trainer_mac
d._set_state("connecting")
answer("/app/cmd", {"scan": "1"})
st = json.load(answer("/app/status", {}))
check("scan while connecting: deferred", d.state == "connecting" && d.scan_pending)
check("scan while connecting: shown as scanning", st["status"] == "scanning (up to 60 s)..." && st["scan_active"] == true)
check("scan while connecting: old device list hidden", size(st["devices"]) == 0)
check("scan while connecting: saved device kept until the scan starts", d.trainer_mac == "EF3D96C6380C" && persist.wattvibe_mac == "EF3D96C6380C")
d.on_connect_failed(1)
check("connect attempt ended: scan started", d.state == "scanning" && !d.scan_pending)
check("scan started: saved device cleared", d.trainer_mac == "" && persist.wattvibe_mac == "")
check("scan running: shorter wait shown", json.load(answer("/app/status", {}))["status"] == "scanning (about 10 s)...")
d.on_scan_done()
st = json.load(answer("/app/status", {}))
check("scan done: count shown", st["status"] == "found 1 device(s)" && size(st["devices"]) == 1)

# the zone color log uses the zone names of the device kind
d.device_kind = 2
d.set_zone_colors([[0,0],[210,255],[120,255],[45,255],[18,255],[0,100]])
check("zone color log: heart rate names", string.find(d.logs[-1], "; Aerobic+ hue 2") >= 0 && string.find(d.logs[-1], "VO2 Max hue 4") >= 0)
d.set_zone_colors([[9,9],[210,255],[120,255],[45,255],[18,255],[0,100]])
check("zone color log: zone 0", string.find(d.logs[-1], "Rest white") >= 0)

# --- 8. page routes, whichever comes first at boot: the driver or the web server (joined WiFi)
var paths = ["/app", "/app/cmd", "/app/status", "/app/defaults", "/app/logs", "/app/log.js", "/app/logtail", "/tasmota"]
def all_routes()
  for p: paths
    if !webserver.routes.contains(p)  return false  end
  end
  return true
end
webserver.routes = {}
webserver.up = false
d = global.WattVibeDriver()
check("no web server yet: no routes", size(webserver.routes) == 0)
webserver.up = true
d.web_add_handler()   # Tasmota calls it when it creates the web server
check("driver first: routes added with the web server", all_routes())
webserver.routes = {}
d = global.WattVibeDriver()
check("web server first: routes added by the driver", all_routes())

print(str(R[0]) + " checks, " + str(R[1]) + " failed")
if R[1] > 0  os.exit(1)  end
