// Shared adblock checks. expectBlocked=true: built-in list active; false: site allowlisted (nothing blocked/hidden).
function adblockChecks(T, expectBlocked) {
  var pending = 3;
  function one() { if (--pending === 0) cosmetic(); }
  function load(src, cb) { var s = document.createElement("script"); s.src = src;
    s.onload = function () { cb(true); }; s.onerror = function () { cb(false); }; document.head.appendChild(s); }
  // EasyList network rule "/jquery.popunder.js" (no type restriction)
  load("/js/ads/jquery.popunder.js", function (ok) { check("ad script /jquery.popunder.js loaded", ok, !expectBlocked); one(); });
  // A non-matching script must always load
  load("/js/ads/benign.js", function (ok) { check("benign script loaded", ok, "true"); one(); });
  // EasyList "/jquery.overlayad.js" via fetch
  fetch("/js/ads/jquery.overlayad.js").then(function (r) { check("fetch ad url allowed", r.ok, !expectBlocked); one(); },
                                           function () { check("fetch ad url allowed", false, !expectBlocked); one(); });
  function cosmetic() {
    // EasyList generic element hiding: ##ins.adsbygoogle[data-ad-client], ##.ADBox
    setTimeout(function () {
      var hidden = expectBlocked ? "none" : "block";
      check("ins.adsbygoogle display", getComputedStyle(document.getElementById("g")).display, hidden);
      check(".ADBox display", getComputedStyle(document.getElementById("b")).display, hidden);
      check(".content display", getComputedStyle(document.getElementById("c")).display, "block");
      finish(T);
    }, 300);
  }
}
