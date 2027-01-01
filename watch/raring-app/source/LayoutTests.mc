import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.System;
import Toybox.Test;
import Toybox.WatchUi;

// Every page's text boxes, on the 260 px layout, against the size floor, the
// round edge and everything else drawn: arcs, lines, fills, dots and text.
// Shapes keep further in than the edge of the screen, which the case covers.
(:debug)
class LayoutDc {
    // How close a text box may come to each shape, in layout pixels.
    static const ARC_GAP = 3;
    static const GAP = 2;
    // Bare numbers side by side closer than this read as one.
    static const NUMBER_GAP = 5;
    // Nothing drawn reaches past this radius of the screen's 130.
    static const RIM = 122;
    // A scaled screen's font metrics round up to this far into a margin.
    static const ROUNDING = 1;
    // Black left between a page mark and any other shape.
    static const MARK_GAP = 1.5;

    var items = [];
    // Rounded outlines as [left, top, right, bottom], including the pen.
    var outlines = [];
    private var _dc;
    private var _colour = 0xFFFFFF;
    private var _pen = 1;

    function initialize() { _dc = Graphics.createBufferedBitmap({:width => 260, :height => 260}).get().getDc(); }
    private function slack() { return Draw.k == 1.0 ? 0 : ROUNDING; }

    function getWidth() { return 260; }
    function getHeight() { return 260; }
    function setAntiAlias(on) {}
    function setClip(x, y, w, h) {}
    function clearClip() {}
    function setColor(fg, bg) { _colour = fg; }
    function setPenWidth(w) { _pen = w; }
    function clear() {
        items = [];
        outlines = [];
    }
    function getTextWidthInPixels(t, font) { return _dc.getTextWidthInPixels(t, font) / Draw.k; }

    function drawText(x, y, font, t, just) {
        if (t.length() == 0) { return; }
        var k = Draw.k;
        var w = getTextWidthInPixels(t, font);
        var ascent = Graphics.getFontAscent(font) / k;
        var side = just & 3;
        var x0 = side == Graphics.TEXT_JUSTIFY_CENTER ? x - w / 2.0 : side == Graphics.TEXT_JUSTIFY_RIGHT ? x - w : x;
        var base = (just & Graphics.TEXT_JUSTIFY_VCENTER) != 0 ? y - Graphics.getFontHeight(font) / k / 2 + ascent : y + ascent;
        var low = base;
        var tails = ["g", "j", "p", "q", "y", ",", "Q"];
        for (var i = 0; i < tails.size(); i++) {
            if (t.find(tails[i]) != null) { low = base + Graphics.getFontDescent(font) / k; }
        }
        items.add([:text, x0, base - 0.77 * ascent, x0 + w, low, t, ascent]);
    }

    private function add(item) { if (_colour != 0x000000) { items.add(item); } }
    private function fill(x0, y0, x1, y1) { items.add([:fill, x0, y0, x1, y1]); }

    function drawLine(x, y, tx, ty) { add([:line, x, y, tx, ty, _pen]); }

    function drawRectangle(x, y, w, h) {
        drawLine(x, y, x + w, y);
        drawLine(x, y + h, x + w, y + h);
        drawLine(x, y, x, y + h);
        drawLine(x + w, y, x + w, y + h);
    }

    function drawRoundedRectangle(x, y, w, h, r) {
        var half = _pen / 2.0;
        outlines.add([x - half, y - half, x + w + half, y + h + half]);
        var corners = [[x + w - r, y + r, 0], [x + r, y + r, 90], [x + r, y + h - r, 180], [x + w - r, y + h - r, 270]];
        for (var i = 0; i < 4; i++) { add([:corner, corners[i][0], corners[i][1], r, corners[i][2], _pen]); }
        drawLine(x + r, y, x + w - r, y);
        drawLine(x + r, y + h, x + w - r, y + h);
        drawLine(x, y + r, x, y + h - r);
        drawLine(x + w, y + r, x + w, y + h - r);
    }

    function fillRectangle(x, y, w, h) { fill(x, y, x + w, y + h); }
    function fillRoundedRectangle(x, y, w, h, r) {
        var most = w < h ? w / 2.0 : h / 2.0;
        items.add([:fill, x, y, x + w, y + h, r < most ? r : most]);
    }

    function fillPolygon(points) {
        var x0 = points[0][0];
        var y0 = points[0][1];
        var x1 = x0;
        var y1 = y0;
        for (var i = 1; i < points.size(); i++) {
            var p = points[i];
            if (p[0] < x0) { x0 = p[0]; }
            if (p[0] > x1) { x1 = p[0]; }
            if (p[1] < y0) { y0 = p[1]; }
            if (p[1] > y1) { y1 = p[1]; }
        }
        fill(x0, y0, x1, y1);
    }

    function fillCircle(x, y, r) { add([:dot, x, y, r]); }
    function drawCircle(x, y, r) { add([:ring, x, y, r, _pen]); }

    function drawArc(x, y, r, direction, from, to) {
        var sweep = direction == Graphics.ARC_COUNTER_CLOCKWISE ? to - from : from - to;
        while (sweep <= 0) { sweep += 360; }
        add([:arc, x, y, r, direction == Graphics.ARC_COUNTER_CLOCKWISE ? from : to, sweep, _pen]);
    }

    // [ticks, pause marks] drawn: two thick lines and two upright blocks each.
    function marks() {
        var lines = 0;
        var blocks = 0;
        for (var i = 0; i < items.size(); i++) {
            var s = items[i];
            if (s[0] == :line && s[5] == 3) { lines++; }
            if (s[0] == :fill && (s[3] - s[1] - 4).abs() < 0.1 && (s[4] - s[2] - 13).abs() < 0.1) { blocks++; }
        }
        return [lines / 2, blocks / 2];
    }

    // How far (x, y) is outside the box; 0 inside it.
    private function away(t, x, y) {
        var dx = x < t[1] ? t[1] - x : x > t[3] ? x - t[3] : 0;
        var dy = y < t[2] ? t[2] - y : y > t[4] ? y - t[4] : 0;
        return Math.sqrt(dx * dx + dy * dy);
    }

    private function holds(s, t) { return s[1] <= t[1] && s[3] >= t[3] && s[2] <= t[2] && s[4] >= t[4]; }

    private function touches(t, s) {
        // A rounded outline's corners matter only at the rim.
        if (s[0] == :corner) { return false; }
        if (s[0] == :fill) {
            var gap = GAP - slack();
            return !holds(s, t) && s[1] < t[3] + gap && s[3] > t[1] - gap && s[2] < t[4] + gap && s[4] > t[2] - gap;
        }
        if (s[0] == :dot) { return away(t, s[1], s[2]) < s[3] + GAP - slack(); }
        if (s[0] == :line) {
            var dx = s[3] - s[1];
            var dy = s[4] - s[2];
            var steps = (Math.sqrt(dx * dx + dy * dy) / 2).toNumber() + 1;
            for (var i = 0; i <= steps; i++) {
                if (away(t, s[1] + dx * i.toFloat() / steps, s[2] + dy * i.toFloat() / steps) < s[5] / 2.0 + GAP - slack()) { return true; }
            }
            return false;
        }
        var arc = s[0] == :arc;
        var from = arc ? s[4] : 0;
        var sweep = arc ? s[5] : 360;
        var near = (arc ? s[6] : s[4]) / 2.0 + (arc ? ARC_GAP : GAP) - slack();
        for (var a = 0; a <= sweep; a += 2) {
            var at = Math.toRadians(from + a);
            if (away(t, s[1] + s[3] * Math.cos(at), s[2] - s[3] * Math.sin(at)) < near) { return true; }
        }
        return false;
    }

    private function named(s) {
        return s[0] == :text ? "\"" + s[5] + "\"" : s[0].equals(:arc) ? "an arc of radius " + s[3] :
            s[0] == :line ? "a line at " + s[1].toNumber() + "," + s[2].toNumber() :
            s[0] == :fill ? "a fill at " + s[1].toNumber() + "," + s[2].toNumber() :
            s[0] == :corner ? "a rounded corner at " + s[1].toNumber() + "," + s[2].toNumber() :
            "a dot at " + s[1].toNumber() + "," + s[2].toNumber();
    }

    private function number(t) { return t.substring(0, 1).toNumber() != null && t.find(" ") == null; }

    function wrote(t) {
        for (var i = 0; i < items.size(); i++) {
            if (items[i][0] == :text && items[i][5].equals(t)) { return true; }
        }
        return false;
    }

    private function far(x, y) { return Math.sqrt((x - 130) * (x - 130) + (y - 130) * (y - 130)); }

    // Points along a shape's middle, and how far its ink spreads round them.
    private function trace(s) {
        var pts = [];
        if (s[0] == :dot) { return [[[s[1], s[2]]], s[3]]; }
        if (s[0] == :line) {
            var steps = (Math.sqrt((s[3] - s[1]) * (s[3] - s[1]) + (s[4] - s[2]) * (s[4] - s[2])) / 2).toNumber() + 1;
            for (var i = 0; i <= steps; i++) {
                pts.add([s[1] + (s[3] - s[1]) * i.toFloat() / steps, s[2] + (s[4] - s[2]) * i.toFloat() / steps]);
            }
            return [pts, s[5] / 2.0];
        }
        var arc = s[0] == :arc;
        var from = s[0] == :ring ? 0 : s[4];
        var sweep = s[0] == :ring ? 360 : arc ? s[5] : 90;
        for (var a = 0; a <= sweep; a += 2) {
            var at = Math.toRadians(from + a);
            pts.add([s[1] + s[3] * Math.cos(at), s[2] - s[3] * Math.sin(at)]);
        }
        return [pts, (s[0] == :ring ? s[4] : arc ? s[6] : s[5]) / 2.0];
    }

    // The furthest a shape's ink gets from the centre of the screen.
    private function reach(s) {
        var most = 0.0;
        if (s[0] == :text || s[0] == :fill) {
            var r = s[0] == :fill && s.size() > 5 ? s[5] : 0;
            var xs = [s[1] + r, s[3] - r];
            var ys = [s[2] + r, s[4] - r];
            for (var i = 0; i < 4; i++) {
                var d = far(xs[i % 2], ys[i / 2]) + r;
                if (d > most) { most = d; }
            }
            return most;
        }
        var t = trace(s);
        for (var i = 0; i < t[0].size(); i++) {
            var d = far(t[0][i][0], t[0][i][1]) + t[1];
            if (d > most) { most = d; }
        }
        return most;
    }

    // Which of the marks every page can carry this is: the Start mark, the
    // scroll arc, the topic dots on the left or the page dots at the bottom.
    private function mark(s) {
        if (s[0] == :arc) {
            // The Start mark is the outer arc up and to the right.
            if (s[3] > 117 && s[4] >= 15 && s[4] + s[5] <= 60) { return :hint; }
            return s[3] > 100 && s[4] >= -20 && s[4] + s[5] <= 20 ? :scroll : null;
        }
        if (s[0] != :dot || s[3] > 3 || far(s[1], s[2]) < 95) { return null; }
        return s[2] > 225 ? :pages : s[1] < 40 && (s[2] - 130).abs() < 30 ? :topics : null;
    }

    private function between(s, x, y) {
        if (s[0] == :fill || s[0] == :text) { return away(s, x, y); }
        var t = trace(s);
        var least = 999.0;
        for (var i = 0; i < t[0].size(); i++) {
            var d = Math.sqrt((t[0][i][0] - x) * (t[0][i][0] - x) + (t[0][i][1] - y) * (t[0][i][1] - y)) - t[1];
            if (d < least) { least = d; }
        }
        return least;
    }

    // Shapes past the rim, and page marks that run into another shape.
    function rimFaults(page) {
        var found = 0;
        for (var i = 0; i < items.size(); i++) {
            var s = items[i];
            if (s[0] != :text && reach(s) > RIM + 0.05) {
                System.println("rim " + page + ": " + named(s) + " reaches " + reach(s).format("%.1f"));
                found++;
            }
            var kind = mark(s);
            if (kind == null) { continue; }
            var t = trace(s);
            var label = kind == :hint ? "Start" : kind == :scroll ? "scroll" : kind == :topics ? "topic dot" : "page dot";
            for (var j = 0; j < items.size(); j++) {
                var o = items[j];
                if (j == i || o[0] == :text || mark(o) == kind) { continue; }
                for (var n = 0; n < t[0].size(); n++) {
                    if (between(o, t[0][n][0], t[0][n][1]) - t[1] < MARK_GAP) {
                        System.println("rim " + page + ": " + label + " mark runs into " + named(o));
                        found++;
                        break;
                    }
                }
            }
        }
        for (var i = 0; i < outlines.size(); i++) {
            for (var j = i + 1; j < outlines.size(); j++) {
                var a = outlines[i];
                var b = outlines[j];
                if (!holds([:fill, a[0], a[1], a[2], a[3]], [:fill, b[0], b[1], b[2], b[3]]) &&
                    a[0] < b[2] + MARK_GAP && a[2] > b[0] - MARK_GAP && a[1] < b[3] + MARK_GAP && a[3] > b[1] - MARK_GAP) {
                    System.println("rim " + page + ": two outlines run together at y " + b[1].toNumber());
                    found++;
                }
            }
        }
        return found;
    }

    // Prints each fault on the frame just drawn and returns how many there are.
    function faults(page) {
        var floor = Graphics.getFontAscent(Draw.font(Draw.LEAST)) / Draw.k;
        var found = 0;
        var texts = 0;
        for (var i = 0; i < items.size(); i++) {
            var t = items[i];
            if (t[0] == :text) { texts++; }
        }
        if (texts == 0) {
            System.println("layout " + page + ": drew no text");
            found++;
        }
        for (var i = 0; i < items.size(); i++) {
            var t = items[i];
            if (t[0] != :text) { continue; }
            var at = " (" + t[1].toNumber() + "," + t[2].toNumber() + " to " + t[3].toNumber() + "," + t[4].toNumber() + ")";
            var say = "layout " + page + ": \"" + t[5] + "\"" + at;
            if (t[6] < floor) {
                System.println(say + " is under the size floor");
                found++;
            }
            var dx = (t[1] - 130).abs() > (t[3] - 130).abs() ? t[1] - 130 : t[3] - 130;
            var dy = (t[2] - 130).abs() > (t[4] - 130).abs() ? t[2] - 130 : t[4] - 130;
            if (Math.sqrt(dx * dx + dy * dy) > Draw.EDGE + slack()) {
                System.println(say + " crosses the round edge");
                found++;
            }
            // A button or label block under the text hides what was drawn before it.
            var cover = -1;
            for (var j = 0; j < i; j++) { if (items[j][0] == :fill && holds(items[j], t)) { cover = j; } }
            for (var j = cover + 1; j < items.size(); j++) {
                if (j == i) { continue; }
                var s = items[j];
                // Two numbers side by side both round up, so they give up a pixel each.
                var side = (s[0] == :text && number(t[5]) && number(s[5]) ? NUMBER_GAP - slack() : GAP) - slack();
                var hit = s[0] == :text ?
                    j > i && s[1] < t[3] + side && s[3] > t[1] - side && s[2] < t[4] + 1 - slack() && s[4] > t[2] - 1 + slack() : touches(t, s);
                if (hit) {
                    System.println(say + " touches " + named(s));
                    found++;
                }
            }
        }
        return found;
    }
}

(:debug)
module LayoutPages {
    // The widest values each reading can show.
    function widen(d) {
        for (var i = 0; i <= 62; i++) {
            var dd = Store.day(d - i);
            if (dd == null) { continue; }
            if (dd["hv"] != null) { dd["hv"] = 188; }
            if (dd["rh"] != null) { dd["rh"] = 188; }
            if (dd["sl"] != null) { dd["sl"] = 659; }
            if (dd["nd"] != null) { dd["nd"] = 659; }
            if (dd["nb"] != null) { dd["nb"] = 659; }
            if (dd["sdb"] != null) { dd["sdb"] = 180.0; }
            if (dd["rc"] != null) { dd["rc"] = 100; }
            var rows = dd["as"];
            if (rows != null) {
                for (var k = 0; k < rows.size(); k++) {
                    if (rows[k][2] == Act.CARDIO && rows[k][3] >= 0) {
                        rows[k][3] = 188;
                        rows[k][4] = 188;
                    }
                    if (rows[k].size() > 7) { rows[k][7] = [Act.K_GENERIC, Act.K_LIFT, Act.K_BIKE][k % 3]; }
                }
            }
            Store.putDay(d - i, dd);
        }
    }

    function setup(variant, h, m, fixture, extra) {
        fresh();
        // A Wednesday for the widest words.
        var d = variant == :wide ? Calendar.civil(2026, 12, 30) : Calendar.civil(2026, 10, 22);
        var now = local(d, h, m);
        var demo = {"now" => now, "fixture" => variant == :empty ? :empty : fixture};
        var keys = extra.keys();
        for (var i = 0; i < keys.size(); i++) { demo[keys[i]] = extra[keys[i]]; }
        DEMO = demo;
        Source.scheduleFeed = null;
        Pages.Demo.start();
        DEMO = null;
        Store.keep = true;
        Nav.clock = now;
        Stress.part = 0;
        Stress.picked = null;
        Plan.vo2Profile = null;
        return d;
    }

    function recoveryDays(variant, h, m) {
        var d = setup(variant, h, m, :bedtime, {});
        if (variant == :empty) { return; }
        var slept = [430, 405, 465, 440, 390, 455, 470];
        for (var k = 0; k <= 20; k++) {
            var dd = Store.dayOrNew(d - k);
            dd["hv"] = k == 0 ? 52 : 46 + k % 5;
            dd["rh"] = k == 0 ? 52 : 54 + k % 3;
            dd["nd"] = 410 + (k % 4) * 10;
            dd["sl"] = k == 0 ? 440 : slept[k % 7];
            dd["sdb"] = 20.0 + 9 * (k % 7);
            dd["nb"] = 465;
            if (k == 0) { dd["rc"] = 76; }
            Store.putDay(d - k, dd);
        }
        if (variant == :wide) { widen(d); }
        Pages.SleepStory.refresh(Nav.now(), Clock.offset(Nav.now()));
    }

    // The Fell asleep page with these starts, on the clock format given.
    function rhythm(variant, minutes, h24) {
        if (variant != :empty) { putStarts(Nav.context()[:d], minutes, Clock.offset(Nav.now())); }
        var v = topic(:sleep, :rhythm);
        DEMO = {"h24" => h24};
        return v;
    }

    // The reading a Stress page draws is made while the fixture is still named.
    function stressTopic(variant, page) {
        var v = topic(:stress, page);
        if (variant != :empty) { DEMO = {"stressFixture" => true}; }
        v.stress(Nav.context());
        v.stopStress();
        DEMO = null;
        return v;
    }

    function stressDay(variant) {
        var d = setup(variant, 17, 10, :trained, {"stressFixture" => true});
        if (variant == :empty) { return; }
        var dd = Store.day(d);
        var now = Nav.now();
        dd["as"] = [[now - 36000, 42, Act.CARDIO, 30, 4, 90, 20.0, Act.K_RUN], [now - 14400, 24, Act.CARDIO, 0, 0, 40, 4.0, Act.K_WALK],
            [now - 9000, 45, Act.STRENGTH, -1, -1, 80, 20.0, Act.K_LIFT], [now - 4200, 25, Act.CARDIO, -1, -1, 30, 5.0, Act.K_SWIM]];
        Store.putDay(d, dd);
        if (variant == :wide) { widen(d); }
    }

    function act(day, hour, minutes, kind, z2, z45, sport) {
        var dd = Store.dayOrNew(day);
        var rows = dd["as"] == null ? [] : dd["as"];
        rows.add([Clock.start(day, Clock.offset(Nav.now())) + hour * 3600, minutes, kind, z2, z45, 50, 0.0, sport]);
        dd["as"] = rows;
        Store.putDay(day, dd);
    }

    // Goal rows on :running, :last or :review against the highest goals, or
    // the defaults for :zero, with what was done as `state` says.
    function goalRows(screen, state) {
        var d = setup(:usual, 17, 40, :empty, {});
        var ws = Clock.weekStart(d);
        var goals = state == :zero ? [[1, 2], [1, 150], [1, 20]] : [[1, 7], [1, 600], [1, 120]];
        var from = screen == :running ? ws : ws - 7;
        Store.put("gl", goals);
        if (state != :unsaved) { Store.put("wg", [[ws - 7, goals]]); }
        Store.put("rv", {"wk" => screen == :review ? ws - 7 : ws, "set" => goals});
        // Strength sessions, and minutes each in Zone 2 and Zone 4-5.
        var done = state == :zero || state == :none ? null : state == :met ? [7, 600, 120] :
            state == :over ? [14, 1200, 1200] :
            state == :unsaved ? [9, 1200, 1200] : [6, 599, 119];
        var gaps = state == :gaps || state == :sick || state == :unsaved;
        for (var k = from; k < from + 7 && k <= d; k++) {
            if (!gaps) { Store.putDay(k, {"c" => 600}); }
        }
        if (done != null) {
            var rows = [];
            for (var i = 0; i < done[0]; i++) { rows.add([i, 45, Act.STRENGTH, -1, -1, 80]); }
            rows.add([20, 700, Act.CARDIO, done[1], done[2], 90]);
            if (state == :unread) {
                rows.add([21, 30, Act.CARDIO, -1, -1, 90]);
                rows.add([22, 30, Act.UNSURE, -1, -1, 90]);
            }
            var dd = Store.dayOrNew(from);
            dd["as"] = rows;
            if (state == :sick) { dd["sk"] = 1; }
            Store.putDay(from, dd);
        }
        if (screen == :review) { return new Pages.ReviewView(); }
        var v = new PageView(:week);
        v.side = screen == :last ? 3 : 0;
        return v;
    }

    // Faults on goal rows that must draw this many ticks and pause marks.
    function checkRows(screen, state, ticks, pauses) {
        var dc = new LayoutDc();
        var view = goalRows(screen, state);
        view.onUpdate(dc);
        view.onHide();
        var page = screen.toString() + "/" + state.toString();
        var found = dc.faults(page) + dc.rimFaults(page);
        var marks = dc.marks();
        if (marks[0] != ticks || marks[1] != pauses) {
            System.println("layout " + page + ": drew " + marks[0] + " ticks and " + marks[1] + " pause marks");
            found++;
        }
        DEMO = null;
        fresh();
        return found;
    }

    function weekDays(variant) {
        var d = setup(variant, 17, 40, :empty, {});
        if (variant == :empty) { return d; }
        var ws = Clock.weekStart(d);
        var current = [[1, 2], [1, 150], [1, 20]];
        var wide = variant == :wide;
        if (wide) { current = [[1, 1], [1, 150], [1, 20]]; }
        var saved = [];
        for (var w = 0; w < 6; w++) {
            var monday = ws - 7 * (6 - w);
            for (var i = 0; i < 7; i++) {
                if (w == 1 && i > 1 && !wide) { continue; }
                Store.putDay(monday + i, {"sl" => wide ? 480 : 400 + 15 * ((w + i) % 7), "nd" => 480});
            }
            act(monday, 18, 40, Act.STRENGTH, -1, -1, Act.K_LIFT);
            act(monday + 1, 7, 90, Act.CARDIO, !wide ? 100 + 10 * w : w == 4 ? 149 : 150, wide ? 20 : 12, Act.K_RUN);
            if (wide && w == 4) { act(monday + 3, 7, 30, Act.CARDIO, -1, -1, Act.K_RUN); }
            if (w == 2) { var dd = Store.day(monday + 2); dd["sk"] = 1; Store.putDay(monday + 2, dd); }
            saved.add([monday, current]);
        }
        Store.put("wg", saved);
        Store.put("gl", current);
        Store.put("rv", {"wk" => ws, "set" => current});
        act(ws, 6, 32, Act.CARDIO, 25, 0, Act.K_RUN);
        act(ws, 18, 40, Act.STRENGTH, -1, -1, Act.K_LIFT);
        act(ws + 1, 7, 30, Act.CARDIO, 19, 0, Act.K_BIKE);
        act(ws + 2, 12, 40, Act.CARDIO, 0, 0, Act.K_WALK);
        act(ws + 2, 18, 35, Act.CARDIO, -1, -1, Act.K_SWIM);
        act(ws + 2, 20, 8, Act.UNSURE, -1, -1, Act.K_LIFT);
        act(ws + 3, 8, 22, Act.CARDIO, 0, 0, Act.K_WALK);
        act(ws + 3, 15, 26, Act.STRENGTH, -1, -1, Act.K_LIFT);
        act(ws + 3, 16, 28, Act.CARDIO, variant == :wide ? 188 : 18, variant == :wide ? 188 : 8, Act.K_BIKE);
        act(ws + 2, 22, 26, Act.STRENGTH, -1, -1, Act.K_LIFT);
        if (variant == :wide) {
            for (var i = 0; i < 3; i++) { act(ws + i, 9, 600, Act.CARDIO, 188, 188, Act.K_BIKE); }
        }
        return d;
    }

    function biggerDays(variant) {
        var d = setup(variant, 17, 40, :empty, {});
        if (variant == :empty) { return; }
        var now = Nav.now();
        var m = Clock.month(d);
        var wide = variant == :wide;
        Plan.vo2Profile = [1982, 1];
        for (var i = 59; i >= 0; i--) {
            if (i >= 36 && i < 43) { continue; }
            Store.putDay(d - i, {"rh" => (wide ? 180 : 52) + i / 14 + i % 2, "hv" => (wide ? 188 : 47) - i / 12 - i % 3});
        }
        Store.put("monthMeans", {"m" => m, "rh" => [[m - 5, 1865, 30], [m - 4, 1852, 28], [m - 3, 1841, 31]],
            "hv" => [[m - 5, 420, 30], [m - 4, 431, 28], [m - 3, 430, 31]]});
        var vo = wide ? 80 : 43;
        Store.put("vo", [[m - 5, vo], [m - 4, vo + 1], [m - 3, vo + 1], [m - 2, vo + 2], [m - 1, vo + 3], [m, vo + 3]]);
        Store.put("fa", {"days" => [[d - 30, wide ? 888 : 400], [d, wide ? 788 : 395]]});
        var parts = [["vigorousDaysAvg", 2.0, 3.0, 386, 1, false], ["vigorousMinutesAvg", 188.0, 200.0, 380, 1, false],
            ["rhr", 188.0, 52.0, 388, 3, false], ["bodyFat", 58.8, 21.0, 390, 2, false], ["bmi", 38.8, 24.0, 388, 4, true]];
        Store.put("fitnessDetail", {"d" => d, "actual" => wide ? 88 : 44, "best" => wide ? 688 : 375, "parts" => parts});
        Store.put(PersonalReads.KEY, {"version" => 1, "revision" => 1, "key" => "demo"});
        Weight.setUnit(wide ? "lb" : "kg");
        var rows = new [100];
        for (var i = 0; i < rows.size(); i++) {
            var ago = rows.size() - 1 - i;
            if (i % 7 == 1 || i % 7 == 4 || (ago > 40 && ago < 52)) { rows[i] = []; }
            else { rows[i] = [(wide ? 134000 : 77000) - (100 - ago) * 26 + (i * 17 % 11) * 90, (wide ? 588 : 246) - (100 - ago) / 7 + i % 5]; }
        }
        Weight.save(1, d, d - rows.size() + 1, rows, now);
    }

    // Forty days of one weight, or a single reading with nothing to compare.
    function weightChange(d, pounds, steady) {
        Store.put(PersonalReads.KEY, {"version" => 1, "revision" => 1, "key" => "demo"});
        Weight.setUnit(pounds ? "lb" : "kg");
        var rows = new [40];
        for (var i = 0; i < rows.size(); i++) { rows[i] = steady || i == rows.size() - 1 ? [78000, null] : []; }
        Weight.save(1, d, d - rows.size() + 1, rows, Nav.now());
        var v = new Weight.Chart();
        v.reload();
        v.screen = :changes;
        return v;
    }

    function topic(id, page) {
        var v = new PageView(id);
        v.show(id, page);
        return v;
    }

    function build(name, variant) {
        if (name == :today) { setup(variant, 7, 20, :dashboard, {}); return topic(:dashboard, :raring); }
        if (name == :todayWeigh) {
            setup(variant, 7, 20, :dashboard, {"weightFixture" => :nudge});
            return topic(:dashboard, :raring);
        }
        if (name == :checkIn) {
            setup(variant, 7, 20, :empty, {"weightFixture" => :nudge});
            var v = new Weight.CheckIn();
            v.onShow();
            return v;
        }
        var account = [:account, :accountStopped, :accountOff, :accountPhone, :accountBusy];
        if (account.indexOf(name) >= 0) {
            setup(variant, 7, 20, :empty, {});
            var state = name == :accountPhone ? :phone : name == :accountBusy ? :busy : :idle;
            var connection = name == :accountStopped ? :stopped : name == :accountOff ? :off : :connected;
            return new PersonalAppHost.KeyView(new LayoutFlow(state), new LayoutAccount(connection));
        }
        if (name == :todayNight) { recoveryDays(variant, 21, 25); return topic(:dashboard, :raring); }
        if (name == :effort) {
            setup(variant, 19, 40, :made, {});
            return topic(:dashboard, :effort);
        }
        if (name == :fit || name == :fitSel) {
            setup(variant, 17, 20, :trends, variant == :wide ? {"edges" => true} : {});
            var v = topic(:dashboard, :fit);
            if (name == :fitSel) { v.topic().day = 12; }
            return v;
        }
        // The longest lines a picked day can have.
        if (name == :fitEarly || name == :fitEstimate) {
            var d = setup(variant, 17, 20, :trends, {}) - 2;
            var most = Math.pow(Math.E, Math.ln(1.0 + Score.TMAX)) - 1.0;
            Store.putDay(d, name == :fitEarly ? {"c" => 80000, "t" => most + 0.05, "tg" => [86, 100, true]} : {"est" => 1000000.0});
            var v = topic(:dashboard, :fit);
            v.topic().day = 12;
            return v;
        }
        // Two-digit nights met, and the highest and narrowest aims.
        if (name == :fitNear || name == :fitExtremes) {
            setup(variant, 17, 20, :trends, name == :fitNear ? {"near" => true} : {"extremes" => true});
            return topic(:dashboard, :fit);
        }
        if (name == :fitLeftOut) {
            var last = setup(variant, 17, 20, :trends, {"edges" => true}) - 1;
            for (var i = 1; i < 14; i++) { Store.putDay(last - i, {}); }
            return topic(:dashboard, :fit);
        }
        if (name == :readiness) { recoveryDays(variant, 7, 30); return topic(:sleep, :recovery); }
        if (name == :readinessLow) {
            recoveryDays(variant, 7, 30);
            var dd = Store.dayOrNew(Nav.context()[:d]);
            dd["rc"] = 42;
            dd["sl"] = 340;
            dd["nd"] = 480;
            dd["hv"] = 31;
            dd["rh"] = 61;
            Store.putDay(Nav.context()[:d], dd);
            return topic(:sleep, :recovery);
        }
        if (name == :readinessPart) {
            setup(variant, 6, 10, :waitingForHrv, {"connected" => true});
            return topic(:sleep, :recovery);
        }
        if (name == :longerShort) {
            biggerDays(variant);
            var m = Clock.month(Nav.context()[:d]);
            Store.put("monthMeans", {"m" => m, "rh" => [[m - 1, variant == :wide ? 1880 : 541, 30]],
                "hv" => [[m - 1, variant == :wide ? 180 : 430, 30]]});
            var v = new PageView(:bigger);
            v.side = 0;
            return v;
        }
        if (name == :readinessWait) {
            setup(variant, 8, 20, :trained, {"connected" => true});
            return topic(:sleep, :recovery);
        }
        if (name == :night) { recoveryDays(variant, 7, 30); return topic(:sleep, :night); }
        if (name == :nightOut) {
            var d = setup(variant, 7, 30, :bedtime, {});
            recoveryDays(variant, 7, 30);
            var dd = Store.dayOrNew(d);
            dd["hv"] = 20;
            dd["rh"] = 75;
            Store.putDay(d, dd);
            return topic(:sleep, :night);
        }
        if (name == :nightWaiting) {
            var d = setup(variant, 7, 30, :bedtime, {});
            recoveryDays(variant, 7, 30);
            Store.put(PersonalReads.KEY, {"version" => 1, "revision" => 1, "key" => "demo"});
            Store.putDay(d, {});
            return topic(:sleep, :night);
        }
        if (name == :sleepNeed) { recoveryDays(variant, 7, 30); return topic(:sleep, :sleep); }
        if (name == :debt) { recoveryDays(variant, 7, 30); return topic(:sleep, :debt); }
        if (name == :tonight) { recoveryDays(variant, 20, 0); return topic(:sleep, :tonight); }
        if (name == :rhythm) { recoveryDays(variant, 21, 25); return topic(:sleep, :rhythm); }
        // The widest span and times, a single night, and starts far from midnight.
        if (name == :rhythmSpan || name == :rhythmSpan24) {
            recoveryDays(variant, 21, 25);
            return rhythm(variant, [-480, -1, 0, null, -120, 1, 239], name == :rhythmSpan24);
        }
        if (name == :rhythmOne) { recoveryDays(variant, 21, 25); return rhythm(variant, [null, null, null, null, null, null, -1], false); }
        if (name == :rhythmEvening) { recoveryDays(variant, 21, 25); return rhythm(variant, [-300, -240, null, -270, -300, null, -250], false); }
        if (name == :rhythmMorning) { recoveryDays(variant, 21, 25); return rhythm(variant, [130, 200, null, 150, 130, null, 239], true); }
        if (name == :need) { recoveryDays(variant, 21, 25); return new Pages.RecoveryPushedView(:need); }
        if (name == :cue) { recoveryDays(variant, 21, 25); return new Pages.RecoveryPushedView(:cue); }
        if (name == :wind) {
            recoveryDays(variant, 22, 30);
            var v = topic(:sleep, :tonight);
            v.openWind(Nav.context());
            return v;
        }
        if (name == :lasthour) { stressDay(variant); return stressTopic(variant, :stress); }
        if (name == :stressday) { stressDay(variant); return stressTopic(variant, :stressday); }
        if (name == :stressranges) { stressDay(variant); return stressTopic(variant, :stressranges); }
        if (name == :window || name == :windowLate || name == :acts || name == :act) {
            stressDay(variant);
            var v = stressTopic(variant, :stressday);
            Stress.part = name == :window ? 0 : 2;
            return new Pages.StressDetailView(v, name == :window || name == :windowLate ? :stressWindow : name == :acts ? :stressActs : :stressAct);
        }
        var week = [:week, :days, :scores, :lastWeek];
        if (week.indexOf(name) >= 0) {
            weekDays(variant);
            var v = new PageView(:week);
            v.side = week.indexOf(name);
            return v;
        }
        if (name == :daysSunday) {
            Nav.clock = local(Clock.weekStart(weekDays(variant)) + 6, 20, 0);
            var v = new PageView(:week);
            v.side = 1;
            return v;
        }
        if (name == :day) { weekDays(variant); return new Pages.WeekDayView(Nav.context()[:d]); }
        if (name == :counted) { weekDays(variant); return new Pages.WeekCountedView(1); }
        if (name == :sumSleep) { weekDays(variant); return new Pages.WeekSumsView(5, false); }
        if (name == :sumGoals) { weekDays(variant); return new Pages.WeekSumsView(5, true); }
        if (name == :sumGaps) {
            // Missing days and an unread workout in one week.
            var d = weekDays(variant);
            act(Clock.weekStart(d) - 11, 7, 30, Act.CARDIO, -1, -1, Act.K_RUN);
            return new Pages.WeekSumsView(4, true);
        }
        if (name == :lastSick) {
            var d = weekDays(variant);
            act(Clock.weekStart(d) - 7, 12, 30, Act.CARDIO, 0, 0, Act.K_WALK);
            var dd = Store.dayOrNew(Clock.weekStart(d) - 7);
            dd["sk"] = 1;
            Store.putDay(Clock.weekStart(d) - 7, dd);
            var v = new PageView(:week);
            v.side = 3;
            return v;
        }
        if (name == :lastNone) {
            var d = weekDays(variant);
            var ws = Clock.weekStart(d) - 7;
            for (var i = 0; i < 7; i++) { Store.putDay(ws + i, {"c" => 0}); }
            Store.putDay(ws, {"sk" => 1});
            var v = new PageView(:week);
            v.side = 3;
            return v;
        }
        if (name == :edit) { weekDays(variant); return new Pages.WeekGoalsView(); }
        var bigger = [:longer, :vo2, :vo2trend, :rhr, :hrv, :age, :weight, :fat];
        if (bigger.indexOf(name) >= 0) {
            biggerDays(variant);
            var v = new PageView(:bigger);
            v.side = bigger.indexOf(name);
            return v;
        }
        if (VISITS.indexOf(name) >= 0) { return visiting(name, variant); }
        var factors = [:factors, :factorsFat, :factorsRhr, :factorsMinutes, :factorsStale, :factorsMet, :factorsBare];
        var factor = factors.indexOf(name);
        if (factor >= 0) {
            biggerDays(variant);
            var detail = Plan.ageNow(Nav.context()[:d])[:detail];
            if (detail == null) { return null; }
            if (name == :factorsMet) { return new Pages.Factors([["rhr", 48.0, 52.0, 388, 1, false]]); }
            if (name == :factorsBare) { return new Pages.Factors([["bmi", 24.6, null, null, null, false]]); }
            var v = new Pages.Factors(detail["parts"]);
            v.top = factor;
            return v;
        }
        if (name == :fatChanges) {
            biggerDays(variant);
            var v = new Weight.Chart();
            v.reload();
            v.selectMetric();
            v.screen = :changes;
            return v;
        }
        if (name == :weightLevel || name == :weightThin) {
            var d = setup(variant, 17, 40, :empty, {});
            var v = weightChange(d, variant == :wide, name == :weightLevel);
            return v;
        }
        var chart = [:weightTrend, :weightChanges, :weightReading];
        if (chart.indexOf(name) >= 0) {
            biggerDays(variant);
            var v = new Weight.Chart();
            v.reload();
            v.screen = [:trend, :changes, :reading][chart.indexOf(name)];
            return v;
        }
        if (name == :made) { setup(variant, 19, 40, :made, {}); return new PageView(:made); }
        var mornings = [:morning, :morningDetail, :morningReady, :morningBare, :morningMore, :morningFailed];
        var morning = mornings.indexOf(name);
        if (morning >= 0) {
            var d = setup(variant, 9, 20, :empty, {"mornings" => true});
            if (name == :morningReady) {
                Store.putDay(d, {"sl" => 440, "hv" => 52, "rc" => 76});
                Store.put(Pages.MorningPage.KEY, [[d - 1, 14460, 3, 3, 9, 30000, 3, 27600, 27700, 27800, null, 200, 30000, null],
                    [d, 14460, 33, 31, 109, 30000, 27, 27600, 27700, 27800, null, 200, 30000, null]]);
            }
            if (name == :morningBare) { Store.put(Pages.MorningPage.KEY, [[d - 2, 0, 0, 0, 2, 30000, 0, null, null, null, null, null, null, null]]); }
            if (name == :morningMore || name == :morningFailed) {
                // The longest lines and the latest screen position a failure can take.
                Store.put(Pages.MorningPage.KEY, [[d, 14460, 33, 31, 288, 86100, 109, null, null, null, null, -1002, 86100, -1002,
                    [-1001, 86100, -403], [3, -1002, local(d, 23, 55)], [4, -1001, local(d, 23, 55)]]]);
            }
            var v = new Pages.MorningPage.MorningView();
            v.details = name == :morningDetail || name == :morningMore || name == :morningFailed;
            v.failed = name == :morningFailed;
            return v;
        }
        if (name == :review) { setup(variant, 7, 20, :review, {}); return new Pages.ReviewView(); }
        if (name == :reviewPart) {
            // A sick week with every goal short: the longest rows.
            var d = setup(variant, 7, 20, :review, {});
            var ws = Clock.weekStart(d) - 7;
            var minutes = variant == :wide ? 130 : 110;
            for (var i = 1; i < 7; i++) { Store.putDay(ws + i, {}); }
            Store.putDay(ws, {"sk" => 1, "as" => [[1, 45, Act.STRENGTH, -1, -1, 80], [2, 150, Act.CARDIO, minutes, 12, 10]]});
            return new Pages.ReviewView();
        }
        if (name == :reviewNone || name == :reviewNoneSick || name == :reviewGaps) {
            var d = setup(variant, 7, 20, :review, {});
            var ws = Clock.weekStart(d) - 7;
            for (var i = 0; i < 7; i++) { Store.putDay(ws + i, {"c" => 0}); }
            if (name == :reviewNoneSick) { Store.putDay(ws, {"sk" => 1}); }
            if (name == :reviewGaps) { Store.putDay(ws, {"c" => 600}); }
            return new Pages.ReviewView();
        }
        var edits = [:reviewEdit, :reviewEditing, :reviewZone, :reviewHard, :reviewPill, :reviewOff];
        var edit = edits.indexOf(name);
        if (edit >= 0) {
            setup(variant, 7, 20, :review, {});
            var v = new Pages.ReviewView();
            v.pick();
            if (name == :reviewEditing || name == :reviewZone) { v.move(1); }
            if (name == :reviewEditing) { v.pick(); }
            if (name == :reviewHard) { v.move(1); v.move(1); }
            if (name == :reviewPill) { v.move(-1); }
            // Up past a goal's limit turns it off.
            if (name == :reviewOff) {
                v.pick();
                for (var i = 0; i < 60 && v.editor.set[Goals.STRENGTH][0] == 1; i++) { v.move(-1); }
            }
            return v;
        }
        var checks = [:checkIn, :checkInNone, :checkInDone, :checkInWait, :checkInLoading];
        var checkIn = checks.indexOf(name);
        if (checkIn >= 0) {
            var d = setup(variant, 7, 20, :empty, {"weightFixture" => name == :checkIn ? :nudge : :steady});
            Weight.settings(name == :checkInNone ? 14 : 7);
            if (name == :checkInNone) {
                var rows = new [14];
                for (var i = 0; i < rows.size(); i++) { rows[i] = []; }
                Weight.save(1, d, d - 13, rows, Nav.now());
            }
            if (name == :checkInWait || name == :checkInLoading) { Weight.save(1, d - 3, d - 9, [[78000, null], [], [], [], [], [], []], Nav.now() - 3 * Clock.DAY); }
            Connect.transport = new WeightTestTransport();
            var v = new Weight.CheckIn();
            v.onShow();
            if (name == :checkInDone) { v.done(200); }
            if (name == :checkInWait) { v.done(500); }
            Connect.transport = null;
            return v;
        }
        setup(variant, 7, 20, :empty, {});
        return new Menu.AboutView();
    }

    // The states a visit's weight read passes through, with one reading or none. Apart from
    // build(), whose frame the simulator's stack already strains under.
    const VISITS = [:longerChecking, :weightNoneChecking, :weightChecking, :weightFailed, :weightAged, :chartChecking];
    function visiting(name, variant) {
        biggerDays(variant);
        var now = Nav.now();
        var d = PersonalReads.today(now);
        Store.drop(Weight.HISTORY_KEY);
        if (name != :longerChecking && name != :weightNoneChecking && name != :chartChecking && variant != :empty) {
            Weight.save(1, d - 2, d - 2, [[variant == :wide ? 134000 : 77000, null]], now - 2 * Clock.DAY);
            if (name != :weightChecking) { Weight.asked(1, now); }
            if (name == :weightFailed) { Weight.failed(1); }
        }
        Store.put(PersonalForegroundReads.IMPORTED, {"revision" => 1, "end" => d});
        Store.put("ga", now);
        Connect.clock = now;
        Connect.transport = new WeightTestTransport();
        if (name == :chartChecking) { return new Weight.Chart(); }
        var v = new PageView(:bigger);
        v.side = name == :longerChecking ? 0 : 6;
        return v;
    }

    // Draws each page with ordinary, widest and no readings.
    function check(names) {
        var dc = new LayoutDc();
        var found = 0;
        var variants = [:usual, :wide, :empty];
        for (var v = 0; v < variants.size(); v++) {
            for (var i = 0; i < names.size(); i++) {
                var view = build(names[i], variants[v]);
                if (view == null) { continue; }
                // An owed weekly review stands in front of every other page.
                var today = Nav.context()[:d];
                if (!(view instanceof Pages.ReviewView) && Snap.reviewOwed(today) != null) {
                    Store.put("rv", {"wk" => Clock.weekStart(today), "set" => Goals.settings()});
                }
                dc.items = [];
                dc.outlines = [];
                view.onUpdate(dc);
                view.onHide();
                var page = names[i].toString() + "/" + variants[v].toString();
                found += dc.faults(page) + dc.rimFaults(page);
            }
        }
        DEMO = null;
        fresh();
        return found;
    }
}

(:debug)
class LayoutFlow {
    var state;
    var busyReason = null;
    var retryAt = 0;
    function initialize(state) { me.state = state; }
    function keyEnd() { return "WmW8"; }
}

(:debug)
class LayoutAccount {
    private var _connection;
    function initialize(connection) { _connection = connection; }
    function connection() { return _connection; }
}

(:test)
function todayTextKeepsItsSizeAndSpace(logger as Test.Logger) as Boolean {
    Test.assertEqual(0, LayoutPages.check([:today, :todayNight, :todayWeigh, :effort, :fit, :fitSel, :fitEarly, :fitEstimate, :fitLeftOut, :fitNear, :fitExtremes, :made, :morning, :review, :about,
        :checkIn, :account, :accountStopped, :accountOff, :accountPhone, :accountBusy,
        :morningDetail, :morningReady, :morningBare, :morningMore, :morningFailed, :reviewPart, :reviewNone, :reviewNoneSick, :reviewGaps, :reviewEdit, :reviewEditing, :reviewZone, :reviewHard,
        :reviewPill, :reviewOff, :checkInNone, :checkInDone, :checkInWait, :checkInLoading]));
    return true;
}

(:test)
function sleepTextKeepsItsSizeAndSpace(logger as Test.Logger) as Boolean {
    Test.assertEqual(0, LayoutPages.check([:readiness, :readinessLow, :readinessWait, :readinessPart, :night, :nightOut, :nightWaiting, :sleepNeed, :debt, :tonight, :rhythm, :rhythmSpan, :rhythmSpan24, :rhythmOne, :rhythmEvening, :rhythmMorning, :need, :cue, :wind]));
    return true;
}

(:test)
function stressTextKeepsItsSizeAndSpace(logger as Test.Logger) as Boolean {
    Test.assertEqual(0, LayoutPages.check([:lasthour, :stressday, :stressranges, :window, :windowLate, :acts, :act]));
    return true;
}

(:test)
function lastHourGapStaysInsideTheRound(logger as Test.Logger) as Boolean {
    fresh();
    var d = Calendar.civil(2027, 1, 19);
    var at = local(d, 12, 8);
    Nav.clock = at;
    var read = new Stress.Read(at, Clock.offset(at), true);
    feedStress(read, at - 3600, local(d, 11, 28), 40);
    feedStress(read, local(d, 11, 49), at, 40);
    var dc = new LayoutDc();
    Stress.drawLastHour(dc, daySession(read), Nav.context());
    Test.assert(dc.wrote("No readings") && !dc.wrote("No history"));
    Test.assertEqual(0, dc.faults("lasthour/gap"));
    fresh();
    return true;
}

(:test)
function stressTodayStatesKeepTheirSpace(logger as Test.Logger) as Boolean {
    fresh();
    // The last is 11 am on; arithmetic inside a nested literal crashes monkeyc.
    var states = [[], [[0, 60], [3600, 30]], [[0, 40], [180, 42]], [[0, 40], [180, 42], [3600, 80]],
        [[0, 60], [180, 62]], [[-7200, 60], [-7020, 60]], [[0, 80]], [[14400, 40], [14580, 42]]];
    var dc = new LayoutDc();
    for (var sick = 0; sick < 2; sick++) {
        if (sick == 1) { Store.put("sk", 1); }
        for (var i = 0; i < states.size(); i++) {
            var s = stressToday(states[i]);
            for (var page = 0; page < 3; page++) {
                dc.items = [];
                dc.outlines = [];
                var name = "today/" + sick + "/" + i + "/" + page;
                if (page == 2) {
                    Stress.part = 0;
                    Stress.drawPart(dc, s, Nav.context());
                } else {
                    if (page == 0) { Stress.drawToday(dc, s, Nav.context()); }
                    else { Stress.drawRanges(dc, s, Nav.context()); }
                    Draw.dots(dc, 5, 1, 118);
                    Draw.pageDots(dc, 3, page + 1);
                    Draw.startHint(dc);
                }
                Test.assertEqual(0, dc.faults(name) + dc.rimFaults(name));
            }
        }
    }
    fresh();
    return true;
}

// Readings from noon on leave 7-11 unread; calm ones at 7 are a measured zero.
(:test)
function unreadPartOfTheDayIsNotZero(logger as Test.Logger) as Boolean {
    fresh();
    var d = Calendar.civil(2027, 1, 19);
    var at = local(d, 17, 0);
    Nav.clock = at;
    Stress.part = 0;
    var seven = local(d, 7, 0);
    var froms = [local(d, 12, 0), seven];
    var dc = new LayoutDc();
    for (var i = 0; i < froms.size(); i++) {
        var read = new Stress.Read(at, Clock.offset(at), true);
        feedStress(read, froms[i], froms[i] + 3600, 20);
        dc.items = [];
        dc.outlines = [];
        Stress.drawPart(dc, daySession(read), Nav.context());
        Test.assertEqual(i == 1, dc.wrote("0 min"));
        Test.assertEqual(i == 0, dc.wrote("No readings"));
        Test.assertEqual(0, dc.faults("window/" + (i == 0 ? "unread" : "calm")));
    }
    fresh();
    return true;
}

(:test)
function weekTextKeepsItsSizeAndSpace(logger as Test.Logger) as Boolean {
    Test.assertEqual(0, LayoutPages.check([:week, :days, :daysSunday, :scores, :lastWeek, :day, :counted, :sumSleep, :sumGoals, :sumGaps, :lastSick, :lastNone, :edit]));
    // Screen, state, ticks, pause marks.
    var rows = [
        [:running, :zero, 0, 0], [:running, :none, 0, 0], [:running, :met, 3, 0], [:running, :over, 3, 0],
        [:running, :short, 0, 0], [:running, :gaps, 0, 0], [:running, :sick, 0, 0], [:running, :unread, 0, 0],
        [:last, :met, 3, 0], [:last, :over, 3, 0], [:last, :short, 0, 0], [:last, :gaps, 0, 0],
        [:last, :sick, 0, 0], [:last, :unsaved, 0, 0], [:last, :unread, 0, 0],
        [:review, :met, 3, 0], [:review, :over, 3, 0], [:review, :short, 0, 0], [:review, :gaps, 0, 0],
        [:review, :sick, 0, 4], [:review, :unread, 0, 0]];
    var found = 0;
    for (var i = 0; i < rows.size(); i++) {
        found += LayoutPages.checkRows(rows[i][0], rows[i][1], rows[i][2], rows[i][3]);
    }
    Test.assertEqual(0, found);
    return true;
}

(:test)
function biggerTextKeepsItsSizeAndSpace(logger as Test.Logger) as Boolean {
    Test.assertEqual(0, LayoutPages.check([:longerChecking, :weightNoneChecking, :weightChecking, :weightFailed, :weightAged, :chartChecking,
        :longer, :longerShort, :vo2, :vo2trend, :rhr, :hrv, :age, :weight, :fat, :factors,
        :weightTrend, :weightChanges, :weightReading,
        :factorsFat, :factorsRhr, :factorsMinutes, :factorsStale, :factorsMet, :factorsBare, :fatChanges, :weightLevel, :weightThin]));
    return true;
}

(:debug)
function monthChangeFaults(variant, metric) {
    LayoutPages.biggerDays(variant);
    var page = Plan.weightPage(Nav.context(), metric, 30);
    Test.assert(page[:change] != null);
    var dc = new LayoutDc();
    Pages.drawWeight(dc, page);
    return dc.rimFaults("weightMonth/" + variant + "/" + metric);
}

// The Weight topic opens on six months, so the list above never draws the line under a change.
(:test)
function weightMonthChangeStaysInsideTheRound(logger as Test.Logger) as Boolean {
    var found = monthChangeFaults(:usual, Weight.WEIGHT) + monthChangeFaults(:usual, Weight.FAT) +
        monthChangeFaults(:wide, Weight.WEIGHT) + monthChangeFaults(:wide, Weight.FAT);
    Test.assertEqual(0, found);
    DEMO = null;
    fresh();
    return true;
}
