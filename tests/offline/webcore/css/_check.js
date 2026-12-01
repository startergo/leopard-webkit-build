// Shared helper: each test calls check(name, actual, expected) and finally done(); the gate reads window.RESULT.
var __fails = [];
function cs(id, prop) { return getComputedStyle(document.getElementById(id)).getPropertyValue(prop); }
function check(name, actual, expected) { if (String(actual) !== String(expected)) __fails.push(name + ": got '" + actual + "' expected '" + expected + "'"); }
function done(test) { window.RESULT = __fails.length ? "FAIL " + test + " | " + __fails.join(" | ") : "PASS " + test; }
