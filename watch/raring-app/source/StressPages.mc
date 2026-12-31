import Toybox.Graphics;
import Toybox.Lang;

// The Stress topic's screens (V6): Last hour, Today so far, Part of the day,
// Activities today and Activity. No cause is claimed for a reading and a
// gap's reason is never guessed. Foreground only.
module Stress {
    // The part of the day shown, and the start of the activity shown.
    var part = 0;
    var picked = null;

    function hasPages() {
        if (Stress.supportsLive() || Stress.supportsHistory()) { return true; }
        var c = Nav.context();
        return activities(c, Clock.start(c[:d], c[:tz])).size() > 0;
    }

    function hhmm(t) { return Calendar.hhmm(Clock.secondOf(t, Clock.offset(t))); }
    function clock(t) { return Pages.SleepStory.shortTime(t); }
    function span(a, b) { return clock(a) + "–" + clock(b); }

    // "1h 00", or minutes under an hour.
    function duration(seconds) {
        var m = seconds / 60;
        return seconds > 0 && m == 0 ? "<1 min" : Pages.RecoveryPages.short(m);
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
        var glance = s.glance;
        var read = glance != null ? glance[0] : result == null ? null : result.at;
        var value = glance != null ? glance[1] : result == null ? null : result.current;
        var recording = glance != null ? glance[2] : result != null && result.recording;
        var stale = read != null && at - read >= REFRESH;
        var old = result == null || at - result.at >= REFRESH;
        var direction = old || result.lastAt == null || at - result.lastAt > CADENCE_MAX ? null : result.direction;
        var pending = s.pending && old;
        var moving = recording || (direction != null &&
            workouts(c, at - 2 * DIRECTION_WINDOW, at).size() > 0);
        if (moving) { direction = null; }
        var out = {:value => value, :plot => plot, :direction => direction};
        var wind = Pages.WindDown.plan(Bed.evening(at, c[:tz]), c);
        out[:bed] = wind == null ? null : wind[:bed];
        var supported = supportsLive() || supportsHistory();
        // No value yet and nothing read: not yet "no reading".
        var waiting = value == null && !recording && s.pending && result == null;
        // Until catch-up has collected any workout just saved, a trend carries no advice.
        var unchecked = pending || Nav.boot != null || Nav.failed;
        // The top line says what to do or why there is no value; else it gives the range.
        var says = !supported ? "Not on this watch" : wind != null ? "Start winding down" : recording ? "Activity in progress" :
            value == null ? (waiting ? "Reading stress" : "No reading now") :
            !unchecked && direction == :rising ? "Try a quiet pause" : null;
        out[:lead] = says != null ? says : band(value) + (stale ? " at " + clock(read) : " range now");
        if (value != null) {
            out[:band] = says == null ? null : band(value);
            out[:trend] = stale ? (says == null ? null : "As of " + clock(read)) : direction == :rising ? "Rising" :
                direction == :easing ? "Easing" : direction == :steady ? "Steady" : null;
        } else {
            if (supported && !waiting && (recording || wind != null)) { out[:none] = "No reading now"; }
            if (result != null && result.lastAt != null && result.lastAt >= at - HOUR && result.lastAt <= at) {
                out[:last] = "Last " + result.lastValue + " at " + clock(result.lastAt);
            }
        }
        // No history ever, or a reread that failed once what is held had aged.
        out[:unread] = result != null && (result.unread || old && s.failed);
        if (plot != null && plot.samples > 0) {
            out[:gap] = hourGap(plot);
            var list = activities(c, plot.from);
            if (list.size() > 0) { out[:activity] = list[list.size() - 1]; }
        }
        return out;
    }

    function drawLastHour(dc, s, c) {
        var p = lastHour(s, c);
        Pages.RecoveryPages.title(dc, "Stress last hour");
        Draw.centre(dc, 72, p[:lead], 22, Draw.ink);
        var value = p[:value];
        var band = p[:band];
        var trend = p[:trend];
        if (value == null) {
            Draw.centre(dc, 98, p[:none], 22, Draw.ink);
            Draw.centre(dc, p[:none] == null ? 105 : 121, p[:last], 20, Draw.stress);
        } else if (band == null && trend == null) {
            Draw.centre(dc, 119, value.toString(), 50, Draw.stress);
        } else {
            Draw.text(dc, 104, 119, value.toString(), 50, Draw.stress, Graphics.TEXT_JUSTIFY_RIGHT);
            // One word sits level with the middle of the number.
            Draw.text(dc, 114, trend == null ? 110 : 99, band, 22, Draw.ink, Graphics.TEXT_JUSTIFY_LEFT);
            var x = 114;
            var y = band == null ? 110 : 121;
            if (p[:direction] != null) {
                if (p[:direction] == :steady) { rightArrow(dc, x + 8, y - 7); }
                else { Pages.RecoveryPages.arrow(dc, x + 6, y - 7, p[:direction] == :easing, Draw.ink); }
                x += 20;
            }
            Draw.text(dc, x, y, trend, 22, Draw.ink, Graphics.TEXT_JUSTIFY_LEFT);
        }
        var plot = p[:plot];
        if (plot == null || plot.samples == 0) {
            if (supportsHistory()) {
                Draw.centre(dc, 164, plot == null && s.pending ? "Reading the last hour" :
                    plot == null || p[:unread] ? "Couldn't read history" :
                    value != null ? "No earlier readings" : "No readings this hour", 22, Draw.ink);
            }
            return;
        }
        hourChart(dc, plot);
        var activity = p[:activity];
        var gap = p[:gap];
        // Too long for one line this low on the circle, so the time labels make room.
        var notice = null;
        if (p[:bed] == null) {
            if (p[:unread]) { notice = ["Couldn't read", "history"]; }
            else if (activity == null && gap != null && !(p[:last] != null && gap[1] >= plot.until)) {
                var open = gap[1] >= plot.until && c[:now] - plot.until < REFRESH;
                notice = [gap[1] >= plot.until ? "No history" : "No readings", open ? "since " + clock(gap[0]) : span(gap[0], gap[1])];
            }
        }
        if (activity != null && notice == null) {
            var a = plot.x(Stats.clamp(activity[:start], plot.from, plot.until));
            var b = plot.x(Stats.clamp(activity[:end], plot.from, plot.until));
            dc.setColor(Draw.ex, Graphics.COLOR_TRANSPARENT);
            dc.fillRoundedRectangle(hourX(a), 189, b > a ? hourX(b) - hourX(a) : 3, 6, 3);
        }
        var times = notice == null ? 212 : 201;
        Draw.text(dc, 50, times, clock(plot.from), 18, Draw.ink, Graphics.TEXT_JUSTIFY_LEFT);
        Draw.text(dc, 212, times, clock(plot.until), 18, Draw.ink, Graphics.TEXT_JUSTIFY_RIGHT);
        if (p[:bed] != null) {
            Pages.RecoveryPages.action(dc, 234, "Bed by " + clock(p[:bed]), 22);
        } else if (notice != null) {
            Draw.centre(dc, 217, notice[0], 18, Draw.ink);
            Draw.centre(dc, 237, notice[1], 18, Draw.ink);
        } else if (activity != null) {
            var line = activity[:name] + " " + span(activity[:start], activity[:end]);
            // A long name leaves no room for the end time inside the round edge.
            if (Draw.width(dc, line, 20) > 130) { line = activity[:name] + " " + clock(activity[:start]); }
            Draw.savedMark(dc, 122 - Draw.width(dc, line, 20) / 2, 230);
            Draw.text(dc, 138, 230, line, 20, Draw.ink, Graphics.TEXT_JUSTIFY_CENTER);
        }
    }

    function rightArrow(dc, x, y) {
        dc.setColor(Draw.ink, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(3);
        dc.drawLine(x - 7, y, x + 7, y);
        dc.drawLine(x + 2, y - 5, x + 7, y);
        dc.drawLine(x + 7, y, x + 2, y + 5);
        dc.setPenWidth(1);
    }

    function hatch(dc, left, right, top, bottom) {
        dc.setColor(Draw.ink, Graphics.COLOR_TRANSPARENT);
        var h = bottom - top;
        for (var x = left - h; x < right; x += 8) {
            var a = x < left ? left : x;
            var b = x + h < right ? x + h : right;
            if (a < b) { dc.drawLine(a, bottom - (a - x), b, bottom - (b - x)); }
        }
    }

    function hourX(i) { return 52 + i * 167 / PLOT_WIDTH; }
    function hourY(v) { return 184 - v * 27 / 50; }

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
                if ((i - gap) * HOUR / PLOT_WIDTH > CADENCE_MAX) { hatch(dc, hourX(gap), hourX(i > PLOT_WIDTH ? PLOT_WIDTH : i), 130, 184); }
                gap = -1;
            }
        }
        dc.setColor(Draw.track, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(52, 184, 219, 184);
        dc.drawLine(52, 130, 219, 130);
        dashes(dc, 52, 219, 157);
        for (var v = 50; v <= 100; v += 50) { Draw.text(dc, 47, hourY(v) + 7, v.toString(), 18, Draw.ink, Graphics.TEXT_JUSTIFY_RIGHT); }
        dc.setColor(Draw.stress, Graphics.COLOR_TRANSPARENT);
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
            dc.setColor(Draw.ex, Graphics.COLOR_TRANSPARENT);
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
                dc.setColor(v > 50 ? Draw.stress : Draw.track, Graphics.COLOR_TRANSPARENT);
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
        dc.setColor(Draw.ink, Graphics.COLOR_TRANSPARENT);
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
            var half = Draw.width(dc, text, 18) / 2;
            var mid = 46 + 176 * (Stats.clamp(g[:from] + (g[:to] - g[:from]) / 2, from, to) - from) / (to - from);
            mid = Stats.clamp(mid, 34 + half, 226 - half);
            var free = true;
            for (var i = 0; i < taken.size(); i++) {
                if (mid - half < taken[i][1] + 4 && mid + half > taken[i][0] - 4) { free = false; }
            }
            if (!free) { continue; }
            taken.add([mid - half, mid + half]);
            Draw.text(dc, mid, 122, text, 18, Draw.ink, Graphics.TEXT_JUSTIFY_CENTER);
        }
    }

    function hourMark(t) {
        var h = Clock.secondOf(t, Clock.offset(t)) / HOUR;
        return Pages.SleepStory.hour24() ? h.toString() : (h % 12 == 0 ? 12 : h % 12).toString();
    }

    function sevenText() { return Pages.SleepStory.hour24() ? "07:00" : "7 am"; }

    function measured(r) { return r.bands[0] + r.bands[1] + r.bands[2] + r.bands[3]; }

    function todayWhy(s, c) {
        if (!supportsHistory()) { return "No stress history on this watch"; }
        if (Clock.secondOf(c[:now], c[:tz]) <= DAY_START) { return "Today starts at " + sevenText(); }
        var r = day(s, c);
        if (r == null) {
            // A read from before 7 am says nothing about today; the next one does.
            var early = s.result != null && s.result.at <= s.result.dayFrom;
            return s.pending || early && !s.failed ? "Reading today's stress" : "Couldn't read today";
        }
        if (measured(r) >= 60) { return null; }
        if (r.unread) { return "Couldn't read today"; }
        var read = r.rangeRead[0] || r.rangeRead[1] || r.rangeRead[2] || r.rangeRead[3];
        return read ? "Too few readings to time" : "No readings since " + sevenText();
    }

    // Whole minutes for each of `seconds` that add up to `total`: the largest
    // remainders take what is left after rounding down.
    function apportion(seconds, total) {
        var out = new [seconds.size()];
        var raised = new [seconds.size()];
        var left = total;
        for (var i = 0; i < seconds.size(); i++) {
            out[i] = seconds[i] / 60;
            left -= out[i];
        }
        for (; left > 0; left--) {
            var best = null;
            for (var i = 0; i < seconds.size(); i++) {
                if (raised[i] == null && (best == null || seconds[i] % 60 > seconds[best] % 60)) { best = i; }
            }
            raised[best] = true;
            out[best] = out[best] + 1;
        }
        return out;
    }

    // Minutes in Resting, Low, Medium and High: all four add up to the measured
    // minutes, the last two to the medium or high ones.
    function rangeMinutes(r) {
        var b = r.bands;
        var above = (b[2] + b[3]) / 60;
        var out = apportion([b[0], b[1]], measured(r) / 60 - above);
        out.addAll(apportion([b[2], b[3]], above));
        return out;
    }

    function drawToday(dc, s, c) {
        Pages.RecoveryPages.title(dc, "Stress today");
        var why = todayWhy(s, c);
        if (why != null) {
            Draw.centre(dc, 130, why, 22, Draw.ink);
            return;
        }
        var r = day(s, c);
        var list = activities(c, r.dayFrom);
        var above = r.bands[2] + r.bands[3];
        var none = r.rangeRead[2] || r.rangeRead[3] ? "Some medium or high" : "No medium or high";
        if (Snap.sick()) {
            Draw.centre(dc, 62, "Keep it quiet", 22, Draw.ink);
            if (above > 0) { Draw.runs(dc, 87, [[duration(above), 22, Draw.stress], 5, ["medium or high", 20, Draw.ink]], 130); }
            else { Draw.centre(dc, 87, none, 20, Draw.ink); }
        } else if (above > 0) {
            Draw.centre(dc, 68, duration(above), 30, Draw.stress);
            Draw.centre(dc, 87, "medium or high stress", 20, Draw.ink);
        } else {
            Draw.centre(dc, 65, none, 22, Draw.ink);
            Draw.centre(dc, 87, "stress", 20, Draw.ink);
        }
        Draw.centre(dc, 107, "in " + duration(measured(r)) + " measured", 18, Draw.ink);
        dayPlot(dc, r, list, r.dayFrom, r.at, 46, 222, 130, 170);
        names(dc, list, r.dayFrom, r.at);
        Draw.text(dc, 41, 150, "50", 18, Draw.ink, Graphics.TEXT_JUSTIFY_RIGHT);
        Draw.text(dc, 46, 199, sevenText(), 18, Draw.ink, Graphics.TEXT_JUSTIFY_LEFT);
        var length = r.at - r.dayFrom;
        if (length > 6 * HOUR) { Draw.text(dc, 46 + 176 * 4 * HOUR / length, 199, hourMark(r.dayFrom + 4 * HOUR), 18, Draw.ink, Graphics.TEXT_JUSTIFY_CENTER); }
        if (length > 21 * HOUR / 2) { Draw.text(dc, 46 + 176 * 8 * HOUR / length, 199, hourMark(r.dayFrom + 8 * HOUR), 18, Draw.ink, Graphics.TEXT_JUSTIFY_CENTER); }
        Draw.text(dc, 222, 199, c[:now] - r.at >= REFRESH ? clock(r.at) : "now", 18, Draw.ink, Graphics.TEXT_JUSTIFY_RIGHT);
        dc.setColor(Draw.ex, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(52, 208, 12, 12);
        Draw.text(dc, 68, 220, "activity", 18, Draw.ink, Graphics.TEXT_JUSTIFY_LEFT);
        hatch(dc, 142, 153, 208, 220);
        dc.drawRectangle(142, 208, 12, 12);
        Draw.text(dc, 158, 220, "gap", 18, Draw.ink, Graphics.TEXT_JUSTIFY_LEFT);
        var all = today(c).size();
        if (all > 0) { Pages.RecoveryPages.action(dc, 239, all + (all == 1 ? " activity" : " activities"), 20); }
    }

    function drawRanges(dc, s, c) {
        Pages.RecoveryPages.title(dc, "Stress ranges");
        var why = todayWhy(s, c);
        if (why != null) {
            Draw.centre(dc, 130, why, 22, Draw.ink);
            return;
        }
        var r = day(s, c);
        var m = rangeMinutes(r);
        var labels = ["Resting", "Low", "Medium", "High"];
        for (var i = 0; i < 4; i++) {
            var y = 76 + i * 32;
            var colour = i > 1 ? Draw.stress : Draw.ink;
            // A range seen only in readings with no time between them has no figure.
            var text = m[i] > 0 ? Pages.RecoveryPages.short(m[i]) :
                r.bands[i] > 0 ? "<1 min" : r.rangeRead[i] ? "–" : Pages.RecoveryPages.short(0);
            Draw.text(dc, 52, y, labels[i], 22, colour, Graphics.TEXT_JUSTIFY_LEFT);
            Draw.text(dc, 208, y, text, 25, colour, Graphics.TEXT_JUSTIFY_RIGHT);
        }
        Draw.centre(dc, 212, duration(measured(r)) + " measured", 20, Draw.ink);
    }

    // ------------------------------------------------------------ part of the day

    function parts(c) {
        var since = Clock.secondOf(c[:now], c[:tz]) - DAY_START;
        var n = 0;
        while (n < 3 && since > partStart(n)) { n++; }
        return n;
    }

    function partName(i) {
        if (Pages.SleepStory.hour24()) { return ["07–11", "11–15", "since 15:00"][i]; }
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

    // The part's medium or high time, its share of the day's whole minutes.
    function partSummary(dc, r, i, to) {
        var seen = false;
        var bright = false;
        for (var k = partStart(i) / SLOT; k < (to - r.dayFrom) / SLOT; k++) {
            if (r.slots[k] != null) {
                seen = true;
                bright = bright || r.slots[k] > 50;
            }
        }
        var text = null;
        if (r.partElevated[i] > 0) {
            var m = apportion(r.partElevated, (r.bands[2] + r.bands[3]) / 60)[i];
            text = m > 0 ? Pages.RecoveryPages.short(m) : "<1 min";
        } else if (!bright && r.partMeasured[i] > 0) {
            text = Pages.RecoveryPages.short(0);
        }
        if (text != null) {
            Draw.runs(dc, 64, [[text, 20, Draw.stress], 5, ["medium or high", 18, Draw.ink]], 130);
        } else {
            var why = bright ? "Some medium or high" : seen ? "Too few readings to time" : r.unread ? "Couldn't read today" : "No readings";
            Draw.centre(dc, 63, why, 22, Draw.ink);
        }
    }

    function drawPart(dc, s, c) {
        var r = day(s, c);
        var w = r == null ? null : window(r, c);
        if (w == null) {
            Pages.RecoveryPages.title(dc, "Part of the day");
            Draw.centre(dc, 130, s.pending ? "Reading today's stress" : "Couldn't read today", 22, Draw.ink);
            return;
        }
        var i = w[:index];
        var from = w[:from];
        var to = w[:to];
        var name = partName(i);
        // Lower than other titles: the longest one is too wide for the top of the circle.
        Draw.centre(dc, 41, "Stress " + name, 20, Draw.ink);
        partSummary(dc, r, i, to);
        var list = activities(c, r.dayFrom);
        dayPlot(dc, r, list, from, to, 56, 211, 78, 126);
        for (var v = 50; v <= 100; v += 50) { Draw.text(dc, 51, 133 - v * 48 / 100, v.toString(), 18, Draw.ink, Graphics.TEXT_JUSTIFY_RIGHT); }
        var step = to - from > 5 * HOUR ? 2 * HOUR : HOUR;
        for (var t = from; t <= to; t += step) {
            if (t != from && t != to && to - t < 35 * 60) { continue; }
            Draw.text(dc, 56 + 155 * (t - from) / (to - from), 158, hourMark(t), 18, Draw.ink,
                t == from ? Graphics.TEXT_JUSTIFY_LEFT : t == to ? Graphics.TEXT_JUSTIFY_RIGHT : Graphics.TEXT_JUSTIFY_CENTER);
        }
        if ((to - from) % step != 0) { Draw.text(dc, 211, 158, clock(to), 18, Draw.ink, Graphics.TEXT_JUSTIFY_RIGHT); }
        var shown = inside(list, from, to);
        var rows = shown.size() < 2 ? shown.size() : 2;
        for (var k = 0; k < rows; k++) {
            var a = shown[shown.size() - rows + k];
            Draw.savedMark(dc, 38, 182 + k * 27);
            Draw.text(dc, 52, 182 + k * 27, a[:name], 22, Draw.ink, Graphics.TEXT_JUSTIFY_LEFT);
            Draw.text(dc, 222, 182 + k * 27, clock(a[:start]) + " ›", 22, Draw.link, Graphics.TEXT_JUSTIFY_RIGHT);
        }
        if (rows < 2) {
            var gap = dayGap(r, list, from, to);
            var note = gap != null ? "No reading " + span(gap[0], gap[1]) : rows == 0 ? "No saved activity" : null;
            Draw.centre(dc, 182 + rows * 27, note, 20, Draw.ink);
        }
        if (i > 0) { Draw.text(dc, 96, 234, "‹ earlier", 18, Draw.link, Graphics.TEXT_JUSTIFY_CENTER); }
        if (i < w[:count] - 1) { Draw.text(dc, 168, 234, "later ›", 18, Draw.link, Graphics.TEXT_JUSTIFY_CENTER); }
    }

    // ------------------------------------------------------------ activities today

    function drawActivities(dc, s, c) {
        Pages.RecoveryPages.title(dc, "Activities today");
        var list = today(c);
        if (list.size() == 0) {
            Draw.centre(dc, 130, "None saved", 25, Draw.ink);
            return;
        }
        var from = list.size() > 5 ? list.size() - 5 : 0;
        for (var i = from; i < list.size(); i++) {
            var a = list[i];
            var y = 72 + (i - from) * 31;
            Draw.savedMark(dc, 36, y);
            Draw.text(dc, 50, y, a[:name], 22, Draw.ink, Graphics.TEXT_JUSTIFY_LEFT);
            Draw.text(dc, 216, y, clock(a[:start]) + " ›", 22, Draw.link, Graphics.TEXT_JUSTIFY_RIGHT);
        }
        var once = covered(list);
        Draw.runs(dc, 230, [[duration(once), 22, Draw.ink], 5, [recorded(list) > once ? "covered" : "in all", 20, Draw.ink]], 130);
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
        Pages.RecoveryPages.title(dc, a[:name]);
        Draw.centre(dc, 90, span(a[:start], a[:end]), 40, Draw.ink);
        var half = Pages.SleepStory.hour24() ? "" : Clock.secondOf(a[:start], c[:tz]) < Clock.DAY / 2 ? " · am" : " · pm";
        Draw.centre(dc, 118, a[:row][1] + " min" + half, 22, Draw.ink);
        Draw.centre(dc, 148, counted(a[:row]), 22, Draw.ink);
        Draw.centre(dc, 176, beside(list, i), 20, Draw.ink);
        Draw.centre(dc, 206, "No stress reading then", 20, Draw.ink);
        if (i > 0) { Draw.text(dc, 96, 234, "‹ before", 18, Draw.link, Graphics.TEXT_JUSTIFY_CENTER); }
        if (i < list.size() - 1) { Draw.text(dc, 168, 234, "after ›", 18, Draw.link, Graphics.TEXT_JUSTIFY_CENTER); }
    }

    // ------------------------------------------------------------ taps

    // The page a tap on `key` at (x, y) opens (the same page to repaint it), or null.
    function target(s, c, key, x, y) {
        if (key == :stressranges) { return null; }
        if (key == :stress) {
            if (y >= 212 && Pages.WindDown.plan(Bed.evening(c[:now], c[:tz]), c) != null) { return :tonight; }
            return y >= 126 && y <= 200 ? :stressday : null;
        }
        if (key == :stressday) {
            if (y >= 221) { return today(c).size() > 0 ? :stressActs : null; }
            var r = day(s, c);
            if (y < 110 || y > 190 || r == null || todayWhy(s, c) != null) { return null; }
            var t = r.dayFrom + (r.at - r.dayFrom) * (x - 46) / 176;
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
            var k = (y - 164) / 27;
            if (y < 164 || k >= rows) { return null; }
            picked = shown[shown.size() - rows + k][:start];
            return :stressAct;
        }
        if (key == :stressActs) {
            var from = list.size() > 5 ? list.size() - 5 : 0;
            var k = from + (y - 52) / 31;
            if (y < 52 || k >= list.size()) { return null; }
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
