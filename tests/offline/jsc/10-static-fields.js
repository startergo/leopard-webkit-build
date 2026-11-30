// Static public class fields (BBC: "Unexpected token '='. Expected an opening '(' ...").
class A { static x = 1; static y = A.x + 1; static ["c" + "k"] = 3; static z; }
check(A.x === 1 && A.y === 2 && A.ck === 3, "static field values and evaluation order");
check("z" in A && A.z === undefined, "static field without initializer defined as undefined");
class B extends A { static w = super.x !== undefined ? 9 : 0; }
check(B.w === 9 && B.x === 1, "static field in subclass, super property access, inheritance");
var order = []; class C { static a = order.push("a"); static m() {} static b = order.push("b"); }
check(order.join() === "a,b", "static initializers run in source order at class definition");
class D { static self = this; }
check(D.self === D, "'this' in static initializer is the class");
// Hot loop: tier up static field reads/writes through the JITs.
class H { static n = 0; static bump() { H.n = H.n + 1; return H.n; } }
for (var i = 0; i < 200000; i++) H.bump();
check(H.n === 200000, "hot static field read/write (JIT tiers)");
done("10-static-fields");
