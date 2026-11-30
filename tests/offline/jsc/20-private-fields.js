// Private instance and static fields (GitHub: "Invalid character: '#'").
class A {
  #x = 1; #y;
  static #count = 0;
  constructor() { A.#count++; }
  get x() { return this.#x; } set x(v) { this.#x = v; }
  y() { return this.#y; }
  static count() { return A.#count; }
  static peek(o) { return o.#x; }
}
var a = new A(); a.x = 5;
check(a.x === 5 && a.y() === undefined, "private field read/write, uninitialised private field");
new A(); check(A.count() === 2, "static private field");
check(Object.keys(a).length === 0 && !("#x" in a), "private fields are not properties");
throws(function () { A.peek({}); }, TypeError, "reading #x from a foreign object throws TypeError");
class B { #x = 2; static g(o) { return o.#x; } }
throws(function () { B.g(new A()); }, TypeError, "same name #x in another class is a different field");
class C extends A { #z = this.x + 1; z() { return this.#z; } }
check(new C().z() === 2, "private field in subclass initialised after super");
// Hot loop: tier up private field get/put and brand-check failure through the JITs.
class H { #n = 0; inc() { this.#n++; return this.#n; } static get(o) { return o.#n; } }
var h = new H(), s = 0;
for (var i = 0; i < 200000; i++) s = h.inc();
check(s === 200000 && H.get(h) === 200000, "hot private field get/put (JIT tiers)");
var thrown = 0;
for (var j = 0; j < 20000; j++) { try { H.get(j % 2 ? h : {}); } catch (e) { if (e instanceof TypeError) thrown++; } }
check(thrown === 10000, "hot private brand-check failures throw TypeError (JIT tiers)");
done("20-private-fields");
