# Copyright (C) 2026 Martin Hartenberger
# SPDX-License-Identifier: GPL-3.0-only

# Mock of Tasmota's BLE module for test/ble.be: records what a connect asks for.
var BLE = module("BLE")
BLE.svc = nil
BLE.chr = nil
BLE.ops = []
BLE.conn_cb = def (cb, buf) end
BLE.adv_cb = def (cb, buf) end
BLE.serv_cb = def (cb) end
BLE.set_MAC = def (mac, atype) end
BLE.set_svc = def (uuid, discover) BLE.svc = uuid end
BLE.set_chr = def (uuid) BLE.chr = uuid end
BLE.run = def (op) BLE.ops.push(op) end
BLE.loop = def () end
return BLE
