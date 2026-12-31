import Toybox.Graphics;
import Toybox.Lang;

module Pages {
// Raring's second and third pages (design, "Raring"): What added up and Two
// weeks. Each page's numbers are built apart from its painting, on the 260 px
// layout. Foreground only.
module RaringPages {
    const FIT_DAYS = 14;

    // Two weeks' columns, oldest first, and the chart's zero.
    const COL_X = 37;
    const COL_STEP = 13.8;
    const BASE = 172;
    // A dot at 100 ends below the key.
    const PER_POINT = 0.8;

    // ------------------------------------------------------------ what added up

    function effort(c) {
        var t = Plan.todayScores(c);
        var rows = Pages.plan(:made, c)[:rows];
        var workouts = [];
        var saved = 0;
        var every = 0;
        for (var i = 0; i < rows.size(); i++) {
            if (rows[i][:every]) { every = rows[i][:share]; }
            else {
                workouts.add(rows[i]);
                saved += rows[i][:share];
            }
        }
        t[:workouts] = workouts;
        t[:saved] = saved;
        t[:every] = every;
        return t;
    }

    // The bar ends at 80, or at 100 once Effort or its aim passes that.
    function x(v, top) { return 38 + (184 * v / top.toFloat()).toNumber(); }

    function drawEffort(dc, t) {
        Pages.WeekPages.title(dc, "Effort today");
        var e = t[:e];
        var lo = t[:lo];
        var hi = t[:hi];
        Draw.centre(dc, 80, e == null ? "--" : e.toString(), 50, e == null ? Draw.ink : Draw.ex);
        var aim = lo == null ? (e == null ? "Not read yet" : "No aim yet")
            : (t[:sick] ? "usual " : t[:prov] == true ? "early aim " : "aim ") + lo + "–" + hi;
        Draw.centre(dc, 104, aim, 22, Draw.ink);
        var top = (e != null && e > 80) || (hi != null && hi > 80) ? 100 : 80;
        dc.setColor(Draw.track, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(38, 120, 184, 18, 9);
        if (t[:saved] > 0) {
            dc.setColor(Draw.ex, Graphics.COLOR_TRANSPARENT);
            dc.fillRoundedRectangle(38, 120, x(t[:saved], top) - 38, 18, 4);
        }
        if (t[:every] > 0) { hatch(dc, x(t[:saved], top), 120, x(t[:saved] + t[:every], top) - x(t[:saved], top), 18); }
        if (lo != null) {
            dc.setColor(Draw.ink, Graphics.COLOR_TRANSPARENT);
            dc.setPenWidth(3);
            dc.drawRoundedRectangle(x(lo, top), 114, x(hi, top) - x(lo, top), 30, 6);
            dc.setPenWidth(1);
            Pages.WeekPages.middle(dc, x(lo, top), 163, lo.toString(), 18, Draw.ink);
            Pages.WeekPages.middle(dc, x(hi, top), 163, hi.toString(), 18, Draw.ink);
        }
        if (lo == null || x(lo, top) > 74) { Pages.WeekPages.left(dc, 38, 163, "0", 18, Draw.ink); }
        if (hi == null || x(hi, top) < 180) { Pages.WeekPages.right(dc, 222, 163, top.toString(), 18, Draw.ink); }
        rows(dc, t);
        Draw.centre(dc, 238, "Week ›", 20, Draw.link);
    }

    // The saved workouts in one line, then everyday moving; a tap lists them.
    function rows(dc, t) {
        var w = t[:workouts];
        var lines = [];
        if (w.size() > 0) {
            var sum = 0;
            for (var i = 0; i < w.size(); i++) { sum = sum == null || w[i][:pts] == null ? null : sum + w[i][:pts]; }
            lines.add([(w.size() == 1 ? w[0][:name] : w.size() + " workouts") + " ›", sum, false]);
        }
        if (t[:every] > 0) { lines.add(["Everyday", t[:every], true]); }
        for (var i = 0; i < lines.size(); i++) {
            var y = 189 + 25 * i;
            if (lines[i][2]) { hatch(dc, 44, y - 14, 14, 14); }
            else {
                dc.setColor(Draw.ex, Graphics.COLOR_TRANSPARENT);
                dc.fillRoundedRectangle(44, y - 14, 14, 14, 2);
            }
            Pages.WeekPages.left(dc, 63, y, lines[i][0], 22, Draw.ink);
            var p = lines[i][1];
            Pages.WeekPages.right(dc, 216, y, p == null ? "–" : "+" + p, 22, Draw.ink);
        }
    }

    // Everyday moving: an outline with diagonal strokes.
    function hatch(dc, left, top, w, h) {
        if (w <= 0) { return; }
        var right = left + w;
        var bottom = top + h;
        dc.setColor(Draw.ex, Graphics.COLOR_TRANSPARENT);
        for (var s = left - h; s < right; s += 6) {
            var x1 = s < left ? left : s;
            var x2 = s + h > right ? right : s + h;
            if (x2 > x1) { dc.drawLine(x1, bottom - (x1 - s), x2, bottom - (x2 - s)); }
        }
        dc.setPenWidth(2);
        dc.drawRectangle(left, top, w, h);
        dc.setPenWidth(1);
    }

    function tapEffort(x, y) {
        if (y >= 221) { return :week; }
        return y >= 168 ? :made : null;
    }

    // ------------------------------------------------------------ two weeks

    // Each of the last FIT_DAYS closed days: its Effort as read, else the
    // estimate from before the app was installed, that day's aim, and the
    // night before it against its need.
    function fit(c) {
        var out = [];
        for (var i = FIT_DAYS; i > 0; i--) {
            var d = c[:d] - i;
            var dd = Store.day(d);
            var e = Score.closedExertion(dd);
            var est = e == null && dd != null && dd["est"] != null;
            if (est) { e = Score.effortScore(dd["est"], 0); }
            var tg = dd == null ? null : dd["tg"];
            var night = dd != null && dd["sl"] != null && dd["nd"] != null;
            out.add({:day => d, :e => e == null ? null : e.toNumber(), :est => est,
                :lo => est || tg == null ? null : tg[0], :hi => est || tg == null ? null : tg[1],
                :prov => tg == null ? null : tg[2], :met => night ? dd["sl"] >= dd["nd"] : null});
        }
        return out;
    }

    // [days inside their aim, days with an Effort and an aim saved then, early ones too, nights that met
    // their need, nights with both].
    function counts(days) {
        var out = [0, 0, 0, 0];
        for (var i = 0; i < days.size(); i++) {
            var day = days[i];
            if (day[:e] != null && day[:lo] != null) {
                out[1] += 1;
                var state = Edge.aimState(day[:e], day[:lo], day[:hi]);
                if (state == 1 || state == 2) { out[0] += 1; }
            }
            if (day[:met] != null) {
                out[3] += 1;
                if (day[:met]) { out[2] += 1; }
            }
        }
        return out;
    }

    function y(v) { return BASE - (v * PER_POINT).toNumber(); }

    function column(i) { return COL_X + (COL_STEP * i).toNumber(); }

    // `at` is the selected column, or null.
    function drawFit(dc, days, at) {
        Pages.WeekPages.title(dc, "Effort vs aim");
        var n = counts(days);
        // A picked day heads the page: there is no room for its date above its line.
        if (at != null) { Draw.centre(dc, 62, Pages.WeekPages.dated(days[at][:day]), 22, Draw.ink); }
        else { Draw.centre(dc, 62, n[1] == 0 ? "No aim to compare" : n[0] + " of " + n[1] + (n[1] == 1 ? " day fit" : " days fit"), n[1] == 0 ? 22 : 25, Draw.ink); }
        // The key draws the two marks it names.
        dc.setColor(Draw.ex, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(66, 78, 5);
        Pages.WeekPages.left(dc, 76, 84, "effort", 18, Draw.ink);
        limits(dc, 152, 75, 82, Draw.ink, Draw.paper);
        Pages.WeekPages.left(dc, 163, 84, "aim", 18, Draw.ink);
        dc.setColor(Draw.track, Graphics.COLOR_TRANSPARENT);
        for (var gx = 36; gx < 220; gx += 7) {
            dc.fillRectangle(gx, y(20), 2, 1);
            dc.fillRectangle(gx, y(60), 2, 1);
        }
        Pages.WeekPages.middle(dc, 236, y(20) + 6, "20", 18, Draw.ink);
        Pages.WeekPages.middle(dc, 236, y(60) + 6, "60", 18, Draw.ink);
        for (var i = 0; i < days.size(); i++) {
            if (i != at) { marks(dc, column(i), days[i], false); }
        }
        // After every dot, so a neighbour's black surround cannot cut them.
        for (var i = 0; i < days.size(); i++) {
            if (i != at) { ears(dc, column(i), days[i]); }
        }
        // Last, so its white lies over its neighbours.
        if (at != null) {
            var cx = column(at);
            dc.setColor(Draw.ink, Graphics.COLOR_TRANSPARENT);
            dc.fillRoundedRectangle(cx - 7, 90, 15, 99, 6);
            dc.setColor(Draw.paper, Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(cx - 6, 178, 13, 11);
            // Black strokes would be lost at the column's edge, so a buried aim
            // keeps its white ones in a black window.
            var window = buried(days[at]);
            if (window) { dc.fillRectangle(cx - 7, y(days[at][:e]) - 8, 15, 17); }
            marks(dc, cx, days[at], !window);
            ears(dc, cx, days[at]);
        }
        for (var i = 0; i < days.size(); i++) {
            if (days[i][:met] != null) { square(dc, column(i) - 5, 179, days[i][:met]); }
        }
        if (at != null) {
            var day = days[at];
            var say = day[:e] == null ? "Not read"
                : day[:est] ? "about " + day[:e] + " (estimate)"
                : day[:lo] == null ? day[:e] + " · no aim" : day[:e] + (day[:prov] == true ? " · early aim " : " · aim ") + day[:lo] + "–" + day[:hi];
            // High enough that the longest line fits the round edge at full size.
            Draw.centre(dc, 205, say, 20, Draw.ink);
            return;
        }
        Pages.WeekPages.left(dc, 38, 209, Pages.WeekPages.date(days[0][:day]), 18, Draw.ink);
        Pages.WeekPages.right(dc, 222, 209, Pages.WeekPages.date(days[days.size() - 1][:day]), 18, Draw.ink);
        var out = days.size() - n[1];
        if (n[1] > 0 && out > 0) { Draw.centre(dc, 209, out + " left out", 18, Draw.ink); }
        if (n[3] == 0) { return; }
        // Centred as one, so two-digit counts stay inside the round edge.
        var met = "need met " + n[2] + "/" + n[3];
        var px = met.length() > 13 ? 18 : 20;
        var x = (130 - (16 + Draw.width(dc, met, px)) / 2).toNumber();
        square(dc, x, 220, true);
        Pages.WeekPages.left(dc, x + 16, 231, met, px, Draw.ink);
    }

    // A day's aim, then its Effort over it: a whole dot at its own height,
    // never moved or cut. `picked` draws the aim as the negative of the others',
    // for the white column.
    function marks(dc, cx, day, picked) {
        if (day[:lo] != null) {
            limits(dc, cx, y(day[:hi]), y(day[:lo]), picked ? Draw.paper : Draw.ink, picked ? Draw.ink : Draw.paper);
        }
        if (day[:e] == null) { return; }
        var mid = y(day[:e]);
        var state = day[:lo] == null ? 0 : Edge.aimState(day[:e], day[:lo], day[:hi]);
        dc.setColor(Draw.paper, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(cx, mid, 6);
        dc.setColor(state == 0 ? Draw.ex : Draw.aimColour(state, false), Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(cx, mid, 5);
        // An estimate is hollow.
        if (day[:est]) {
            dc.setColor(Draw.paper, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(cx, mid, 2);
        }
    }

    // Whether an aim is so narrow that its dot hides both limits.
    function buried(day) {
        if (day[:e] == null || day[:lo] == null) { return false; }
        var mid = y(day[:e]);
        return y(day[:hi]) - 1 >= mid - 6 && y(day[:lo]) + 1 <= mid + 6;
    }

    // A buried aim shows as strokes beside its dot.
    function ears(dc, cx, day) {
        if (!buried(day)) { return; }
        var top = y(day[:hi]) - 2;
        var bottom = y(day[:lo]) + 1;
        dc.setColor(Draw.ink, Graphics.COLOR_TRANSPARENT);
        for (var side = -7; side <= 6; side += 13) {
            dc.fillRectangle(cx + side, top, 2, 4);
            dc.fillRectangle(cx + side, bottom - 2, 2, 4);
        }
    }

    // An aim's two limits with short ends, just outside the range from `top` to
    // `bottom`, each with a gap round it.
    function limits(dc, cx, top, bottom, ink, gap) {
        dc.setColor(gap, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(cx - 6, top - 3, 13, 4);
        dc.fillRectangle(cx - 6, bottom, 13, 4);
        dc.setColor(ink, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(cx - 5, top - 2, 11, 2);
        dc.fillRectangle(cx - 5, bottom + 1, 11, 2);
        for (var side = -5; side <= 4; side += 9) {
            dc.fillRectangle(cx + side, top, 2, 2);
            dc.fillRectangle(cx + side, bottom - 1, 2, 2);
        }
    }

    // Sleep need met is solid; missed is an outline.
    function square(dc, x, top, filled) {
        dc.setColor(Draw.sleep, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(x, top, 11, 10);
        if (!filled) {
            dc.setColor(Draw.paper, Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(x + 3, top + 3, 5, 4);
        }
    }

    // The column a tap landed on, or null.
    function tapFit(x, y) {
        if (y < 80 || y > 196) { return null; }
        var i = ((x - COL_X + COL_STEP / 2) / COL_STEP).toNumber();
        return x < COL_X - 7 || i >= FIT_DAYS ? null : i;
    }
}
}
