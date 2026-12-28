import Toybox.Lang;
import Toybox.StringUtil;

(:background)
module PersonalJson {
    const MAX_BYTES = 5000;

    // The kept root, or null unless the whole reply is one valid JSON value within the limits.
    function read(body, schema) {
        if (!(body instanceof String) || body.length() > MAX_BYTES) { return null; }
        try {
            var json = new PersonalJsonReader(body);
            var root = json.value(schema, 0);
            return json.space() == -1 ? root : null;
        } catch (e instanceof Lang.Exception) {
            return null;
        }
    }
}

// A validating JSON reader over a plain-text reply that keeps only the
// members a schema names. It converts the text a few characters at a time,
// so a reply is never held twice. A schema maps member names to a nested
// schema or true for a value kept as the SDK would decode it; an array
// takes its schema from the member that holds it. Kept
// numbers follow the SDK: whole numbers are Number or Long, others Float
// unless only a Double holds them. A kept member whose value is a container
// the schema doesn't open is an empty one, which no reading accepts.
(:background)
class PersonalJsonReader {
    const CHUNK = 128;
    const MAX_DEPTH = 8;
    const MAX_STRING = 512;
    const MAX_ESCAPES = 256;
    // Tiny array elements can exhaust the watchdog well below PersonalJson.MAX_BYTES.
    const MAX_VALUES = 256;

    private var _text;
    private var _length;
    private var _next = 0;
    private var _bytes = []b;
    private var _size = 0;
    private var _at = 0;
    private var _total = 0;
    private var _values = 1;
    private var _escapes = 0;

    function initialize(text) {
        _text = text;
        _length = text.length();
    }

    private function fail() { throw new Lang.InvalidValueException("json"); }

    // The byte at the cursor, or -1 after the last.
    private function here() {
        if (_at < _size) { return _bytes[_at]; }
        if (_next >= _length) { return -1; }
        var end = _next + CHUNK < _length ? _next + CHUNK : _length;
        // Text is whole characters, so a window never splits one.
        _bytes = StringUtil.convertEncodedString(_text.substring(_next, end), {:fromRepresentation => StringUtil.REPRESENTATION_STRING_PLAIN_TEXT,
            :toRepresentation => StringUtil.REPRESENTATION_BYTE_ARRAY, :encoding => StringUtil.CHAR_ENCODING_UTF8});
        _next = end;
        _at = 0;
        _size = _bytes.size();
        _total += _size;
        if (_total > PersonalJson.MAX_BYTES) { fail(); }
        return _bytes[0];
    }

    function space() {
        while (here() >= 0) {
            var bytes = _bytes;
            var at = _at;
            var end = _size;
            while (at < end) {
                var c = bytes[at];
                if (c != 32 && c != 9 && c != 10 && c != 13) {
                    _at = at;
                    return c;
                }
                at++;
            }
            _at = at;
        }
        return -1;
    }

    private function take(b) {
        if (here() != b) { return false; }
        _at++;
        return true;
    }

    private function need(b) { if (!take(b)) { fail(); } }

    // Not take(): the longest reply the reader accepts then outruns the watchdog.
    private function skip() {
        _at++;
        return true;
    }

    function value(schema, depth) {
        var c = space();
        var kept = schema != null;
        if (c == 123 || c == 91) {
            _at++;
            if (depth >= MAX_DEPTH) { fail(); }
            var open = schema instanceof Dictionary;
            var out = open ? (c == 123 ? {} : []) : null;
            var close = c + 2;
            if (space() == close) {
                _at++;
            } else {
                do {
                    _values++;
                    if (_values > MAX_VALUES) { fail(); }
                    if (c == 91) {
                        var v = value(open ? schema : null, depth + 1);
                        if (open) { out.add(v); }
                        continue;
                    }
                    space();
                    need(34);
                    var name = string(open);
                    space();
                    need(58);
                    var child = open ? schema[name] : null;
                    var v = value(child, depth + 1);
                    if (child != null) { out[name] = v; }
                } while (space() == 44 && skip());
                need(close);
            }
            return out != null ? out : kept ? (c == 123 ? {} : []) : null;
        }
        if (c == 34) {
            _at++;
            return string(kept);
        }
        if (c == 116 || c == 102 || c == 110) {
            var word = c == 116 ? "true" : c == 102 ? "false" : "null";
            var letters = word.toUtf8Array();
            for (var i = 0; i < letters.size(); i++) { need(letters[i]); }
            return c == 110 ? null : c == 116;
        }
        return number(kept);
    }

    private function digit(c) { return c >= 48 && c <= 57; }

    private function digits(out) {
        if (!digit(here())) { fail(); }
        while (digit(here())) {
            var bytes = _bytes;
            var at = _at;
            var end = _size;
            while (at < end) {
                var c = bytes[at];
                if (c < 48 || c > 57) { break; }
                if (out != null) { out.add(c); }
                at++;
            }
            _at = at;
        }
    }

    private function keep(out) {
        if (out != null) { out.add(_bytes[_at]); }
        _at++;
    }

    private function number(kept) {
        var out = kept ? []b : null;
        var whole = true;
        if (here() == 45) { keep(out); }
        if (here() == 48) { keep(out); } else { digits(out); }
        if (here() == 46) {
            keep(out);
            digits(out);
            whole = false;
        }
        var c = here();
        if (c == 101 || c == 69) {
            keep(out);
            c = here();
            if (c == 45 || c == 43) { keep(out); }
            digits(out);
            whole = false;
        }
        if (!kept) { return null; }
        // Longer whole numbers than a Long holds stall the SDK's own decoder.
        if (whole && out.size() > (out[0] == 45 ? 19 : 18)) { fail(); }
        var text = StringUtil.convertEncodedString(out, {:fromRepresentation => StringUtil.REPRESENTATION_BYTE_ARRAY,
            :toRepresentation => StringUtil.REPRESENTATION_STRING_PLAIN_TEXT, :encoding => StringUtil.CHAR_ENCODING_UTF8});
        if (whole) {
            var n = text.toLong();
            return n >= -2147483648l && n <= 2147483647l ? n.toNumber() : n;
        }
        var d = text.toDouble();
        if (d == null) { fail(); }
        var f = d.toFloat();
        return (d < 16777216.0d && d > -16777216.0d) || f.toDouble() == d ? f : d;
    }

    // Checks a string after its opening quote; returns it when kept. The
    // text was a String, so its UTF-8 is already well formed.
    private function string(kept) {
        var out = kept ? []b : null;
        // The limit counts encoded bytes, escapes included, from the opening quote.
        var stop = _total - _size + _at + MAX_STRING;
        var open = true;
        while (open) {
            if (here() < 0) { fail(); }
            var bytes = _bytes;
            var at = _at;
            var end = _size;
            var limit = stop - (_total - end);
            while (at < end) {
                var c = bytes[at];
                if (c == 34) {
                    at++;
                    open = false;
                    break;
                }
                if (c < 32 || at >= limit) { fail(); }
                at++;
                if (c == 92) {
                    if (at >= limit) { fail(); }
                    // Most escapes are one letter inside the window; decoding them
                    // here keeps a reply of 256 escapes within the watchdog.
                    if (at < end && bytes[at] != 117) {
                        _escapes++;
                        if (_escapes > MAX_ESCAPES) { fail(); }
                        c = letter(bytes[at]);
                        at++;
                    } else {
                        _at = at;
                        c = escape();
                        bytes = _bytes;
                        at = _at;
                        end = _size;
                        limit = stop - (_total - end);
                        if (at > limit) { fail(); }
                    }
                    if (out != null) { encode(out, c); }
                } else if (out != null) {
                    out.add(c);
                }
            }
            _at = at;
        }
        return out == null ? null : StringUtil.convertEncodedString(out, {:fromRepresentation => StringUtil.REPRESENTATION_BYTE_ARRAY,
            :toRepresentation => StringUtil.REPRESENTATION_STRING_PLAIN_TEXT, :encoding => StringUtil.CHAR_ENCODING_UTF8});
    }

    private function escape() {
        _escapes++;
        if (_escapes > MAX_ESCAPES) { fail(); }
        var c = here();
        _at++;
        if (c != 117) { return letter(c); }
        c = hex();
        if (c >= 0xd800 && c <= 0xdbff) {
            _escapes++;
            if (_escapes > MAX_ESCAPES) { fail(); }
            need(92);
            need(117);
            var low = hex();
            if (low < 0xdc00 || low > 0xdfff) { fail(); }
            return 0x10000 + ((c - 0xd800) << 10) + low - 0xdc00;
        }
        if (c >= 0xdc00 && c <= 0xdfff) { fail(); }
        return c;
    }

    private function letter(c) {
        switch (c) {
            case 34: return 34;
            case 92: return 92;
            case 47: return 47;
            case 98: return 8;
            case 102: return 12;
            case 110: return 10;
            case 114: return 13;
            case 116: return 9;
        }
        fail();
        return -1;
    }

    private function hex() {
        var value = 0;
        for (var i = 0; i < 4; i++) {
            var c = here();
            _at++;
            if (c >= 48 && c <= 57) { value = value * 16 + c - 48; }
            else if (c >= 65 && c <= 70) { value = value * 16 + c - 55; }
            else if (c >= 97 && c <= 102) { value = value * 16 + c - 87; }
            else { fail(); }
        }
        return value;
    }

    private function encode(out, c) {
        if (c < 0x80) { out.add(c); return; }
        if (c < 0x800) {
            out.add(0xc0 | (c >> 6));
        } else {
            if (c < 0x10000) {
                out.add(0xe0 | (c >> 12));
            } else {
                out.add(0xf0 | (c >> 18));
                out.add(0x80 | ((c >> 12) & 0x3f));
            }
            out.add(0x80 | ((c >> 6) & 0x3f));
        }
        out.add(0x80 | (c & 0x3f));
    }
}
