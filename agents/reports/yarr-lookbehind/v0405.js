function show(r) { return r === null ? "null" : "[" + Array.prototype.map.call(r, function(x){return x===undefined?"undef":JSON.stringify(x)}).join(",") + "]"; }
var fails = 0;
function t(re, s, exp, label) { var r = re.exec(s); var got = show(r); if (got !== exp) { fails++; print("FAIL " + label + " " + re + " on " + JSON.stringify(s) + " => " + got + " expected " + exp); } else print("ok   " + label + " " + re); }
// upstream 04 Test 21
t(/abc(?=([iA-\u{103ff}]*)([A-\u{ffff}]+)([A-z]+))/u, "abcABCDEFGHIJK", '["abc","ABCDEFGHI","J","K"]', "T21a");
t(/abc(?=([iA-\u{103ff}]*)([A-\u{ffff}]+)([A-z]+))/u, "abcABCDEFGHIJK\u{10308}\u{273b}X", '["abc","ABCDEFGHIJK\\u{10308}","\\u{273b}","X"]', "T21b");
t(/(?<=([A-z]+)([A-\u{ffff}]+)([A-\u{103ff}]*))abc/u, "ABCDEFGHIJKabc", '["abc","A","B","CDEFGHIJK"]', "T21c");
t(/(?<=([A-z]+)([A-\u{ffff}]+)([A-\u{103ff}]*))abc/u, "1\u{10420}X\u{273b}\u{10308}ABCDEFGHIJKabc", '["abc","X","\\u{273b}","\\u{10308}ABCDEFGHIJK"]', "T21d");
t(/(?<=([A]+)([A-\u{103ff}]*))abc/u, "A\u{10420}X\u{273b}\u{10308}ABCDEFGHIJKabc", '["abc","A","BCDEFGHIJK"]', "T21e");
// upstream 05 Test 101
t(/(?<=Result = |<)(\w+(?:Error|Response))/, "<Result = LoadFinishedResponse>(", '["LoadFinishedResponse","LoadFinishedResponse"]', "T101");
// extra: lookbehind with alternatives of differing minimum size
t(/(?<=ab|c)def|cdef/, "abcdef", '["def"]', "X1");
t(/(?<=a|bc)d/, "abcd", '["d"]', "X2");
t(/(?<=a|bc)d/, "ad", '["d"]', "X3");
t(/(?<=abc|de)f/, "abcdef", '["f"]', "X4");
t(/(?<=abc|de)f/, "def", '["f"]', "X5");
t(/(?<=a(b|c)d)e|ae/, "abe", '["e","b"]', "X6");
t(/(?<=^abc)def/, "abcdef", '["def"]', "X7");
t(/(?<=abc$)def/, "abcdef", 'null', "X8");
t(/abc(?<=abc$)/, "abc", '["abc"]', "X9");
t(/(?<=\bfoo)bar/, "foo bar", '["bar"]', "X10");
t(/(?<=\d{2,5})x/, "123456x", '["x"]', "X11");
t(/(?<=x{3}|y{2})z/, "xxxz", '["z"]', "X12");
t(/(?<=x{3}|y{2})z/, "yz", 'null', "X13");
t(/(?<!(x{3}|y{2}))z/, "yz", '["z","undef"]', "X14");
t(/(?<=(a+)(a+))b/, "aaab", '["b","a","aa"]', "X15");
t(/(?<=([\s\S]{3})|x)y/, "abcz", 'null', "X16");
t(/(?<=([\s\S]{3})|x)y/, "abcy", '["y","abc"]', "X17");
t(/(?<=(a|bc)(d|efg))h/, "bcdefgh", '["h","bc","efg"]', "X18");
t(/(?<=(a|bc)(d|efg))h/, "adefgh", 'null', "X19");
t(/(?<=(a|bc)(d|efg))h/, "ad h", '["h","a","d"]', "X20");
t(/(?<=(?:(a)|(b))c)d/, "bcd", '["d","undef","b"]', "X21");
t(/(?<=(?:(a)|(b))c)d/, "acd", '["d","a","undef"]', "X22");
t(/(?<=x(?:a|b)y|z)w/, "xbyw", '["w"]', "X23");
t(/(?<=x(?:a|b)y|z)w/, "zw", '["w"]', "X24");
t(/(?<=(?:ab)+)c/, "abababc", '["c"]', "X25");
t(/(?<=(?:ab)+)c/, "abac", 'null', "X26");
t(/(?<=(a|b)*?)c/, "abac", '["c","a"]', "X27");
t(/(?<=\b)cat/, "a cat", '["cat"]', "X28");
t(/(?<=^)cat/, "cat", '["cat"]', "X29");
t(/(?<=^)cat/, "a cat", 'null', "X30");
t(/(?<=(?:a|b)c)efg|hij/, "bcefg", '["efg"]', "X31");
print("fails=" + fails);
