# Copyright (C) 2026 Martin Hartenberger
# SPDX-License-Identifier: GPL-3.0-only

# Tests for wattvibe_ble.be (device kinds in the scan, services used to connect, data parsing), with
# the native Berry built from this repo and the mock BLE module in test/mock:
#   lib/libesp32/berry/berry wattvibe/test/ble.be [dir]
# dir: the wattvibe directory (default: wattvibe).
import sys
import os
import global
import string

var dir = size(_argv) > 1 ? _argv[1] : "wattvibe"
sys.path().push("wattvibe/test/mock")

import BLE

class TasmotaMock
  var now
  def init() self.now = 10000 end
  def millis() return self.now end
  def gen_cb(f) return f end
  def set_timer(ms, f, id) end
end
tasmota = TasmotaMock()

class DriverMock
  var state, device_kind, power, hr, pace, logs, failed
  def init() self.state = "connected" self.logs = [] end
  def add_log(m) self.logs.push(m) end
  def on_power(v) self.power = v end
  def on_hr(v) self.hr = v end
  def on_pace(v) self.pace = v end
  def on_connect_failed(e) self.state = "auto_disconnected" self.failed = e end
end

compile(dir + "/wattvibe_ble.be", "file")()
var drv = DriverMock()
var h = global.BLEHandler(drv)

var R = [0, 0]   # checks, failures
def check(name, cond)
  R[0] += 1
  if !cond  R[1] += 1  print("FAIL " + name)  end
end

# One advertisement: MAC (12 hex digits), then the AD records as hex
def adv(mac, records)
  var p = bytes(records)
  h.abuf.setbytes(0, bytes(mac))
  h.abuf[6] = 0
  h.abuf[7] = 0xC8
  h.abuf[8] = size(p)
  h.abuf.setbytes(9, p)
  h.adv_cb(0, 0)
end
def ad(typ, data)   # AD record: length, type, data (bytes)
  var b = bytes()
  b.add(size(data) + 1, 1)
  b.add(typ, 1)
  return (b + data).tohex()
end
def name_ad(s) return ad(0x09, bytes().fromstring(s)) end
def kind_of(mac)
  var e = h.scanned.find(mac)
  return e == nil ? nil : e["kind"]
end
# Kind in the scan list of a device that sends one packet with this name and these records
var seq = 0
def scan_kind(name, records)
  seq += 1
  var mac = string.format("A0000000%04X", seq)
  adv(mac, name_ad(name) + records)
  return kind_of(mac)
end

h.start_scan()
var FTMS = "03032618"   # 16-bit service list with 0x1826

# --- 1. FTMS devices, heart rate, others
check("FTMS bike", scan_kind("KICKR", FTMS + "0616261801" + "2000") == 0)
check("FTMS rower", scan_kind("Rower", FTMS + "0616261801" + "1000") == 1)
check("FTMS bike + rower: bike", scan_kind("Both", FTMS + "0616261801" + "3000") == 0)
check("FTMS treadmill: bike", scan_kind("Tread", FTMS + "0616261801" + "0100") == 0)
check("FTMS without service data: bike", scan_kind("Plain", FTMS) == 0)
check("FTMS, not available flag: bike", scan_kind("Idle", FTMS + "0616261800" + "2000") == 0)
check("FTMS short data: rower", scan_kind("ShortR", FTMS + "0516261810" + "00") == 1)
check("FTMS short data: bike", scan_kind("ShortB", FTMS + "0516261820" + "00") == 0)
check("FTMS one data byte", scan_kind("One", FTMS + "04162618" + "01") == 0)
check("heart rate", scan_kind("HRM", "03030D18") == 2)
check("other service: unsupported", scan_kind("Scale", "03031D18") == -2)
check("no services: unknown", scan_kind("Thing", "") == -1)

# --- 2. PM5: by name
check("PM5 Row, name only", scan_kind("PM5 430000000 Row", "") == 1)
check("PM5 without suffix", scan_kind("PM5 430000000", "") == 1)
check("PM5 other service", scan_kind("PM5 430000001 Row", "03030A18") == 1)
check("PM5 Bike", scan_kind("PM5 430000002 Bike", "") == 0)
check("PM5 FTMS without service data", scan_kind("PM5 430000003 Row", FTMS) == 1)
check("not a PM5: PM50", scan_kind("PM50", "") == -1)
check("not a PM5: inside a name", scan_kind("My PM5 x", "") == -1)
adv("B00000000001", FTMS)
check("no name yet: not listed", kind_of("B00000000001") == nil)
adv("B00000000001", name_ad("PM5 430"))
adv("B00000000001", name_ad("PM5 430000004 Bike"))
check("longer name later", kind_of("B00000000001") == 0)
adv("B00000000002", name_ad("PM5 430000005 Row"))
adv("B00000000002", FTMS)
check("later packet keeps the PM5 kind", kind_of("B00000000002") == 1)

# --- 3. Service and characteristic of a connect
def conn(kind, name)
  BLE.ops.clear()
  var ok = h.connect("A00000000001", 0, kind, name)
  return ok && BLE.ops == [3] ? BLE.svc + "/" + BLE.chr : "refused"
end
var C2 = "CE060030-43E5-11E4-916C-0800200C9A66/CE060032-43E5-11E4-916C-0800200C9A66"
check("connect PM5", conn(1, "PM5 430000000 Row") == C2)
check("connect other rower", conn(1, "Rower") == "1826/2AD1")
check("connect rower, no name", conn(1, "") == "1826/2AD1" && conn(1, nil) == "1826/2AD1")
check("connect bike", conn(0, "KICKR") == "1826/2AD2")
check("connect PM5 as bike", conn(0, "PM5 430000002 Bike") == "1826/2AD2")
check("connect heart rate", conn(2, "HRM") == "180D/2A37")

# --- 4. Notifications: connect, then one packet (hex, without the length byte)
def notify(kind, name, hex)
  conn(kind, name)
  drv.device_kind = kind
  drv.power = nil  drv.hr = nil  drv.pace = nil
  var p = bytes(hex)
  h.cbuf[0] = size(p)
  h.cbuf.setbytes(1, p)
  tasmota.now += 1000
  h.conn_cb(0, 103, 0, 0)
end
notify(0, "KICKR", "4400" + "B80B" + "A000" + "FA00")
check("bike power (cadence field undeclared)", drv.power == 250)
notify(0, "KICKR", "4000" + "B80B" + "A000" + "FA00")
check("bike power", drv.power == 250)
notify(2, "HRM", "009C")
check("heart rate 8 bit", drv.hr == 156)
notify(2, "HRM", "019C00")
check("heart rate 16 bit", drv.hr == 156)
notify(1, "Rower", "0C00" + "30" + "0A00" + "640000" + "7800")
check("FTMS rower pace", drv.pace == 120)
var PM5 = "PM5 430000000 Row"
# elapsed (3), speed 4.167 m/s, stroke rate, heart rate, pace, average pace, rest distance, rest time, type
notify(1, PM5, "102700" + "4710" + "18" + "FF" + "E02E" + "E02E" + "0000" + "000000" + "00")
check("PM5 pace 2:00", drv.pace == 120)
notify(1, PM5, "102700" + "4710" + "18" + "FF" + "122F" + "E02E" + "0000" + "000000" + "00")
check("PM5 pace rounded", drv.pace == 121)
notify(1, PM5, "102700" + "0000" + "00" + "FF" + "E02E" + "E02E" + "0000" + "000000" + "00")
check("PM5 not moving", drv.pace == 0)
notify(1, PM5, "102700" + "4710" + "18" + "FF")
check("PM5 short packet", drv.pace == nil)
notify(1, "Rower", "0C00" + "30" + "0A00" + "640000" + "7800")
check("FTMS rower after a PM5", drv.pace == 120)

# Link lost while it is being set up: the firmware sends the disconnect (op 5), then the failed
# connect (op 3). Only the second one ends the attempt.
drv.state = "connecting"
h.conn_cb(574, 5, 0, 0)
check("disconnect while connecting: ignored", drv.state == "connecting" && drv.failed == nil)
h.conn_cb(1, 3, 0, 0)
check("failed connect: reported to the driver", drv.state == "auto_disconnected" && drv.failed == 1)

for l: drv.logs
  if string.find(l, "ERROR") >= 0  check(l, false)  end
end
print(str(R[0]) + " checks, " + str(R[1]) + " failed")
if R[1] > 0  os.exit(1)  end
