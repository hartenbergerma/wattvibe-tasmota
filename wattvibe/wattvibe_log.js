// Copyright (C) 2026 Martin Hartenberger
// SPDX-License-Identifier: GPL-3.0-only

// WattVibe log collector, loaded by wattvibe_page.html and wattvibe_logs.html (served as /app/log.js).
// The lamp keeps only its last LOG_LINES (wattvibe.be) log lines. While a WattVibe page is open, new
// lines are copied into this browser's localStorage, where the history survives lamp restarts and
// page reloads. Each browser, and each address of the lamp (wattvibe / its IP), keeps its own history.

// fetch with a 5 s timeout, for both pages; rejects on an HTTP error.
function fx(u) {
  var c = new AbortController(), t = setTimeout(function () { c.abort(); }, 5000);
  return fetch(u, { signal: c.signal }).then(
    function (r) { clearTimeout(t); if (!r.ok) throw 0; return r; },
    function (e) { clearTimeout(t); throw e; });
}

var wvl = (function () {
  var KEY = 'wattvibe_log', MAX = 3000, busy = false;

  function load() {
    try { var s = JSON.parse(localStorage.getItem(KEY)); if (s && s.lines) return s; } catch (e) {}
    return { seq: 0, boot: 0, lines: [] };
  }

  function save(s) {
    if (s.lines.length > MAX) s.lines.splice(0, s.lines.length - MAX);
    for (var i = 0; i < 3; i++) {
      try { localStorage.setItem(KEY, JSON.stringify(s)); return; }
      catch (e) { s.lines.splice(0, Math.ceil(s.lines.length / 4)); }   // storage full: drop the oldest quarter
    }
  }

  function ts(t) {
    var d = new Date(t), p = function (n) { return (n < 10 ? '0' : '') + n; };
    return d.getFullYear() + '-' + p(d.getMonth() + 1) + '-' + p(d.getDate()) + ' ' +
      p(d.getHours()) + ':' + p(d.getMinutes()) + ':' + p(d.getSeconds());
  }

  // boot: the lamp's start time by this browser's clock. A different start time, or fewer lines
  // than already stored, means the lamp restarted.
  function sameBoot(s, boot, seq) { return s.boot && Math.abs(boot - s.boot) < 10000 && seq >= s.seq; }

  // st: an /app/status answer (log_seq, up). Fetches the lamp's new lines if it has any;
  // done(history) is called after new lines were stored.
  function sync(st, done) {
    if (busy || !st || st.log_seq == null || st.up == null) return;
    var s = load(), boot = Date.now() - st.up;
    var same = sameBoot(s, boot, st.log_seq), since = same ? s.seq : 0;
    if (same && st.log_seq == s.seq) return;
    busy = true;
    fx('/app/logtail?since=' + since + '&_=' + Date.now())
      .then(function (r) { return r.json(); })
      .then(function (d) {
        busy = false;
        var s = load(), now = Date.now(), boot = now - d.up;   // read again: another tab may have added lines
        if (!sameBoot(s, boot, d.seq)) {
          if (s.boot) s.lines.push(ts(boot) + '  --- lamp restarted ---');
          s.seq = 0; s.boot = boot;
        }
        if (d.first > s.seq + 1 && (s.seq > 0 || s.lines.length > 0))
          s.lines.push('--- ' + (d.first - s.seq - 1) + ' lines missing (the lamp keeps only its last ' + d.keep + ') ---');
        var added = 0;
        d.lines.forEach(function (l) {
          if (l[0] > s.seq) { s.lines.push(ts(now - (d.up - l[1])) + '  ' + l[2]); s.seq = l[0]; added++; }
        });
        s.boot = boot;
        s.keep = d.keep;
        save(s);
        if (added && done) done(s);
      }, function () { busy = false; });
  }

  // Empties this browser's history and the lamp's log.
  function clear(done) {
    fx('/app/logtail?clear=1&since=999999999&_=' + Date.now())
      .then(function (r) { return r.json(); })
      .then(function (d) {
        save({ seq: d.seq - 1, boot: Date.now() - d.up, keep: d.keep, lines: [] });   // keeps the lamp's "logs: cleared" line
        if (done) done(load());
      }, function () {});
  }

  return { sync: sync, clear: clear, load: load, MAX: MAX };
})();
