import Toybox.Graphics;
import Toybox.Lang;

// The Stress topic's screens (V6): Last hour, Today so far, Part of the day,
// Activities today and Activity. No cause is claimed for a reading and a
// gap's reason is never guessed. Foreground only.
module Stress {
    // Today so far adds nothing up before this much of the day has been read.
    const DAY_ENOUGH = 2 * HOUR;
    // The part of the day shown, and the start of the activity shown.
    var part = 0;
    var picked = null;

    function hasPages() {
        if (Stress.supportsLive() || Stress.supportsHistory()) { return true; }
        var c = Nav.context();
        return activities(c, Clock.start(c[:d], c[:tz])).size() > 0;
    }

    function lavender() { return Draw.light ? 0x5500AA : 0xAAAAFF; }
    function deep() { return 0x0000AA; }

    function hhmm(t) { return Calendar.hhmm(Clock.secondOf(t, Clock.offset(t))); }
    function clock(t) { return SleepStory.shortTime(t); }
    function span(a, b) { return clock(a) + "–" + clock(b); }

    function duration(seconds) {
        var minutes = seconds / 60;
        return seconds > 0 && minutes == 0 ? "<1 min" : Plan.dur(minutes);
    }

    // "1h 00", or minutes under an hour.
    function hours(seconds) {
        var m = seconds / 60;
        return m < 60 ? duration(seconds) : RecoveryPages.hm(m);
    }

    // ------------------------------------------------------------ activities

    function kindOf(row) {
        return row.size() > 7 ? row[7] : row[2] == Act.STRENGTH ? Act.K_LIFT : Act.K_GENERIC;
    }

    // Saved activities running between `from` and now, earliest first, each
    // {:start, :end, :name, :row}.
    function activities(c, from) {
        var found = workouts(c, from, c[:now]);
        var out = [];
        for (var i = 0; i < found.size(); i++) {
            var w = found[i];
            var dd = w[2] == c[:d] ? c[:dd] : Store.day(w[2]);
            var rows = dd["as"];
            var row = null;
            for (var k = 0; k < rows.size() && row == null; k++) { if (rows[k][0] == w[0]) { row = rows[k]; } }
            var at = out.size();
            while (at > 0 && out[at - 1][:start] > w[0]) { at--; }
            var next = out.slice(0, at);
            next.add({:start => w[0], :end => w[1], :name => Plan.KIND_NAMES[kindOf(row)], :row => row});
            next.addAll(out.slice(at, null));
            out = next;
        }
        return out;
    }

    function today(c) { return activities(c, Clock.start(c[:d], c[:tz])); }

    // Recordings less than `apart` seconds from each other, as
    // {:from, :to, :list}; with 0, only those that share time.
    function stretches(list, apart) {
        var out = [];
        for (var i = 0; i < list.size(); i++) {
            var a = list[i];
            var last = out.size() == 0 ? null : out[out.size() - 1];
            if (last != null && a[:start] - last[:to] < apart) {
                if (a[:end] > last[:to]) { last[:to] = a[:end]; }
                last[:list].add(a);
            } else {
                out.add({:from => a[:start], :to => a[:end], :list => [a]});
            }
        }
        return out;
    }

    function covered(list) {
        var groups = stretches(list, 0);
        var sum = 0;
        for (var i = 0; i < groups.size(); i++) { sum += groups[i][:to] - groups[i][:from]; }
        return sum;
    }

    function recorded(list) {
        var sum = 0;
        for (var i = 0; i < list.size(); i++) { sum += list[i][:end] - list[i][:start]; }
        return sum;
    }

    // What a saved activity counted towards the weekly goals.
    function counted(row) {
        if (row[2] == Act.STRENGTH) { return "+1 strength session"; }
        if (row[2] == Act.UNSURE) { return "Strength not confirmed"; }
        if (row[2] != Act.CARDIO) { return "Counts to no goal"; }
        if (row[3] < 0) { return "Heart rate not read"; }
        if (row[3] == 0 && row[4] == 0) { return "No zone minutes"; }
        var z2 = row[3] > 0 ? "Zone 2 +" + row[3] + " min" : null;
        var z4 = row[4] > 0 ? "Zone 4–5 +" + row[4] + (z2 == null ? " min" : "") : null;
        return z2 == null ? z4 : z4 == null ? z2 : z2 + " · " + z4;
    }

    // ------------------------------------------------------------ last hour

    // The longest run of columns without a reading that outlasts the cadence, as [from, to].
    function hourGap(plot) {
        var bestFrom = -1;
        var bestTo = -1;
        var start = -1;
        for (var i = 0; i <= PLOT_WIDTH + 1; i++) {
            if (i <= PLOT_WIDTH && plot.low[i] == null) {
                if (start < 0) { start = i; }
            } else if (start >= 0) {
                if ((i - start) * HOUR / PLOT_WIDTH > CADENCE_MAX && i - start > bestTo - bestFrom) {
                    bestFrom = start;
                    bestTo = i;
                }
                start = -1;
            }
        }
        if (bestFrom < 0) { return null; }
        return [plot.from + bestFrom * HOUR / PLOT_WIDTH,
            bestTo > PLOT_WIDTH ? plot.until : plot.from + bestTo * HOUR / PLOT_WIDTH];
    }

    function lastHour(s, c) {
        var at = c[:now];
        var result = s.hour == null ? s.result : s.hour;
        if (result != null && !result.valid(at, c[:tz])) { result = null; }
        var plot = result == null ? null : result.hour;
        var value = result == null ? null : result.current;
        var stale = result != null && at - result.at >= REFRESH;
        var direction = result == null || stale || result.lastAt == null || at - result.lastAt > CADENCE_MAX ? null : result.direction;
        var moving = (result != null && result.recording) || Nav.boot != null || (direction != null &&
            workouts(c, at - 2 * DIRECTION_WINDOW, at).size() > 0);
        if (moving) { direction = null; }
        var out = {:value => value, :plot => plot, :direction => direction};
        var wind = WindDown.plan(Bed.evening(at, c[:tz]), c);
        out[:bed] = wind == null ? null : wind[:bed];
        var supported = supportsLive() || supportsHistory();
        out[:lead] = !supported ? "Stress unavailable" : wind != null ? "Start winding down" : moving ? "Look again later" :
            value == null ? (s.pending && result == null ? "Reading stress" : "Check back later") :
            direction == :rising ? "Try a quiet pause" : direction == :easing ? "Easing. Carry on" :
            direction == :steady ? "No clear change" : "Too soon to tell";
        if (value != null) {
            out[:band] = band(value);
            out[:trend] = stale ? "As of " + clock(result.at) : direction == :rising ? "Rising" : direction == :easing ? "Easing" :
                direction == :steady ? "Steady" : moving ? "Trend unclear" : "No trend yet";
        } else if (result != null && result.lastAt != null && result.lastAt >= at - HOUR && result.lastAt <= at) {
            out[:last] = "Last " + result.lastValue + " at " + clock(result.lastAt);
        }
        if (plot != null && plot.samples > 0) {
            out[:gap] = hourGap(plot);
            var list = activities(c, plot.from);
            if (list.size() > 0) { out[:activity] = list[list.size() - 1]; }
        }
        return out;
    }

    function drawLastHour(dc, s, c) {
        var p = lastHour(s, c);
        RecoveryPages.title(dc, "Stress · last hour");
        Draw.centre(dc, 62, p[:lead], 24, Draw.ink);
        var value = p[:value];
        if (value != null) {
            Draw.text(dc, 104, 111, value.toString(), 50, lavender(), Graphics.TEXT_JUSTIFY_RIGHT);
            Draw.text(dc, 114, 91, p[:band], 21, Draw.ink, Graphics.TEXT_JUSTIFY_LEFT);
            var x = 114;
            if (p[:direction] != null) {
                if (p[:direction] == :steady) { rightArrow(dc, x + 8, 105); }
                else { RecoveryPages.arrow(dc, x + 6, 105, p[:direction] == :easing, Draw.grey); }
                x += 20;
            }
            Draw.text(dc, x, 112, p[:trend], 19, Draw.grey, Graphics.TEXT_JUSTIFY_LEFT);
        } else if (supportsLive() || supportsHistory()) {
            Draw.centre(dc, 92, "No reading now", 21, Draw.grey);
            Draw.centre(dc, 112, p[:last], 18, lavender());
        }
        var plot = p[:plot];
        if (plot == null || plot.samples == 0) {
            Draw.centre(dc, 152, s.pending && plot == null ? "Reading history" : "No recent history", 19, Draw.grey);
            return;
        }
        hourChart(dc, plot);
        var activity = p[:activity];
        if (activity != null) {
            var a = plot.x(Stats.clamp(activity[:start], plot.from, plot.until));
            var b = plot.x(Stats.clamp(activity[:end], plot.from, plot.until));
            dc.setColor(Draw.ex, Graphics.COLOR_TRANSPARENT);
            dc.fillRoundedRectangle(hourX(a), 181, b > a ? hourX(b) - hourX(a) : 3, 6, 3);
        }
        Draw.text(dc, 42, 204, clock(plot.from), 17, Draw.grey, Graphics.TEXT_JUSTIFY_LEFT);
        Draw.text(dc, 219, 204, SleepStory.time(plot.until), 17, Draw.grey, Graphics.TEXT_JUSTIFY_RIGHT);
        var gap = p[:gap];
        if (p[:bed] != null) {
            RecoveryPages.action(dc, 230, "Bed by " + clock(p[:bed]), 20);
        } else if (activity != null) {
            Draw.centre(dc, 224, "Saved " + activity[:name].toLower() + " " + span(activity[:start], activity[:end]), 18, Draw.ex);
            if (gap != null) { Draw.centre(dc, 240, "hatched: no reading", 14, Draw.grey); }
        } else if (gap != null) {
            Draw.centre(dc, 224, "No reading " + clock(gap[0]) + "–" + (gap[1] >= plot.until ? "now" : clock(gap[1])), 17, Draw.grey);
        }
    }

    function rightArrow(dc, x, y) {
        dc.setColor(Draw.grey, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(3);
        dc.drawLine(x - 7, y, x + 7, y);
        dc.drawLine(x + 2, y - 5, x + 7, y);
        dc.drawLine(x + 7, y, x + 2, y + 5);
        dc.setPenWidth(1);
    }

    function hatch(dc, left, right, top, bottom) {
        dc.setColor(Draw.grey, Graphics.COLOR_TRANSPARENT);
        var h = bottom - top;
        for (var x = left - h; x < right; x += 8) {
            var a = x < left ? left : x;
            var b = x + h < right ? x + h : right;
            if (a < b) { dc.drawLine(a, bottom - (a - x), b, bottom - (b - x)); }
        }
    }

    function hourX(i) { return 42 + i * 177 / PLOT_WIDTH; }
    function hourY(v) { return 176 - v * 3 / 5; }

    // Dashes along a level.
    function dashes(dc, from, to, y) {
        for (var x = from; x < to; x += 7) { dc.drawLine(x, y, x + 3 < to ? x + 3 : to, y); }
    }

    function hourChart(dc, plot) {
        var gap = -1;
        for (var i = 0; i <= PLOT_WIDTH + 1; i++) {
            if (i <= PLOT_WIDTH && plot.low[i] == null) {
                if (gap < 0) { gap = i; }
            } else if (gap >= 0) {
                if ((i - gap) * HOUR / PLOT_WIDTH > CADENCE_MAX) { hatch(dc, hourX(gap), hourX(i > PLOT_WIDTH ? PLOT_WIDTH : i), 116, 176); }
                gap = -1;
            }
        }
        dc.setColor(Draw.track, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(42, 176, 219, 176);
        dc.drawLine(42, 116, 219, 116);
        dashes(dc, 42, 219, 146);
        for (var v = 0; v <= 100; v += 50) { Draw.text(dc, 37, hourY(v) + 5, v.toString(), 14, Draw.grey, Graphics.TEXT_JUSTIFY_RIGHT); }
        dc.setColor(lavender(), Graphics.COLOR_TRANSPARENT);
        var previous = null;
        for (var i = 0; i <= PLOT_WIDTH; i++) {
            var lo = plot.low[i];
            if (lo == null) { previous = null; continue; }
            var x = hourX(i);
            var y = hourY(lo);
            var high = hourY(plot.high[i]);
            dc.setPenWidth(3);
            if (lo != plot.high[i]) { dc.drawLine(x, y, x, high); }
            if (plot.connected[i] == true && previous != null) { dc.drawLine(hourX(i - 1), previous, x, y); }
            else if (lo == plot.high[i] && (i == PLOT_WIDTH || plot.connected[i + 1] != true)) { dc.fillCircle(x, y, 4); }
            previous = y;
        }
        dc.setPenWidth(1);
    }

    // ------------------------------------------------------------ today so far

    function day(s, c) {
        var r = s.result;
        return r != null && r.wide && r.valid(c[:now], c[:tz]) && r.at > r.dayFrom ? r : null;
    }

    function busy(list, at) {
        for (var i = 0; i < list.size(); i++) { if (at >= list[i][:start] && at < list[i][:end]) { return true; } }
        return false;
    }

    function inside(list, from, to) {
        var out = [];
        for (var i = 0; i < list.size(); i++) { if (list[i][:start] < to && list[i][:end] > from) { out.add(list[i]); } }
        return out;
    }

    // The longest stretch of [from, to) with no reading and no activity, as [from, to].
    function dayGap(r, list, from, to) {
        var best = null;
        var start = null;
        var end = to < r.at ? to : r.at;
        for (var t = from; t - SLOT < end; t += SLOT) {
            var i = (t - r.dayFrom) / SLOT;
            if (t + SLOT / 2 < end && r.slots[i] == null && !busy(list, t + SLOT / 2)) {
                if (start == null) { start = t; }
            } else if (start != null) {
                if (best == null || t - start > best[1] - best[0]) { best = [start, t]; }
                start = null;
            }
        }
        return best;
    }

    // One window of the day line: saved activities as columns with their marks
    // under the baseline, readings as columns (bright over 50), hatched gaps.
    function dayPlot(dc, r, list, from, to, x0, x1, top, base) {
        var width = x1 - x0;
        var total = to - from;
        var shown = inside(list, from, to);
        var groups = stretches(shown, 0);
        for (var i = 0; i < groups.size(); i++) {
            var a = x0 + width * (Stats.clamp(groups[i][:from], from, to) - from) / total;
            var b = x0 + width * (Stats.clamp(groups[i][:to], from, to) - from) / total;
            dc.setColor(deep(), Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(a, top, b - a > 3 ? b - a : 3, base - top);
        }
        for (var i = 0; i < shown.size(); i++) {
            if (shown[i][:start] <= from) { continue; }
            var x = x0 + width * (shown[i][:start] - from) / total;
            dc.setColor(Draw.paper, Graphics.COLOR_TRANSPARENT);
            dc.drawLine(x, top, x, base);
        }
        var gap = null;
        var end = to < r.at ? to : r.at;
        for (var t = from; t - SLOT < end; t += SLOT) {
            var v = null;
            var empty = false;
            var a = x0 + width * (Stats.clamp(t, from, to) - from) / total;
            if (t < end && !busy(list, t + SLOT / 2)) {
                v = r.slots[(t - r.dayFrom) / SLOT];
                empty = v == null && t + SLOT / 2 < end;
            }
            if (v != null) {
                var b = x0 + width * (Stats.clamp(t + SLOT, from, to) - from) / total;
                var y = base - v * (base - top) / 100;
                dc.setColor(v > 50 ? lavender() : Draw.track, Graphics.COLOR_TRANSPARENT);
                dc.fillRectangle(a, y, b > a ? b - a : 1, base - y);
            }
            if (empty) {
                if (gap == null) { gap = a; }
            } else if (gap != null) {
                hatch(dc, gap, a, top, base);
                gap = null;
            }
        }
        dc.setColor(Draw.ink, Graphics.COLOR_TRANSPARENT);
        dashes(dc, x0, x1, base - (base - top) / 2);
        dc.setColor(Draw.grey, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x0, base, x1, base);
        dc.setColor(Draw.ex, Graphics.COLOR_TRANSPARENT);
        var shared = null;
        for (var i = 0; i < shown.size(); i++) {
            var a = x0 + width * (Stats.clamp(shown[i][:start], from, to) - from) / total;
            var b = x0 + width * (Stats.clamp(shown[i][:end], from, to) - from) / total;
            var second = shared != null && shown[i][:start] < shared;
            dc.fillRectangle(a, base + (second ? 10 : 3), b - a > 3 ? b - a : 3, 5);
            if (shared == null || shown[i][:end] > shared) { shared = shown[i][:end]; }
        }
    }

    // A name over each stretch, the longest placed first; one that would
    // collide is left to the closer view.
    function names(dc, list, from, to) {
        var groups = stretches(inside(list, from, to), 600);
        var taken = [];
        while (groups.size() > 0) {
            var g = groups[0];
            for (var i = 1; i < groups.size(); i++) {
                if (groups[i][:to] - groups[i][:from] > g[:to] - g[:from]) { g = groups[i]; }
            }
            groups.remove(g);
            var text = "";
            for (var i = 0; i < g[:list].size(); i++) {
                var n = g[:list][i][:name];
                if (n.equals("Strength")) { n = "Gym"; }
                if (text.find(n) == null) { text += (text.length() == 0 ? "" : "+") + n; }
            }
            var half = Draw.width(dc, text, 14) / 2;
            var mid = 38 + 184 * (Stats.clamp((g[:from] + g[:to]) / 2, from, to) - from) / (to - from);
            mid = Stats.clamp(mid, 38 + half, 224 - half);
            var free = true;
            for (var i = 0; i < taken.size(); i++) {
                if (mid - half < taken[i][1] + 4 && mid + half > taken[i][0] - 4) { free = false; }
            }
            if (!free) { continue; }
            taken.add([mid - half, mid + half]);
            Draw.text(dc, mid, 103, text, 14, Draw.ex, Graphics.TEXT_JUSTIFY_CENTER);
        }
    }

    function hourMark(t) {
        var h = Clock.secondOf(t, Clock.offset(t)) / HOUR;
        return SleepStory.hour24() ? h.toString() : (h % 12 == 0 ? 12 : h % 12).toString();
    }

    function sevenText() { return SleepStory.hour24() ? "07:00" : "7 am"; }

    function todayWhy(s, c) {
        if (!supportsHistory()) { return "no stress history on this watch"; }
        if (Clock.secondOf(c[:now], c[:tz]) < DAY_START) { return "the day starts at " + sevenText(); }
        var r = day(s, c);
        if (r == null) { return s.pending ? "reading history" : "no usable history"; }
        return r.covered < DAY_ENOUGH ? duration(r.covered) + " read since " + sevenText() : null;
    }

    function drawToday(dc, s, c) {
        RecoveryPages.title(dc, "Stress today");
        var why = todayWhy(s, c);
        if (why != null) {
            var r = day(s, c);
            var early = supportsHistory() && (Clock.secondOf(c[:now], c[:tz]) < DAY_START || r != null);
            if (early) {
                Draw.centre(dc, 120, "Too early", 34, Draw.ink);
                Draw.centre(dc, 150, "to add up today", 21, Draw.grey);
                Draw.centre(dc, 180, why, 17, Draw.grey);
            } else {
                Draw.centre(dc, 130, why, 21, Draw.grey);
            }
            return;
        }
        var r = day(s, c);
        var list = activities(c, r.dayFrom);
        if (Snap.sick()) {
            Draw.centre(dc, 62, "Keep it quiet", 23, Draw.ink);
            Draw.runs(dc, 86, [[hours(r.elevated), 21, lavender()], 5, ["above 50 of " + hours(r.covered), 17, Draw.grey]], 130);
        } else {
            Draw.centre(dc, 66, hours(r.elevated), 30, lavender());
            Draw.centre(dc, 86, "above 50 of " + hours(r.covered) + " read", 17, Draw.grey);
        }
        dayPlot(dc, r, list, r.dayFrom, r.at, 38, 222, 108, 164);
        names(dc, list, r.dayFrom, r.at);
        Draw.text(dc, 33, 141, "50", 14, Draw.grey, Graphics.TEXT_JUSTIFY_RIGHT);
        Draw.text(dc, 38, 197, sevenText(), 15, Draw.grey, Graphics.TEXT_JUSTIFY_LEFT);
        var length = r.at - r.dayFrom;
        if (length > 5 * HOUR) { Draw.text(dc, 38 + 184 * 4 * HOUR / length, 197, hourMark(r.dayFrom + 4 * HOUR), 15, Draw.grey, Graphics.TEXT_JUSTIFY_CENTER); }
        if (length > 19 * HOUR / 2) { Draw.text(dc, 38 + 184 * 8 * HOUR / length, 197, hourMark(r.dayFrom + 8 * HOUR), 15, Draw.grey, Graphics.TEXT_JUSTIFY_CENTER); }
        Draw.text(dc, 222, 197, c[:now] - r.at >= REFRESH ? clock(r.at) : "now", 15, Draw.grey, Graphics.TEXT_JUSTIFY_RIGHT);
        dc.setColor(deep(), Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(48, 207, 10, 10);
        Draw.text(dc, 62, 217, "activity", 15, Draw.grey, Graphics.TEXT_JUSTIFY_LEFT);
        hatch(dc, 140, 150, 207, 217);
        dc.drawRectangle(140, 207, 11, 11);
        Draw.text(dc, 155, 217, "no reading", 15, Draw.grey, Graphics.TEXT_JUSTIFY_LEFT);
        var all = today(c).size();
        if (all > 0) { RecoveryPages.action(dc, 240, all + (all == 1 ? " recording" : " recordings"), 18); }
    }

    // ------------------------------------------------------------ part of the day

    function parts(c) {
        var since = Clock.secondOf(c[:now], c[:tz]) - DAY_START;
        var n = 0;
        while (n < 3 && since > partStart(n)) { n++; }
        return n;
    }

    function partName(i) {
        if (SleepStory.hour24()) { return ["07–11", "11–15", "since 15:00"][i]; }
        return ["7–11 am", "11–3 pm", "since 3 pm"][i];
    }

    // The shown part's {:index, :count, :from, :to}, or null before 7 am.
    function window(r, c) {
        var n = parts(c);
        if (n == 0) { return null; }
        var i = part < n ? part : n - 1;
        var from = r.dayFrom + partStart(i);
        var to = r.at > from + HOUR ? r.at : from + HOUR;
        if (to > r.dayFrom + partEnd(i)) { to = r.dayFrom + partEnd(i); }
        return {:index => i, :count => n, :from => from, :to => to};
    }

    function drawPart(dc, s, c) {
        var r = day(s, c);
        var w = r == null ? null : window(r, c);
        if (w == null) {
            RecoveryPages.title(dc, "Part of the day");
            Draw.centre(dc, 130, s.pending ? "Reading history" : "No usable history", 21, Draw.grey);
            return;
        }
        var i = w[:index];
        var from = w[:from];
        var to = w[:to];
        RecoveryPages.title(dc, "Stress " + partName(i));
        Draw.runs(dc, 56, [[duration(r.partElevated[i]), 19, lavender()], 5, ["above 50", 16, Draw.grey]], 130);
        var list = activities(c, r.dayFrom);
        dayPlot(dc, r, list, from, to, 49, 211, 66, 124);
        for (var v = 0; v <= 100; v += 50) { Draw.text(dc, 45, 129 - v * 58 / 100, v.toString(), 14, Draw.grey, Graphics.TEXT_JUSTIFY_RIGHT); }
        var step = to - from > 5 * HOUR ? 2 * HOUR : HOUR;
        for (var t = from; t <= to; t += step) {
            if (t != from && t != to && to - t < 35 * 60) { continue; }
            Draw.text(dc, 49 + 162 * (t - from) / (to - from), 154, hourMark(t), 14, Draw.grey,
                t == from ? Graphics.TEXT_JUSTIFY_LEFT : t == to ? Graphics.TEXT_JUSTIFY_RIGHT : Graphics.TEXT_JUSTIFY_CENTER);
        }
        if ((to - from) % step != 0) { Draw.text(dc, 211, 154, clock(to), 14, Draw.grey, Graphics.TEXT_JUSTIFY_RIGHT); }
        var shown = inside(list, from, to);
        var rows = shown.size() < 2 ? shown.size() : 2;
        for (var k = 0; k < rows; k++) {
            var a = shown[shown.size() - rows + k];
            Draw.text(dc, 40, 180 + k * 29, a[:name], 19, Draw.ex, Graphics.TEXT_JUSTIFY_LEFT);
            Draw.text(dc, 220, 180 + k * 29, span(a[:start], a[:end]) + " ›", 18, Draw.ink, Graphics.TEXT_JUSTIFY_RIGHT);
        }
        if (rows < 2) {
            var gap = dayGap(r, list, from, to);
            var note = gap != null ? "No reading " + span(gap[0], gap[1]) : rows == 0 ? "No saved activity" : null;
            Draw.centre(dc, 180 + rows * 29, note, 17, Draw.grey);
        }
        if (i > 0) { Draw.text(dc, 94, 240, "‹ earlier", 17, RecoveryPages.pink(), Graphics.TEXT_JUSTIFY_CENTER); }
        if (i < w[:count] - 1) { Draw.text(dc, 166, 240, "later ›", 17, RecoveryPages.pink(), Graphics.TEXT_JUSTIFY_CENTER); }
    }

    // ------------------------------------------------------------ activities today

    function drawActivities(dc, s, c) {
        RecoveryPages.title(dc, "Activities today");
        var list = today(c);
        if (list.size() == 0) {
            Draw.centre(dc, 130, "None saved", 24, Draw.grey);
            return;
        }
        var from = list.size() > 5 ? list.size() - 5 : 0;
        for (var i = from; i < list.size(); i++) {
            var a = list[i];
            var y = 68 + (i - from) * 31;
            Draw.text(dc, 36, y, a[:name], 18, Draw.ex, Graphics.TEXT_JUSTIFY_LEFT);
            Draw.text(dc, 186, y, span(a[:start], a[:end]), 17, Draw.ink, Graphics.TEXT_JUSTIFY_RIGHT);
            Draw.text(dc, 224, y, ((a[:end] - a[:start]) / 60) + "m", 16, Draw.grey, Graphics.TEXT_JUSTIFY_RIGHT);
        }
        var once = covered(list);
        Draw.runs(dc, 226, [[duration(once), 18, Draw.ink], 4, [recorded(list) > once ? "covered" : "recorded", 15, Draw.grey]], 130);
    }

    // ------------------------------------------------------------ activity

    // The activity shown, as an index into today's list; the latest unless one was picked.
    function pickedAt(list) {
        for (var i = 0; i < list.size(); i++) { if (list[i][:start] == picked) { return i; } }
        return list.size() - 1;
    }

    // What sits next to the activity: one sharing its time, or one within ten minutes.
    function beside(list, i) {
        var a = list[i];
        for (var k = 0; k < list.size(); k++) {
            if (k != i && list[k][:start] < a[:end] && list[k][:end] > a[:start]) { return "Shares time with " + clock(list[k][:start]); }
        }
        if (i > 0 && a[:start] - list[i - 1][:end] <= 600) {
            return ((a[:start] - list[i - 1][:end]) / 60) + " min after " + list[i - 1][:name].toLower();
        }
        if (i < list.size() - 1 && list[i + 1][:start] - a[:end] <= 600) {
            return list[i + 1][:name] + " follows in " + ((list[i + 1][:start] - a[:end]) / 60) + " min";
        }
        return null;
    }

    function drawActivity(dc, s, c) {
        var list = today(c);
        if (list.size() == 0) {
            drawActivities(dc, s, c);
            return;
        }
        var i = pickedAt(list);
        var a = list[i];
        RecoveryPages.title(dc, a[:name]);
        Draw.centre(dc, 88, span(a[:start], a[:end]), 40, Draw.ink);
        var half = SleepStory.hour24() ? "" : Clock.secondOf(a[:start], c[:tz]) < Clock.DAY / 2 ? " · am" : " · pm";
        Draw.centre(dc, 112, a[:row][1] + " min" + half, 18, Draw.grey);
        Draw.centre(dc, 144, counted(a[:row]), 19, Draw.ex);
        Draw.centre(dc, 170, beside(list, i), 17, Draw.ink);
        Draw.centre(dc, 198, "Stress not recorded", 16, Draw.grey);
        Draw.centre(dc, 216, "while this was running", 16, Draw.grey);
        if (i > 0) { Draw.text(dc, 94, 240, "‹ before", 17, RecoveryPages.pink(), Graphics.TEXT_JUSTIFY_CENTER); }
        if (i < list.size() - 1) { Draw.text(dc, 166, 240, "after ›", 17, RecoveryPages.pink(), Graphics.TEXT_JUSTIFY_CENTER); }
    }

    // ------------------------------------------------------------ taps

    // The page a tap on `key` at (x, y) opens (the same page to repaint it), or null.
    function target(s, c, key, x, y) {
        if (key == :stress) {
            if (y >= 212 && WindDown.plan(Bed.evening(c[:now], c[:tz]), c) != null) { return :tonight; }
            return y >= 116 && y <= 192 ? :stressday : null;
        }
        if (key == :stressday) {
            if (y >= 221) { return today(c).size() > 0 ? :stressActs : null; }
            var r = day(s, c);
            if (y < 94 || y > 190 || r == null || todayWhy(s, c) != null) { return null; }
            var t = r.dayFrom + (r.at - r.dayFrom) * (x - 38) / 184;
            part = t < r.dayFrom + partStart(1) ? 0 : t < r.dayFrom + partStart(2) ? 1 : 2;
            return :stressWindow;
        }
        var list = today(c);
        if (key == :stressWindow) {
            var r = day(s, c);
            var w = r == null ? null : window(r, c);
            if (w == null) { return null; }
            if (y >= 220) {
                var next = w[:index] + (x < 130 ? -1 : 1);
                if (next < 0 || next >= w[:count]) { return null; }
                part = next;
                return :stressWindow;
            }
            var shown = inside(activities(c, r.dayFrom), w[:from], w[:to]);
            var rows = shown.size() < 2 ? shown.size() : 2;
            var k = (y - 160) / 29;
            if (y < 160 || k >= rows) { return null; }
            picked = shown[shown.size() - rows + k][:start];
            return :stressAct;
        }
        if (key == :stressActs) {
            var from = list.size() > 5 ? list.size() - 5 : 0;
            var k = from + (y - 48) / 31;
            if (y < 48 || k >= list.size()) { return null; }
            picked = list[k][:start];
            return :stressAct;
        }
        if (key != :stressAct || y < 220 || list.size() == 0) { return null; }
        var i = pickedAt(list) + (x < 130 ? -1 : 1);
        if (i < 0 || i >= list.size()) { return null; }
        picked = list[i][:start];
        return :stressAct;
    }
}
