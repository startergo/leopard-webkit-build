// prelude-adp.js — webprobe prelude for the developer.apple.com player (apple-dev-player task).
// Injected at document start into every frame (page world) via WEBPROBE_PRELUDE.
// 1) Same MediaSource/XHR/fetch/Worker/console hooks as tools/webprobe/prelude-mse-trace.js (no play()).
// 2) Worker tracing: the hls.js fork builds its transmux worker from a Blob. We wrap URL.createObjectURL so that a
//    Blob whose type is text/javascript gets a TRACER PREFIX (runs first inside the worker), and we own a
//    'message' listener added BEFORE the page's so we can see/log every RPC message in both directions.
//    Tracer (in worker): posts {__probe:"worker-start", feat:{...}} , wraps self.postMessage to log Result/error,
//    hooks error + unhandledrejection, and reports the top-level script's completion/exception.
// 3) Feature tests on the main thread; XHR of the page URL to read back the Content-Security-Policy header.
// 4) window.__out = JSON at 30 s: {errs, mse (log, max 400), feat, csp, ms, v, workers}.
(function () {
  var log = (window.__mse = window.__mse || []);
  function L(m) { if (log.length < 400) log.push(String(m).slice(0, 300)); }
  window.__probeWorkers = [];
  var T0 = Date.now();
  function ts() { return ((Date.now() - T0) / 1000).toFixed(2); }
  L("prelude " + document.location.host);

  // ---- worker-side tracer source (string; runs as the first statement of the blob worker) ----
  var tracer = [
    "(function(){ var out=[];",
    "function send(o){ try { self.postMessage({__probe:o}); } catch(e) {} }",
    "try {",
    "function feat(){ var f={}; function t(k,v){ try { f[k]=typeof v==='function'?('function:'+v.name):String(v); } catch(e){ f[k]='ERR '+e; } }",
    " t('TextDecoder', typeof TextDecoder); t('TextEncoder', typeof TextEncoder); t('ArrayBuffer.isView', typeof ArrayBuffer.isView);",
    " t('DataView', typeof DataView); t('Uint8Array', typeof Uint8Array); t('performance.now', typeof (self.performance&&self.performance.now));",
    " t('URL.createObjectURL', typeof (self.URL&&self.URL.createObjectURL)); t('console', typeof self.console); t('console.log', typeof (self.console&&self.console.log));",
    " t('importScripts', typeof importScripts); t('fetch', typeof fetch); t('XMLHttpRequest', typeof XMLHttpRequest); t('WebSocket', typeof WebSocket);",
    " t('crypto', typeof self.crypto); t('crypto.subtle', typeof (self.crypto&&self.crypto.subtle)); t('indexedDB', typeof self.indexedDB); t('setTimeout', typeof setTimeout);",
    " t('Promise', typeof Promise); t('Proxy', typeof Proxy); t('WeakMap', typeof WeakMap); t('Map', typeof Map); t('Symbol', typeof Symbol);",
    " t('self.constructor.name', self.constructor && self.constructor.name); t('WorkerGlobalScope in self', ('WorkerGlobalScope' in self)); t('location.href', self.location && self.location.href);",
    " t('origin', self.origin); t('navigator.userAgent', self.navigator && self.navigator.userAgent);",
    " t('queueMicrotask', typeof self.queueMicrotask); t('structuredClone', typeof self.structuredClone); t('WebAssembly', typeof self.WebAssembly);",
    " t('Array.prototype.at', typeof Array.prototype.at); t('Object.hasOwn', typeof Object.hasOwn); t('Promise.withResolvers', typeof (self.Promise&&Promise.withResolvers));",
    " t('setImmediate', typeof self.setImmediate); t('requestAnimationFrame', typeof self.requestAnimationFrame); t('WebGLRenderingContext', typeof self.WebGLRenderingContext);",
    " try { new TextDecoder('utf8'); f.TextDecoderCtor='ok'; } catch(e) { f.TextDecoderCtor='THROW '+e; }",
    " try { new DataView(new ArrayBuffer(8)); f.DataViewCtor='ok'; } catch(e) { f.DataViewCtor='THROW '+e; }",
    " return f; }",
    "function syn(k, src){ try { new Function(src); return 'ok'; } catch(e) { return 'SYNTAX '+(e&&e.name)+' '+String(e&&e.message).slice(0,60); } }",
    "function synall(){ var s={}; s.classField=syn('classField','class A{ x=1; }'); s.staticBlock=syn('staticBlock','class A{ static { 1; } }'); s.privateIn=syn('privateIn','class A{ #x; static has(o){ return #x in o; } }');",
    " s.logicalAssign=syn('logicalAssign','var a=1,b=null; a??=2; b||=3; b&&=4;'); s.optChain=syn('optChain','var a={b:{c:1}}; a?.b?.[\"c\"]?.();'); s.nullish=syn('nullish','(null??1)');",
    " s.regexD=syn('regexD','/a/d'); s.regexV=syn('regexV','/a/v'); s.asyncIter=syn('asyncIter','for await (var x of []) {}'); s.generator=syn('generator','function* g(){ yield 1; }');",
    " s.objSpread=syn('objSpread','var a={...{b:1}}'); s.bigint=syn('bigint','1n'); s.asyncArrow=syn('asyncArrow','async ()=>1'); s.template=syn('template','`a${1}b`');",
    " s.restDestructure=syn('restDestructure','var {a,...r}={a:1,b:2};'); s.arrowThis=syn('arrowThis','var a=()=>this'); s.exponent=syn('exponent','2**3');",
    " s.getLabel=syn('getLabel','(function(){ L: for(;;) break L; })'); s.asyncGenerator=syn('asyncGenerator','async function* g(){}'); s.optionalCatch=syn('optionalCatch','try{}catch{}');",
    " s.catchParam=syn('catchParam','try{}catch(e){}'); s.regexNamed=syn('regexNamed','/(?<a>x)/'); s.unicodeProp=syn('unicodeProp','/\\\\p{L}/u');",
    " return s; }",
    "self.addEventListener('message', function(e){ var d=e.data; if(d&&d.__probe) return; var s; try { s=JSON.stringify(d, function(k,v){ if(v instanceof ArrayBuffer) return '[ArrayBuffer '+v.byteLength+']'; if(ArrayBuffer.isView&&ArrayBuffer.isView(v)) return '['+(v.constructor&&v.constructor.name)+' '+v.length+']'; return v; }); } catch(err){ s='(unserializable)'; } if(out.length<200) out.push('recv '+String(s).slice(0,200)); }, true);",
    "self.addEventListener('error', function(e){ out.push('ERR '+(e.message||'')+' @'+(e.filename||'').slice(0,60)+':'+e.lineno+':'+e.colno); send({k:'error', m:e.message, f:e.filename, l:e.lineno, c:e.colno}); });",
    "self.addEventListener('unhandledrejection', function(e){ var r=e.reason; out.push('REJ '+(r&&(r.message||r))); send({k:'rejection', m:String(r&&(r.message||r)).slice(0,200)}); });",
    "try { if(self.console){ ['error','warn'].forEach(function(k){ var o=self.console[k]; if(o) self.console[k]=function(){ out.push('console.'+k+' '+[].slice.call(arguments).join(' ').slice(0,200)); send({k:'console', lvl:k, m:[].slice.call(arguments).join(' ').slice(0,200)}); }; }); } } catch(e) {}",
    "var pm=self.postMessage; self.postMessage=function(m){ try { if(m&&m.__probe) return pm.apply(this,arguments); var s=JSON.stringify({type:m&&m.type, id:m&&m.id, command:m&&m.command, resultKeys:(m&&m.result&&typeof m.result==='object')?Object.keys(m.result).slice(0,12):undefined, error:(m&&(m.error===undefined||m.error===null))?undefined:String(m.error).slice(0,300)}); if(out.length<200) out.push('sent '+s.slice(0,300)); } catch(e){ out.push('sent (unserializable)'); } return pm.apply(this, arguments); };",
    "var fs = feat(); try { fs._syn = synall(); } catch(e) { fs._syn = { ERR: String(e) }; } send({k:'start', feat:fs});",
    "self.__probeOut=out;",
    "function done(){ try { var m = self.module; return !!(m && m.exports && typeof m.exports === 'object' && Object.keys(m.exports).length > 0); } catch (e) { return 'err:' + e; } }",
    "function flush(){ send({k:'out', t: Date.now(), done: done(), out: out.slice(0, 60)}); out.length = 0; }",
    "setTimeout(flush, 1500); setTimeout(flush, 6000); setTimeout(flush, 15000); setTimeout(flush, 28000);",
    "} catch(e) { try { send({k:'tracer-throw', m:String(e && (e.message || e))}); } catch(_) {} }",
    "})();"
  ].join("\n");

  var realCreateObjectURL = URL.createObjectURL;
  URL.createObjectURL = function (obj) {
    try {
      if (obj && typeof obj === "object" && obj.constructor && obj.constructor.name === "Blob" && /javascript|ecmascript/.test(obj.type || "")) {
        var tagged = new Blob(["/*probe*/\n" + tracer + "\n/*probe-end*/\n", obj], { type: obj.type });
        var u = realCreateObjectURL.call(URL, tagged);
        L(ts() + " createObjectURL(blob-js " + obj.size + "B) -> tagged " + u.slice(-14));
        return u;
      }
    } catch (e) { L("createObjectURL-tag-fail " + e); }
    var r = realCreateObjectURL.apply(URL, arguments);
    L(ts() + " createObjectURL " + (obj && obj.constructor && obj.constructor.name) + " " + r.slice(-14));
    return r;
  };
  var realRevoke = URL.revokeObjectURL;
  URL.revokeObjectURL = function (u) { L(ts() + " revokeObjectURL " + String(u).slice(-14)); return realRevoke.apply(URL, arguments); };

  var RW = window.Worker;
  window.__workerCount = 0;
  if (RW) {
    var W = function Worker(u) {
      var w;
      try { w = new RW(u); } catch (e) { L(ts() + " worker-ctor THROW " + e); throw e; }
      var id = ++window.__workerCount;
      L(ts() + " worker#" + id + " " + String(u).slice(0, 40) + "..." + String(u).slice(-14));
      var rec = { id: id, msgs: [], probe: [], lastInvoke: null, results: 0, errors: [], w: w };
      window.__probeWorkers.push(rec);
      w.__probeRec = rec;
      // own listener first (added before any page listener): probe messages + log of every Result
      w.addEventListener("message", function (e) {
        var d = e.data;
        if (d && d.__probe) {
          var p = d.__probe;
          rec.probe.push(JSON.stringify(p).slice(0, p.k === "start" ? 3000 : 700));
          if (p.k === "out" && p.out) { p.out.forEach(function (m) { if (rec.msgs.length < 120) rec.msgs.push(ts() + " w:" + String(m).slice(0, 220)); }); }
          if (p.k === "error" || p.k === "rejection" || p.k === "tracer-throw") rec.errors.push(p.k + " " + p.m + " @" + (p.f || "").slice(-30) + ":" + p.l);
          return;
        }
        var s;
        try { s = JSON.stringify({ type: d && d.type, id: d && d.id, command: d && d.command, error: d && d.error != null ? String(d.error).slice(0, 200) : undefined, rkeys: d && d.result && typeof d.result === "object" ? Object.keys(d.result).slice(0, 8) : undefined }); } catch (x) { s = "(unserializable)"; }
        if (d && (d.type === "Result" || d.type === 1)) rec.results++;
        if (rec.msgs.length < 60) rec.msgs.push(ts() + " <- " + s.slice(0, 200));
      });
      w.addEventListener("error", function (e) { var loadFail = (e instanceof Event) && !(e.message || e.filename || e.lineno); rec.errors.push((loadFail ? "worker-load-failed (plain Event: script fetch/CSP/MIME failed, no console message by design)" : "worker-error") + " " + (e.message || "") + " @" + (e.filename || "").slice(-30) + ":" + e.lineno); L(ts() + " worker#" + id + " " + (loadFail ? "LOAD-FAILED" : "error") + " " + (e.message || "")); });
      return w;
    };
    W.prototype = RW.prototype;
    W.__real = RW;
    window.Worker = W;
    var rpm = RW.prototype.postMessage;
    RW.prototype.postMessage = function (m) {
      var rec = this.__probeRec;
      var s;
      try { s = JSON.stringify({ type: m && m.type, id: m && m.id, command: m && m.command, args: m && m.args ? m.args.map(function (a) { return a instanceof ArrayBuffer ? "[AB " + a.byteLength + "]" : (ArrayBuffer.isView(a) ? "[" + (a.constructor && a.constructor.name) + " " + a.length + "]" : (typeof a === "string" ? a.slice(0, 40) : (typeof a === "object" && a ? "obj" : String(a)))); }) : undefined }); } catch (x) { s = "(unserializable)"; }
      if (rec) { rec.lastInvoke = (m && m.command) || rec.lastInvoke; if (rec.msgs.length < 60) rec.msgs.push(ts() + " -> " + s.slice(0, 200)); }
      L(ts() + " wpost " + (m && m.command) + " xfers=" + (arguments.length > 1 && arguments[1] ? arguments[1].length : 0));
      return rpm.apply(this, arguments);
    };
  }

  // ---- generic hooks (from prelude-mse-trace.js) ----
  // ---- Apple hls.js fork logger: with debug:false the pino logger level is "silent" (levelVal=Infinity), so EVERY
  // logger.error/fatal/warn in the player is a no-op -> "no console message" is by design. Capture window.Hls, wrap the
  // constructor and re-arm the root logger (level setter rebuilds error/fatal/warn with real console transports; child
  // loggers delegate to the root at call time). console.error/warn are hooked below, so the lines land in __errs.
  try {
    var __Hls = undefined;
    Object.defineProperty(window, "Hls", {
      configurable: true, enumerable: true,
      get: function () { return __Hls; },
      set: function (V) {
        if (typeof V !== "function") { __Hls = V; return; }
        try {
          var RH = V;
          var Wrapped = function Hls(c) {
            var h;
            if (this instanceof Wrapped) { h = new RH(c); } else { h = RH(c); }  // hls.js allows call without new (returns instance)
            try {
              if (h && h.logger && h.logger.levels && typeof h.logger.level !== "undefined") {
                h.logger.level = "error";
                window.__hls = h;
                var cfg = h.config || {};
                L("hls-ctor logger=error enableWorker=" + cfg.enableWorker + " workerPath=" + cfg.workerPath + " preferMMS=" + cfg.preferManagedMediaSource + " debug=" + cfg.debug + " version=" + (RH.version || "?") + " isSupported=" + (RH.isSupported ? RH.isSupported() : "?"));
              } else { L("hls-ctor logger-hook-fail " + (h && h.logger)); }
            } catch (e) { L("hls-logger-hook-throw " + e); }
            return h;
          };
          Wrapped.prototype = RH.prototype;
          Object.getOwnPropertyNames(RH).forEach(function (k) { if (k === "prototype" || k === "length" || k === "name") return; try { var d = Object.getOwnPropertyDescriptor(RH, k); if (d.get) { d.get = (function (g) { return function () { return g.call(RH); }; })(d.get); } Object.defineProperty(Wrapped, k, d); } catch (e) {} });
          Wrapped.__real = RH;
          __Hls = Wrapped;
          L("Hls-set typeof=function version=" + (RH.version || "?"));
        } catch (e) { L("Hls-wrap-fail " + e); __Hls = V; }
      }
    });
  } catch (e) { L("Hls-defineProperty-fail " + e); }
  var M = window.MediaSource;
  if (M) {
    window.__ms = [];
    var N = function () { var m = new M(); __ms.push(m); ["sourceopen", "sourceended", "sourceclose"].forEach(function (e) { m.addEventListener(e, function () { L("ms-" + e); }); }); return m; };
    N.prototype = M.prototype; N.isTypeSupported = M.isTypeSupported.bind(M);
    var its = M.isTypeSupported; N.isTypeSupported = function (t) { var r = its.call(M, t); L(ts() + " its(" + t + ")=" + r); return r; };
    var asb = M.prototype.addSourceBuffer; M.prototype.addSourceBuffer = function (t) { L(ts() + " asb(" + t + ")"); try { return asb.call(this, t); } catch (e) { L("asb-throw " + e); throw e; } };
    window.MediaSource = N;
  }
  var of = window.fetch;
  if (of) window.fetch = function (u) { var url = (u && u.url) || String(u); L(ts() + " fetch " + url.slice(-60)); return of.apply(this, arguments).then(function (r) { L("fetch-ok " + r.status + " " + url.slice(-40)); return r; }, function (e) { L("fetch-err " + e + " " + url.slice(-40)); throw e; }); };
  var X = XMLHttpRequest.prototype, oo = X.open, os = X.send;
  X.open = function (m, u) { this.__u = String(u); return oo.apply(this, arguments); };
  X.send = function () { var x = this; L(ts() + " xhr " + x.__u.slice(-60) + " rt=" + x.responseType); ["abort", "error", "timeout"].forEach(function (ev) { x.addEventListener(ev, function () { L("xhr-" + ev + " " + x.__u.slice(-40)); }); }); x.addEventListener("loadend", function () { L(ts() + " xhr-end " + x.status + " " + x.__u.slice(-50)); }); try { return os.apply(this, arguments); } catch (e) { L("xhr-send-throw " + e); throw e; }; };

  window.__errs = [];
  window.addEventListener("error", function (e) { var t = e.target; if (t && t !== window && (t.src || t.href)) { __errs.push("LOADFAIL " + t.tagName + " " + (t.src || t.href)); return; } __errs.push("E: " + e.message + " @" + (e.filename || "").split("/").pop().slice(0, 40) + ":" + e.lineno + ":" + e.colno + ((e.error && e.error.stack) ? " | " + String(e.error.stack).split("\n").slice(1, 3).join(" | ") : "")); }, true);
  window.addEventListener("unhandledrejection", function (e) { var r = e.reason; __errs.push("R: " + (r && (r.message || r)) + " " + ((r && r.stack) || "").split("\n").slice(0, 2).join(" | ")); });
  ["error", "warn"].forEach(function (k) { var o = console[k]; console[k] = function () { var s = [].slice.call(arguments).join(" "); L("console." + k + " " + s.slice(0, 200)); __errs.push("console." + k + " " + s.slice(0, 200)); if (o) o.apply(console, arguments); }; });

  // ---- feature tests (main thread) ----
  var feat = {};
  function T(k, v) { try { feat[k] = typeof v === "function" ? "function:" + v.name : String(v); } catch (e) { feat[k] = "ERR " + e; } }
  function TV(k, fn) { try { feat[k] = fn(); } catch (e) { feat[k] = "ERR " + (e && e.message); } }
  TV("ManagedMediaSource", function () { return typeof window.ManagedMediaSource; }); TV("MediaSource", function () { return typeof window.MediaSource; }); TV("Worker", function () { return typeof window.Worker; });
  TV("TextDecoder", function () { return typeof window.TextDecoder; }); TV("TextEncoder", function () { return typeof window.TextEncoder; }); TV("getVideoPlaybackQuality", function () { return typeof HTMLVideoElement.prototype.getVideoPlaybackQuality; });
  TV("changeType", function () { return typeof (M && M.prototype && M.prototype.changeType); }); TV("canConstructInDedicatedWorker", function () { return M && M.canConstructInDedicatedWorker; }); TV("requestVideoFrameCallback", function () { return typeof HTMLVideoElement.prototype.requestVideoFrameCallback; });
  TV("structuredClone", function () { return typeof window.structuredClone; }); TV("Promise.withResolvers", function () { return typeof (window.Promise && Promise.withResolvers); }); TV("Array.prototype.at", function () { return typeof Array.prototype.at; }); TV("Object.hasOwn", function () { return typeof Object.hasOwn; });
  TV("WebAssembly", function () { return typeof window.WebAssembly; }); TV("BigInt", function () { return typeof window.BigInt; }); TV("fetch", function () { return typeof window.fetch; }); TV("ReadableStream", function () { return typeof window.ReadableStream; }); TV("BroadcastChannel", function () { return typeof window.BroadcastChannel; });
  TV("crypto.subtle", function () { return typeof (window.crypto && crypto.subtle); }); TV("navigator.userAgent", function () { return navigator.userAgent; }); TV("CSPmeta", function () { return document.querySelector('meta[http-equiv="Content-Security-Policy" i]') ? "meta-present" : "none"; });
  try { new TextDecoder("utf8"); feat.TextDecoderCtor = "ok"; } catch (e) { feat.TextDecoderCtor = "THROW " + e; }
  // Syntax probes (new Function = parse-only, never called): detects JS constructs JSC in this build fails to PARSE.
  function syn(k, src) { try { new Function(src); feat["syn." + k] = "ok"; } catch (e) { feat["syn." + k] = "SYNTAX " + (e && e.name) + " " + String(e && e.message).slice(0, 60); } }
  syn("classField", "class A{ x=1; }"); syn("staticBlock", "class A{ static { 1; } }"); syn("privateIn", "class A{ #x; static has(o){ return #x in o; } }");
  syn("logicalAssign", "var a=1,b=null; a??=2; b||=3; b&&=4;"); syn("optChain", "var a={b:{c:1}}; a?.b?.['c']?.();"); syn("nullish", "(null??1)");
  syn("regexD", "/a/d"); syn("regexV", "/a/v"); syn("asyncIter", "for await (var x of []) {}"); syn("generator", "function* g(){ yield 1; }");
  syn("objSpread", "var a={...{b:1}}"); syn("bigint", "1n"); syn("asyncArrow", "async ()=>1"); syn("template", "`a${1}b`");
  syn("restDestructure", "var {a,...r}={a:1,b:2};"); syn("exponent", "2**3"); syn("asyncGenerator", "async function* g(){}"); syn("optionalCatch", "try{}catch{}");
  syn("regexNamed", "/(?<a>x)/"); syn("unicodeProp", "/\\p{L}/u"); syn("classPrivateMethod", "class A{ #m(){} static #s(){} get #g(){return 1} }");
  syn("numericSep", "1_000"); syn("regexLookbehind", "/(?<=a)b/"); syn("regexDotAll", "/a/s"); syn("arrayAt", "[1].at(0)"); syn("objHasOwn", "Object.hasOwn({}, 'a')");
  syn("objFromEntries", "typeof Object.fromEntries"); syn("allSettled", "Promise.allSettled([])"); syn("aggError", "new AggregateError([])"); syn("replaceAll", "'x'.replaceAll('x','y')");
  syn("matchAll", "'a'.matchAll(/a/g)"); syn("promiseAny", "Promise.any([])"); syn("findLast", "[1].findLast(function(){return true})"); syn("toSorted", "[1].toSorted()");
  syn("withResolvers", "Promise.withResolvers()"); syn("structuredCloneCall", "typeof structuredClone"); syn("globalThisExpr", "globalThis"); syn("weakRef", "typeof WeakRef");
  syn("objComputedGet", "var k='a'; var o={ get [k](){ return 1; } };"); syn("superProp", "class A extends Array { m(){ return super.length; } }"); syn("taggedTemplate", "function t(s){return s} t`a${1}b`");
  syn("asyncMethod", "class A{ async m(){ await 1; } static async *n(){} }"); syn("objMethods", "var o={ m(){}, async m2(){}, *m3(){}, async *m4(){} };"); syn("genExpr", "(function*(){})");
  // Build-info: which JSC features are on (helps map a syntax gap to a build flag).
  try { feat["ua"] = navigator.userAgent; } catch (e) {}

  // CSP header of the page (same-origin XHR)
  var csp = null;
  try { var x = new XMLHttpRequest(); x.open("GET", location.href, true); x.onload = function () { try { csp = { csp: x.getResponseHeader("Content-Security-Policy"), xcto: x.getResponseHeader("X-Content-Type-Options") }; L("csp-xhr ok " + (csp.csp || "").slice(0, 120)); } catch (e) { csp = { err: String(e) }; } }; x.onerror = function () { csp = { err: "xhr-error" }; }; x.send(); } catch (e) { csp = { err: String(e) }; }

  // ---- output ----
  setTimeout(function () {
    var v = document.querySelector("video");
    var workers = window.__probeWorkers.map(function (r) { return { id: r.id, n: r.msgs.length, results: r.results, lastInvoke: r.lastInvoke, first: r.msgs.slice(0, 16), last: r.msgs.slice(-14), probe: r.probe.filter(function (p) { return p.indexOf('"k":"out"') < 0; }).slice(0, 8), errors: r.errors.slice(0, 6) }; });
    var hv = window.__hls; var hinfo = null;
    try { hinfo = hv ? { config: (function () { var c = {}; var cfg = hv.config || {}; ["enableWorker", "workerPath", "enableStreaming", "preferredAudioFormat", "preferManagedMediaSource", "debug", "progressive", "lowLatencyMode", "backBufferLength", "maxBufferLength"].forEach(function (k) { c[k] = cfg[k]; }); return c; })(), state: hv.state, media: !!(hv.media), url: hv.url, levels: hv.levels && hv.levels.length, tracks: hv.audioTrack || hv.subtitleTrack || null, curLevel: hv.currentLevel, network: hv.networkState } : null; } catch (e) { hinfo = { err: String(e) }; }
    window.__out = JSON.stringify({ errs: window.__errs.slice(0, 25), feat: feat, csp: csp, ms: (window.__ms || []).map(function (m) { return m.readyState + "/" + m.sourceBuffers.length; }), workers: workers, mse: log.slice(0, 300), hls: hinfo, v: v ? { src: String(v.currentSrc || v.src).slice(-40), rs: v.readyState, ns: v.networkState, err: v.error && v.error.code, t: v.currentTime, paused: v.paused } : null });
  }, 30000);
})();
