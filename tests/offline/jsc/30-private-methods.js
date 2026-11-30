// Private methods and accessors (instance and static).
class A {
  #v = 3;
  #m() { return this.#v * 2; }
  get #g() { return this.#v + 1; }
  set #s(x) { this.#v = x; }
  static #sm() { return "s"; }
  run() { this.#s = 10; return [this.#m(), this.#g]; }
  static srun() { return A.#sm(); }
  static call(o) { return o.#m(); }
}
var r = new A().run();
check(r[0] === 20 && r[1] === 11, "private method, private getter and setter");
check(A.srun() === "s", "static private method");
throws(function () { A.call({}); }, TypeError, "private method on a foreign object throws TypeError");
throws(function () { class X { #m() {} t() { this.#m = 1; } } new X().t(); }, TypeError, "assigning to a private method throws TypeError");
// Hot loop: tier up private method calls through the JITs.
class H { #v = 1; #m(x) { return x + this.#v; } run(n) { var t = 0; for (var i = 0; i < n; i++) t = this.#m(t); return t; } }
check(new H().run(200000) === 200000, "hot private method calls (JIT tiers)");
done("30-private-methods");
