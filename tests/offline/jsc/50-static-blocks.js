// Class static initialization blocks.
var log = [];
class A { static x = 1; static { log.push("b1:" + this.x); this.y = this.x + 1; } static z = 3; static { log.push("b2:" + A.z); } }
check(A.y === 2 && log.join() === "b1:1,b2:3", "static blocks run in order with fields, this === class");
class B { static #p = 5; static { B.q = B.#p; } }
check(B.q === 5, "static block can access private static field");
check((function () { try { eval("class X { static { var await; } }"); return false; } catch (e) { return e instanceof SyntaxError; } })(), "'await' is reserved in static block");
done("50-static-blocks");
