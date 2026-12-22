# Copyright (C) 2026 Martin Hartenberger
# SPDX-License-Identifier: GPL-3.0-only

# Mock of Tasmota's light module for test/driver.be: light.set() calls are recorded in light.calls.
var light = module("light")
light.calls = []
light.set = def (m) light.calls.push(m) end
return light
