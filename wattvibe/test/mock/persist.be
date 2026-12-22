# Copyright (C) 2026 Martin Hartenberger
# SPDX-License-Identifier: GPL-3.0-only

# Mock of Tasmota's persist module for test/driver.be: values in a map; save() only counts.
var persist = module("persist")
class PersistMock
  var _p, saves
  def init() self._p = {} self.saves = 0 end
  def member(k) return self._p.find(k) end
  def setmember(k, v) self._p[k] = v end
  def find(k, d) return self._p.find(k, d) end
  def save() self.saves += 1 end
  def clear() self._p = {} end
end
persist.init = def (m) return PersistMock() end
return persist
