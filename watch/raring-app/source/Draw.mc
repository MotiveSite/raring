import Toybox.Application.Storage;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.System;
import Toybox.Time;
import Toybox.Time.Gregorian;
import Toybox.Weather;

// Shared app theme,
// text placed by its baseline, the pill, page dots, the START hint, the
// list band, the status icons. Foreground only.
module Draw {
    var light = false;
    // An AMOLED screen is always black: it has no light theme.
    var amoled = Screen.amoled();
    // Screen pixels per layout pixel. Layouts are drawn on a 260 px canvas
    // (Screen.canvas); fonts and tap positions take this factor.
    var k = System.getDeviceSettings().screenWidth / 260.0;
    var ink = 0xFFFFFF;
    var paper = 0x000000;
    var grey = 0xAAAAAA;
    var track = 0x555555;
    var ex = Edge.BLUE;
    var stress = Edge.STRESS;
    // Shades of Exertion's blue to tell the parts of its bar apart.
    const DARK_SHADES = [0x0055FF, 0x55AAFF, 0x0000AA, 0x00AAFF, 0x0055AA];
    const LIGHT_SHADES = [0x0000FF, 0x5555FF, 0x0000AA, 0x00AAFF, 0x0055AA];
    var _shades = DARK_SHADES;
    // Status colour: green good, amber a bit out (the face's palette).
    var good = Edge.GREEN;
    var caution = Edge.AMBER;
    var _fonts = {};
    // Text past this radius would be cut by the bezel (the study's limit).
    const EDGE = 124;
    // The smallest type anywhere in the app: lines step down to it, never below.
    const LEAST = 14;

    // The clock minute the theme was last worked out for. The sun's times
    // change slowly, and finding them reads the weather and storage, so a
    // frame takes the colours it has until the minute turns.
    var _themeMinute = -1;

    function theme() {
        var now = System.getClockTime();
        var minute = now.hour * 60 + now.min;
        if (minute == _themeMinute) { return; }
        _themeMinute = minute;
        light = !amoled && isLight();
        ink = light ? 0x000000 : 0xFFFFFF;
        paper = light ? 0xFFFFFF : 0x000000;
        grey = light ? 0x555555 : 0xAAAAAA;
        track = light ? 0xAAAAAA : 0x555555;
        ex = Edge.blue(light);
        _shades = light ? LIGHT_SHADES : DARK_SHADES;
        stress = Edge.stress(light);
        good = light ? Edge.GREEN_ON_WHITE : Edge.GREEN;
        caution = light ? Edge.AMBER_ON_WHITE : Edge.AMBER;
    }

    // Exertion's number: green reached or a bit extra, amber well past, ink
    // below the aim and while the aim is still being learned.
    function aimColour(state, prov) {
        return Edge.aimColour(state == null || prov == true ? 0 : state, light, ink);
    }

    // The shade of the `i`th part of Exertion's bar, neighbours apart.
    function shade(i) { return _shades[i % _shades.size()]; }

    // Recovery's band colour, from the palette both products share.
    function recColour(v) {
        if (v == null) { return ink; }
        return Edge.recColour(v, light);
    }

    function debtColour(level) {
        return level == 2 ? (light ? Edge.RED_ON_WHITE : Edge.RED) : level == 1 ? caution : ink;
    }

    // The watch's scalable font at an em size in px. Venu 3 has ordinary Roboto but not Condensed Bold.
    function font(px) {
        var f = _fonts[px];
        if (f == null) {
            f = Graphics.getVectorFont({:face => ["RobotoCondensedBold", "RobotoRegular"],
                :size => Math.round(px * 1.17 * k).toNumber()});
            if (f == null) { f = Graphics.FONT_XTINY; }
            _fonts[px] = f;
        }
        return f;
    }

    function width(dc, t, px) { return dc.getTextWidthInPixels(t, font(px)); }

    // Room for a line at baseline y inside radius EDGE, its cap top and
    // descenders included.
    function room(y, px) {
        var top = (y - 0.72 * px - 130).abs();
        var low = (y + 0.22 * px - 130).abs();
        var dy = top > low ? top : low;
        return dy >= EDGE ? 0 : 2 * Math.sqrt(EDGE * EDGE - dy * dy) - 4;
    }

    // The size a centred line steps down to at most: three px (six past 24)
    // under its own, and never under LEAST.
    function least(px) {
        var l = px > 24 ? px - 6 : px - 3;
        return l < LEAST ? LEAST : l;
    }

    // Text by its baseline. A line too wide for its place steps down to
    // `least(px)`, never to an ellipsis.
    function text(dc, x, y, t, px, colour, just) {
        if (t == null) { return; }
        var size = px;
        var floor = least(px);
        while (size > floor && just == Graphics.TEXT_JUSTIFY_CENTER && width(dc, t, size) > room(y, size)) { size -= 1; }
        var f = font(size);
        dc.setColor(colour, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, y - ascent(f), f, t, just);
        if (DEMO != null) { check(dc, x, y, t, size, just); }
    }

    // A font's ascent in layout pixels.
    function ascent(f) { return k == 1.0 ? Graphics.getFontAscent(f) : Graphics.getFontAscent(f) / k; }

    // A tap's coordinate, from screen pixels to layout pixels.
    function tap(v) { return Screen.layoutPixel(v, k); }

    // Whether a centred line fits at baseline y, at its smallest step.
    function fits(dc, y, t, px) {
        var floor = least(px);
        return t == null || width(dc, t, floor) <= room(y, floor);
    }

    function centre(dc, y, t, px, colour) { text(dc, 130, y, t, px, colour, Graphics.TEXT_JUSTIFY_CENTER); }

    // Starts a view's frame: the theme, and a cleared canvas to draw the 260 px
    // layout on.
    function begin(screen) {
        theme();
        var dc = Screen.canvas(screen);
        dc.setAntiAlias(false);
        dc.setColor(ink, paper);
        dc.clear();
        return dc;
    }

    // A page's heading: small grey capitals at the top, the same on every page.
    function crumb(dc, t) { centre(dc, 46, t.toUpper(), 18, grey); }

    // The left end of a line at baseline y, inset from the bezel and clear
    // of the page dots; the right end mirrors it. A block of lines shares
    // the inset of its narrowest line, so its left edge is straight.
    function inset(y, px) {
        var x = 130 - room(y, px) / 2 + 6;
        return x < 26 ? 26 : x;
    }

    // A label on the left from x and its value ending as far from the right,
    // both stepping down together until a gap stays between them.
    function pair(dc, x, y, label, value, px, colour) {
        while (px > 16 && width(dc, label, px) + 10 + width(dc, value, px) > 260 - 2 * x) { px -= 1; }
        text(dc, x, y, label, px, grey, Graphics.TEXT_JUSTIFY_LEFT);
        text(dc, 260 - x, y, value, px, colour, Graphics.TEXT_JUSTIFY_RIGHT);
    }

    // A progress bar `frac` full; past 1 it stays full.
    function bar(dc, x, y, w, h, frac, colour) {
        if (frac > 1) { frac = 1; }
        dc.setColor(track, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(x, y, w, h, h / 2);
        if (frac > 0) {
            dc.setColor(colour, Graphics.COLOR_TRANSPARENT);
            dc.fillRoundedRectangle(x, y, Math.round(w * frac).toNumber() > h ? Math.round(w * frac).toNumber() : h, h, h / 2);
        }
    }

    // `of` boxes, the first `done` filled: sessions counted one by one.
    function boxes(dc, x, y, w, h, done, of, colour) {
        var gap = 5;
        var bw = (w - gap * (of - 1)) / of.toFloat();
        for (var i = 0; i < of; i++) {
            var left = x + i * (bw + gap);
            var start = Math.round(left).toNumber();
            var end = Math.round(left + bw).toNumber();
            dc.setColor(i < done ? colour : track, Graphics.COLOR_TRANSPARENT);
            dc.fillRoundedRectangle(start, y, end - start, h, h / 2);
        }
    }

    // The focus ring of a selected place: a rounded outline.
    function ring(dc, x, y, w, h) {
        dc.setColor(ink, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(3);
        dc.drawRoundedRectangle(x, y, w, h, 12);
        dc.setPenWidth(1);
    }

    // A headline that doesn't fit at 38 px goes to two lines at 28: the
    // phone's titles keep whole words, so it breaks at a space.
    function head(dc, y, t, px) {
        if (width(dc, t, px) <= room(y, px)) { centre(dc, y, t, px, ink); return 0; }
        var sp = t.find(" ");
        var best = null;
        var from = 0;
        while (sp != null) {
            var at = from + sp;
            if (width(dc, t.substring(0, at), 28) > room(y - 14, 28)) { break; }
            best = at;
            from = at + 1;
            sp = t.substring(from, null).find(" ");
        }
        if (best == null) { centre(dc, y, t, px, ink); return 0; }
        centre(dc, y - 14, t.substring(0, best), 28, ink);
        centre(dc, y + 14, t.substring(best + 1, null), 28, ink);
        return 6;
    }

    // A line of words as two lines, broken at the space nearest its middle.
    function split(t) {
        var best = null;
        var mid = t.length() / 2;
        var from = 0;
        var sp = t.find(" ");
        while (sp != null) {
            var at = from + sp;
            if (best == null || (at - mid).abs() < (best - mid).abs()) { best = at; }
            from = at + 1;
            sp = t.substring(from, null).find(" ");
        }
        return best == null ? [t] : [t.substring(0, best), t.substring(best + 1, null)];
    }

    // Words over as many centred lines as they need, 24 px apart.
    function para(dc, y, t, px, colour) {
        while (t != null && t.length() > 0) {
            var cut = t.length();
            while (width(dc, t.substring(0, cut), px) > room(y, px)) {
                var sp = t.substring(0, cut).find(" ");
                var last = null;
                var from = 0;
                while (sp != null && from + sp < cut) {
                    last = from + sp;
                    from = last + 1;
                    sp = t.substring(from, cut).find(" ");
                }
                if (last == null) { break; }
                cut = last;
            }
            centre(dc, y, t.substring(0, cut), px, colour);
            t = cut < t.length() ? t.substring(cut + 1, null) : null;
            y += 24;
        }
    }

    // In demo builds every drawn line is logged, and any past radius EDGE
    // or carrying an ellipsis is reported for the shot checker.
    function check(dc, x, y, t, px, just) {
        var w = width(dc, t, px);
        var x0 = just == Graphics.TEXT_JUSTIFY_CENTER ? x - w / 2.0 : just == Graphics.TEXT_JUSTIFY_RIGHT ? x - w : x;
        var top = y - 0.72 * px;
        var low = y + (t.find("g") != null || t.find("y") != null || t.find("p") != null || t.find(",") != null ? 0.2 * px : 0);
        var corners = [[x0, top], [x0 + w, top], [x0, low], [x0 + w, low]];
        for (var i = 0; i < corners.size(); i++) {
            var dx = corners[i][0] - 130;
            var dy = corners[i][1] - 130;
            if (Math.sqrt(dx * dx + dy * dy) > EDGE) {
                System.println("Raring clip r>" + EDGE + ": " + t);
                break;
            }
        }
        if (t.find("…") != null || t.find("...") != null) { System.println("Raring ellipsis: " + t); }
        if (px < LEAST) { System.println("Raring clip under " + LEAST + " px: " + t); }
        System.println("Raring text " + px + ": " + t);
    }

    // Several coloured pieces on one baseline, centred as a group:
    // [[text, px, colour] or a gap in px].
    function runs(dc, y, parts, cx) {
        var total = 0;
        for (var i = 0; i < parts.size(); i++) {
            total += parts[i] instanceof Array ? width(dc, parts[i][0], parts[i][1]) : parts[i];
        }
        var x = cx - total / 2.0;
        for (var i = 0; i < parts.size(); i++) {
            var p = parts[i];
            if (p instanceof Array) {
                text(dc, x, y, p[0], p[1], p[2], Graphics.TEXT_JUSTIFY_LEFT);
                x += width(dc, p[0], p[1]);
            } else {
                x += p;
            }
        }
        return [cx - total / 2.0, cx + total / 2.0];
    }

    // Clockwise degrees from 12 o'clock, as the study draws them.
    function pol(deg, r) {
        var a = Math.toRadians(deg);
        return [130 + r * Math.sin(a), 130 - r * Math.cos(a)];
    }

    function arc(r, from, to, colour, w) {
        // Garmin's arcs run counter-clockwise from 3 o'clock.
        return [r, 90 - to, 90 - from, colour, w];
    }

    function drawArc(dc, a) {
        dc.setColor(a[3], Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(a[4]);
        dc.drawArc(130, 130, a[0], Graphics.ARC_COUNTER_CLOCKWISE, a[1], a[2]);
        dc.setPenWidth(1);
    }

    // START has something to do: a short arc by the button (upper right).
    function startHint(dc) { drawArc(dc, arc(125, 44, 64, ink, 5)); }

    // Vertical pages: dots by the left edge, 7 degrees apart, the first at
    // the top, the current one larger and in ink.
    function dots(dc, n, at) {
        for (var i = 0; i < n; i++) {
            var p = pol(270 + ((n - 1) / 2.0 - i) * 7, EDGE - 4);
            dc.setColor(i == at ? ink : track, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(p[0], p[1], i == at ? 3 : 2);
        }
    }

    function pageTabs(dc, names, at) {
        var last = names.size() - 1;
        if (at > 0) {
            text(dc, at < last ? 79 : 130, 223, "‹ " + names[at - 1], 16, ink, Graphics.TEXT_JUSTIFY_CENTER);
        }
        if (at < last) {
            text(dc, at > 0 ? 161 : 130, 223, names[at + 1] + " ›", 16, ink, Graphics.TEXT_JUSTIFY_CENTER);
        }
        for (var i = 0; i <= last; i++) {
            dc.setColor(i == at ? ink : track, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(130 + 14 * i - 7 * last, 240, i == at ? 3 : 2);
        }
    }

    // A list's position: a short arc on the right.
    function scroll(dc, i, n) {
        var span = 40.0;
        var step = span / n;
        var from = 70 + i * step;
        drawArc(dc, arc(122, 70, 110, track, 3));
        drawArc(dc, arc(122, from, from + step, ink, 5));
    }

    // A line through the points [x, y, x, y, ...] given from (cx, cy).
    function path(dc, cx, cy, p) {
        for (var i = 2; i < p.size(); i += 2) { dc.drawLine(cx + p[i - 2], cy + p[i - 1], cx + p[i], cy + p[i + 1]); }
    }

    // A workout's pictogram, about 16 px, centred on (cx, cy).
    function sport(dc, kind, cx, cy, colour) {
        dc.setAntiAlias(true);
        dc.setColor(colour, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(2);
        if (kind == Act.K_RUN) {
            dc.fillCircle(cx + 3, cy - 7, 2);
            path(dc, cx, cy, [-5, -1, 0, -4, 4, -1]);
            path(dc, cx, cy, [0, -4, -1, 2, 5, 8]);
            path(dc, cx, cy, [-1, 2, -7, 6]);
        } else if (kind == Act.K_BIKE) {
            dc.drawCircle(cx - 5, cy + 3, 4);
            dc.drawCircle(cx + 5, cy + 3, 4);
            path(dc, cx, cy, [-5, 3, -1, -3, 5, 3]);
            path(dc, cx, cy, [-3, -6, 1, -6]);
            path(dc, cx, cy, [-1, -3, 3, -6]);
        } else if (kind == Act.K_SWIM) {
            dc.fillCircle(cx + 3, cy - 5, 2);
            path(dc, cx, cy, [-6, -1, 0, -4]);
            path(dc, cx, cy, [-8, 3, -5, 1, -2, 3, 1, 1, 4, 3, 7, 1]);
            path(dc, cx, cy, [-8, 7, -5, 5, -2, 7, 1, 5, 4, 7, 7, 5]);
        } else if (kind == Act.K_ROW) {
            dc.fillCircle(cx - 1, cy - 4, 2);
            path(dc, cx, cy, [-8, 2, -5, 6, 5, 6, 8, 2]);
            path(dc, cx, cy, [-5, -7, 6, 4]);
        } else if (kind == Act.K_LIFT) {
            path(dc, cx, cy, [-6, 0, 6, 0]);
            dc.fillRectangle(cx - 9, cy - 5, 4, 10);
            dc.fillRectangle(cx + 5, cy - 5, 4, 10);
        } else if (kind == Act.K_YOGA) {
            dc.fillCircle(cx, cy - 7, 2);
            path(dc, cx, cy, [0, -4, 0, 2]);
            path(dc, cx, cy, [-7, -7, 0, -3, 7, -7]);
            path(dc, cx, cy, [-7, 6, 0, 2, 7, 6]);
        } else if (kind == Act.K_WALK) {
            dc.fillCircle(cx + 1, cy - 7, 2);
            path(dc, cx, cy, [1, -4, 0, 2]);
            path(dc, cx, cy, [-4, 8, 0, 2, 4, 8]);
            path(dc, cx, cy, [-3, 0, 1, -3, 5, 1]);
        } else if (kind == Act.K_HIKE) {
            path(dc, cx, cy, [-9, 7, -3, -5, 3, 5]);
            path(dc, cx, cy, [0, 1, 4, -3, 9, 7]);
            path(dc, cx, cy, [-9, 7, 9, 7]);
        } else {
            dc.drawCircle(cx, cy + 1, 6);
            dc.fillRectangle(cx - 2, cy - 8, 4, 2);
            path(dc, cx, cy, [3, 1, 0, 1, 0, -3]);
        }
        dc.setPenWidth(1);
        dc.setAntiAlias(false);
    }

    function pill(dc, y, w, label) {
        dc.setColor(ink, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(3);
        dc.drawRoundedRectangle(130 - w / 2, y, w, 38, 19);
        dc.setPenWidth(1);
        centre(dc, y + 27, label, 22, ink);
    }

    function tick(dc, x, y, s, colour) {
        dc.setColor(colour, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(s / 6 > 3 ? s / 6 : 3);
        dc.drawLine(x, y, x + s * 0.35, y + s * 0.35);
        dc.drawLine(x + s * 0.35, y + s * 0.35, x + s, y - s * 0.35);
        dc.setPenWidth(1);
    }

    function box(dc, x, y, on, colour) {
        dc.setColor(colour, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(3);
        dc.drawRectangle(x, y, 18, 18);
        dc.setPenWidth(1);
        if (on) { tick(dc, x + 3, y + 9, 12, colour); }
    }

    // ------------------------------------------------------------- theme

    // The face's rule: light from sunrise to sunset; without sun times the
    // last pair, else the last theme. A watch app may not read Garmin's sun
    // complications, as the face does, so the times come from Weather for
    // the forecast's location. The face's manual Light/Dark setting is in
    // its own Storage, which the app can't read.
    function isLight() {
        if (DEMO != null && DEMO["theme"] instanceof String) { return DEMO["theme"].equals("light"); }
        var sun = DEMO != null && DEMO["sun"] instanceof Array ? DEMO["sun"] : sunTimes();
        if (sun != null) {
            var kept = Storage.getValue("sun");
            if (!(kept instanceof Array) || kept[0] != sun[0] || kept[1] != sun[1]) { Storage.setValue("sun", sun); }
        } else {
            sun = Storage.getValue("sun");
            if (!(sun instanceof Array)) { return Storage.getValue("light") == true; }
        }
        var t = System.getClockTime();
        var sec = t.hour * 3600 + t.min * 60;
        var on = sec >= sun[0] && sec < sun[1];
        if (Storage.getValue("light") != on) { Storage.setValue("light", on); }
        return on;
    }

    // Today's sunrise and sunset as seconds after local midnight, or null.
    function sunTimes() {
        if (!(Toybox has :Weather) || !(Weather has :getSunrise)) { return null; }
        var w = Weather.getCurrentConditions();
        var at = w == null ? null : w.observationLocationPosition;
        if (at == null) { return null; }
        var now = Time.now();
        var rise = Weather.getSunrise(at, now);
        var set = Weather.getSunset(at, now);
        if (rise == null || set == null) { return null; }
        return [daySeconds(rise), daySeconds(set)];
    }

    function daySeconds(m) {
        var i = Gregorian.info(m, Time.FORMAT_SHORT);
        return i.hour * 3600 + i.min * 60;
    }
}
