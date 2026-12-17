# Compile check for the WattVibe Berry scripts, with the native Berry built from this repo:
#   make -C lib/libesp32/berry && lib/libesp32/berry/berry wattvibe/test/check.be [dir]
# Compiles every .be file in dir (default: wattvibe). Fails on syntax errors and on names that
# are neither declared in the file nor provided by Tasmota or another WattVibe file.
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

var failed = 0
for f: files
  try
    compile(dir + "/" + f, "file")
    print("ok    " + f)
  except .. as e, m
    print("FAIL  " + f + ": " + str(m))
    failed += 1
  end
end
print(str(size(files)) + " files, " + str(failed) + " failed")
if failed > 0 || size(files) == 0
  os.exit(1)
end
