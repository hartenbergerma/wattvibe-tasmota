import webserver
import json

class WebHandler
	var driver
	var handlers_added
	var poll_count
	var last_cmd_ms

	def init(driver)
		self.driver          = driver
		self.handlers_added  = false
		self.poll_count      = 0
		self.last_cmd_ms     = 0
	end

	def ensure_handlers()
		if self.handlers_added
			return
		end
		webserver.on("/app",        / -> self.web_page(),   webserver.HTTP_GET)
		webserver.on("/app/cmd",    / -> self.web_cmd(),    webserver.HTTP_GET)
		webserver.on("/app/status", / -> self.web_status(), webserver.HTTP_GET)
		webserver.on("/app/logs",   / -> self.web_logs(),   webserver.HTTP_ANY)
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
		var log_str = ""
		for k: ["scan","ftp","maxhr","pace2k","bri","ct","mac","atype","kind","zones","zcolors","restart"]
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
			var st = self.driver.get_status_map()
			body = json.dump(st)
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
		webserver.content_send_style(".wv{max-width:900px;margin:auto} .wv .row{display:flex;gap:.5rem;align-items:center;flex-wrap:wrap} pre{white-space:pre-wrap;background:#111;color:#eee;padding:.75rem;border-radius:.35rem} .ph{color:#aaa;font-size:.8rem;margin:.75rem 0 .2rem} .pp{opacity:.55}")
		webserver.content_send("<div class='wv'>")
		webserver.content_send("<h2>WattVibe Debug Logs</h2>")
		webserver.content_send("<form method='get' action='/app/logs'><div class='row'><button type='submit'>Refresh</button><button type='submit' name='clear' value='1'>Clear</button><a href='/app'>Back</a></div></form>")
		webserver.content_send("<pre>")
		for line: d.logs
			webserver.content_send(webserver.html_escape(line) + "\n")
		end
		webserver.content_send("</pre></div>")
		webserver.content_button(webserver.BUTTON_MAIN)
		webserver.content_stop()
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
		webserver.content_send("input[type=number]{background:#333;color:#eee;border:1px solid #555;border-radius:.3rem;padding:.4rem;font-size:1rem;width:7rem}")
		webserver.content_send("select{background:#333;color:#eee;border:1px solid #555;border-radius:.3rem;padding:.4rem;font-size:1rem;width:100%}")
		webserver.content_send("button{background:#1fa3ec;color:#fff;border:none;border-radius:.3rem;padding:.5rem .8rem;cursor:pointer;font-size:.9rem;flex:1}")
		webserver.content_send("button:hover{filter:brightness(1.2)}.rd{background:#c0392b}.gn{background:#27ae60}.sm{flex:0 0 auto;background:#555;font-size:.8rem;padding:.35rem .6rem}")
		webserver.content_send(".ze{border-top:1px solid #333;margin-top:.5rem;padding-top:.75rem}.ze label{width:5rem}.ze input{width:5rem}.ze small{opacity:.5;font-size:.8rem}")
		webserver.content_send(".zc{border-top:1px solid #333;margin-top:.5rem;padding-top:.75rem}.zc label{width:6rem;opacity:.7;font-size:.9rem}.zc input[type=color]{width:2.5rem;height:2rem;border:none;background:none;cursor:pointer;flex:0 0 auto;padding:0;border-radius:.25rem}")
		webserver.content_send("input[type=range]{flex:1;accent-color:#1fa3ec;cursor:pointer}")
		webserver.content_send(".info{background:none;border:none;color:#aaa;border-radius:50%;width:1.4rem;height:1.4rem;font-size:.75rem;padding:0;flex:0 0 auto;cursor:pointer;line-height:1.4rem;text-align:center}")
		webserver.content_send("#tip{position:fixed;background:#2a2a2a;color:#eee;border:1px solid #666;border-radius:.4rem;padding:.6rem .8rem;font-size:.85rem;max-width:260px;line-height:1.5;z-index:999;display:none;box-shadow:0 3px 12px rgba(0,0,0,.6)}")
		webserver.content_send("</style></head><body>")
		webserver.content_send("<h1>WattVibe</h1>")
		# Main metric display
		webserver.content_send("<div class='c'><div class='p'><span id='val'>--</span> <span id='unit'>W</span><small id='st'>loading...</small></div></div>")
		# Settings card
		webserver.content_send("<div class='c'>")
		webserver.content_send("<div class='r' id='row-ftp'><label>FTP (W)</label><button class='info' onclick='showTip(this,\"ftp\")'>ⓘ</button><input id='ftp' type='number' min='50' max='600' onchange='sp(this)' data-p='ftp'><button class='sm' onclick='oz(0)'>Zones</button></div>")
		webserver.content_send("<div class='r' id='row-maxhr' style='display:none'><label>Max HR (bpm)</label><button class='info' onclick='showTip(this,\"maxhr\")'>ⓘ</button><input id='maxhr' type='number' min='100' max='220' onchange='sp(this)' data-p='maxhr'><button class='sm' onclick='oz(2)'>Zones</button></div>")
		webserver.content_send("<div class='r' id='row-pace' style='display:none'><label>2k pace (s)</label><button class='info' onclick='showTip(this,\"pace\")'>ⓘ</button><input id='pace2k' type='number' min='60' max='600' onchange='sp(this)' data-p='pace2k'><button class='sm' onclick='oz(1)'>Zones</button></div>")
		# Zone editor (inline in settings card)
		webserver.content_send("<div class='ze' id='ze' style='display:none'>")
		webserver.content_send("<div class='r'><strong id='ze-title'>Adjust Zones</strong></div>")
		webserver.content_send("<div class='r'><label id='zl1'></label><input id='zt1' type='number' min='1' max='999'><span style='opacity:.7;font-size:.9rem'>%</span></div>")
		webserver.content_send("<div class='r'><label id='zl2'></label><input id='zt2' type='number' min='1' max='999'><span style='opacity:.7;font-size:.9rem'>%</span></div>")
		webserver.content_send("<div class='r'><label id='zl3'></label><input id='zt3' type='number' min='1' max='999'><span style='opacity:.7;font-size:.9rem'>%</span></div>")
		webserver.content_send("<div class='r'><label id='zl4'></label><input id='zt4' type='number' min='1' max='999'><span style='opacity:.7;font-size:.9rem'>%</span></div>")
		webserver.content_send("<div class='r'><label id='zl5'></label><input id='zt5' type='number' min='1' max='999'><span style='opacity:.7;font-size:.9rem'>%</span></div>")
		webserver.content_send("<div class='r'><button class='gn' onclick='saveZones()'>Save</button><button class='sm' onclick='resetZones()'>Reset</button><button class='rd' onclick='g(\"ze\").style.display=\"none\"'>Cancel</button></div>")
		webserver.content_send("</div>")
		webserver.content_send("</div>")
		# Brightness card
		webserver.content_send("<div class='c'>")
		webserver.content_send("<div class='r'><label>Brightness</label><button class='info' onclick='showTip(this,\"bri\")'>ⓘ</button><input id='bri' type='range' min='0' max='100' oninput='briLock=Date.now()+3000;g(\"bri-val\").textContent=this.value+\"%\"' onchange='sbri(this.value)'><span id='bri-val' style='width:3rem;text-align:right;opacity:.7;font-size:.9rem'>--%</span><button class='sm' onclick='ozc()'>Zone Colors</button></div>")
		webserver.content_send("<div class='r'><label>Color Temp</label><button class='info' onclick='showTip(this,\"ct\")'>ⓘ</button><input id='ct' type='range' min='153' max='500' oninput='ctLock=Date.now()+3000;g(\"ct-val\").textContent=k2(this.value)' onchange='sct(this.value)'><span id='ct-val' style='width:3.5rem;text-align:right;opacity:.7;font-size:.9rem'>--</span></div>")
		# Zone color editor (inline in brightness card)
		webserver.content_send("<div class='zc' id='zc' style='display:none'>")
		webserver.content_send("<div class='r'><strong>Zone Colors</strong></div>")
		for i: 0..5
			webserver.content_send("<div class='r'><label id='zcn" + str(i) + "'></label><input id='zci" + str(i) + "' type='color'></div>")
		end
		webserver.content_send("<div class='r'><button class='gn' onclick='saveColors()'>Save</button><button class='sm' onclick='resetColors()'>Reset</button><button class='rd' onclick='g(\"zc\").style.display=\"none\"'>Cancel</button></div>")
		webserver.content_send("</div>")
		webserver.content_send("</div>")
		# Device card
		webserver.content_send("<div class='c'>")
		webserver.content_send("<div class='r'><strong style='flex:1'>Connection</strong><button class='info' onclick='showTip(this,\"dev\")'>ⓘ</button></div>")
		webserver.content_send("<div class='r'>")
		webserver.content_send("<button onclick='ac(this)' data-p='scan=1'>Scan</button>")
		webserver.content_send("<button id='btn-restart' class='gn' data-p='restart=1' style='display:none' onclick=\"var b=this;b.disabled=true;b.style.background='#888';b.textContent='Restarting…';cmd(b.dataset.p)\">Restart &amp; Connect</button>")
		webserver.content_send("</div>")
		webserver.content_send("<select id='devs' onchange='sd(this)'><option value=''>-- scan first --</option></select>")
		webserver.content_send("</div>")
		webserver.content_send("<p style='text-align:center;margin:.5rem 0'><a href='/app/logs' style='color:#aaa;font-size:.85rem'>Debug logs</a></p>")
		webserver.content_send("<div id='tip'></div>")
		webserver.content_send("<script>")
		webserver.content_send("var dt={},busy=false,zeKind=0,lastSt={},briLock=0,ctLock=0;")
		webserver.content_send("function g(id){return document.getElementById(id)}")
		webserver.content_send("var TIPS={")
		webserver.content_send("ftp:'FTP (Functional Threshold Power) is the highest power output you can sustain for ~1 hour.<br><br>It is used to calculate your power training zones.<br><br>Tap <b>Zones</b> to customize the zone thresholds.',")
		webserver.content_send("maxhr:'Maximum Heart Rate is the highest heart rate you can safely reach during exercise.<br><br>It is used to calculate your heart rate training zones.<br><br>Tap <b>Zones</b> to customize the zone thresholds.',")
		webserver.content_send("pace:'Your target 2000m rowing pace in seconds (e.g. 420 = 7:00/500m).<br><br>It is used to calculate your pace-based training zones.<br><br>Tap <b>Zones</b> to customize the zone thresholds.',")
		webserver.content_send("bri:'Controls the overall brightness of the LED indicator.<br><br>While a device is connected, each zone color is automatically balanced to the same perceived brightness, so changing zones never looks brighter or dimmer.',")
		webserver.content_send("ct:'Sets the white color temperature of the default light.<br><br>This is only shown when <b>no device is connected</b> &mdash; on boot and after a device disconnects. It has no effect while a device is connected.',")
		webserver.content_send("dev:'<b>How to connect a new device:</b><br>1. Click </b>Scan</b><br>2. Select your device from the list<br>3. Click </b>Restart & Connect</b><br>The device will reconnect automatically whenever possible.<br><br>To connect a different device, scan again.'};")
		webserver.content_send("var tipEl=g('tip');")
		webserver.content_send("function showTip(el,k){tipEl.innerHTML=TIPS[k];tipEl.style.display='block';var r=el.getBoundingClientRect(),tw=tipEl.offsetWidth,th=tipEl.offsetHeight;var x=Math.min(r.left,window.innerWidth-tw-8);var y=r.bottom+6;if(y+th>window.innerHeight)y=r.top-th-6;tipEl.style.left=Math.max(8,x)+'px';tipEl.style.top=y+'px';}")
		webserver.content_send("document.addEventListener('click',function(e){if(!tipEl.contains(e.target)&&!e.target.classList.contains('info'))tipEl.style.display='none';});")
		webserver.content_send("function cmd(p){fetch('/app/cmd?'+p).catch(function(){}).then(function(){briLock=0;poll()})}")
		webserver.content_send("function sbri(v){briLock=Date.now()+3000;fetch('/app/cmd?bri='+v).catch(function(){}).then(function(){briLock=0;poll()})}")
		webserver.content_send("function sct(v){ctLock=Date.now()+3000;fetch('/app/cmd?ct='+v).catch(function(){}).then(function(){ctLock=0;poll()})}")
		webserver.content_send("function k2(m){return Math.round(1000000/m/100)*100+'K'}")
		webserver.content_send("function ac(el){cmd(el.dataset.p)}")
		webserver.content_send("function sp(el){cmd(el.dataset.p+'='+el.value)}")
		webserver.content_send("function sd(s){if(busy||lastSt.connected||lastSt.connecting||lastSt.scan_active)return;var m=s.value;if(m)cmd('mac='+m+'&atype='+(dt[m]||0));}")
		webserver.content_send("function fmtPace(s){if(s<=0)return'--';return Math.floor(s/60)+':'+(s%60<10?'0':'')+(s%60)}")
		# Zone names per kind for editor labels
		webserver.content_send("var ZN=[['Recovery','Endurance','Tempo','Threshold','VO2 Max','Max'],['Recovery','Endurance','Tempo','Threshold','VO2 Max','Max'],['Rest','Aerobic','Aerobic+','Threshold','VO2 Max','Max']];")
		webserver.content_send("function oz(k){")
		webserver.content_send("zeKind=k;")
		webserver.content_send("var zt=['zones_pwr','zones_pace','zones_hr'];")  # indexed by kind
		webserver.content_send("var zones=lastSt[zt[k]]||[];")
		webserver.content_send("var n=ZN[k];")
		webserver.content_send("for(var i=1;i<=5;i++){g('zt'+i).value=zones[i-1]?Math.round(zones[i-1]*100):0;g('zl'+i).textContent=n[i-1];}")
		webserver.content_send("g('ze-title').textContent='Zone upper thresholds: '+['Indoor Bike','Rower','HR Sensor'][k];")
		webserver.content_send("g('ze').style.display='';}")
		webserver.content_send("function saveZones(){var t=[];for(var i=1;i<=5;i++)t.push(g('zt'+i).value);cmd('zones='+zeKind+':'+t.join(','));g('ze').style.display='none';}")
		webserver.content_send("var DEFS=[[60,76,90,105,118],[75,85,95,100,110],[50,60,70,80,90]];")
		webserver.content_send("function resetZones(){var d=DEFS[zeKind];for(var i=1;i<=5;i++)g('zt'+i).value=d[i-1];}")
		webserver.content_send("function hsvToHex(h,s){if(s===0)return'#ffffff';var h1=h/60,s1=s/255,i=Math.floor(h1),f=h1-i,p=1-s1,q=1-s1*f,t=1-s1*(1-f),r,gv,b;switch(i%6){case 0:r=1;gv=t;b=p;break;case 1:r=q;gv=1;b=p;break;case 2:r=p;gv=1;b=t;break;case 3:r=p;gv=q;b=1;break;case 4:r=t;gv=p;b=1;break;default:r=1;gv=p;b=q;}return'#'+[r,gv,b].map(function(x){return('0'+Math.round(x*255).toString(16)).slice(-2)}).join('');}")
		webserver.content_send("function hexToHsv(hex){var r=parseInt(hex.slice(1,3),16)/255,gv=parseInt(hex.slice(3,5),16)/255,b=parseInt(hex.slice(5,7),16)/255,mx=Math.max(r,gv,b),mn=Math.min(r,gv,b),h=0,s=0;if(mx>mn){var d=mx-mn;s=d/mx;if(mx===r)h=(gv-b)/d+(gv<b?6:0);else if(mx===gv)h=(b-r)/d+2;else h=(r-gv)/d+4;h/=6;}return{h:Math.round(h*360),s:Math.round(s*255)};}")
		webserver.content_send("var DC=[[0,0],[210,255],[120,255],[54,255],[28,255],[0,255]];")
		webserver.content_send("function ozc(){var zc=lastSt.zone_colors||DC;var k=lastSt.device_kind||0;for(var i=0;i<6;i++){g('zcn'+i).textContent=ZN[k][i];g('zci'+i).value=hsvToHex(zc[i][0],zc[i][1]);}g('zc').style.display='';}")
		webserver.content_send("function saveColors(){var p=[];for(var i=0;i<6;i++){var v=hexToHsv(g('zci'+i).value);p.push(v.h,v.s);}cmd('zcolors='+p.join(','));g('zc').style.display='none';}")
		webserver.content_send("function resetColors(){var k=lastSt.device_kind||0;for(var i=0;i<6;i++){g('zcn'+i).textContent=ZN[k][i];g('zci'+i).value=hsvToHex(DC[i][0],DC[i][1]);}}")
		webserver.content_send("function poll(){")
		webserver.content_send("fetch('/app/status?_='+Date.now())")
		webserver.content_send(".then(function(r){return r.json()})")
		webserver.content_send(".then(function(d){")
		webserver.content_send("lastSt=d;g('devs').disabled=!!(d.scan_active||d.connected||d.connecting);")
		webserver.content_send("var k=d.device_kind,hr=k===2,row=k===1;")
		webserver.content_send("g('val').textContent=hr?d.current_hr:(row?fmtPace(d.current_pace):d.power);")
		webserver.content_send("g('unit').textContent=hr?'BPM':(row?'/500m':'W');")
		webserver.content_send("g('st').textContent=d.status;")
		webserver.content_send("g('row-ftp').style.display=(!hr&&!row)?'':'none';")
		webserver.content_send("g('row-maxhr').style.display=hr?'':'none';")
		webserver.content_send("g('row-pace').style.display=row?'':'none';")
		webserver.content_send("if(!hr&&!row&&document.activeElement!==g('ftp'))g('ftp').value=d.ftp;")
		webserver.content_send("if(hr&&document.activeElement!==g('maxhr'))g('maxhr').value=d.max_hr;")
		webserver.content_send("if(row&&document.activeElement!==g('pace2k'))g('pace2k').value=d.pace_2k;")
		webserver.content_send("if(Date.now()>briLock){var bv=d.brightness;g('bri').value=bv;g('bri-val').textContent=bv+'%';}")
		webserver.content_send("if(Date.now()>ctLock){g('ct').value=d.default_ct;g('ct-val').textContent=k2(d.default_ct);}")
		webserver.content_send("if(d.scan_active&&(!d.devices||!d.devices.length)){var s=g('devs');while(s.firstChild)s.removeChild(s.firstChild);var o0=document.createElement('option');o0.value='';o0.textContent='Scanning…';s.appendChild(o0);}")
		webserver.content_send("else if(d.devices&&d.devices.length){")
		webserver.content_send("busy=true;var s=g('devs'),cv=s.value;")
		webserver.content_send("while(s.firstChild)s.removeChild(s.firstChild);")
		webserver.content_send("var o0=document.createElement('option');o0.value='';o0.textContent='-- select device --';s.appendChild(o0);")
		webserver.content_send("var KN=['Bike','Rower','HR'];")
		webserver.content_send("d.devices.forEach(function(v){if(v.name&&v.name.indexOf('Device ')===0)return;")
		webserver.content_send("dt[v.mac]=v.type;var o=document.createElement('option');")
		webserver.content_send("var lbl=v.name||v.mac;")
		webserver.content_send("if(v.kind!=null&&v.kind>=0)lbl+=' ('+KN[v.kind]+')';")
		webserver.content_send("else if(v.kind===-2){lbl+=' (!) unsupported';o.disabled=true;o.style.opacity='0.4';}")
		webserver.content_send("o.value=v.mac;o.textContent=lbl;")
		webserver.content_send("if(v.mac===cv||(cv===''&&v.mac===d.trainer_mac))o.selected=true;s.appendChild(o);});busy=false;}")
		webserver.content_send("var cr=d.state==='disconnected'&&d.trainer_mac&&d.trainer_mac.length===12;g('btn-restart').style.display=cr?'':'none';")
		webserver.content_send("}).catch(function(){});}")
		webserver.content_send("setInterval(poll,2000);poll();")
		webserver.content_send("</script></body></html>")
		webserver.content_close()
	end
end
