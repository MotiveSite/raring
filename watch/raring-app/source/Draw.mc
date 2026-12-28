import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.System;

// The app's colours, text placed by its baseline, the pill, page dots, the START hint, the
// list band, the status icons. Foreground only.
module Draw {
    // For the AMOLED layout adjustments.
    var amoled = Screen.amoled();
    // Screen pixels per layout pixel. Layouts are drawn on a 260 px canvas
    // (Screen.canvas); fonts and tap positions take this factor.
    var k = System.getDeviceSettings().screenWidth / 260.0;
    // The app is black by day and night on every screen.
    const ink = 0xFFFFFF;
    const paper = 0x000000;
    const track = 0x555555;
    // The reflective screen washes pale colours out: meaning takes strong,
    // saturated ones, and neutral text is white.
    const link = 0x00AAFF;
    const sleep = 0xFFAA00;
    const ex = Edge.BLUE;
    const stress = Edge.STRESS;
    // Import progress: a saturated colour with no topic or status meaning.
    const progress = 0x00FFFF;
    // Status colour: green good, amber a bit out (the face's palette).
    const good = Edge.GREEN;
    const caution = Edge.AMBER;
    var _fonts = {};
    // Text past this radius would be cut by the bezel (the study's limit).
    const EDGE = 124;
    // FONT_XTINY, Garmin's smallest on the Solar: lines step down to it, never below.
    const LEAST = 18;

    // Exertion's number: green reached or a bit extra, amber well past, ink
    // below the aim and while the aim is still being learned.
    function aimColour(state, prov) {
        return Edge.aimColour(state == null || prov == true ? 0 : state, false, ink);
    }

    // Recovery's band colour, from the palette both products share.
    function recColour(v) {
        if (v == null) { return ink; }
        return Edge.recColour(v, false);
    }

    function debtColour(level) {
        return level == 2 ? Edge.RED : level == 1 ? caution : ink;
    }

    // The watch's scalable font at an em size in px. Venu 3 has ordinary Roboto but not Condensed Bold.
    function font(px) {
        var f = _fonts[px];
        if (f == null) {
            var size = px * 1.17 * k;
            f = Graphics.getVectorFont({:face => "RobotoCondensedBold", :size => Math.round(size).toNumber()});
            // Roboto runs about a tenth wider than its condensed face at the same size.
            if (f == null) { f = Graphics.getVectorFont({:face => "RobotoRegular", :size => Math.round(size * 0.89).toNumber()}); }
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
        var size = px < LEAST ? LEAST : px;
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

    // Starts a view's frame: a cleared canvas to draw the 260 px
    // layout on.
    function begin(screen) {
        var dc = Screen.canvas(screen);
        dc.setAntiAlias(false);
        dc.setColor(ink, paper);
        dc.clear();
        return dc;
    }

    // A page's heading: small capitals at the top, the same on every page.
    function crumb(dc, t) { centre(dc, 46, t.toUpper(), 18, ink); }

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
        while (px > LEAST && width(dc, label, px) + 10 + width(dc, value, px) > 260 - 2 * x) { px -= 1; }
        text(dc, x, y, label, px, ink, Graphics.TEXT_JUSTIFY_LEFT);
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

    // The blue mark beside a plain line about a saved activity: blue words are taps.
    function savedMark(dc, x, y) {
        dc.setColor(ex, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(x, y - 12, 9, 9);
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

    // Marks by the rim stay inside radius 122 of the screen's 130: the watch's
    // case can cover the outermost pixels.

    // START has something to do: a short arc by the button (upper right).
    function startHint(dc) { drawArc(dc, arc(120, 54, 66, ink, 4)); }

    // Vertical pages: dots by the left edge, 7 degrees apart, the first at
    // the top, the current one larger and in ink.
    function dots(dc, n, at, r) {
        for (var i = 0; i < n; i++) {
            var p = pol(270 + ((n - 1) / 2.0 - i) * 7, r);
            dc.setColor(i == at ? ink : track, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(p[0], p[1], i == at ? 3 : 2);
        }
    }

    // A topic's pages: dots round the bottom, the current one larger and in ink.
    function pageDots(dc, n, at) {
        for (var i = 0; i < n; i++) {
            var p = pol(180 + ((n - 1) / 2.0 - i) * 5.3, 118.5);
            dc.setColor(i == at ? ink : track, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(p[0], p[1], i == at ? 3 : 2);
        }
    }

    // A list's position: a short arc on the right.
    function scroll(dc, i, n) {
        var span = 40.0;
        var step = span / n;
        var from = 70 + i * step;
        drawArc(dc, arc(119, 70, 110, track, 3));
        drawArc(dc, arc(119, from, from + step, ink, 5));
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
}
