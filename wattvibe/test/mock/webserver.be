# Copyright (C) 2026 Martin Hartenberger
# SPDX-License-Identifier: GPL-3.0-only

# Mock of Tasmota's webserver module for test/driver.be: handlers by path in webserver.routes,
# request arguments from webserver.args, the answer's pieces in webserver.out.
# webserver.up = false: Tasmota has not created its web server yet and on() does nothing, without an
# error (WebServer_on in xdrv_01_9_webserver.ino).
var webserver = module("webserver")
webserver.HTTP_GET = 1
webserver.up = true
webserver.routes = {}
webserver.args = {}
webserver.out = []
webserver.on = def (path, f, method) if webserver.up  webserver.routes[path] = f  end end
webserver.has_arg = def (k) return webserver.args.contains(k) end
webserver.arg = def (k) return webserver.args[k] end
webserver.content_open = def (code, mime) webserver.out = [] end
webserver.content_send = def (s) webserver.out.push(s) end
webserver.content_close = def () end
webserver.redirect = def (u) end
return webserver
