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
            if (x2 > x1) { line(dc, x1, bottom - (x1 - s), x2, bottom - (x2 - s), 1, Draw.ink); }
        }
    }

    function signed(n) { return n > 0 ? "+" + n : n.toString(); }

    function tenth(t) { return (t / 10) + "." + (t % 10); }

    // Green is the direction usually read as better.
    function better(diff, lowerBetter) {
        return diff == 0 ? Draw.ink : (diff < 0) == lowerBetter ? Draw.good : Draw.caution;
    }

    // ------------------------------------------------------------ overview

    // The change from the first reading to the last, naming the months between
    // them when that is less than the title's span.
    function changed(dc, p, s, x, y, px, lowerBetter) {
        if (s[:first] == null || s[:first] == s[:at]) { return; }
        var diff = s[:v] - s[:points][s[:first]];
        var t = signed(diff);
        if (s[:first] != p[:first] || s[:at] != Pages.Reads.MONTHS - 1) { t += " " + (s[:at] - s[:first]) + "mo"; }
        WeekPages.middle(dc, x, y, t, px, better(diff, lowerBetter));
    }

    function value(dc, x, y, v, px) {
        WeekPages.middle(dc, x, y, v == null ? "--" : v.toString(), px, Draw.ink);
    }

    function monthName(p, i) { return Calendar.monthName(p[:month] - Pages.Reads.MONTHS + 1 + i); }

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
            var px = x + i * w / (Pages.Reads.MONTHS - 1);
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
        var last = Pages.Reads.MONTHS - 1;
        var title = p[:first] == null ? "Bigger picture" : p[:first] == last ? monthName(p, last) :
            monthName(p, p[:first]) + " – " + monthName(p, last);
        WeekPages.middle(dc, 130, 38, title, 20, Draw.ink);
        line(dc, 26, 144, 234, 144, 1, Draw.track);
        line(dc, 130, 50, 130, 136, 1, Draw.track);

        var vo = p[:vo];
        WeekPages.middle(dc, 80, 58, "VO2 max ›", 18, Draw.ink);
        value(dc, 80, 97, vo[:v], 40);
        var lo = null;
        var hi = null;
        for (var i = 0; i < Pages.Reads.MONTHS; i++) {
            var v = vo[:points][i];
            if (v == null) { continue; }
            if (lo == null || v < lo) { lo = v; }
            if (hi == null || v > hi) { hi = v; }
        }
        for (var i = 0; i < Pages.Reads.MONTHS; i++) {
            var v = vo[:points][i];
            var h = v == null ? 3 : hi == lo ? 16 : 8 + 12 * (v - lo) / (hi - lo);
            block(dc, 46 + i * 12, 121 - h, 9, h, 1, v == null ? Draw.track : Draw.ink);
        }
        changed(dc, p, vo, 80, 138, 18, false);

        var age = p[:age];
        WeekPages.middle(dc, 180, 58, "Fit age ›", 18, Draw.ink);
        WeekPages.middle(dc, 180, 97, age[:v] == null ? "--" : tenth(age[:v]), 40, Draw.ink);
        if (age[:change] != null) {
            var d = age[:change];
            var colour = better(d, true);
            arrow(dc, 160, 110, d, colour);
            WeekPages.left(dc, 175, 117, tenth(d.abs()), 22, colour);
            WeekPages.middle(dc, 186, 136, "30d to " + ageDate(age), 18, Draw.ink);
        } else if (age[:v] != null) {
            WeekPages.middle(dc, 180, 122, ageDate(age), 18, Draw.ink);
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
        var tip = diff < 0 ? y + 8 : y - 8;
        var side = diff < 0 ? tip - 7 : tip + 7;
        line(dc, x, 2 * y - tip, x, tip, 4, colour);
        line(dc, x - 7, side, x, tip, 4, colour);
        line(dc, x + 7, side, x, tip, 4, colour);
    }

    function month(dc, p, s, x, name, lowerBetter) {
        WeekPages.middle(dc, x, 162, name + " ›", 18, Draw.ink);
        value(dc, x, 189, s[:v], 30);
        if (s[:first] == null || s[:first] == s[:at] || s[:first] == p[:first] && s[:at] == Pages.Reads.MONTHS - 1) {
            sparkline(dc, s[:points], x - 22, 196, 44, 8);
            changed(dc, p, s, x, 224, 18, lowerBetter);
            return;
        }
        // A change over fewer months than the title's needs its own span, on a line of its own.
        var diff = s[:v] - s[:points][s[:first]];
        WeekPages.middle(dc, x, 208, signed(diff), 18, better(diff, lowerBetter));
        WeekPages.middle(dc, x, 224, (s[:at] - s[:first]) + " mo", 18, Draw.ink);
    }

    // The title says which number this is: the trend's full name is too wide for the cell.
    function drawScale(dc, w) {
        var last = w[:latest];
        var title = last == null ? "Weight ›" : last[2] == null ? "Wt scale ›" : last[3] ? "Wt trend ›" : "Wt limited ›";
        WeekPages.middle(dc, 198, 162, title, 18, Draw.ink);
        if (last == null) {
            WeekPages.middle(dc, 194, 189, w[:checking] ? "checking" : "--", w[:checking] ? 18 : 30, Draw.ink);
            return;
        }
        var trend = last[2];
        WeekPages.middle(dc, 194, 189, Weight.fmt(trend == null ? last[1] : trend, Weight.WEIGHT, w[:pounds], false), 26,
            trend == null ? AMBER : Draw.ink);
        plot(dc, w, 170, 218, 196, 204, 1);
        if (w[:today] - last[0] > 3) {
            WeekPages.middle(dc, 180, 224, Weight.date(last[0]), 18, Draw.ink);
        } else if (w[:change] != null) {
            WeekPages.middle(dc, 180, 224, Weight.fmt(w[:change][0], Weight.WEIGHT, w[:pounds], true) + "/mo", 18, Draw.ink);
        }
    }

    // ------------------------------------------------------------ VO2 max

    function drawVo2(dc, p) {
        WeekPages.title(dc, "VO2 max · run");
        var v = p[:v];
        WeekPages.middle(dc, 130, 98, v == null ? "--" : v.toString(), 60, Draw.ink);
        if (v == null) {
            Draw.centre(dc, 140, "No running reading", 20, Draw.ink);
            Draw.centre(dc, 166, "in the last 6 months", 18, Draw.ink);
            return;
        }
        var unit = p[:at] == Pages.Reads.MONTHS - 1 ? "ml/kg/min" : "ml/kg/min · " + monthName(p, p[:at]);
        Draw.centre(dc, 118, unit, 18, Draw.ink);
        var b = p[:bounds];
        if (b instanceof Array) { scale(dc, v, b); }
        else {
            Draw.centre(dc, 150, "No level shown", 22, Draw.ink);
            var why = b == :range ? ["ages 20–79 only", "no comparison"] :
                b == :exact ? ["birth year only", "need exact age"] :
                ["age or sex not set", "both are needed"];
            Draw.centre(dc, 177, why[0], 18, Draw.ink);
            Draw.centre(dc, 199, why[1], 18, Draw.ink);
        }
        Draw.centre(dc, 232, "Trend ›", 22, Draw.link);
    }

    function scale(dc, v, b) {
        var n = Plan.vo2Band(v, b);
        var head = [[LEVELS[n], 26, HUES[n]]];
        if (n < 4) { head.addAll([8, [LEVELS[n + 1] + " from " + mark(b[n]), 18, Draw.ink]]); }
        Draw.runs(dc, 145, head, 130);
        var lo = b[0] - (b[1] - b[0]);
        var hi = b[3] + 3.5;
        var edges = [lo, b[0], b[1], b[2], b[3], hi];
        for (var i = 0; i < 5; i++) {
            var left = place(edges[i], lo, hi);
            var w = place(edges[i + 1], lo, hi) - left - 2;
            block(dc, left + 1, i == n ? 154 : 157, w, i == n ? 22 : 16, 3, HUES[i]);
            if (i == 1 || i == 4) { WeekPages.middle(dc, left, 197, mark(b[i - 1]), 18, Draw.ink); }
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
            Draw.centre(dc, 156, "in the last 6 months", 18, Draw.ink);
            return;
        }
        var points = p[:points];
        var last = Pages.Reads.MONTHS - 1;
        if (p[:first] == p[:at]) {
            Draw.centre(dc, 63, "One month so far", 20, Draw.ink);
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
            if (points[i] == null) { hatch(dc, 41 + i * 32, 112, 18, 56); }
        }
        var thr = next == null ? null : b[next];
        if (thr != null && thr > hi) { hi = thr; }
        var span = hi - lo < 4 ? 4.0 : (hi - lo).toFloat();
        // The threshold is named above the chart, where no month can run into it.
        var k = (thr == null ? 66 : 50) / span;
        if (thr != null) {
            var name = LEVELS[next + 1] + " " + mark(thr);
            var x = 140 - Draw.width(dc, name, 18) / 2;
            for (var i = 0; i < 3; i++) { line(dc, x - 22 + i * 7, 80, x - 18 + i * 7, 80, 1, Draw.ink); }
            WeekPages.left(dc, x, 86, name, 18, Draw.ink);
        }
        var at = new [last + 1];
        for (var i = 0; i <= last; i++) {
            if (points[i] != null) { at[i] = (164 - (points[i] - lo) * k).toNumber(); }
        }
        var before = null as Array?;
        var numbers = [];
        for (var i = 0; i <= last; i++) {
            var x = 50 + i * 32;
            if (i % 2 == 1) { WeekPages.middle(dc, x, 202, monthName(p, i), 18, Draw.ink); }
            var v = points[i];
            if (v == null) {
                before = null;
                continue;
            }
            var y = at[i];
            if (before != null) { line(dc, before[0], before[1], x, y, 3, BLUE); }
            dot(dc, x, y, i == p[:at] ? 6 : 4, i == p[:at] ? Draw.ink : BLUE);
            // The number goes below its point, clear of the lines either side.
            var left = i > 0 && at[i - 1] != null && at[i - 1] > y;
            var right = i < last && at[i + 1] != null && at[i + 1] > y;
            var spot = left && right ? [x, y - 10] : [left ? x + 9 : right ? x - 9 : x, y + 23];
            WeekPages.middle(dc, spot[0], spot[1], v.toString(), 18, Draw.ink);
            numbers.add(spot);
            before = [x, y];
        }
        if (thr != null) { dashes(dc, (164 - (thr - lo) * k).toNumber(), numbers); }
        var early = Plan.halfMean(points, 0, 3, Plan.HALF_MONTHS);
        var late = Plan.halfMean(points, 3, 6, Plan.HALF_MONTHS);
        Draw.centre(dc, 227, early == null || late == null ? "Not enough months" : "avg " + mark(early) + " to " + mark(late), 20, Draw.ink);
    }

    // The threshold's dashed line, broken where a month's number sits on it.
    function dashes(dc, y, numbers) {
        for (var x = 36; x < 226; x += 9) {
            var clear = true;
            for (var i = 0; i < numbers.size(); i++) {
                var n = numbers[i];
                if (x + 6 > n[0] - 10 && x - 2 < n[0] + 10 && y > n[1] - 18 && y < n[1] + 3) { clear = false; }
            }
            if (clear) { line(dc, x, y, x + 4, y, 1, Draw.ink); }
        }
    }

    // ------------------------------------------------------------ eight weeks

    function drawWeeks(dc, p, name, unit, lowerBetter) {
        WeekPages.title(dc, name);
        var points = p[:points];
        var latest = points[7];
        Draw.runs(dc, 73, [[latest == null ? "--" : latest.toString(), 40, Draw.ink], 6, [unit, 20, Draw.ink]], 130);
        Draw.centre(dc, 95, latest == null ? "too few recent nights" : "7 days to " + WeekPages.date(p[:today]), 18, Draw.ink);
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
                hatch(dc, x - 7, 102, 14, 60);
                continue;
            }
            var y = hi == lo ? 138 : 160 - 36 * (v - lo) / (hi - lo);
            dot(dc, x, y, 4, BLUE);
            // Every other week, the latest among them, is numbered.
            if (i % 2 == 1) { WeekPages.middle(dc, x, y - 9, v.toString(), 18, Draw.ink); }
        }
        bracket(dc, 46, 118, p[:before], Draw.ink);
        bracket(dc, 142, 214, p[:after], Draw.ink);
        WeekPages.left(dc, 46, 213, WeekPages.date(p[:today] - 55), 18, Draw.ink);
        WeekPages.right(dc, 214, 213, WeekPages.date(p[:today]), 18, Draw.ink);
        if (p[:before] == null || p[:after] == null) {
            Draw.centre(dc, 235, "Too few weeks", 18, Draw.ink);
            return;
        }
        var diff = p[:after] - p[:before];
        Draw.centre(dc, 235, signed(diff) + " vs before", 20, better(diff, lowerBetter));
    }

    function bracket(dc, from, to, mean, colour) {
        line(dc, from - 6, 172, to + 6, 172, 3, colour);
        line(dc, from - 6, 167, from - 6, 172, 3, colour);
        line(dc, to + 6, 167, to + 6, 172, 3, colour);
        WeekPages.middle(dc, (from + to) / 2, 191, mean == null ? "avg --" : "avg " + mean, 18, colour);
    }

    // ------------------------------------------------------------ Fitness Age

    // Garmin's date for the figure: its month for the old monthly series, and
    // once a day and month could be last year's.
    function ageDate(p) {
        var day = p[:at];
        if (day == null) { return Calendar.monthName(p[:month]) + " " + p[:month] / 12; }
        if (p[:today] - day < 365) { return WeekPages.date(day); }
        var info = WeekPages.info(day);
        return Calendar.monthName(info.month - 1) + " " + info.year;
    }

    function drawAge(dc, p) {
        WeekPages.title(dc, "Fitness age");
        var v = p[:v];
        WeekPages.middle(dc, 130, 78, v == null ? "--" : tenth(v), 48, Draw.ink);
        if (v != null) { Draw.centre(dc, 95, ageDate(p), 18, Draw.ink); }
        if (v == null) {
            Draw.centre(dc, 130, "No Fitness Age", 20, Draw.ink);
            Draw.centre(dc, 156, "read from Garmin yet", 18, Draw.ink);
            return;
        }
        var d = p[:detail];
        var actual = d == null ? null : d["actual"];
        var change = p[:change] == null ? null : (p[:change] == 0 ? "Unchanged" : (p[:change] > 0 ? "+" : "-") + tenth(p[:change].abs())) + " in 30 days";
        if (actual == null) {
            if (change != null) { Draw.centre(dc, 122, change, 20, better(p[:change], true)); }
            Draw.centre(dc, 156, "Age and goal arrive", 20, Draw.ink);
            Draw.centre(dc, 180, "with the next weekly read", 18, Draw.ink);
            return;
        }
        var gap = actual * 10 - v;
        Draw.centre(dc, 110, gap == 0 ? "Same as your age " + actual : tenth(gap.abs()) + " years " + (gap > 0 ? "under " : "over ") + actual, 20, Draw.ink);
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
            line(dc, goal, 132, now, 132, 6, AMBER);
            circle(dc, goal, 132, 6, 3, AMBER);
        }
        dot(dc, now, 132, 8, Draw.ink);
        line(dc, age, 120, age, 144, 4, Draw.ink);
        // The goal's and the age's words take the side of the bar each is on.
        var low = best != null && slide(best, lo, hi) > age;
        if (best != null) { side(dc, low ? 226 : 34, "goal " + tenth(best), !low, AMBER); }
        side(dc, low ? 34 : 226, "age " + actual, low, Draw.ink);
        var s = Plan.biggestStep(d);
        if (s != null) {
            Draw.centre(dc, 187, "Garmin ranks first", 18, Draw.ink);
            Draw.centre(dc, 209, aim(s), 20, Draw.ink);
        } else if (change != null) {
            Draw.centre(dc, 196, change, 20, better(p[:change], true));
        }
        if (d["parts"].size() > 0) { Draw.centre(dc, 235, "All factors ›", 20, Draw.link); }
    }

    function side(dc, x, t, left, colour) {
        if (left) { WeekPages.left(dc, x, 164, t, 18, colour); }
        else { WeekPages.right(dc, x, 164, t, 18, colour); }
    }

    function slide(v, lo, hi) { return 40 + 180 * (v - lo) / (hi - lo); }

    function factorName(key) {
        return key.equals("vigorousDaysAvg") ? "Vigorous days" : key.equals("vigorousMinutesAvg") ? "Vigorous min" :
            key.equals("rhr") ? "Resting HR" : key.equals("bodyFat") ? "Body fat" : "BMI";
    }

    function aim(part) {
        var key = part[0];
        var t = mark(part[2]);
        return key.equals("vigorousDaysAvg") ? t + " vigorous days/week" : key.equals("vigorousMinutesAvg") ? t + " vigorous min/week" :
            key.equals("bodyFat") ? "Body fat " + t + "%" : key.equals("rhr") ? "Resting HR " + t + " bpm" : "BMI " + t;
    }

    // Whether the value already meets Garmin's target: more is better only for vigorous work.
    function met(part) {
        var key = part[0];
        var more = key.equals("vigorousDaysAvg") || key.equals("vigorousMinutesAvg");
        return part[2] != null && (more ? part[1] >= part[2] : part[1] <= part[2]);
    }

    function factorUnit(key) {
        return key.equals("vigorousDaysAvg") ? "days a week" : key.equals("vigorousMinutesAvg") ? "min a week" :
            key.equals("rhr") ? "bpm" : key.equals("bodyFat") ? "%" : null;
    }

    // One factor: where it is against Garmin's aim, and the Fitness Age Garmin
    // gives for reaching it. `v` is the latest Fitness Age in tenths, `dated` its date.
    function drawFactor(dc, part, v, dated, biggest) {
        WeekPages.title(dc, "Garmin's factors");
        var key = part[0];
        var target = part[2];
        var ok = met(part);
        if (biggest) { Draw.centre(dc, 60, "Garmin ranks first", 18, Draw.ink); }
        Draw.centre(dc, 86, factorName(key), 24, Draw.ink);
        if (target == null) {
            Draw.centre(dc, 138, mark(part[1]), 44, Draw.ink);
        } else {
            WeekPages.middle(dc, 82, 134, mark(part[1]), 44, ok ? Draw.good : Draw.ink);
            WeekPages.middle(dc, 178, 134, mark(target), 44, Draw.ink);
            WeekPages.middle(dc, 82, 156, "now", 18, Draw.ink);
            WeekPages.middle(dc, 178, 156, "aim", 18, Draw.ink);
            line(dc, 130, 100, 130, 156, 2, Draw.track);
        }
        var unit = factorUnit(key);
        if (unit != null) { Draw.centre(dc, 178, unit, 18, Draw.ink); }
        var age = part[3];
        if (part[5]) {
            Draw.centre(dc, 210, "Old reading", 20, Draw.ink);
        } else if (target == null) {
            Draw.centre(dc, 210, "Garmin gives no aim", 20, Draw.ink);
        } else if (ok) {
            var w = Draw.width(dc, "On target", 22);
            Draw.tick(dc, 130 - (w + 24) / 2, 203, 16, Draw.good);
            WeekPages.left(dc, 130 - (w + 24) / 2 + 24, 210, "On target", 22, Draw.good);
        } else if (age != null && v != null && age < v) {
            Draw.centre(dc, 204, "Fitness age " + dated, 18, Draw.ink);
            Draw.centre(dc, 228, tenth(v) + " to " + tenth(age), 22, Draw.ink);
        } else {
            Draw.centre(dc, 210, "No age estimate", 20, Draw.ink);
        }
    }

    function openFactors(parts) {
        var view = new Factors(parts);
        Nav.open(view, new WeekDelegate(view));
    }

    class Factors extends WatchUi.View {
        var parts;
        var top = 0;
        private var _v;
        private var _age;
        private var _biggest = false;

        function initialize(parts_) {
            View.initialize();
            parts = parts_;
            var age = Plan.ageNow(Nav.context()[:d]);
            _v = age[:v];
            _age = age[:v] == null ? null : ageDate(age);
            // Garmin's first-ranked step leads; the others keep their order.
            var step = Plan.biggestStep({"parts" => parts});
            if (step != null) {
                var ordered = [step];
                for (var i = 0; i < parts.size(); i++) {
                    if (parts[i] != step) { ordered.add(parts[i]); }
                }
                parts = ordered;
                _biggest = true;
            }
        }

        function move(d) {
            if (top + d >= 0 && top + d < parts.size()) {
                top += d;
                WatchUi.requestUpdate();
            }
            return true;
        }

        function pick() { return true; }
        function back() { return false; }
        function tap(x, y) { return true; }
        function onUpdate(screen) {
            var dc = Draw.begin(screen);
            drawFactor(dc, parts[top], _v, _age, _biggest && top == 0 && !met(parts[top]));
            if (parts.size() > 1) { Draw.scroll(dc, top, parts.size()); }
        }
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
        // Colour and pen are set once a layer: a full history is 100 of each.
        dc.setColor(AMBER, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(1);
        for (var i = 0; i < points.size(); i++) {
            var p = points[i];
            var x = left + (p[0] - first) * ratio;
            var y = bottom - (p[1] - lo) * k;
            if (r == 1) { dc.fillCircle(x, y, 1); }
            else { dc.drawCircle(x, y, r); }
        }
        dc.setColor(BLUE, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(r == 1 ? 2 : 3);
        var before = null as Array?;
        for (var i = 0; i < points.size(); i++) {
            var p = points[i];
            if (p[2] == null) { continue; }
            var x = left + (p[0] - first) * ratio;
            var y = bottom - (p[2] - lo) * k;
            if (before != null && p[0] - before[0] <= 7) { dc.drawLine(before[1], before[2], x, y); }
            else { dc.fillCircle(x, y, r == 1 ? 1 : 2); }
            before = [p[0], x, y];
        }
        dc.setPenWidth(1);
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
        var problem = w[:checking] ? "Checking Garmin" : w[:problem];
        if (last == null) {
            Draw.centre(dc, 100, metric == Weight.WEIGHT ? "No Garmin weight" : "No body fat readings", 22, Draw.ink);
            Draw.centre(dc, 128, problem == null ? "in the last " + w[:covered] + " days" : problem, 20, Draw.ink);
        } else if (w[:change] != null) {
            var delta = Weight.fmt(w[:change][0], metric, pounds, true);
            Draw.centre(dc, 76, delta.equals("0.0") ? "Level" : delta + " " + (metric == Weight.WEIGHT ? unit : "pts"), 40, Draw.ink);
            Draw.centre(dc, 97, "trend, " + period(span), 18, Draw.ink);
            var from = Weight.fmt(last[2] - w[:change][0], metric, pounds, false);
            var scale = "scale " + Weight.fmt(last[1], metric, pounds, false);
            // The change above names the unit, and "scale" needs the room a second one would take.
            var percent = metric == Weight.WEIGHT ? "" : unit;
            var xs = Draw.runs(dc, 120, [18, [from + " to " + Weight.fmt(last[2], metric, pounds, false) + percent, 18, Draw.ink],
                22, [scale, 18, Draw.ink]], 130);
            line(dc, xs[0], 113, xs[0] + 12, 113, 3, BLUE);
            circle(dc, xs[1] - Draw.width(dc, scale, 18) - 11, 113, 5, 2, AMBER);
        } else if (span > Weight.DAYS && last[2] != null && w[:problem] == null) {
            Draw.centre(dc, 76, Weight.fmt(last[2], metric, pounds, false) + tail(metric, unit), 36, Draw.ink);
            Draw.centre(dc, 100, (last[3] ? "trend, " : "limited trend, ") + Weight.date(last[0]), 18, Draw.ink);
            Draw.centre(dc, 122, "Only " + Weight.DAYS + " days are kept", 18, Draw.ink);
        } else {
            Draw.centre(dc, 76, Weight.fmt(last[1], metric, pounds, false) + tail(metric, unit), 36, Draw.ink);
            Draw.centre(dc, 100, "scale, " + Weight.date(last[0]), 18, Draw.ink);
            Draw.centre(dc, 122, problem != null ? problem : last[2] == null ? "Not enough for a trend" :
                !last[3] ? "Limited data" : "No " + period(span) + " change yet", 18, Draw.ink);
        }
        if (last != null) { graph(dc, w); }
        for (var i = 0; i < SPANS.size(); i++) {
            var x = 57 + i * 50;
            var on = SPANS[i] == span;
            if (on) { block(dc, x, 204, 46, 27, 13, Draw.link); }
            else {
                dc.setColor(Draw.ink, Graphics.COLOR_TRANSPARENT);
                dc.drawRoundedRectangle(x, 204, 46, 27, 13);
            }
            WeekPages.middle(dc, x + 23, 223, i == 0 ? "1 wk" : i == 1 ? "1 mo" : "6 mo", 18, on ? Draw.paper : Draw.ink);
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
            WeekPages.right(dc, 45, 141, Math.round(domain[1] / scale).toNumber().toString(), 18, Draw.ink);
            WeekPages.right(dc, 45, 178, Math.round(domain[0] / scale).toNumber().toString(), 18, Draw.ink);
        }
        WeekPages.left(dc, 46, 196, Weight.date(first), 18, Draw.ink);
        WeekPages.right(dc, 214, 196, Weight.date(w[:today]), 18, Draw.ink);
    }

    // The existing Weight pages: changes, the scale entry, units, reminders and reading older weights.
    function openWeight(metric) {
        if (metric == Weight.WEIGHT && Weight.openCheck()) { return; }
        var view = new Weight.Chart();
        view.metric = metric;
        Nav.open(view, new Weight.ChartDelegate(view));
    }
}
