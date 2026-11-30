// Must already pass on stock 610: guards against regressions in existing class support.
class A { x = 1; m() { return this.x + 1; } static s() { return 7; } get g() { return 3; } }
var a = new A();
check(a.x === 1 && a.m() === 2 && A.s() === 7 && a.g === 3, "public fields/methods/static method/getter");
class B extends A { y = this.x + 10; }
check(new B().y === 11, "subclass field sees super-initialised field");
check(({a:1})?.a === 1 && (null ?? 5) === 5, "optional chaining / nullish");
done("00-baseline");
