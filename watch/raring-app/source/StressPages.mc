import Toybox.Graphics;
import Toybox.Lang;

module Stress {
    const X = 54;
    const END_X = 216;

    function hasDetails(s, c) {
        var at = c[:now];
        if ((s.pending && (Stress.supportsLive() || Stress.supportsHistory())) || (s.result != null &&
                (s.result.current != null || s.result.lastAt != null) && s.result.valid(at, c[:tz]))) { return true; }
        var from = Stats.clamp(at - 2 * Stress.HOUR, Clock.start(c[:d], c[:tz]), at);
        return Stress.workouts(c, from, at).size() > 0;
    }

    function now(dc, s, c) {
        Draw.crumb(dc, "Stress");
        var at = c[:now];
        var result = s.result;
        if (result != null && !result.valid(at, c[:tz])) { result = null; }
        var plot = result == null ? null : result.hour;
        var value = result == null ? null : result.current;
        var stale = result != null && at - result.at >= Stress.REFRESH;
        var direction = result == null || stale || result.lastAt == null || at - result.lastAt > Stress.CADENCE_MAX ? null : result.direction;
        var moving = (result != null && result.recording) || Nav.boot != null || (direction != null &&
            Stress.workouts(c, at - 2 * Stress.DIRECTION_WINDOW, at).size() > 0);
        var cue = null;
        if (value != null) {
            var word = stale ? "As of " + hhmm(result.at) : direction == null || moving ? "Trend unclear" : direction == :rising ? "Rising" :
                direction == :easing ? "Easing" : "No clear change";
            var digits = value.toString();
            var size = digits.length() > 2 ? 49 : 62;
            var numberWidth = Draw.width(dc, digits, size);
            var wordWidth = Draw.width(dc, word, 17);
            var label = Stress.band(value);
            var labelWidth = Draw.width(dc, label, 23);
            if (!moving && direction != null && direction != :steady) { wordWidth += 13; }
            var left = (260 - numberWidth - 12 - (wordWidth > labelWidth ? wordWidth : labelWidth)) / 2;
            Draw.text(dc, left, 109, digits, size, Draw.stress, Graphics.TEXT_JUSTIFY_LEFT);
            Draw.text(dc, left + numberWidth + 12, 77, label, 23, Draw.ink, Graphics.TEXT_JUSTIFY_LEFT);
            Draw.text(dc, left + numberWidth + 12, 99, word, 17, Draw.ink, Graphics.TEXT_JUSTIFY_LEFT);
            if (direction != null && !moving) {
                Draw.text(dc, left + numberWidth + 12, 118, "Last 30 min", 15, Draw.grey, Graphics.TEXT_JUSTIFY_LEFT);
                if (direction != :steady) {
                    var x = left + numberWidth + 12 + wordWidth - 7;
                    var tip = direction == :rising ? 88 : 99;
                    var tail = direction == :rising ? 99 : 88;
                    var side = direction == :rising ? 92 : 95;
                    dc.setColor(Draw.ink, Graphics.COLOR_TRANSPARENT);
                    dc.drawLine(x, tail, x, tip);
                    dc.drawLine(x - 4, side, x, tip);
                    dc.drawLine(x, tip, x + 4, side);
                }
                if (direction == :rising) { cue = "Try a quiet pause?"; }
                else if (direction == :easing) { cue = "Check again later"; }
            }
        } else if (!Stress.supportsLive() && !Stress.supportsHistory()) {
            Draw.centre(dc, 80, "Stress unavailable", 22, Draw.ink);
            Draw.centre(dc, 105, "on this watch", 18, Draw.grey);
        } else {
            Draw.centre(dc, 80, s.pending && result == null ? "Reading stress" : "No current reading", 23, Draw.ink);
            if (result != null && result.lastAt != null && result.lastAt >= at - Stress.HOUR && result.lastAt <= at) {
                Draw.centre(dc, 106, "Last sample " + result.lastValue + " · " + hhmm(result.lastAt), 18, Draw.grey);
            }
        }
        if (plot != null && plot.samples > 0) {
            chart(dc, plot, 128, 177);
        } else {
            Draw.centre(dc, 156, s.pending ? "Reading history" : "No recent history", 19, Draw.grey);
        }
        var wind = WindDown.plan(Clock.day(at - Bed.CUTOFF, c[:tz]), c);
        if (wind != null) { cue = "Bed by " + SnapText.hm(wind[:bed]); }
        if (cue == null && plot != null && plot.samples > 0 && plot.samples < 6) {
            cue = plot.samples == 1 ? "Only 1 sample" : "Only " + plot.samples + " samples";
        }
        Draw.centre(dc, 218, cue, 18, Draw.grey);
        if (hasDetails(s, c)) { Draw.centre(dc, 239, "Details ›", 19, Draw.ink); }
    }

    function today(dc, s, c) {
        Draw.crumb(dc, "Stress today");
        var r = s.result;
        if (Clock.secondOf(c[:now], c[:tz]) < Stress.DAY_START) {
            Draw.centre(dc, 116, "Daytime starts at 07:00", 22, Draw.ink);
        } else if (r == null || !r.wide || !r.valid(c[:now], c[:tz]) || r.at <= r.dayFrom) {
            Draw.centre(dc, 123, s.pending ? "Reading history" : "No usable history", 22, Draw.grey);
        } else {
            Draw.centre(dc, 70, hhmm(r.dayFrom) + "–" + hhmm(r.at), 18, Draw.grey);
            if (r.covered >= 15 * 60) {
                Draw.centre(dc, 119, duration(r.elevated), 43, Draw.stress);
                Draw.centre(dc, 148, "Est. medium + high", 22, Draw.ink);
            } else {
                Draw.centre(dc, 116, "Not enough readings", 23, Draw.ink);
                Draw.centre(dc, 142, "for an estimate", 19, Draw.grey);
            }
            Draw.centre(dc, 184, duration(r.covered) + " covered", 20, Draw.ink);
            Draw.centre(dc, 211, duration(r.at - r.dayFrom - r.covered) + " not covered", 19, Draw.grey);
        }
        detailDots(dc, 0);
    }

    function movement(dc, s, c) {
        Draw.crumb(dc, "Movement");
        var r = s.result;
        var plot = r != null && r.wide && r.valid(c[:now], c[:tz]) ? r.movement : null;
        var stale = plot != null && c[:now] - r.at >= Stress.REFRESH;
        Draw.centre(dc, 69, stale ? "As of " + hhmm(r.at) : "Today · last 2 h", 18, Draw.grey);
        if (plot == null && s.pending) {
            Draw.centre(dc, 123, "Reading history", 19, Draw.grey);
            detailDots(dc, 1);
            return;
        }
        var until = plot == null ? c[:now] : plot.until;
        var from = plot == null ? Stats.clamp(until - 2 * Stress.HOUR, Clock.start(c[:d], c[:tz]), until) : plot.from;
        var rows = Stress.workouts(c, from, until);
        if ((plot != null && plot.samples > 0) || rows.size() > 0) {
            if (plot == null) { plot = new Plot(from, until); }
            chart(dc, plot, 83, 145);
            for (var i = 0; i < rows.size(); i++) {
                var a = Stats.clamp(rows[i][0], from, until);
                var b = Stats.clamp(rows[i][1], from, until);
                var x = X + plot.x(a); var x2 = X + plot.x(b);
                dc.setColor(Draw.ex, Graphics.COLOR_TRANSPARENT);
                dc.fillRectangle(x, 169, x2 > x ? x2 - x : 1, 4);
            }
            hatch(dc, 139, 151, 179, 188);
            Draw.text(dc, 155, 191, "No reading", 15, Draw.grey, Graphics.TEXT_JUSTIFY_LEFT);
        } else {
            Draw.centre(dc, 123, s.pending ? "Reading history" : "No recent history", 19, Draw.grey);
        }
        var workout = Nav.boot != null ? "Checking workouts" : "No saved workouts";
        if (rows.size() > 0) {
            var latest = rows[0];
            for (var i = 1; i < rows.size(); i++) {
                if (rows[i][0] > latest[0]) { latest = rows[i]; }
            }
            workout = "Saved workout";
            var today = latest[2] == c[:d];
            var made = today ? Pages.plan(:made, c)[:rows] : Plan.made({:dd => Store.day(latest[2]), :tz => c[:tz]})[:rows];
            for (var i = 0; i < made.size(); i++) {
                var m = made[i];
                if (m[:start] != latest[0]) { continue; }
                workout = m[:name] + " · " + hhmm(latest[0]);
                if (today && m[:pts] != null) { workout += " · +" + m[:pts] + (m[:pts] == 1 ? " pt" : " pts"); }
                break;
            }
            if (rows.size() > 1) {
                Draw.text(dc, 53, 191, "Latest of " + rows.size(), 15, Draw.grey, Graphics.TEXT_JUSTIFY_LEFT);
            }
        }
        Draw.centre(dc, 209, workout, 18, rows.size() > 0 ? Draw.ex : Draw.grey);
        var scores = Plan.todayScores(c);
        var line = scores[:e] == null ? "No Exertion yet" : "Exertion " + scores[:e];
        if (scores[:lo] != null) {
            line += scores[:sick] ? " · Usual " : scores[:prov] ? " · Aim ~" : " · Aim ";
            line += scores[:lo] + "–" + scores[:hi];
        }
        Draw.centre(dc, 227, line, 17, Draw.ink);
        detailDots(dc, 1);
    }

    function hhmm(t) { return Calendar.hhmm(Clock.secondOf(t, Clock.offset(t))); }

    function duration(seconds) {
        var minutes = seconds / 60;
        return seconds > 0 && minutes == 0 ? "<1 min" : Plan.dur(minutes);
    }

    function detailDots(dc, at) {
        for (var i = 0; i < 2; i++) {
            dc.setColor(i == at ? Draw.ink : Draw.track, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(124 + 12 * i, 242, i == at ? 3 : 2);
        }
    }

    function hatch(dc, left, right, top, bottom) {
        dc.setColor(Draw.track, Graphics.COLOR_TRANSPARENT);
        for (var x = left - (bottom - top); x < right; x += 6) {
            var a = x < left ? left : x;
            var b = x + bottom - top < right ? x + bottom - top : right;
            if (a < b) { dc.drawLine(a, bottom - (a - x), b, bottom - (b - x)); }
        }
    }

    function chart(dc, plot, top, bottom) {
        var h = bottom - top;
        var gap = -1;
        for (var i = 0; i <= Stress.PLOT_WIDTH; i++) {
            if (plot.low[i] == null) {
                if (gap < 0) { gap = i; }
            } else if (gap >= 0) {
                hatch(dc, X + gap, X + i - 1, top, bottom);
                gap = -1;
            }
        }
        if (gap >= 0) { hatch(dc, X + gap, END_X, top, bottom); }
        for (var v = 0; v <= 100; v += 50) {
            var y = bottom - v * h / 100;
            dc.setColor(Draw.track, Graphics.COLOR_TRANSPARENT);
            dc.drawLine(X, y, END_X, y);
            Draw.text(dc, 46, y + 5, v.toString(), 15, Draw.grey, Graphics.TEXT_JUSTIFY_RIGHT);
        }
        dc.setColor(Draw.stress, Graphics.COLOR_TRANSPARENT);
        var previous = null;
        for (var i = 0; i <= Stress.PLOT_WIDTH; i++) {
            var lo = plot.low[i];
            if (lo == null) { previous = null; continue; }
            var y = bottom - lo * h / 100;
            var high = bottom - plot.high[i] * h / 100;
            if (lo != plot.high[i]) { dc.drawLine(X + i, y, X + i, high); }
            if (plot.connected[i] == true && previous != null) { dc.drawLine(X + i - 1, previous, X + i, y); }
            else if (lo == plot.high[i] && (i == Stress.PLOT_WIDTH || plot.connected[i + 1] != true)) {
                dc.fillCircle(X + i, y, 2);
            }
            previous = y;
        }
        Draw.text(dc, X - 8, bottom + 18, hhmm(plot.from), 15, Draw.grey, Graphics.TEXT_JUSTIFY_LEFT);
        Draw.text(dc, END_X + 6, bottom + 18, hhmm(plot.until), 15, Draw.grey, Graphics.TEXT_JUSTIFY_RIGHT);
    }
}
