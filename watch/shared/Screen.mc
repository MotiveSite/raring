import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.System;

// The face and the watch app lay their screens out on a 260 px round canvas,
// the fēnix 9 Pro Solar 47 mm's. Another screen gets the same layout scaled to
// its own width: `canvas` hands a layout the dc itself when the screen is 260
// px, and otherwise a ScaledDc that takes the layout's 260 px coordinates and
// draws them at the screen's.
module Screen {
    const DESIGN = 260;

    // Only AMOLED and LCD expose display modes; our watches are AMOLED or MIP.
    function amoled() as Boolean { return System has :getDisplayMode; }

    // How many screen pixels one layout pixel takes.
    function scale(dc) as Float { return dc.getWidth() / DESIGN.toFloat(); }

    function canvas(dc) { return dc.getWidth() == DESIGN ? dc : new ScaledDc(dc, scale(dc)); }

    function layoutPixel(v, k) { return k == 1.0 ? v : Math.floor(v / k).toNumber(); }
}

// Translate layout coordinates into screen coordinates. Fonts are already at
// screen size; their measured widths come back in layout pixels.
class ScaledDc {
    private var _dc;
    private var _k;

    function initialize(dc, k) { _dc = dc; _k = k; }

    function getWidth() as Number { return Screen.DESIGN; }
    function setAntiAlias(on) as Void { _dc.setAntiAlias(on); }
    function setColor(foreground, background) as Void { _dc.setColor(foreground, background); }
    function clear() as Void { _dc.clear(); }
    function setClip(x, y, w, h) as Void { _dc.setClip(_px(x), _px(y), _span(x, w), _span(y, h)); }
    function setPenWidth(w) as Void { _dc.setPenWidth(w == 0 ? 0 : _px(w)); }

    private function _px(v) as Number { return Math.round(v * _k).toNumber(); }
    private function _span(from, length) as Number {
        var w = _px(from + length) - _px(from);
        return w < 1 && length > 0 ? 1 : w;
    }

    function fillRectangle(x, y, w, h) as Void { _dc.fillRectangle(_px(x), _px(y), _span(x, w), _span(y, h)); }
    function drawRectangle(x, y, w, h) as Void { _dc.drawRectangle(_px(x), _px(y), _span(x, w), _span(y, h)); }
    function fillRoundedRectangle(x, y, w, h, r) as Void { _dc.fillRoundedRectangle(_px(x), _px(y), _span(x, w), _span(y, h), _px(r)); }
    function drawRoundedRectangle(x, y, w, h, r) as Void { _dc.drawRoundedRectangle(_px(x), _px(y), _span(x, w), _span(y, h), _px(r)); }
    function fillCircle(x, y, r) as Void { _dc.fillCircle(_px(x), _px(y), _px(r)); }
    function drawCircle(x, y, r) as Void { _dc.drawCircle(_px(x), _px(y), _px(r)); }
    function drawLine(x1, y1, x2, y2) as Void { _dc.drawLine(_px(x1), _px(y1), _px(x2), _px(y2)); }
    function drawArc(x, y, r, direction, from, to) as Void { _dc.drawArc(_px(x), _px(y), _px(r), direction, from, to); }

    function fillPolygon(points) as Void {
        var scaled = [];
        for (var i = 0; i < points.size(); i++) { scaled.add([_px(points[i][0]), _px(points[i][1])]); }
        _dc.fillPolygon(scaled);
    }

    function drawText(x, y, font, text, justification) as Void { _dc.drawText(_px(x), _px(y), font, text, justification); }
    function drawBitmap(x, y, bitmap) as Void { _dc.drawBitmap(_px(x), _px(y), bitmap); }

    function getTextWidthInPixels(text, font) as Float { return _dc.getTextWidthInPixels(text, font) / _k; }
}
