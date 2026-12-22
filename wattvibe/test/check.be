# Copyright (C) 2026 Martin Hartenberger
# SPDX-License-Identifier: GPL-3.0-only

# Compile check for the WattVibe Berry scripts, with the native Berry built from this repo:
#   make -C lib/libesp32/berry && lib/libesp32/berry/berry wattvibe/test/check.be [dir]
# Compiles every .be file in dir (default: wattvibe), each on its own. Fails on syntax errors and
# on names that are neither declared in the file nor provided by Tasmota or the WattVibe classes.
import os
import global

# Globals that Tasmota provides on the lamp, and the classes the WattVibe files define for each other.
for name: ["tasmota", "load", "LightController", "BLEHandler", "WebHandler", "WattVibeDriver"]
  global.(name) = nil
end

var dir = size(_argv) > 1 ? _argv[1] : "wattvibe"
var files = []
for f: os.listdir(dir)
  if size(f) > 3 && f[-3..] == ".be"  files.push(f)  end
end

# Each file is compiled on its own: names that compiling one file declares (its top-level
# imports, functions and variables) are removed again before the next file.
var known = {}
for name: global()  known[name] = true  end

var failed = 0
for f: files
  try
    compile(dir + "/" + f, "file")
    print("ok    " + f)
  except .. as e, m
    print("FAIL  " + f + ": " + str(m))
    failed += 1
  end
  for name: global()
    if !known.contains(name)  global.undef(name)  end
  end
end
print(str(size(files)) + " files, " + str(failed) + " failed")
if failed > 0 || size(files) == 0
  os.exit(1)
end
