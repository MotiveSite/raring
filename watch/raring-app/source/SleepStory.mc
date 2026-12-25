import Toybox.Graphics;
import Toybox.System;

module SleepStory {
    var _minute = null;
    var _version = null;
    var _zone = null;

    // Cache the display plan, including passive options the service never uses.
    function refresh(now, tz) {
        var minute = now / 60;
        if (_minute == minute && _version == Store.version && _zone == tz) { return SnapText.sleep(); }
        var input = BedPlan.inputs(now, tz);
        var bed = BedPlan.choose(input);
        var s = {"bv" => input["evening"], "bz" => tz, "sc" => input["sc"]};
        if (bed != null && bed[:limited] == true) {
            s["limited"] = true;
        } else if (bed != null) {
            s["bt"] = bed[:bed];
            s["bs"] = bed[:start];
            s["bn"] = bed[:need];
            s["ng"] = input["next"] != null;
            s["bd"] = SnapText.wholeMinutes(bed[:debt]);
            s["bw"] = bed[:wake];
            s["bf"] = bed[:wakeFrom] == :usual ? "usual" : "schedule";
            s["bc"] = bed[:cue];
        }
        var old = SnapText.sleep();
        var changed = old == null || old.size() != s.size();
        if (!changed) {
            var keys = s.keys();
            for (var i = 0; i < keys.size(); i++) {
                if (old[keys[i]] != s[keys[i]]) { changed = true; break; }
            }
        }
        if (changed) { Store.put("sleepPlan", s); }
        _minute = minute;
        _version = Store.version;
        _zone = tz;
        return s;
    }

    function time(at) { return SnapText.clockTime(at, System.getDeviceSettings().is24Hour); }

    function window(start, end) {
        if (start.find(" ") != null && end.find(" ") != null &&
            start.substring(start.length() - 3, null).equals(end.substring(end.length() - 3, null))) {
            start = start.substring(0, start.length() - 3);
        }
        return start + "–" + end;
    }

    function debt(d) { return SnapText.wholeMinutes(Collect.debt(Store.day(d))); }

    function change(d) {
        var now = debt(d);
        var before = debt(d - 1);
        return now == null || before == null ? null : now - before;
    }

    function direction(delta) {
        if (delta == null) { return null; }
        if (delta == 0) { return "Steady"; }
        return SnapText.dur(delta.abs()) + (delta < 0 ? " lower" : " higher");
    }

    function history(c) {
        var latest = debt(c[:d]) != null ? c[:d] : c[:d] - 1;
        var first = latest - 6;
        var series = new [7];
        var starts = new [7];
        var wake = null;
        var count = 0;
        // Anchor the comparison to the latest confirmed start/wake in this zone.
        for (var d = latest; d >= first && wake == null; d--) {
            var row = Store.day(d);
            if (Bed.sameZone(d, c[:tz], row) && row["lt"] != null && row["lt"] > 0) { wake = Bed.wakeOf(row); }
        }
        for (var i = 0; i < 7; i++) {
            var d = first + i;
            series[i] = debt(d);
            if (wake == null) { continue; }
            var row = Store.day(d);
            if (Bed.sameZone(d, c[:tz], row) && row["lt"] != null && row["lt"] > 0 && (Bed.wakeOf(row) - wake).abs() <= 45 * 60) {
                starts[i] = row["lt"] - 8 * 3600 - 1;
                count++;
            }
        }
        var from = 6;
        while (from > 0 && series[from] != null && series[from - 1] != null) { from--; }
        return {:first => first, :debt => series, :starts => count >= 3 ? starts : null,
            :change => from <= 3 ? series[6] - series[from] : null, :nights => 7 - from};
    }

    function week(dc, c) {
        var p = Pages.plan(:sleepHistory, c);
        Draw.crumb(dc, "Sleep · 7 nights");
        Draw.centre(dc, 72, "ESTIMATED SLEEP DEBT", 16, Draw.grey);
        var trend = direction(p[:change]);
        Draw.centre(dc, 103, trend == null ? "No comparison yet" : trend, 24,
            p[:change] != null && p[:change] < 0 ? Draw.good : Draw.ink);
        var values = p[:debt];
        for (var i = 0; i < values.size(); i++) {
            var x = 43 + 29 * i;
            var v = values[i];
            dc.setColor(v == null ? Draw.track : Draw.debtColour(SnapText.debtLevel(v)), Graphics.COLOR_TRANSPARENT);
            if (v == null) { dc.drawLine(x - 3, 144, x + 3, 144); }
            else { dc.fillRectangle(x - 3, 147 - v * 37 / 120, 7, 3 + v * 37 / 120); }
            var label = Calendar.weekdayName(p[:first] + i);
            Draw.text(dc, x, 165, label.substring(0, 1), 14, Draw.grey, Graphics.TEXT_JUSTIFY_CENTER);
        }
        var starts = p[:starts];
        if (starts == null) { Draw.centre(dc, 211, "Not enough comparable starts", 16, Draw.grey); return; }
        var lo = null;
        var hi = null;
        for (var i = 0; i < starts.size(); i++) {
            var s = starts[i];
            if (s == null) { continue; }
            if (lo == null || s < lo) { lo = s; }
            if (hi == null || s > hi) { hi = s; }
        }
        Draw.centre(dc, 189, "DETECTED SLEEP STARTS", 14, Draw.grey);
        for (var i = 0; i < starts.size(); i++) {
            var x = 43 + 29 * i;
            dc.setColor(starts[i] == null ? Draw.track : Draw.ex, Graphics.COLOR_TRANSPARENT);
            if (starts[i] == null) { dc.drawLine(x - 3, 207, x + 3, 207); }
            else { dc.fillCircle(x, hi == lo ? 207 : 195 + (starts[i] - lo) * 20 / (hi - lo), 3); }
        }
        var minutes = (hi - lo + 150) / 300 * 5;
        Draw.centre(dc, 238, minutes == 0 ? "Within 5 min" : "About " + SnapText.dur(minutes) + " apart", 15, Draw.grey);
    }

    function tonight(dc, c) {
        var p = Pages.plan(:sleep, c);
        Draw.crumb(dc, "Tonight");
        if (p[:bed] == null) {
            Draw.centre(dc, 106, p[:limited] ? "No feasible bedtime" : "No bedtime plan yet", 25, Draw.ink);
            if (p[:limited]) { Draw.centre(dc, 134, "Too far before usual bedtime", 17, Draw.grey); }
        } else {
            Draw.centre(dc, 90, "Bed by " + p[:bed], 29, Draw.ink);
            Draw.centre(dc, 117, p[:source], 18, Draw.grey);
            var label = p[:garmin] ? "Garmin need " : "Estimated need ";
            Draw.centre(dc, 143, label + SnapText.dur(p[:need]), 18, Draw.grey);
        }
        if (p[:debt] != null) {
            Draw.centre(dc, 176, "Est. debt " + SnapText.dur(p[:debt]), 21, Draw.debtColour(SnapText.debtLevel(p[:debt])));
            Draw.centre(dc, 198, "Not extra time owed tonight", 16, Draw.grey);
        }
        Draw.centre(dc, 228, "Sleep history ›", 17, Draw.ink);
    }
}