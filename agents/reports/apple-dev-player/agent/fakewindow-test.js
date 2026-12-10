// Offline harness for .agent/prelude-adp.js (untracked; never commit).
// 1) runs the prelude top level in a fake window (must not throw);
// 2) captures the worker tracer the prelude injects into text/javascript blobs via its URL.createObjectURL hook;
// 3) runs the tracer in a fake worker global exactly as Blob does (parts joined with "" ) and checks the
//    "start" message it posts, then sends it the fork's own wrapper as module.exports to check the "done" marker.
const fs = require('fs'), vm = require('vm');
const src = fs.readFileSync(__dirname + '/prelude-adp.js', 'utf8');
let tracerText = '';
const win = {
  console: { log() {}, warn() {}, error() {} }, setTimeout, clearTimeout, setInterval, clearInterval,
  Date, Math, JSON, ArrayBuffer, Uint8Array, Uint16Array, Uint32Array, Int32Array, Float64Array, DataView,
  Object, String, Array, TypeError, Error, RangeError, RegExp, Promise, Function, Symbol, Map, Set, WeakMap,
  parseInt, parseFloat, isFinite, isNaN, encodeURIComponent, decodeURIComponent, encodeURI, decodeURI,
  navigator: { userAgent: 'test', language: 'en-US' },
  location: { host: 'developer.apple.com', href: 'https://developer.apple.com/videos/play/tech-talks/111456/' },
  document: {
    location: { host: 'developer.apple.com', href: 'https://developer.apple.com/videos/play/tech-talks/111456/' },
    createElement() { return { style: {}, setAttribute() {}, appendChild() {}, addEventListener() {} }; },
    querySelector() { return null; }, querySelectorAll() { return []; }, getElementById() { return null; },
    addEventListener() {}, removeEventListener() {}, documentElement: { style: {} },
    currentScript: null, readyState: 'loading', visibilityState: 'visible', hidden: false,
  },
  addEventListener() {}, removeEventListener() {},
  XMLHttpRequest: function () { this.open = function () {}; this.send = function () {}; this.addEventListener = function () {}; this.setRequestHeader = function () {}; },
  HTMLMediaElement: function () {}, HTMLVideoElement: function () { this.prototype = {}; },
  MediaSource: (function () { function M() {} M.isTypeSupported = function () { return true; }; return M; })(),
  URL: {}, Blob: class Blob { constructor(parts, opts) { this.parts = parts.map(function (p) { return (p && p.parts) ? p.parts.join('') : String(p); }); this.type = (opts && opts.type) || ''; this.size = this.parts.join('').length; } },
  Worker: function () { this.postMessage = function () {}; this.addEventListener = function () {}; },
  fetch: function () { return Promise.resolve({ headers: { get() { return null; } } }); },
};
win.window = win; win.self = win; win.top = win; win.parent = win;
win.URL.createObjectURL = function (b) { if (b && /javascript/.test(b.type)) tracerText = b.parts.join(''); return 'blob:fake'; };
win.URL.revokeObjectURL = function () {};
vm.createContext(win);
try { vm.runInContext(src, win); console.log('prelude top-level: OK'); }
catch (e) { console.log('prelude top-level THROW: ' + e + '\n' + e.stack.split('\n').slice(0, 4).join('\n')); process.exit(1); }

// The fork builds its worker as new Blob(['var exports = {};...;(' + fn.toString() + ')(true);'], {type:'text/javascript'}).
win.URL.createObjectURL(new win.Blob(['var exports = {};var module = { exports: exports };', 'function define(f){f()};define.amd = true;'], { type: 'text/javascript' }));
if (!tracerText) { console.log('tracer not captured (createObjectURL hook did not tag a text/javascript blob)'); process.exit(1); }

// Run the tracer in a fake worker global (Blob semantics: parts concatenated with no separator).
const msgs = [];
const sb = {
  console: { log() {}, error() {}, warn() {} }, setTimeout, clearTimeout, Date, Math, JSON, ArrayBuffer, Uint8Array, Uint32Array,
  Float64Array, DataView, Object, String, Array, TypeError, Error, RangeError, RegExp, Promise, Function, Symbol, Map, Set,
  parseInt, parseFloat, isFinite, isNaN, encodeURIComponent,
};
sb.self = sb; sb.globalThis = sb;
sb.postMessage = function (m) { msgs.push(m && m.__probe ? m.__probe : m); };
sb.addEventListener = function (t, f) { if (t === 'message') sb.__onmessage = f; };
vm.createContext(sb);
function runTracer(label) {
  msgs.length = 0;
  try { vm.runInContext(tracerText, sb); console.log(label + ': OK, first message k=' + (msgs[0] && msgs[0].k)); return true; }
  catch (e) {
    console.log(label + ' THROW: ' + e);
    const m = /:(\d+)\n/.exec(e.stack || ''); const at = m ? parseInt(m[1]) - 1 : -1;
    const lines = tracerText.split('\n');
    for (let i = Math.max(0, at - 4); i <= Math.min(lines.length - 1, at + 2); i++) console.log((i + 1) + ': ' + lines[i]);
    return false;
  }
}
if (!runTracer('worker tracer')) process.exit(1);
const start = msgs.find(m => m.k === 'start');
console.log('start.feat keys: ' + (start && start.feat ? Object.keys(start.feat).length : 'MISSING') + ', _syn keys: ' + (start && start.feat && start.feat._syn ? Object.keys(start.feat._syn).length : 'MISSING'));

// 1) bundle wrapper completed: module.exports populated -> the 1.5 s flush must report done=true
sb.module = { exports: {} }; sb.exports = sb.module.exports;
sb.module.exports.Transmuxer = function () {};
function mkWorker(extra) {
  const w = vm.createContext(Object.assign({
    console: { log() {}, error() {}, warn() {} }, setTimeout, clearTimeout, Date, Math, JSON, ArrayBuffer, Uint8Array, Uint32Array,
    Float64Array, DataView, Object, String, Array, TypeError, Error, RangeError, RegExp, Promise, Function, Symbol, Map, Set,
    parseInt, parseFloat, isFinite, isNaN, encodeURIComponent, __msgs: [],
  }, extra || {}));
  w.self = w; w.globalThis = w;
  w.postMessage = function (m) { w.__msgs.push(m && m.__probe ? m.__probe : m); };
  w.addEventListener = function (t, f) { if (t === 'message') w.__onmessage = f; };
  return w;
}
setTimeout(() => {
  console.log('flush with exports populated: done=' + JSON.stringify(msgs.filter(m => m.k === 'out').map(m => m.done)));
  // 2) bundle wrapper never completed -> done=false
  const w2 = mkWorker(); vm.runInContext(tracerText, w2); w2.module = { exports: {} };
  setTimeout(() => {
    console.log('flush with empty exports: done=' + JSON.stringify(w2.__msgs.filter(m => m.k === 'out').map(m => m.done)));
    // 3) page -> worker postMessage must be recorded (k:'p2w') and still delivered to the worker's onmessage
    const w3 = mkWorker(); vm.runInContext(tracerText, w3);
    // page -> worker: invoke demuxer.push (recorded as 'recv') and worker -> page result (recorded as 'sent'), then flush
    w3.__onmessage({ data: { type: 'invoke', id: 'i1', command: 'demuxer.push', args: ['id1', new ArrayBuffer(8)] } });
    w3.postMessage({ type: 'result', id: 'i1', result: { fragment: {} }, error: null });
    const rec = w3.__probeOut.join(' | ');
    console.log('recv record: ' + /recv \{"type":"invoke","id":"i1","command":"demuxer.push"/.test(rec));
    console.log('sent record: ' + /sent \{"type":"result","id":"i1","command":null,"resultKeys":\["fragment"\]/.test(rec) + ' / ' + /sent \{"type":"result","id":"i1","command":"result"/.test(rec));
    console.log('ArrayBuffer rendered as placeholder: ' + /\[ArrayBuffer 8\]/.test(rec));
    // 4) probe replies (__probe) must pass through untouched and not be recorded
    const n0 = w3.__probeOut.length; const before = w3.__msgs.length; w3.postMessage({ __probe: { k: 'x' } });
    console.log('probe passthrough: ' + (w3.__msgs.length === before + 1 && w3.__msgs[before].k === 'x' && w3.__probeOut.length === n0));
    process.exit(0);
  }, 1800);
}, 1800);
