import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.WatchUi;

// The Bigger picture topic's painting (design, "Bigger picture"), on the
// 260 px layout. Foreground only.
// It reopens Pages: a module of its own would take room in the background.
module Pages {
    const AMBER = 0xFFAA00;
    const BLUE = 0x00AAFF;
    // VO2 max's category scale: Poor, Fair, Good, Excellent, Superior.
    const HUES = [0xFF5555, 0xFFAA00, 0x55FF55, 0x55AAFF, 0xAA55FF];
    const LEVELS = ["Poor", "Fair", "Good", "Excellent", "Superior"];
    const SHORT = ["Poor", "Fair", "Good", "Exc.", "Sup."];
    const SPANS = [7, 30, 180];

    function line(dc, x1, y1, x2, y2, w, colour) {
        dc.setColor(colour, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(w);
        dc.drawLine(x1, y1, x2, y2);
        dc.setPenWidth(1);
    }

    function dot(dc, x, y, r, colour) {
        dc.setColor(colour, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(x, y, r);
    }

    function circle(dc, x, y, r, w, colour) {
        dc.setColor(colour, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(w);
        dc.drawCircle(x, y, r);
        dc.setPenWidth(1);
    }

    function block(dc, x, y, w, h, r, colour) {
        dc.setColor(colour, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(x, y, w, h, r);
    }

    // Where nothing was read.
    function hatch(dc, left, top, w, h) {
        if (w <= 0) { return; }
        var right = left + w;
        var bottom = top + h;
        for (var s = left - h; s < right; s += 7) {
            var x1 = s < left ? left : s;
            var x2 = s + h > right ? right : s + h;
            if (x2 > x1) { line(dc, x1, bottom - (x1 - s), x2, bottom - (x2 - s), 1, Draw.grey); }
        }
    }

    function signed(n) { return n > 0 ? "+" + n : n.toString(); }

    function tenth(t) { return (t / 10) + "." + (t % 10); }

    // Green is the direction usually read as better.
    function better(diff, lowerBetter) {
        return diff == 0 ? Draw.grey : (diff < 0) == lowerBetter ? Draw.good : Draw.caution;
    }

    // ------------------------------------------------------------ overview

    // The change from the first reading to the last, naming the months between
    // them when that is less than the title's span.
    function changed(dc, p, s, x, y, px, lowerBetter) {
        if (s[:first] == null || s[:first] == s[:at]) { return; }
        var diff = s[:v] - s[:points][s[:first]];
        var t = signed(diff);
        if (s[:first] != p[:first] || s[:at] != Reads.MONTHS - 1) { t += " " + (s[:at] - s[:first]) + "mo"; }
        WeekPages.middle(dc, x, y, t, px, better(diff, lowerBetter));
    }

    function value(dc, x, y, v, px) {
        WeekPages.middle(dc, x, y, v == null ? "--" : v.toString(), px, v == null ? Draw.grey : Draw.ink);
    }

    function monthName(p, i) { return Calendar.monthName(p[:month] - Reads.MONTHS + 1 + i); }

    function sparkline(dc, points, x, y, w, h) {
        var lo = null;
        var hi = null;
        for (var i = 0; i < points.size(); i++) {
            var v = points[i];
            if (v == null) { continue; }
            if (lo == null || v < lo) { lo = v; }
            if (hi == null || v > hi) { hi = v; }
        }
        var before = null as Array?;
        for (var i = 0; i < points.size(); i++) {
            var px = x + i * w / (Reads.MONTHS - 1);
            if (points[i] == null) {
                line(dc, px - 2, y + h, px + 2, y + h, 2, Draw.track);
                before = null;
                continue;
            }
            var py = hi == lo ? y + h / 2 : y + h - (points[i] - lo) * h / (hi - lo);
            if (before != null) { line(dc, before[0], before[1], px, py, 2, Draw.ink); }
            dot(dc, px, py, i == points.size() - 1 ? 4 : 2, Draw.ink);
            before = [px, py];
        }
    }

    function drawOverview(dc, p) {
        var last = Reads.MONTHS - 1;
        var title = p[:first] == null ? "Bigger picture" : p[:first] == last ? monthName(p, last) :
            monthName(p, p[:first]) + " – " + monthName(p, last);
        WeekPages.middle(dc, 130, 29, title, 17, WeekPages.pink());
        line(dc, 26, 139, 234, 139, 1, Draw.track);
        line(dc, 130, 44, 130, 130, 1, Draw.track);

        var vo = p[:vo];
        WeekPages.middle(dc, 80, 52, "VO2 max", 16, Draw.grey);
        value(dc, 80, 87, vo[:v], 40);
        var lo = null;
        var hi = null;
        for (var i = 0; i < Reads.MONTHS; i++) {
            var v = vo[:points][i];
            if (v == null) { continue; }
            if (lo == null || v < lo) { lo = v; }
            if (hi == null || v > hi) { hi = v; }
        }
        for (var i = 0; i < Reads.MONTHS; i++) {
            var v = vo[:points][i];
            var h = v == null ? 3 : hi == lo ? 18 : 10 + 14 * (v - lo) / (hi - lo);
            block(dc, 46 + i * 12, 118 - h, 9, h, 1, v == null ? Draw.track : i == vo[:at] ? Draw.ink : Draw.grey);
        }
        changed(dc, p, vo, 80, 134, 17, false);

        var age = p[:age];
        WeekPages.middle(dc, 180, 52, "Fit age", 16, Draw.grey);
        WeekPages.middle(dc, 180, 87, age[:v] == null ? "--" : tenth(age[:v]), 40, age[:v] == null ? Draw.grey : Draw.ink);
        if (age[:change] != null) {
            var d = age[:change];
            var colour = better(d, true);
            arrow(dc, 160, 106, d, colour);
            WeekPages.left(dc, 175, 116, tenth(d.abs()), 24, colour);
            WeekPages.middle(dc, 180, 134, "in 30 days", 14, Draw.grey);
        }

        month(dc, p, p[:rhr], 72, "Rest HR", true);
        month(dc, p, p[:hrv], 130, "HRV", false);
        drawScale(dc, p[:weight]);
    }

    function arrow(dc, x, y, diff, colour) {
        if (diff == 0) {
            line(dc, x - 9, y, x + 9, y, 4, colour);
            line(dc, x + 3, y - 6, x + 9, y, 4, colour);
            line(dc, x + 3, y + 6, x + 9, y, 4, colour);
            return;
        }
        var tip = diff < 0 ? y + 11 : y - 11;
        var side = diff < 0 ? tip - 9 : tip + 9;
        line(dc, x, 2 * y - tip, x, tip, 4, colour);
        line(dc, x - 8, side, x, tip, 4, colour);
        line(dc, x + 8, side, x, tip, 4, colour);
    }

    function month(dc, p, s, x, name, lowerBetter) {
        WeekPages.middle(dc, x, 156, name, 15, Draw.grey);
        value(dc, x, 184, s[:v], 30);
        sparkline(dc, s[:points], x - 22, 191, 44, 12);
        changed(dc, p, s, x, 219, 15, lowerBetter);
    }

    function drawScale(dc, w) {
        WeekPages.middle(dc, 194, 156, "Weight", 15, Draw.grey);
        var last = w[:latest];
        if (last == null) {
            WeekPages.middle(dc, 194, 184, "--", 30, Draw.grey);
            return;
        }
        var trend = last[2];
        WeekPages.middle(dc, 194, 184, Weight.fmt(trend == null ? last[1] : trend, Weight.WEIGHT, w[:pounds], false), 26,
            trend == null ? AMBER : Draw.ink);
        plot(dc, w, 170, 218, 190, 204, 1);
        if (w[:change] != null) {
            WeekPages.middle(dc, 184, 219, Weight.fmt(w[:change][0], Weight.WEIGHT, w[:pounds], true) + " 1mo", 15, WeekPages.pink());
        } else if (trend == null) {
            WeekPages.middle(dc, 184, 219, "no trend", 14, Draw.grey);
        }
    }

    // ------------------------------------------------------------ VO2 max

    function drawVo2(dc, p) {
        WeekPages.title(dc, "VO2 max · run");
        var v = p[:v];
        WeekPages.middle(dc, 130, 98, v == null ? "--" : v.toString(), 60, v == null ? Draw.grey : Draw.ink);
        if (v == null) {
            Draw.centre(dc, 140, "No running reading", 20, Draw.ink);
            Draw.centre(dc, 164, "in the last 6 months", 16, Draw.grey);
            return;
        }
        var unit = p[:at] == Reads.MONTHS - 1 ? "ml/kg/min" : "ml/kg/min · " + monthName(p, p[:at]);
        Draw.centre(dc, 116, unit, 15, Draw.grey);
        var b = p[:bounds];
        if (b instanceof Array) { scale(dc, v, b); }
        else {
            Draw.centre(dc, 150, "No level shown", 22, Draw.ink);
            var why = b == :range ? ["table covers ages 20–79", "no comparison outside it"] :
                b == :exact ? ["birth year is not enough", "waiting for your exact age"] :
                ["age or sex not set", "no comparison without both"];
            Draw.centre(dc, 177, why[0], 16, Draw.grey);
            Draw.centre(dc, 199, why[1], 16, Draw.grey);
        }
        Draw.centre(dc, 237, "Trend ›", 19, WeekPages.pink());
    }

    function scale(dc, v, b) {
        var n = Plan.vo2Band(v, b);
        var head = [[LEVELS[n], 26, HUES[n]]];
        if (n < 4) { head.addAll([8, [LEVELS[n + 1] + " from " + mark(b[n]), 15, Draw.grey]]); }
        Draw.runs(dc, 145, head, 130);
        var lo = b[0] - (b[1] - b[0]);
        var hi = b[3] + 3.5;
        var edges = [lo, b[0], b[1], b[2], b[3], hi];
        for (var i = 0; i < 5; i++) {
            var left = place(edges[i], lo, hi);
            var w = place(edges[i + 1], lo, hi) - left - 2;
            block(dc, left + 1, i == n ? 154 : 157, w, i == n ? 22 : 16, 3, HUES[i]);
            WeekPages.middle(dc, left + 1 + w / 2, 208, SHORT[i], i == n ? 17 : 14, Draw.ink);
            if (i > 0) { WeekPages.middle(dc, left, 190, mark(b[i - 1]), 14, Draw.grey); }
        }
        // A black-edged needle: the position reads without the colours.
        var at = place(v < lo ? lo : v > hi ? hi : v, lo, hi);
        line(dc, at, 155, at, 176, 7, Draw.paper);
        line(dc, at, 155, at, 176, 3, Draw.ink);
        dc.setColor(Draw.ink, Graphics.COLOR_TRANSPARENT);
        dc.fillPolygon([[at, 156], [at - 7, 147], [at + 7, 147]]);
    }

    function place(v, lo, hi) { return (40 + 180 * (v - lo) / (hi - lo)).toNumber(); }

    // A bound or a factor's value with at most one decimal: 46.4, 54.
    function mark(v) {
        var t = (v * 10 + 0.5).toNumber();
        return t % 10 == 0 ? (t / 10).toString() : tenth(t);
    }

    function drawVo2Trend(dc, p) {
        WeekPages.title(dc, "VO2 max · run");
        if (p[:first] == null) {
            Draw.centre(dc, 130, "No running reading", 20, Draw.ink);
            Draw.centre(dc, 156, "in the last 6 months", 16, Draw.grey);
            return;
        }
        var points = p[:points];
        var last = Reads.MONTHS - 1;
        if (p[:first] == p[:at]) {
            Draw.centre(dc, 63, "One month so far", 20, Draw.grey);
        } else {
            var diff = p[:v] - points[p[:first]];
            Draw.centre(dc, 63, signed(diff) + " since " + monthName(p, p[:first]), 23, better(diff, false));
        }
        var b = p[:bounds];
        var next = b instanceof Array && Plan.vo2Band(p[:v], b) < 4 ? Plan.vo2Band(p[:v], b) : null;
        var lo = null;
        var hi = null;
        for (var i = 0; i <= last; i++) {
            var v = points[i];
            if (v == null) { continue; }
            if (lo == null || v < lo) { lo = v; }
            if (hi == null || v > hi) { hi = v; }
        }
        for (var i = 0; i <= last; i++) {
            if (points[i] == null) { hatch(dc, 41 + i * 32, 98, 18, 70); }
        }
        var thr = next == null ? null : b[next];
        if (thr != null && thr > hi) { hi = thr; }
        var span = hi - lo < 4 ? 4.0 : (hi - lo).toFloat();
        var k = 66 / span;
        if (thr != null) {
            var y = (164 - (thr - lo) * k).toNumber();
            for (var x = 36; x < 226; x += 9) { line(dc, x, y, x + 4, y, 1, Draw.grey); }
            var name = LEVELS[next + 1] + " " + mark(thr);
            block(dc, 38, y - 18, Draw.width(dc, name, 14) + 4, 16, 0, Draw.paper);
            WeekPages.left(dc, 40, y - 5, name, 14, Draw.grey);
        }
        var before = null as Array?;
        for (var i = 0; i <= last; i++) {
            var x = 50 + i * 32;
            WeekPages.middle(dc, x, 199, monthName(p, i), 14, Draw.grey);
            var v = points[i];
            if (v == null) {
                before = null;
                continue;
            }
            var y = (164 - (v - lo) * k).toNumber();
            if (before != null) { line(dc, before[0], before[1], x, y, 3, BLUE); }
            dot(dc, x, y, i == p[:at] ? 6 : 4, i == p[:at] ? Draw.ink : BLUE);
            WeekPages.middle(dc, x, y + 20, v.toString(), 15, i == p[:at] ? Draw.ink : Draw.grey);
            before = [x, y];
        }
        var early = Plan.halfMean(points, 0, 3, Plan.HALF_MONTHS);
        var late = Plan.halfMean(points, 3, 6, Plan.HALF_MONTHS);
        if (early == null || late == null) {
            Draw.centre(dc, 221, "Not enough months", 17, Draw.ink);
            Draw.centre(dc, 238, "to compare yet", 14, Draw.grey);
            return;
        }
        Draw.centre(dc, 219, "avg " + mark(early) + " to " + mark(late), 19, Draw.ink);
        Draw.centre(dc, 236, monthName(p, 0) + "–" + monthName(p, 2) + " vs " + monthName(p, 3) + "–" + monthName(p, 5), 14, Draw.grey);
    }

    // ------------------------------------------------------------ eight weeks

    function drawWeeks(dc, p, name, unit, lowerBetter) {
        WeekPages.title(dc, name);
        var points = p[:points];
        var latest = points[7];
        Draw.runs(dc, 70, [[latest == null ? "--" : latest.toString(), 40, latest == null ? Draw.grey : Draw.ink], 6, [unit, 18, Draw.grey]], 130);
        Draw.centre(dc, 90, latest == null ? "too few nights in the last 7" : "7 days to " + WeekPages.date(p[:today]), 15, Draw.grey);
        var lo = null;
        var hi = null;
        for (var i = 0; i < 8; i++) {
            var v = points[i];
            if (v == null) { continue; }
            if (lo == null || v < lo) { lo = v; }
            if (hi == null || v > hi) { hi = v; }
        }
        for (var i = 0; i < 8; i++) {
            var x = 46 + i * 24;
            var v = points[i];
            if (v == null) {
                hatch(dc, x - 9, 100, 18, 62);
                WeekPages.middle(dc, x, 137, "–", 16, Draw.ink);
                continue;
            }
            var y = hi == lo ? 136 : 158 - 40 * (v - lo) / (hi - lo);
            dot(dc, x, y, 4, BLUE);
            WeekPages.middle(dc, x, y - 8, v.toString(), 15, Draw.ink);
        }
        bracket(dc, 46, 118, p[:before], Draw.grey);
        bracket(dc, 142, 214, p[:after], Draw.ink);
        WeekPages.left(dc, 38, 208, WeekPages.date(p[:today] - 55), 14, Draw.grey);
        WeekPages.right(dc, 222, 208, WeekPages.date(p[:today]), 14, Draw.grey);
        if (p[:before] == null || p[:after] == null) {
            Draw.centre(dc, 227, "Not enough to compare", 14, Draw.grey);
            return;
        }
        var diff = p[:after] - p[:before];
        Draw.centre(dc, 227, signed(diff) + " " + unit + " vs prior 4 wks", 14, better(diff, lowerBetter));
    }

    function bracket(dc, from, to, mean, colour) {
        line(dc, from - 6, 172, to + 6, 172, 3, colour);
        line(dc, from - 6, 167, from - 6, 172, 3, colour);
        line(dc, to + 6, 167, to + 6, 172, 3, colour);
        WeekPages.middle(dc, (from + to) / 2, 191, mean == null ? "avg --" : "avg " + mean, 18, colour);
    }

    // ------------------------------------------------------------ Fitness Age

    function drawAge(dc, p) {
        WeekPages.title(dc, "Fitness age");
        var v = p[:v];
        WeekPages.middle(dc, 130, 82, v == null ? "--" : tenth(v), 48, v == null ? Draw.grey : Draw.ink);
        if (v == null) {
            Draw.centre(dc, 130, "No Fitness Age", 20, Draw.ink);
            Draw.centre(dc, 156, "read from Garmin yet", 16, Draw.grey);
            return;
        }
        var d = p[:detail];
        var actual = d == null ? null : d["actual"];
        var change = p[:change] == null ? null : (p[:change] == 0 ? "Unchanged" : (p[:change] > 0 ? "+" : "-") + tenth(p[:change].abs())) + " in 30 days";
        if (actual == null) {
            if (change != null) { Draw.centre(dc, 112, change, 19, better(p[:change], true)); }
            Draw.centre(dc, 156, "Age and goal arrive", 17, Draw.grey);
            Draw.centre(dc, 178, "with the next weekly read", 16, Draw.grey);
            return;
        }
        var gap = actual * 10 - v;
        Draw.centre(dc, 105, gap == 0 ? "Same as your age " + actual : tenth(gap.abs()) + " years " + (gap > 0 ? "under " : "over ") + actual, 19, Draw.grey);
        var best = d["best"];
        var lo = best != null && best < v ? best : v;
        if (actual * 10 < lo) { lo = actual * 10; }
        var hi = actual * 10 > v ? actual * 10 : v;
        lo -= 15;
        hi += 20;
        var now = slide(v, lo, hi);
        var age = slide(actual * 10, lo, hi);
        line(dc, 34, 132, 226, 132, 6, Draw.track);
        if (best != null) {
            var goal = slide(best, lo, hi);
            line(dc, goal, 132, now, 132, 6, WeekPages.pink());
            circle(dc, goal, 132, 6, 3, WeekPages.pink());
        }
        dot(dc, now, 132, 8, Draw.ink);
        line(dc, age, 120, age, 144, 4, Draw.grey);
        // The goal's and the age's words take the side of the bar each is on.
        var low = best != null && slide(best, lo, hi) > age;
        if (best != null) { side(dc, low ? 226 : 34, "goal " + tenth(best), !low, WeekPages.pink()); }
        side(dc, low ? 34 : 226, "age " + actual, low, Draw.grey);
        var s = Plan.biggestStep(d);
        if (s != null) {
            Draw.centre(dc, 185, "Biggest step", 16, Draw.grey);
            Draw.centre(dc, 208, aim(s), 20, Draw.ink);
        } else if (change != null) {
            Draw.centre(dc, 196, change, 18, better(p[:change], true));
        }
        if (d["parts"].size() > 0) { Draw.centre(dc, 235, "All factors ›", 18, WeekPages.pink()); }
    }

    function side(dc, x, t, left, colour) {
        if (left) { WeekPages.left(dc, x, 162, t, 16, colour); }
        else { WeekPages.right(dc, x, 162, t, 16, colour); }
    }

    function slide(v, lo, hi) { return 40 + 180 * (v - lo) / (hi - lo); }

    function factorName(key) {
        return key.equals("vigorousDaysAvg") ? "Vigorous days" : key.equals("vigorousMinutesAvg") ? "Vigorous min" :
            key.equals("rhr") ? "Resting HR" : key.equals("bodyFat") ? "Body fat" : "BMI";
    }

    function reading(key, v) {
        return key.equals("vigorousDaysAvg") ? mark(v) + " a week" : key.equals("vigorousMinutesAvg") ? mark(v) + " min a week" :
            key.equals("rhr") ? mark(v) + " bpm" : key.equals("bodyFat") ? mark(v) + "%" : mark(v);
    }

    function aim(part) {
        var key = part[0];
        var t = mark(part[2]);
        return key.equals("vigorousDaysAvg") ? t + " vigorous days a week" : key.equals("vigorousMinutesAvg") ? t + " vigorous min a week" :
            key.equals("bodyFat") ? "Body fat " + t + "%" : key.equals("rhr") ? "Resting HR " + t + " bpm" : "BMI " + t;
    }

    // Whether the value already meets Garmin's target: more is better only for vigorous work.
    function met(part) {
        var key = part[0];
        var more = key.equals("vigorousDaysAvg") || key.equals("vigorousMinutesAvg");
        return part[2] != null && (more ? part[1] >= part[2] : part[1] <= part[2]);
    }

    const ROWS = 3;

    function drawFactors(dc, parts, top) {
        WeekPages.title(dc, "Garmin's factors");
        for (var i = 0; i < ROWS && top + i < parts.size(); i++) {
            var part = parts[top + i];
            var y = 68 + i * 55;
            var target = part[2];
            var ok = met(part);
            var colour = ok ? Draw.good : WeekPages.pink();
            WeekPages.left(dc, 38, y, factorName(part[0]), 19, Draw.ink);
            if (ok) { Draw.tick(dc, 204, y - 7, 18, Draw.good); }
            else if (part[3] != null) { WeekPages.right(dc, 222, y, "to " + tenth(part[3]), 19, WeekPages.pink()); }
            if (target != null) {
                var share = ok ? 1.0 : part[1] < target ? part[1] / target : target / part[1];
                block(dc, 38, y + 7, 184, 8, 4, Draw.track);
                if (share > 0) { block(dc, 38, y + 7, (184 * share).toNumber(), 8, 4, colour); }
            }
            var sub = reading(part[0], part[1]);
            if (part[5]) { sub += " · old reading"; }
            else if (target != null && !ok) {
                sub += " · aim " + mark(target) + (part[0].equals("bodyFat") ? "%" : part[0].equals("rhr") ? " bpm" : "");
            }
            WeekPages.left(dc, 38, target == null ? y + 22 : y + 33, sub, 16, Draw.grey);
        }
        if (parts.size() > ROWS) { Draw.scroll(dc, top, parts.size() - ROWS + 1); }
    }

    function openFactors(parts) {
        var view = new Factors(parts);
        Nav.open(view, new WeekDelegate(view));
    }

    class Factors extends WatchUi.View {
        var parts;
        var top = 0;

        function initialize(parts_) {
            View.initialize();
            parts = parts_;
        }

        function move(d) {
            if (top + d >= 0 && top + d <= parts.size() - ROWS) {
                top += d;
                WatchUi.requestUpdate();
            }
            return true;
        }

        function pick() { return true; }
        function back() { return false; }
        function tap(x, y) { return true; }
        function onUpdate(screen) { drawFactors(Draw.begin(screen), parts, top); }
    }

    // ------------------------------------------------------------ weight and body fat

    // The readings as open amber dots and the trend in blue, broken where
    // more than a week has no point. Returns the y domain [lo, hi].
    function plot(dc, w, left, right, top, bottom, r) {
        var points = w[:points];
        var lo = null;
        var hi = null;
        for (var i = 0; i < points.size(); i++) {
            var p = points[i];
            var l = p[2] != null && p[2] < p[1] ? p[2] : p[1];
            var h = p[2] != null && p[2] > p[1] ? p[2] : p[1];
            if (lo == null || l < lo) { lo = l; }
            if (hi == null || h > hi) { hi = h; }
        }
        if (lo == null) { return null; }
        // Whole units of what is shown, at least one apart.
        var step = w[:metric] == Weight.FAT ? 10.0 : w[:pounds] ? 453.59237 : 1000.0;
        lo = Math.floor(lo / step) * step;
        hi = Math.ceil(hi / step) * step;
        if (hi - lo < step) { hi = lo + step; }
        var ratio = (right - left) / w[:span].toFloat();
        var k = (bottom - top) / (hi - lo);
        var first = w[:today] - w[:span];
        for (var i = 0; i < points.size(); i++) {
            var p = points[i];
            var x = left + (p[0] - first) * ratio;
            var y = bottom - (p[1] - lo) * k;
            if (r == 1) { dot(dc, x, y, 1, AMBER); }
            else { circle(dc, x, y, r, 1, AMBER); }
        }
        var before = null as Array?;
        for (var i = 0; i < points.size(); i++) {
            var p = points[i];
            if (p[2] == null) { continue; }
            var x = left + (p[0] - first) * ratio;
            var y = bottom - (p[2] - lo) * k;
            if (before != null && p[0] - before[0] <= 7) { line(dc, before[1], before[2], x, y, r == 1 ? 2 : 3, BLUE); }
            else { dot(dc, x, y, r == 1 ? 1 : 2, BLUE); }
            before = [p[0], x, y];
        }
        return [lo, hi];
    }

    function period(span) { return span == 7 ? "1 week" : span == 30 ? "1 month" : "6 months"; }

    // "74.4 kg", "23.1%".
    function tail(metric, unit) { return metric == Weight.WEIGHT ? " " + unit : unit; }

    function drawWeight(dc, w) {
        var metric = w[:metric];
        var span = w[:span];
        var pounds = w[:pounds];
        var unit = Weight.units(metric, pounds, false);
        WeekPages.title(dc, metric == Weight.WEIGHT ? "Weight" : "Body fat");
        var last = w[:latest];
        var shown = w[:points].size();
        if (last == null) {
            Draw.centre(dc, 100, metric == Weight.WEIGHT ? "No Garmin weight" : "No body fat readings", 22, Draw.ink);
            Draw.centre(dc, 128, w[:problem] == null ? "in the last " + Weight.DAYS + " days" : w[:problem], 17, Draw.grey);
        } else if (w[:change] != null) {
            var delta = Weight.fmt(w[:change][0], metric, pounds, true);
            Draw.centre(dc, 76, delta.equals("0.0") ? "Level" : delta + " " + (metric == Weight.WEIGHT ? unit : "pts"), 40, Draw.ink);
            Draw.centre(dc, 97, "trend, " + period(span), 18, Draw.grey);
            var from = Weight.fmt(last[2] - w[:change][0], metric, pounds, false);
            var xs = Draw.runs(dc, 119, [18, [from + " to " + Weight.fmt(last[2], metric, pounds, false) + tail(metric, unit), 16, BLUE],
                24, [Weight.fmt(last[1], metric, pounds, false), 16, AMBER]], 130);
            line(dc, xs[0], 113, xs[0] + 13, 113, 3, BLUE);
            circle(dc, xs[1] - Draw.width(dc, Weight.fmt(last[1], metric, pounds, false), 16) - 11, 113, 5, 2, AMBER);
        } else if (span > Weight.DAYS && last[2] != null && w[:problem] == null) {
            Draw.centre(dc, 76, Weight.fmt(last[2], metric, pounds, false) + tail(metric, unit), 36, BLUE);
            Draw.centre(dc, 97, "trend, " + Weight.date(last[0]), 17, Draw.grey);
            Draw.centre(dc, 119, "Only " + Weight.DAYS + " days are kept", 16, Draw.ink);
        } else {
            Draw.centre(dc, 76, Weight.fmt(last[1], metric, pounds, false) + tail(metric, unit), 36, AMBER);
            Draw.centre(dc, 97, "scale, " + Weight.date(last[0]), 17, Draw.grey);
            Draw.centre(dc, 119, w[:problem] != null ? w[:problem] :
                last[2] == null || !last[3] ? "Not enough for a trend" : "No " + period(span) + " change yet", 17, Draw.ink);
        }
        if (last != null) { graph(dc, w); }
        for (var i = 0; i < SPANS.size(); i++) {
            var x = 57 + i * 50;
            var on = SPANS[i] == span;
            if (on) { block(dc, x, 204, 46, 27, 13, WeekPages.pink()); }
            else {
                dc.setColor(Draw.grey, Graphics.COLOR_TRANSPARENT);
                dc.drawRoundedRectangle(x, 204, 46, 27, 13);
            }
            WeekPages.middle(dc, x + 23, 223, i == 0 ? "1 wk" : i == 1 ? "1 mo" : "6 mo", 16, on ? Draw.paper : Draw.ink);
        }
    }

    function graph(dc, w) {
        var metric = w[:metric];
        var first = w[:today] - w[:span];
        line(dc, 48, 129, 218, 129, 1, Draw.track);
        line(dc, 48, 178, 218, 178, 1, Draw.track);
        // Days never asked of Garmin, all of them beyond what is kept at 6 months.
        var read = w[:read] == null ? w[:today] : w[:read];
        if (read > first) { hatch(dc, 50, 131, 166 * (read - first) / w[:span], 45); }
        var domain = plot(dc, w, 50, 216, 134, 173, w[:span] > 30 ? 2 : w[:span] > 7 ? 3 : 4);
        if (domain != null) {
            var scale = metric == Weight.FAT ? 10.0 : w[:pounds] ? 453.59237 : 1000.0;
            WeekPages.right(dc, 45, 139, Math.round(domain[1] / scale).toNumber().toString(), 14, Draw.grey);
            WeekPages.right(dc, 45, 178, Math.round(domain[0] / scale).toNumber().toString(), 14, Draw.grey);
            WeekPages.right(dc, 45, 159, Weight.units(metric, w[:pounds], false), 14, Draw.grey);
        }
        WeekPages.left(dc, 46, 195, Weight.date(first), 14, Draw.grey);
        WeekPages.right(dc, 216, 195, Weight.date(w[:today]), 14, Draw.grey);
    }

    // The existing Weight pages: changes, the scale entry, units, reminders and reading older days.
    function openWeight(metric) {
        if (metric == Weight.WEIGHT && Weight.openCheck()) { return; }
        var view = new Weight.Chart();
        view.metric = metric;
        Nav.open(view, new Weight.ChartDelegate(view));
    }
}
