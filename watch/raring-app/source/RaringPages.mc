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
    const COL_STEP = 14.3;
    const BASE = 172;
    const PER_POINT = 0.85;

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
        Draw.centre(dc, 80, e == null ? "--" : e.toString(), 50, e == null ? Draw.grey : Draw.ex);
        var aim = lo == null ? (e == null ? "Not read yet" : "No aim yet")
            : (t[:sick] ? "usual " : t[:prov] == true ? "early aim " : "aim ") + lo + "–" + hi;
        Draw.centre(dc, 102, aim, 19, Draw.grey);
        var top = (e != null && e > 80) || (hi != null && hi > 80) ? 100 : 80;
        dc.setColor(Draw.track, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(38, 120, 184, 18, 9);
        if (t[:saved] > 0) {
            dc.setColor(Draw.ex, Graphics.COLOR_TRANSPARENT);
            dc.fillRoundedRectangle(38, 120, x(t[:saved], top) - 38, 18, 4);
        }
        if (t[:every] > 0) { hatch(dc, x(t[:saved], top), 120, x(t[:saved] + t[:every], top) - x(t[:saved], top), 18); }
        if (lo != null) {
            dc.setColor(t[:prov] == true ? Draw.grey : Draw.ink, Graphics.COLOR_TRANSPARENT);
            dc.setPenWidth(3);
            dc.drawRoundedRectangle(x(lo, top), 114, x(hi, top) - x(lo, top), 30, 6);
            dc.setPenWidth(1);
            Pages.WeekPages.middle(dc, x(lo, top), 161, lo.toString(), 16, Draw.grey);
            Pages.WeekPages.middle(dc, x(hi, top), 161, hi.toString(), 16, Draw.grey);
        }
        Pages.WeekPages.left(dc, 38, 161, "0", 16, Draw.grey);
        if (hi == null || x(hi, top) < 196) { Pages.WeekPages.right(dc, 222, 161, top.toString(), 16, Draw.grey); }
        rows(dc, t);
        Draw.centre(dc, 240, "Week ›", 20, Pages.WeekPages.pink());
    }

    // Saved workouts first, then everyday moving; more than two workouts
    // show the first and the rest summed.
    function rows(dc, t) {
        var w = t[:workouts];
        var lines = [];
        var shown = w.size() > 2 ? 1 : w.size();
        for (var i = 0; i < shown; i++) {
            lines.add([w[i][:name] + " " + SleepStory.time(w[i][:start]), w[i][:pts], false]);
        }
        if (w.size() > shown) {
            var rest = 0;
            for (var i = shown; i < w.size(); i++) { rest = rest == null || w[i][:pts] == null ? null : rest + w[i][:pts]; }
            lines.add([(w.size() - shown) + " more workouts", rest, false]);
        }
        if (t[:every] > 0) { lines.add(["Everyday", t[:every], true]); }
        for (var i = 0; i < lines.size(); i++) {
            var y = 182 + 18 * i;
            if (lines[i][2]) { hatch(dc, 46, y - 12, 12, 12); }
            else {
                dc.setColor(Draw.ex, Graphics.COLOR_TRANSPARENT);
                dc.fillRoundedRectangle(46, y - 12, 12, 12, 2);
            }
            var size = 17;
            while (size > 14 && Draw.width(dc, lines[i][0], size) > 112) { size -= 1; }
            Pages.WeekPages.left(dc, 64, y, lines[i][0], size, Draw.ink);
            var p = lines[i][1];
            Pages.WeekPages.right(dc, 214, y, p == null ? "–" : "+" + p, 18, p == null ? Draw.grey : Draw.ex);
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
        if (y >= 222) { return :week; }
        return y >= 166 ? :made : null;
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

    // [days inside their aim, days read against a settled aim, nights that met
    // their need, nights with both].
    function counts(days) {
        var out = [0, 0, 0, 0];
        for (var i = 0; i < days.size(); i++) {
            var day = days[i];
            if (day[:e] != null && day[:lo] != null && day[:prov] != true) {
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
        Draw.centre(dc, 61, n[1] == 0 ? "No days to compare" : n[0] + " of " + n[1] + " days fit", 24, Draw.ink);
        Draw.centre(dc, 80, "dot: effort · block: aim", 15, Draw.grey);
        dc.setColor(Draw.track, Graphics.COLOR_TRANSPARENT);
        for (var gx = 36; gx < 228; gx += 7) {
            dc.fillRectangle(gx, y(20), 2, 1);
            dc.fillRectangle(gx, y(60), 2, 1);
        }
        Pages.WeekPages.middle(dc, 238, y(20) + 5, "20", 14, Draw.grey);
        Pages.WeekPages.middle(dc, 238, y(60) + 5, "60", 14, Draw.grey);
        for (var i = 0; i < days.size(); i++) {
            var day = days[i];
            var cx = column(i);
            if (i == at) {
                dc.setColor(Draw.track, Graphics.COLOR_TRANSPARENT);
                dc.fillRoundedRectangle(cx - 7, 86, 14, 105, 5);
            }
            if (day[:lo] != null) {
                dc.setColor(i == at ? Draw.paper : Draw.track, Graphics.COLOR_TRANSPARENT);
                dc.fillRoundedRectangle(cx - 5, y(day[:hi]), 10, y(day[:lo]) - y(day[:hi]), 3);
            }
            if (day[:e] != null) {
                if (day[:est]) {
                    dc.setColor(Draw.grey, Graphics.COLOR_TRANSPARENT);
                    dc.drawCircle(cx, y(day[:e]), 4);
                } else {
                    var state = day[:lo] == null ? 0 : Edge.aimState(day[:e], day[:lo], day[:hi]);
                    dc.setColor(Draw.aimColour(state, day[:prov]), Graphics.COLOR_TRANSPARENT);
                    dc.fillCircle(cx, y(day[:e]), 5);
                }
            }
            if (day[:met] != null) { square(dc, cx - 5, 178, day[:met]); }
        }
        if (at != null) {
            var day = days[at];
            Draw.centre(dc, 211, Pages.WeekPages.dated(day[:day]), 19, Draw.ink);
            var say = day[:e] == null ? "Not read"
                : day[:est] ? "about " + day[:e] + " (estimate)"
                : day[:lo] == null ? day[:e] + " · no aim" : day[:e] + " · aim " + day[:lo] + "–" + day[:hi];
            Draw.centre(dc, 232, say, 19, day[:e] == null ? Draw.grey : Draw.ink);
            return;
        }
        Pages.WeekPages.left(dc, 40, 208, Pages.WeekPages.date(days[0][:day]), 17, Draw.grey);
        Pages.WeekPages.right(dc, 220, 208, Pages.WeekPages.date(days[days.size() - 1][:day]), 17, Draw.grey);
        if (n[3] == 0) { return; }
        square(dc, 68, 221, true);
        Pages.WeekPages.left(dc, 83, 230, "need met " + n[2] + "/" + n[3], 16, Draw.ink);
    }

    function square(dc, x, top, filled) {
        dc.setColor(Pages.WeekPages.pink(), Graphics.COLOR_TRANSPARENT);
        if (filled) { dc.fillRectangle(x, top, 10, 10); }
        else {
            dc.setPenWidth(2);
            dc.drawRectangle(x + 1, top + 1, 8, 8);
            dc.setPenWidth(1);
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
