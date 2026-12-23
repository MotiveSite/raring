import Toybox.Complications;
import Toybox.Graphics;
import Toybox.Lang;

module Live {
    const HR = 1;
    const STRESS = 2;
    var _hrId = null;
    var _stressId = null;
    var _lastWasHr = false;
    var _text = null;
    var _textW = 0;
    var _dashW = 0;
    var _font = null;
    var _textY = 0;
    var _inkY = 0;
    var _fg = null;
    var _bg = null;
    var _heart = null;
    var _heartTop = 0;
    var _prefixW = 0;
    var _slotX = 0;

    function reset() as Void {
        _hrId = null; _stressId = null; _lastWasHr = false;
        _heart = null; _font = null; _text = null;
    }

    function prepare(dc, m) {
        reset();
        if (FaceFields.selected(false).equals("stress") && !m[:recording]) {
            _stressId = new Complications.Id(Complications.COMPLICATION_TYPE_STRESS);
        }
        var i = Config.slots().indexOf("hr");
        if (i < 0) { return; }
        var style = Style.r;
        _hrId = new Complications.Id(Complications.COMPLICATION_TYPE_HEART_RATE);
        _font = style.font(i, "hr");
        var base = style.baseline(i);
        _textY = base - Ui.ascent(_font);
        // col_val's digit ink starts 17 px above the baseline and is 18 px high.
        _inkY = base - 17;
        _dashW = dc.getTextWidthInPixels("-", _font);
        _text = Data.n0(m[:r][:hr]);
        _textW = width(dc, _text);
        _fg = Theme.fg(m[:light]); _bg = Theme.bg(m[:light]);
        _prefixW = ColumnIcons.width(Icons.HEART) + style.gap(i, "hr");
        _slotX = style.slotLeft(i);
        if (i == 2) {
            _heart = ColumnIcons.bitmap(Icons.HEART, m[:light]);
            _heartTop = ColumnIcons.top(Icons.HEART, i);
        }
    }

    function width(dc, s) { return s.equals("--") ? 2 * _dashW + 3 : dc.getTextWidthInPixels(s, _font); }
    function left(w) { return _heart == null ? _slotX : 130 - (_prefixW + w) / 2; }

    function heartRate(dc, m) {
        if (_hrId == null) { return false; }
        var hr = Data.num(Data.garminId(Complications.COMPLICATION_TYPE_HEART_RATE, _hrId));
        if (hr == m[:r][:hr]) { return false; }
        m[:r][:hr] = hr;
        var next = hr instanceof Lang.Number ? hr.toString() : Data.n0(hr);
        if (next.equals(_text)) { return false; }
        var w = width(dc, next);
        var oldLeft = left(_textW);
        var newLeft = left(w);
        var moveIcon = oldLeft != newLeft;
        var x = Ui.min(oldLeft, newLeft) + (moveIcon ? 0 : _prefixW);
        var end = Ui.max(oldLeft + _prefixW + _textW, newLeft + _prefixW + w);
        // Scaled glyphs can round outwards by a native pixel at either edge.
        var pad = Ui.k == 1.0 ? 0 : 1;
        dc.setClip(x, _inkY - pad, end - x, 18 + 2 * pad);
        dc.setColor(_fg, _bg); dc.clear();
        dc.setColor(_fg, Graphics.COLOR_TRANSPARENT);
        if (moveIcon) { dc.drawBitmap(newLeft, _heartTop, _heart); }
        var digits = newLeft + _prefixW;
        if (next.equals("--")) {
            dc.drawText(digits, _textY, _font, "-", Graphics.TEXT_JUSTIFY_LEFT);
            dc.drawText(digits + _dashW + 3, _textY, _font, "-", Graphics.TEXT_JUSTIFY_LEFT);
        } else {
            dc.drawText(digits, _textY, _font, next, Graphics.TEXT_JUSTIFY_LEFT);
        }
        _text = next; _textW = w;
        return true;
    }

    function stress(dc, m) {
        if (_stressId == null) { return false; }
        var level = null;
        if (DEMO != null && DEMO["n"] != null && DEMO["n"].hasKey("sn")) {
            level = DEMO["n"]["sn"];
        } else {
            var c = Data.num(Data.garminId(Complications.COMPLICATION_TYPE_STRESS, _stressId));
            // Rolling/history fallbacks and the activity timer are read on
            // full updates. Never fetch history during a partial callback.
            if (c == null) { return false; }
            level = c.toNumber();
        }
        var old = m[:level];
        if (old == level) { return false; }
        m[:level] = level;
        return Style.r.stressPartial(dc, m, old, level);
    }

    function partial(dc, m) {
        // One region per tick: MIP transfer costs their vertical span. Give
        // stress first choice after an HR draw, so changing HR cannot starve it.
        if (_lastWasHr && stress(dc, m)) { _lastWasHr = false; return STRESS; }
        if (heartRate(dc, m)) { _lastWasHr = true; return HR; }
        if (!_lastWasHr && stress(dc, m)) { return STRESS; }
        _lastWasHr = false;
        dc.setClip(0, 0, 1, 1);
        return 0;
    }
}
