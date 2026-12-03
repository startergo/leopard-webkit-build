// Unicode property escapes: emoji property short aliases (EPres, EMod, EBase, EComp, ExtPict). github.com's landing
// bundle builds RegExp("\\p{RI}\\p{RI}|\\p{Emoji}(\\p{EMod}|...)", "u"); 610 threw "invalid property expression".
var names = ["EPres", "EMod", "EBase", "EComp", "ExtPict", "Emoji_Modifier", "Extended_Pictographic"];
names.forEach(function (n) {
    var ok = true; try { new RegExp("\\p{" + n + "}", "u"); } catch (e) { ok = false; }
    check(ok, "\\p{" + n + "} parses");
});
check(new RegExp("^\\p{EMod}$", "u").test("\u{1F3FD}") && !new RegExp("^\\p{EMod}$", "u").test("a"), "EMod matches a skin-tone modifier only");
check(new RegExp("^\\p{ExtPict}$", "u").test("\u{1F44D}") && !new RegExp("^\\p{ExtPict}$", "u").test("A"), "ExtPict == Extended_Pictographic");
check(new RegExp("^\\p{EPres}$", "u").test("\u{1F600}"), "EPres matches an emoji-presentation code point");
check(new RegExp("^\\p{EBase}$", "u").test("\u{1F44D}"), "EBase matches an emoji modifier base");
var gh = new RegExp("\\p{RI}\\p{RI}|\\p{Emoji}(\\p{EMod}|\\u{FE0F}\\u{20E3}?|[\\u{E0020}-\\u{E007E}]+\\u{E007F})?", "gu");
check(("a\u{1F44D}\u{1F3FD}b\u{1F1FA}\u{1F1F8}".match(gh) || []).length === 2, "github emoji regex shape");
done("70-regexp-emoji-aliases");
