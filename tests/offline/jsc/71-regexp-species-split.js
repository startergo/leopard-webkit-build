// String.prototype.split / RegExp[Symbol.split] / matchAll go through speciesConstructor(rx, %RegExp%).
// Web Inspector on 10.6 threw "|this|.constructor[Symbol.species] is not a constructor" from every
// str.split(/re/) after running a while (tiered-up code). Exercise the paths hot, in several shapes.
var fails = [];
function check(name, ok) { if (!ok && fails.indexOf(name) < 0) fails.push(name); }
function splitWords(s) { return s.split(/\s+/); }
function classesSel(classes) {
    let found = new Set;
    return classes.trim().split(/\s+/).reduce((sel, c) => { if (!c.length || found.has(c)) return sel; found.add(c); return sel + "." + c; }, "");
}
function viaSymbol(s) { return RegExp.prototype[Symbol.split].call(/,/, s); }
function species() { return RegExp[Symbol.species] === RegExp; }
function matchAllCount(s) { var n = 0; for (var m of s.matchAll(/a/g)) n++; return n; }
for (var i = 0; i < 300000; i++) {
    try {
        check("split", splitWords("a b  c").length === 3);
        check("reduce-split", classesSel(" x y x ") === ".x.y");
        check("symbol-split", viaSymbol("1,2,3").length === 3);
        check("species", species());
        if (i % 7 === 0) check("matchAll", matchAllCount("banana") === 3);
    } catch (e) { check("threw: " + e, false); }
}
if (fails.length) print("FAIL 71-regexp-species-split: " + fails.join(" ; "));
else print("PASS 71-regexp-species-split");
