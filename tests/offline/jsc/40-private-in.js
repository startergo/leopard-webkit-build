// Ergonomic brand checks: #x in obj.
class A { #x; #m() {} static has(o) { return #x in o; } static hasM(o) { return #m in o; } }
check(A.has(new A()) === true && A.has({}) === false, "#field in obj");
check(A.hasM(new A()) === true && A.hasM({}) === false, "#method in obj");
throws(function () { A.has(1); }, TypeError, "#x in primitive throws TypeError");
// Hot loop: tier up #x in through the JITs.
class H { #x; static has(o) { return #x in o; } }
var hh = new H(), c = 0;
for (var i = 0; i < 200000; i++) if (H.has(i % 2 ? hh : {})) c++;
check(c === 100000, "hot #x in (JIT tiers)");
done("40-private-in");
