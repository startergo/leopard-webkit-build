// Shared helper for module tests: check() collects failures, finish() sets window.RESULT; a watchdog reports
// "module never ran" (e.g. bare specifier rejected) and window.onerror captures the reason.
var __fails = [], __errs = [];
window.onerror = function (m) { __errs.push(String(m)); };
function check(name, actual, expected) { if (String(actual) !== String(expected)) __fails.push(name + ": got '" + actual + "' expected '" + expected + "'"); }
function finish(test) { window.RESULT = __fails.length ? "FAIL " + test + " | " + __fails.join(" | ") : "PASS " + test; }
function watchdog(test, ms) { setTimeout(function () { if (!window.RESULT) window.RESULT = "FAIL " + test + " | module never ran" + (__errs.length ? " | " + __errs.join(" | ") : ""); }, ms || 8000); }
