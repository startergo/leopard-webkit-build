// Regex speed comparison (run the same file with stock out-main-x86_64 and a branch build, x86_64-jit mode).
function bench(name, re, s, n) { var t = Date.now(), c = 0; for (var i = 0; i < n; i++) { re.lastIndex = 0; if (re.exec(s)) c++; } print(name + ": " + (Date.now() - t) + " ms (" + c + ")"); }
var s = "order 12345 total $678.90 ref ABC-42 date 2026-11-30 " + "x".repeat(200);
var long = "lorem ipsum dolor sit amet ".repeat(4000) + "NEEDLE-123";
bench("plain      ", /(\d+)-(\d+)-(\d+)/, s, 300000);
bench("lookahead  ", /\d+(?=\.\d\d)/, s, 300000);
bench("named      ", /(?<y>\d{4})-(?<m>\d\d)/, s, 300000);
bench("long-lit   ", /NEEDLE-\d+/, long, 2000);
bench("long-alt   ", /(?:NEEDLE|HAYSTACK)-\d+/, long, 2000);
bench("long-class ", /[QZ]EEDLE|NEEDLE-\d/, long, 2000);
try { bench("lookbehind ", new RegExp("(?<=\\$)\\d+"), s, 300000); } catch (e) { print("lookbehind : " + e); }
