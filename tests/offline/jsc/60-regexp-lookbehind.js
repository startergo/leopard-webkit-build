// RegExp lookbehind assertions (Yarr).
check("price: $42".match(/(?<=\$)\d+/)[0] === "42", "positive lookbehind");
check("a1 b2 $3".replace(/(?<!\$)\d/g, "#") === "a# b# $3", "negative lookbehind");
check(/(?<=(\d+)(\d+))$/.exec("1053").slice(1).join() === "1,053", "lookbehind captures are greedy right-to-left");
check(/(?<=\b)foo/.test("x foo") && !/(?<=x)foo/.test("yfoo"), "lookbehind with assertions/literals");
check("abc".match(/(?<=a(?=b)b)c/)[0] === "c", "lookahead nested inside lookbehind");
// Hot loop: lookbehind through the RegExp JIT (or a correct interpreter fallback).
var re = /(?<=\$)\d+/, ok = 0;
for (var i = 0; i < 50000; i++) { var m = re.exec("cost $" + i); if (m && m[0] === String(i)) ok++; }
check(ok === 50000, "hot lookbehind exec (RegExp JIT or fallback)");
done("60-regexp-lookbehind");
