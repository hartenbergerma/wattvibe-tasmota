import webserver
import json

class WebHandler
	var driver
	var handlers_added
	var poll_count

	def init(driver)
		self.driver          = driver
		self.handlers_added  = false
		self.poll_count      = 0
	end

	def ensure_handlers()
		if self.handlers_added
			return
		end
		webserver.on("/wattvibe",        / -> self.web_page(),   webserver.HTTP_GET)
		webserver.on("/wattvibe/cmd",    / -> self.web_cmd(),    webserver.HTTP_GET)
		webserver.on("/wattvibe/status", / -> self.web_status(), webserver.HTTP_GET)
		webserver.on("/wattvibe/logs",   / -> self.web_logs(),   webserver.HTTP_ANY)
		self.handlers_added = true
	end

	def web_add_main_button()
		self.ensure_handlers()
		webserver.content_send("<p><form action='/wattvibe' method='get'><button>WattVibe Trainer</button></form></p>")
	end

	def web_cmd()
		var log_str = ""
		for k: ["scan","ftp","bri","mac","atype","kind","maxhr","disconnect","connect","mock"]
			if webserver.has_arg(k)
				if size(log_str) > 0  log_str += ","  end
				log_str += k + "=" + webserver.arg(k)
			end
		end
		self.driver.add_log("cmd: " + log_str)
		self.handle_actions()
		webserver.content_open(200, "application/json")
		webserver.content_send("{}")
		webserver.content_close()
	end

	def web_status()
		var body = '{}'
		try
			body = json.dump(self.driver.get_status_map())
		except .. as e, m
			self.driver.add_log("web_status ERR: " + str(e) + ": " + str(m))
		end
		self.poll_count += 1
		if self.poll_count == 1 || self.poll_count % 30 == 0
			self.driver.add_log("status poll #" + str(self.poll_count) + " len=" + str(size(body)) + " st=" + self.driver.status)
		end
		webserver.content_open(200, "application/json")
		webserver.content_send(body)
		webserver.content_close()
	end

	def web_logs()
		var d = self.driver
		if webserver.has_arg("clear")
			d.logs = []
			d.add_log("logs: cleared")
		end
		webserver.content_start("WattVibe Logs")
		webserver.content_send_style(".wv{max-width:900px;margin:auto} .wv .row{display:flex;gap:.5rem;align-items:center;flex-wrap:wrap} pre{white-space:pre-wrap;background:#111;color:#eee;padding:.75rem;border-radius:.35rem}")
		webserver.content_send("<div class='wv'>")
		webserver.content_send("<h2>WattVibe Debug Logs</h2>")
		webserver.content_send("<form method='get' action='/wattvibe/logs'><div class='row'><button type='submit'>Refresh</button><button type='submit' name='clear' value='1'>Clear</button><a href='/wattvibe'>Back</a></div></form>")
		webserver.content_send("<pre>")
		for line: d.logs
			webserver.content_send(webserver.html_escape(line) + "\n")
		end
		webserver.content_send("</pre>")
		webserver.content_send("</div>")
		webserver.content_button(webserver.BUTTON_MAIN)
		webserver.content_stop()
	end

	def handle_actions()
		var d = self.driver
		if webserver.has_arg("scan")
			d.start_scan()
		end
		if webserver.has_arg("ftp")
			d.set_ftp(webserver.arg("ftp"))
		end
		if webserver.has_arg("maxhr")
			d.set_max_hr(webserver.arg("maxhr"))
		end
		if webserver.has_arg("bri")
			d.set_brightness_pct(webserver.arg("bri"))
		end
		if webserver.has_arg("kind") && !webserver.has_arg("mac")
			# kind-only change: reconnect with new characteristic
			d.set_device_kind(int(webserver.arg("kind")))
		end
		if webserver.has_arg("mac")
			var mac   = webserver.arg("mac")
			var atype = nil
			var kind  = nil
			if webserver.has_arg("atype")
				atype = int(webserver.arg("atype"))
			end
			if webserver.has_arg("kind")
				kind = int(webserver.arg("kind"))
			end
			d.select_trainer(mac, atype, kind)
		end
		if webserver.has_arg("disconnect")
			d.disconnect()
		end
		if webserver.has_arg("connect")
			d.enable()
		end
		if webserver.has_arg("mock")
			d.start_mock_cycle()
		end
	end

	def web_page()
		webserver.content_open(200, "text/html")
		webserver.content_send("<!DOCTYPE html><html lang='en'><head><meta charset='utf-8'>")
		webserver.content_send("<meta name='viewport' content='width=device-width,initial-scale=1'>")
		webserver.content_send("<title>WattVibe</title><style>")
		webserver.content_send("*{box-sizing:border-box;margin:0;padding:0}")
		webserver.content_send("body{font:16px/1.4 system-ui,sans-serif;background:#111;color:#eee;padding:1rem;max-width:480px;margin:auto}")
		webserver.content_send("h1{text-align:center;padding:.5rem 0 1rem}")
		webserver.content_send(".c{background:#1e1e1e;border-radius:.5rem;padding:1rem;margin-bottom:.75rem}")
		webserver.content_send(".p{font-size:3.5rem;font-weight:700;text-align:center;line-height:1.1}")
		webserver.content_send(".p small{display:block;font-size:1rem;font-weight:400;opacity:.6;margin-top:.3rem}")
		webserver.content_send(".r{display:flex;gap:.5rem;align-items:center;flex-wrap:wrap;margin-bottom:.5rem}")
		webserver.content_send(".r:last-child{margin:0}")
		webserver.content_send("label{opacity:.7;font-size:.9rem;width:8rem;flex-shrink:0}")
		webserver.content_send("input[type=number],select{background:#333;color:#eee;border:1px solid #555;border-radius:.3rem;padding:.4rem;font-size:1rem;width:7rem}")
		webserver.content_send("select{width:100%}")
		webserver.content_send("button{background:#1fa3ec;color:#fff;border:none;border-radius:.3rem;padding:.5rem .8rem;cursor:pointer;font-size:.9rem;flex:1}")
		webserver.content_send("button:hover{filter:brightness(1.2)}.rd{background:#c0392b}.gn{background:#27ae60}")
		webserver.content_send("</style></head><body>")
		webserver.content_send("<h1>WattVibe</h1>")
		# Main metric display — val/unit updated by JS based on device_kind
		webserver.content_send("<div class='c'><div class='p'><span id='val'>--</span> <span id='unit'>W</span><small id='st'>loading...</small></div></div>")
		# Settings card — FTP row shown for power devices, MaxHR row for HR sensor
		webserver.content_send("<div class='c'>")
		webserver.content_send("<div class='r' id='row-ftp'><label>FTP (W)</label><input id='ftp' type='number' min='50' max='600' onchange='sp(this)' data-p='ftp'></div>")
		webserver.content_send("<div class='r' id='row-maxhr' style='display:none'><label>Max HR (bpm)</label><input id='maxhr' type='number' min='100' max='220' onchange='sp(this)' data-p='maxhr'></div>")
		webserver.content_send("<div class='r'><label>Brightness %</label><input id='bri' type='number' min='0' max='100' onchange='sp(this)' data-p='bri'></div>")
		webserver.content_send("</div>")
		# Device card — kind selector + scan/connect/device picker
		webserver.content_send("<div class='c'>")
		webserver.content_send("<div class='r'><label>Device type</label>")
		webserver.content_send("<select id='kind' onchange='sk()' style='width:auto;flex:1'>")
		webserver.content_send("<option value='0'>Indoor Bike</option>")
		webserver.content_send("<option value='1'>Rower</option>")
		webserver.content_send("<option value='2'>HR Sensor</option>")
		webserver.content_send("</select></div>")
		webserver.content_send("<div class='r'>")
		webserver.content_send("<button onclick='ac(this)' data-p='scan=1'>Scan</button>")
		webserver.content_send("<button class='gn' onclick='ac(this)' data-p='connect=1'>Connect</button>")
		webserver.content_send("<button class='rd' onclick='ac(this)' data-p='disconnect=1'>Disconnect</button>")
		webserver.content_send("<button onclick='ac(this)' data-p='mock=1'>Mock</button>")
		webserver.content_send("</div>")
		webserver.content_send("<select id='devs' onchange='sd(this)'><option value=''>-- scan first --</option></select>")
		webserver.content_send("</div>")
		webserver.content_send("<p style='text-align:center;margin:.5rem 0'><a href='/wattvibe/logs' style='color:#aaa;font-size:.85rem'>Debug logs</a></p>")
		webserver.content_send("<script>")
		webserver.content_send("var dt={},busy=false;function g(id){return document.getElementById(id)}")
		webserver.content_send("function cmd(p){fetch('/wattvibe/cmd?'+p).catch(function(){}).then(poll)}")
		webserver.content_send("function ac(el){cmd(el.dataset.p)}")
		webserver.content_send("function sp(el){cmd(el.dataset.p+'='+el.value)}")
		# sk: kind-only change (reconnects with new characteristic)
		webserver.content_send("function sk(){cmd('kind='+g('kind').value)}")
		# sd: device selection — always include current kind
		webserver.content_send("function sd(s){if(busy)return;var m=s.value;if(m)cmd('mac='+m+'&atype='+(dt[m]||0)+'&kind='+g('kind').value)}")
		webserver.content_send("function poll(){")
		webserver.content_send("fetch('/wattvibe/status?_='+Date.now())")
		webserver.content_send(".then(function(r){return r.json()})")
		webserver.content_send(".then(function(d){")
		# Switch display between watts and BPM based on device_kind
		webserver.content_send("var hr=d.device_kind===2;")
		webserver.content_send("g('val').textContent=hr?d.current_hr:d.power;")
		webserver.content_send("g('unit').textContent=hr?'BPM':'W';")
		webserver.content_send("g('st').textContent=d.status;")
		webserver.content_send("g('row-ftp').style.display=hr?'none':'';")
		webserver.content_send("g('row-maxhr').style.display=hr?'':'none';")
		webserver.content_send("if(!hr&&document.activeElement!==g('ftp'))g('ftp').value=d.ftp;")
		webserver.content_send("if(hr&&document.activeElement!==g('maxhr'))g('maxhr').value=d.max_hr;")
		webserver.content_send("if(document.activeElement!==g('bri'))g('bri').value=Math.round(d.brightness*100/255);")
		webserver.content_send("if(document.activeElement!==g('kind'))g('kind').value=d.device_kind;")
		webserver.content_send("if(d.devices&&d.devices.length){")
		webserver.content_send("var s=g('devs'),cv=s.value;")
		webserver.content_send("busy=true;while(s.firstChild)s.removeChild(s.firstChild);")
		webserver.content_send("var o0=document.createElement('option');o0.value='';o0.textContent='-- select device --';s.appendChild(o0);")
		webserver.content_send("d.devices.forEach(function(v){if(v.name&&v.name.indexOf('Device ')===0)return;")
		webserver.content_send("dt[v.mac]=v.type;var o=document.createElement('option');")
		webserver.content_send("o.value=v.mac;o.textContent=(v.name||v.mac);")
		webserver.content_send("if(v.mac===cv||(cv===''&&v.mac===d.trainer_mac))o.selected=true;s.appendChild(o);});busy=false;}")
		webserver.content_send("}).catch(function(){});}")
		webserver.content_send("setInterval(poll,1000);poll();")
		webserver.content_send("</script></body></html>")
		webserver.content_close()
	end
end
