import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
using Pages.ForegroundTimers as Timer;
import Toybox.WatchUi;

// Nested only to stay out of the global table the service loads, so left unindented.
module Pages {
module SleepStory {
    var _minute = null;
    var _version = null;
    var _zone = null;
    var _scheduledBed;
    var _scheduledWake;
    const ASK_AGAIN = 10;
    var _emptyAt;
    var _again;

    // One empty schedule reply can be a failed read. True keeps what is shown
    // and asks again; empty replies ten seconds after the first are believed.
    function doubted(now) {
        if (_emptyAt == null) {
            _emptyAt = now;
            if (_again == null) { _again = new Timer.Timer(); }
            _again.start(new Lang.Method(Pages.SleepStory, :askAgain), ASK_AGAIN * 1000, false);
        }
        return now >= _emptyAt && now - _emptyAt < ASK_AGAIN;
    }

    function askAgain() as Void {
        var now = Nav.now();
        // The full wait has passed even if the clock was set back during it.
        if (_emptyAt != null) { _emptyAt = now - ASK_AGAIN; }
        refresh(now, Clock.offset(now));
        WatchUi.requestUpdate();
    }

    function refresh(now, tz) { return refreshWithSchedule(now, tz, Source.schedule()); }

    // The native schedule can change without a write to our storage.
    function refreshWithSchedule(now, tz, schedule) {
        var minute = now / 60;
        var scheduledBed = schedule == null ? null : schedule[0];
        var scheduledWake = schedule == null ? null : schedule[1];
        var old = SnapText.sleep();
        if (scheduledWake != null) { _emptyAt = null; }
        else if (old != null && "schedule".equals(old["bf"]) && SnapText.liveBed(old, now, tz) && doubted(now)) { return old; }
        if (old != null && _minute == minute && _version == Store.version && _zone == tz &&
                _scheduledBed == scheduledBed && _scheduledWake == scheduledWake && old["sc"] == Store.get("sc")) { return old; }
        var input = Pages.BedPlan.inputs(now, tz, schedule);
        var bed = Pages.BedPlan.choose(input);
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
        _scheduledBed = scheduledBed;
        _scheduledWake = scheduledWake;
        return s;
    }

    function hour24() {
        return DEMO != null && DEMO["h24"] != null ? DEMO["h24"] : System.getDeviceSettings().is24Hour;
    }

    function time(at) { return SnapText.clockTime(at, hour24()); }
    // Without AM or PM, where the place or a neighbour says which.
    function shortTime(at) {
        var text = time(at);
        return hour24() ? text : text.substring(0, text.length() - 3);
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

    function startOf(row, d, tz) {
        if (!Bed.sameZone(d, tz, row) || row["lt"] == null || row["lt"] <= 0) { return null; }
        return row["lt"] - 8 * 3600 - 1;
    }

    function history(c) {
        var latest = c[:d];
        if (debt(latest) == null && Clock.secondOf(c[:now], c[:tz]) < Bed.CUTOFF) { latest--; }
        var first = latest - 6;
        var series = new [7];
        var starts = new [7];
        var prior = new [7];
        var wake = null;
        var pairs = 0;
        for (var i = 6; i >= 0; i--) {
            var d = first + i;
            var row = Store.day(d);
            series[i] = debt(d);
            starts[i] = startOf(row, d, c[:tz]);
            if (starts[i] == null) { continue; }
            if (wake == null) { wake = Pages.BedPlan.wakeOf(row); }
            if ((Pages.BedPlan.wakeOf(row) - wake).abs() > 45 * 60) { continue; }
            var other = Store.day(d - 7);
            var start = startOf(other, d - 7, c[:tz]);
            if (start != null && (Pages.BedPlan.wakeOf(other) - Pages.BedPlan.wakeOf(row)).abs() <= 45 * 60) {
                prior[i] = start;
                pairs++;
            }
        }
        var from = 6;
        while (from > 0 && series[from] != null && series[from - 1] != null) { from--; }
        return {:first => first, :debt => series, :starts => starts, :prior => pairs >= 3 ? prior : null,
            :change => from <= 3 ? series[6] - series[from] : null};
    }

    function clockLabel(seconds) {
        return Snap.wallTime((seconds + Clock.DAY) % Clock.DAY, hour24());
    }

    function timing(dc, c) {
        var p = Pages.plan(:sleepHistory, c);
        Draw.centre(dc, 37, "Sleep", 22, Draw.ink);
        Draw.centre(dc, 66, "7 nights", 23, Draw.ink);
        Draw.centre(dc, 86, "Detected sleep starts", 16, Draw.ink);
        var starts = p[:starts];
        var prior = p[:prior];
        var lo = null;
        var hi = null;
        for (var i = 0; i < 7; i++) {
            var a = starts[i];
            var b = prior == null ? null : prior[i];
            if (a != null) {
                if (lo == null || a < lo) { lo = a; }
                if (hi == null || a > hi) { hi = a; }
            }
            if (b != null) {
                if (b < lo) { lo = b; }
                if (b > hi) { hi = b; }
            }
        }
        if (lo != null) {
            lo = (lo + Clock.DAY) / 1800 * 1800 - Clock.DAY;
            hi = (hi + Clock.DAY + 1799) / 1800 * 1800 - Clock.DAY;
            if (hi <= lo) { hi = lo + 1800; }
            Draw.text(dc, 83, 110, clockLabel(lo), 14, Draw.ink, Graphics.TEXT_JUSTIFY_RIGHT);
            Draw.text(dc, 83, 149, clockLabel(hi), 14, Draw.ink, Graphics.TEXT_JUSTIFY_RIGHT);
            dc.setColor(Draw.track, Graphics.COLOR_TRANSPARENT);
            for (var y = 105; y <= 145; y += 20) { dc.drawLine(91, y, 218, y); }
        } else {
            Draw.centre(dc, 127, "No recorded starts", 19, Draw.ink);
        }
        var violet = 0xAA55FF;
        for (var i = 0; i < 7; i++) {
            var x = 96 + 19 * i;
            var a = starts[i];
            if (a == null) {
                dc.setColor(Draw.ink, Graphics.COLOR_TRANSPARENT);
                dc.drawLine(x - 2, 153, x + 2, 153);
            } else {
                dc.setColor(Draw.ex, Graphics.COLOR_TRANSPARENT);
                dc.fillCircle(x, 105 + (a - lo) * 40 / (hi - lo), 3);
                if (prior != null && prior[i] != null) {
                    dc.setColor(violet, Graphics.COLOR_TRANSPARENT);
                    dc.drawRectangle(x - 3, 102 + (prior[i] - lo) * 40 / (hi - lo), 6, 6);
                }
            }
            Draw.text(dc, x, 171, Calendar.weekdayName(p[:first] + i).substring(0, 1), 14, Draw.ink, Graphics.TEXT_JUSTIFY_CENTER);
        }
        if (prior == null) {
            if (lo != null) { Draw.centre(dc, 189, "No prior comparison", 16, Draw.ink); }
        } else {
            dc.setColor(Draw.ex, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(68, 184, 3);
            Draw.text(dc, 78, 189, "Last 7", 15, Draw.ink, Graphics.TEXT_JUSTIFY_LEFT);
            dc.setColor(violet, Graphics.COLOR_TRANSPARENT);
            dc.drawRectangle(141, 181, 6, 6);
            Draw.text(dc, 153, 189, "Prior 7", 15, Draw.ink, Graphics.TEXT_JUSTIFY_LEFT);
        }
        var trend = direction(p[:change]);
        if (trend != null) { Draw.centre(dc, 204, "Est. debt: " + trend, 15, Draw.ink); }
    }

    function debtBars(dc, values) {
        // Keep the early bars comparable when the week includes a large debt.
        var scale = 120;
        for (var i = 0; i < values.size(); i++) {
            if (values[i] != null && values[i] > scale) { scale = values[i]; }
        }
        dc.setColor(Draw.track, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(158, 190, 216, 190);
        for (var i = 0; i < 7; i++) {
            var v = values[i];
            var x = 161 + 8 * i;
            dc.setColor(v == null ? Draw.ink : v == 0 ? Draw.good : Draw.caution, Graphics.COLOR_TRANSPARENT);
            if (v == null) { dc.drawLine(x - 2, 185, x + 2, 185); }
            else if (v == 0) { dc.drawCircle(x, 190, 2); }
            else {
                var h = 2 + v * 25 / scale;
                dc.fillRectangle(x - 2, 190 - h, 4, h);
            }
        }
    }

    function tonight(dc, c) {
        var p = Pages.plan(:sleep, c);
        Draw.centre(dc, 37, "Sleep", 22, Draw.ink);
        if (p[:bed] == null) {
            var title = p[:limited] ? "No feasible bedtime" : p[:expired] ? "Bedtime has passed" :
                p[:noSchedule] ? "No planned wake" : "No bedtime yet";
            Draw.centre(dc, 100, title, 25, Draw.ink);
            if (!p[:expired]) {
                var why = p[:limited] ? "Too far before scheduled bedtime" :
                    p[:noSchedule] ? "Garmin wake unavailable" : p[:status];
                Draw.centre(dc, 126, why == null ? "Waiting for enough nights" : why, 16, Draw.ink);
            }
        } else {
            Draw.centre(dc, 60, "Tonight · bed by", 16, Draw.ink);
            Draw.centre(dc, 108, time(p[:bed]), 42, Draw.ink);
            if (p[:wake] != null) {
                dc.setColor(Draw.ex, Graphics.COLOR_TRANSPARENT);
                dc.fillCircle(50, 123, 6);
                dc.fillCircle(67, 123, 3);
                dc.drawCircle(194, 123, 3);
                dc.drawCircle(210, 123, 4);
                dc.drawLine(210, 115, 210, 117);
                dc.drawLine(210, 129, 210, 131);
                dc.drawLine(202, 123, 204, 123);
                dc.drawLine(216, 123, 218, 123);
                dc.setPenWidth(3);
                dc.drawLine(67, 123, 191, 123);
                dc.setPenWidth(1);
                dc.setColor(Draw.paper, Graphics.COLOR_TRANSPARENT);
                dc.fillCircle(53, 120, 5);
                Draw.centre(dc, 146, (p[:scheduled] ? "Wake " : "Usual wake ") + time(p[:wake]) + (p[:scheduled] ? " · scheduled" : ""), 16, Draw.ink);
            }
        }
        dc.setColor(Draw.track, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(46, 154, 214, 154);
        if (p[:debt] == null) {
            Draw.centre(dc, 185, "Debt not estimated", 20, Draw.ink);
        } else {
            Draw.text(dc, 51, 169, "Est. debt", 15, Draw.ink, Graphics.TEXT_JUSTIFY_LEFT);
            var amount = SnapText.dur(p[:debt]);
            Draw.text(dc, 51, 191, amount, 24, p[:debt] == 0 ? Draw.good : Draw.debtColour(SnapText.debtLevel(p[:debt])), Graphics.TEXT_JUSTIFY_LEFT);
            debtBars(dc, Pages.plan(:sleepHistory, c)[:debt]);
            var change = p[:change];
            if (change == null && p[:debt] == 0) { change = "No estimated debt"; }
            Draw.centre(dc, 204, change, 15, Draw.ink);
        }
    }
}
}
