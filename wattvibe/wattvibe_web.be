# Copyright (C) 2026 Martin Hartenberger
# SPDX-License-Identifier: GPL-3.0-only

import webserver
import json
import string

class WebHandler
	static PAGE_FILE  = "/wattvibe_page.html"
	static LOGS_FILE  = "/wattvibe_logs.html"
	static LOGJS_FILE = "/wattvibe_log.js"
	var driver
	var handlers_added
	var last_cmd_ms

	def init(driver)
		self.driver          = driver
		self.handlers_added  = false
		self.last_cmd_ms     = 0
	end

	def ensure_handlers()
		if self.handlers_added
			return
		end
		webserver.on("/app",         / -> self.send_file(self.PAGE_FILE, "text/html"),               webserver.HTTP_GET)
		webserver.on("/app/cmd",     / -> self.web_cmd(),                                            webserver.HTTP_GET)
		webserver.on("/app/status",  / -> self.web_status(),                                         webserver.HTTP_GET)
		webserver.on("/app/defaults", / -> self.web_defaults(),                                      webserver.HTTP_GET)
		webserver.on("/app/logs",    / -> self.send_file(self.LOGS_FILE, "text/html"),               webserver.HTTP_GET)
		webserver.on("/app/log.js",  / -> self.send_file(self.LOGJS_FILE, "application/javascript"), webserver.HTTP_GET)
		webserver.on("/app/logtail", / -> self.web_logtail(),                                        webserver.HTTP_GET)
		# Tasmota's menu: / opens the WattVibe page unless it is called with tasmota=1 (xdrv_01_9_webserver.ino)
		webserver.on("/tasmota",     / -> webserver.redirect("/?tasmota=1"),                         webserver.HTTP_GET)
		self.handlers_added = true
	end

	def web_add_main_button()
		self.ensure_handlers()
		webserver.content_send("<p><form action='/app' method='get'><button>WattVibe Trainer</button></form></p>")
	end

	def web_cmd()
		# Rate-limit BLE-affecting commands: rapid double-clicks send two BLE.run() calls
		# before the first callback fires, leaving NimBLE in a bad state.
		var now = tasmota.millis()
		var is_ble_cmd = webserver.has_arg("scan") || webserver.has_arg("connect") || webserver.has_arg("disconnect") || webserver.has_arg("mac")
		if is_ble_cmd && now - self.last_cmd_ms < 1000
			self.driver.add_log("cmd: rate-limited (BLE op too soon)")
			webserver.content_open(200, "application/json")
			webserver.content_send("{\"busy\":true}")
			webserver.content_close()
			return
		end
		if is_ble_cmd  self.last_cmd_ms = now  end
		# No log line here: each setting logs its own change (old -> new) in the driver.
		self.handle_actions()
		webserver.content_open(200, "application/json")
		webserver.content_send("{}")
		webserver.content_close()
	end

	def web_status()
		var body = '{}'
		try
			var st = self.driver.get_status_map()
			body = json.dump(st)
		except .. as e, m
			self.driver.add_log("web_status ERR: " + str(e) + ": " + str(m))
		end
		webserver.content_open(200, "application/json")
		webserver.content_send(body)
		webserver.content_close()
	end

	# Defaults, zone names and input limits (WattVibeDriver.get_defaults_map). The page fetches them
	# once, not with every status poll.
	def web_defaults()
		webserver.content_open(200, "application/json")
		webserver.content_send(json.dump(self.driver.get_defaults_map()))
		webserver.content_close()
	end

	# Log lines numbered above `since`, as {"seq":last,"up":millis,"first":oldest kept,"keep":LOG_LINES,
	# "lines":[[n,millis,text],...]}. `clear` empties the lamp's log first. Sent line by line, so no
	# large reply string is built.
	def web_logtail()
		var d = self.driver
		if webserver.has_arg("clear")  d.clear_logs()  end
		var since = webserver.has_arg("since") ? int(webserver.arg("since")) : 0
		var n = size(d.logs)
		var first = d.log_seq - n + 1
		webserver.content_open(200, "application/json")
		webserver.content_send('{"seq":' + str(d.log_seq) + ',"up":' + str(tasmota.millis()) + ',"first":' + str(first) + ',"keep":' + str(d.LOG_LINES) + ',"lines":[')
		var sep = ""
		var i = 0
		while i < n
			if first + i > since
				webserver.content_send(sep + "[" + str(first + i) + "," + str(d.log_ms[i]) + "," + json.dump(d.logs[i]) + "]")
				sep = ","
			end
			i += 1
		end
		webserver.content_send("]}")
		webserver.content_close()
	end

	def handle_actions()
		var d = self.driver
		if webserver.has_arg("scan")       d.start_scan()                               end
		if webserver.has_arg("ftp")        d.set_ftp(webserver.arg("ftp"))              end
		if webserver.has_arg("maxhr")      d.set_max_hr(webserver.arg("maxhr"))         end
		if webserver.has_arg("pace2k")     d.set_pace_2k(webserver.arg("pace2k"))       end
		if webserver.has_arg("bri")        d.set_brightness(webserver.arg("bri"))       end
		if webserver.has_arg("ct")         d.set_ct(webserver.arg("ct"))                end
		if webserver.has_arg("eq")         d.set_equalize(webserver.arg("eq"))          end
		if webserver.has_arg("restart")    d.do_restart()                              end
		if webserver.has_arg("kind") && !webserver.has_arg("mac")
			d.set_device_kind(int(webserver.arg("kind")))
		end
		if webserver.has_arg("mac")
			var mac   = webserver.arg("mac")
			var atype = nil
			var kind  = nil
			if webserver.has_arg("atype")  atype = int(webserver.arg("atype"))  end
			if webserver.has_arg("kind")   kind  = int(webserver.arg("kind"))   end
			d.select_trainer(mac, atype, kind)
		end
		if webserver.has_arg("zones")
			# "<kind>:t1,t2,t3,t4,t5" (thresholds_from_str)
			var parts = string.split(webserver.arg("zones"), ":")
			var t = (size(parts) == 2) ? d.thresholds_from_str(parts[1]) : nil
			if t != nil  d.set_zone_thresholds(int(parts[0]), t)  end
		end
		if webserver.has_arg("zcolors")
			var c = d.colors_from_str(webserver.arg("zcolors"))
			if c != nil  d.set_zone_colors(c)  end
		end
		if webserver.has_arg("preview")
			# Cycles once through the colors for evaluation; peq=1|0: equal brightness for it
			var c = d.colors_from_str(webserver.arg("preview"))
			var eq = webserver.has_arg("peq") ? int(webserver.arg("peq")) != 0 : nil
			if c != nil  d.start_preview(c, eq)  end
		end
	end

	# Pages and scripts are static files, streamed from flash in 1 kB pieces, so their text never
	# sits in Berry's memory (as string constants it would, permanently).
	def send_file(path, mime)
		var f
		try
			f = open(path, "r")
		except .. as e, m
			self.driver.add_log("send_file: cannot open " + path + ": " + str(m))
			webserver.content_open(500, "text/plain")
			webserver.content_send("WattVibe: " + path + " is missing. Run deploy.sh.")
			webserver.content_close()
			return
		end
		webserver.content_open(200, mime)
		try
			while true
				var chunk = f.read(1024)
				if size(chunk) == 0  break  end
				webserver.content_send(chunk)
			end
		except .. as e, m
			self.driver.add_log("send_file: read error " + path + ": " + str(e) + ": " + str(m))
		end
		f.close()
		webserver.content_close()
	end
end
