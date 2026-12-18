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
			# format: "kind:t1,t2,t3,t4,t5"  where t1-t5 are integers (percentages)
			var v = webserver.arg("zones")
			var parts = string.split(v, ":")
			if size(parts) == 2
				var kind  = int(parts[0])
				var tparts = string.split(parts[1], ",")
				if size(tparts) == 5
					var t = []
					for p: tparts  t.push(int(p))  end
					d.set_zone_thresholds(kind, t)
				end
			end
		end
		if webserver.has_arg("zcolors")
			# format: "h0,s0,h1,s1,h2,s2,h3,s3,h4,s4,h5,s5"
			var parts = string.split(webserver.arg("zcolors"), ",")
			if size(parts) == 12
				var pairs = []
				for i: 0..5  pairs.push([int(parts[i*2]), int(parts[i*2+1])])  end
				d.set_zone_colors(pairs)
			end
		end
		if webserver.has_arg("preview")
			# Same format as zcolors; cycles once through the colors for evaluation
			var parts = string.split(webserver.arg("preview"), ",")
			if size(parts) == 12
				var pairs = []
				for i: 0..5  pairs.push([int(parts[i*2]), int(parts[i*2+1])])  end
				d.start_preview(pairs)
			end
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
