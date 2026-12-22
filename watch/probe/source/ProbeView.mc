import Toybox.Graphics;
import Toybox.Lang;
import Toybox.WatchUi;

// Title and build ID on top, the probe's lines in the middle, position at the
// bottom. Up/down (or swipes) scroll; select runs the probe again.
class ProbeView extends WatchUi.View {
    private var _probe as Probe;
    private var _first as Number = 0;
    private var _rows as Number = 1;

    function initialize(probe as Probe) {
        View.initialize();
        _probe = probe;
    }

    function scroll(pages as Number) as Void {
        var last = _probe.lines.size() - _rows;
        _first += pages * (_rows - 1);
        if (_first > last) {
            _first = last;
        }
        if (_first < 0) {
            _first = 0;
        }
        WatchUi.requestUpdate();
    }

    function reset() as Void {
        _first = 0;
    }

    function onUpdate(dc as Dc) as Void {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var font = Graphics.FONT_XTINY;
        var lh = dc.getFontHeight(font);
        var cx = w / 2;
        var center = Graphics.TEXT_JUSTIFY_CENTER;

        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        dc.drawText(cx, h / 20, font, "RARING PROBE", center);
        dc.setColor(Graphics.COLOR_YELLOW, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h / 20 + lh, font, BUILD_ID, center);

        var top = h / 20 + 2 * lh + 4;
        var bottom = h - h / 20 - lh - 4;
        _rows = (bottom - top) / lh;
        var lines = _probe.lines;
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        for (var i = 0; i < _rows && _first + i < lines.size(); i++) {
            dc.drawText(cx, top + i * lh, font, lines[_first + i], center);
        }

        var status = _probe.done
            ? (_first + 1) + "-" + (_first + _rows < lines.size() ? _first + _rows : lines.size()) + "/" + lines.size()
            : "probing...";
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, bottom + 4, font, status, center);
    }
}

class ProbeDelegate extends WatchUi.BehaviorDelegate {
    private var _view as ProbeView;
    private var _probe as Probe;

    function initialize(view as ProbeView, probe as Probe) {
        BehaviorDelegate.initialize();
        _view = view;
        _probe = probe;
    }

    function onNextPage() as Boolean {
        _view.scroll(1);
        return true;
    }

    function onPreviousPage() as Boolean {
        _view.scroll(-1);
        return true;
    }

    function onSelect() as Boolean {
        if (_probe.done) {
            _view.reset();
            _probe.start();
        }
        return true;
    }
}
