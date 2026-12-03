// Intl.Segmenter stopgap for JSC 610 (no native Intl.Segmenter). Feature-detected: does nothing once the engine has it.
// grapheme: code point + following combining marks / variation selectors / skin tones / tag chars / ZWJ-joined
// sequences, and regional-indicator (flag) pairs. word: runs of letters/numbers (isWordLike), whitespace runs, any
// other single code point. sentence: text up to and including terminal punctuation and trailing spaces.
(function () {
  if (typeof Intl === 'undefined' || typeof Intl.Segmenter === 'function') return;
  var SRC = { grapheme: '(?:\\uD83C[\\uDDE6-\\uDDFF]){2}|(?:[\\uD800-\\uDBFF][\\uDC00-\\uDFFF]|[\\0-\\uFFFF])(?:[\\u0300-\\u036F\\u0483-\\u0489\\u0591-\\u05BD\\u0610-\\u061A\\u064B-\\u065F\\u0670-\\u0670\\u06D6-\\u06ED\\u0900-\\u0903\\u093A-\\u094F\\u0951-\\u0957\\u0E31-\\u0E31\\u0E34-\\u0E3A\\u0E47-\\u0E4E\\u1AB0-\\u1AFF\\u1DC0-\\u1DFF\\u200C-\\u200C\\u20D0-\\u20FF\\uFE00-\\uFE0F\\uFE20-\\uFE2F]|\\uD83C[\\uDFFB-\\uDFFF]|\\uDB40[\\uDC20-\\uDC7F]|\\u200D(?:[\\uD800-\\uDBFF][\\uDC00-\\uDFFF]|[\\0-\\uFFFF]))*', word: '[A-Za-z0-9_\\u00C0-\\u024F\\u0370-\\u03FF\\u0400-\\u04FF\\u0590-\\u05FF\\u0600-\\u06FF\\u0900-\\u097F\\u3040-\\u30FF\\u4E00-\\u9FFF\\uAC00-\\uD7AF\'\\u2019]+|\\s+|(?:[\\uD800-\\uDBFF][\\uDC00-\\uDFFF]|[\\0-\\uFFFF])', sentence: '[^.!?\\u3002\\uFF01\\uFF1F]*(?:[.!?\\u3002\\uFF01\\uFF1F]+["\'\\u201D\\u2019)\\]]*\\s*|$)' };
  var WORDCHAR = new RegExp('^[' + 'A-Za-z0-9_\\u00C0-\\u024F\\u0370-\\u03FF\\u0400-\\u04FF\\u0590-\\u05FF\\u0600-\\u06FF\\u0900-\\u097F\\u3040-\\u30FF\\u4E00-\\u9FFF\\uAC00-\\uD7AF' + ']');
  function segmentsOf(input, gran) {
    var re = new RegExp(SRC[gran], 'g'), out = [], m;
    while ((m = re.exec(input)) && m[0].length) {
      var s = { segment: m[0], index: m.index, input: input };
      if (gran === 'word') s.isWordLike = WORDCHAR.test(m[0]);
      out.push(s);
    }
    return out;
  }
  function Segments(input, gran) { this._input = input; this._gran = gran; }
  Segments.prototype.containing = function (i) {
    i = i === undefined ? 0 : (Math.trunc(Number(i)) || 0);
    if (i < 0 || i >= this._input.length) return undefined;
    var all = segmentsOf(this._input, this._gran);
    for (var k = 0; k < all.length; k++) if (i < all[k].index + all[k].segment.length) return all[k];
    return undefined;
  };
  Segments.prototype[Symbol.iterator] = function () { return segmentsOf(this._input, this._gran)[Symbol.iterator](); };
  function Segmenter(locales, options) {
    if (!(this instanceof Segmenter)) throw new TypeError("Constructor Intl.Segmenter requires 'new'");
    var g = options && options.granularity !== undefined ? String(options.granularity) : 'grapheme';
    if (!SRC.hasOwnProperty(g)) throw new RangeError('Value ' + g + ' out of range for Intl.Segmenter options property granularity');
    var loc;
    try { loc = Intl.getCanonicalLocales ? Intl.getCanonicalLocales(locales === undefined ? [] : locales)[0] : undefined; } catch (e) { throw e; }
    this._granularity = g;
    this._locale = loc || (Intl.DateTimeFormat ? new Intl.DateTimeFormat().resolvedOptions().locale : 'en-US');
  }
  Segmenter.prototype.segment = function (input) { return new Segments(String(input), this._granularity); };
  Segmenter.prototype.resolvedOptions = function () { return { locale: this._locale, granularity: this._granularity }; };
  Segmenter.supportedLocalesOf = function (l) { return Intl.getCanonicalLocales ? Intl.getCanonicalLocales(l === undefined ? [] : l) : []; };
  try { Object.defineProperty(Segmenter.prototype, Symbol.toStringTag, { value: 'Intl.Segmenter', configurable: true }); } catch (e) { }
  try { Object.defineProperty(Intl, 'Segmenter', { value: Segmenter, writable: true, configurable: true }); } catch (e) { Intl.Segmenter = Segmenter; }
})();
