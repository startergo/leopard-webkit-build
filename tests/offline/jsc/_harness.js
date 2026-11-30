// Minimal assertion harness for the jsc shell (print() is the shell's output).
var __fails = 0;
function check(cond, name) { if (!cond) { __fails++; print("FAIL " + name); } }
function throws(fn, ctor, name) { try { fn(); } catch (e) { check(!ctor || e instanceof ctor, name + " (wrong error " + e + ")"); return; } __fails++; print("FAIL " + name + " (no throw)"); }
function done(file) { print(__fails ? ("FAIL " + file + ": " + __fails + " failure(s)") : ("PASS " + file)); }
