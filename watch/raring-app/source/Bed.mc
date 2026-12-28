import Toybox.Lang;

(:background)
module Bed {
    const CUTOFF = 4 * 3600;
    const STEP = 300;
    const EARLIER = 900;
    const MAX_MOVE = 5400;
    function evening(now, tz) { return Clock.day(now - CUTOFF, tz); }

    function nightMinute(raw) {
        var n = Connect.number(raw);
        if (n == null || n < 0 || n >= 1440 || n != n.toNumber()) { return null; }
        if (n < 240) { return n.toNumber() + 1440; }
        return n >= 960 ? n.toNumber() : null;
    }

    function packRange(from, to) {
        var a = nightMinute(from);
        var b = nightMinute(to);
        return a != null && b != null && a < b && b - a <= 180 ? a * 2048 + b : 0;
    }

    function sameZone(d, tz, row) {
        return row != null && row["be"] != null && row["we"] == Clock.start(d, tz) + row["be"];
    }

    function fresh(now, d, tz, row) {
        return sameZone(d, tz, row) && row["sl"] != null && row["we"] <= now && Clock.day(row["we"], tz) == d;
    }

    function baseline(d, tz, need) {
        var floor = d - 3;
        while (need == null && d > floor) {
            d--;
            var past = Store.day(d);
            if (sameZone(d, tz, past) && past["sl"] != null) { need = past["nb"]; }
        }
        return need;
    }

    function fallbackNeed(d, tz, baseline, debt) {
        if (baseline == null || debt == null) { return baseline; }
        var prior = Store.day(d - 1);
        return sameZone(d - 1, tz, prior) && Collect.debt(prior) != null ? baseline + (debt > 30 ? 30 : debt) : baseline;
    }

    // [latest bedtime, start of feasible range if any, scheduled wake].
    function window(wake, need, range, midnight, tz, offsetAt) {
        var bed = (wake - (need * 60 + 0.5).toNumber()) / STEP * STEP;
        var start = null;
        if (range != null && range > 0) {
            var a = midnight + range / 2048 * 60;
            var b = midnight + range % 2048 * 60;
            if (a <= bed && offsetAt.invoke(a) == tz && offsetAt.invoke(b) == tz) {
                if (b < bed) { bed = b / STEP * STEP; }
                a = (a + STEP - 1) / STEP * STEP;
                if (a < bed) { start = a; }
            }
        }
        return [bed, start, wake];
    }

    // A cue only uses the current confirmed night and a same-zone, dated schedule.
    function cue(now, d, tz) {
        var schedule = Source.schedule();
        if (schedule == null) { return null; }
        var wake = schedule[1];
        var reference = schedule[0];
        if (wake == null || reference == null) { return null; }
        var midnight = Clock.start(d, tz);
        var wall = reference - midnight;
        if (wall < 57600 || wall >= Clock.DAY + CUTOFF || Clock.day(wake, tz) != d + 1) { return null; }
        var row = Store.day(d);
        if (!fresh(now, d, tz, row)) { return null; }
        var minutes = row["pn"];
        if (minutes == null || minutes <= 0) {
            minutes = fallbackNeed(d, tz, baseline(d, tz, row["nb"]), Collect.debt(row));
        }
        if (minutes == null || minutes < 240 || minutes > 720) { return null; }
        var times = window(wake, minutes, row["pr"], midnight, tz, new Lang.Method(Clock, :offset));
        var bed = times[0];
        var move = reference - bed;
        if (bed - midnight < 57600 || move < EARLIER || move > MAX_MOVE ||
            Clock.offset(wake) != tz || Clock.offset(reference) != tz || Clock.offset(bed) != tz) { return null; }
        return times;
    }
}

// Nested only to stay out of the global table the service loads, so left unindented.
module Pages {
module BedPlan {
    // A Garmin entry can date the night differently from where it ended.
    function wakeOf(dd) {
        var s = dd == null ? null : dd["be"];
        return s == null ? null : (s % Clock.DAY + Clock.DAY) % Clock.DAY;
    }

    function inputs(now, tz, schedule) {
        var d = Bed.evening(now, tz);
        var dd = Store.day(d);
        var current = Bed.fresh(now, d, tz, dd);
        return {"evening" => d, "tz" => tz, "baseline" => Bed.baseline(d, tz, current ? dd["nb"] : null), "fresh" => current,
            "next" => current && dd["pn"] instanceof Number && dd["pn"] > 0 ? dd["pn"] : null,
            "range" => current ? dd["pr"] : null, "debt" => current ? Collect.debt(dd) : null,
            "sc" => Store.get("sc"), "schedule" => schedule == null ? null : schedule[1],
            "scheduledBed" => schedule == null ? null : schedule[0]};
    }

    function fromInputs(input, offsetAt) {
        var d = input["evening"];
        var tz = input["tz"];
        var wake = input["schedule"];
        if (wake == null) { return null; }
        var wz = offsetAt.invoke(wake);
        if (Clock.day(wake, wz) != d + 1) { return null; }
        var scheduled = input["usual"] != true;
        var debt = input["debt"];
        var baseline = input["baseline"];
        var next = input["next"];
        var minutes = next != null && next > 0 ? next : Bed.fallbackNeed(d, tz, baseline, debt);
        if (minutes == null || minutes < 240 || minutes > 720) { return null; }
        // On an offset transition use elapsed time from the dated wake only.
        var times = Bed.window(wake, minutes, tz == wz ? input["range"] : null, Clock.start(d, tz), tz, offsetAt);
        var latest = times[0];
        var start = times[1];
        var wall = latest + offsetAt.invoke(latest) - d * Clock.DAY;
        if (wall < 16 * 3600 || wall >= Clock.DAY + Bed.CUTOFF) { return null; }
        var planned = input["scheduledBed"];
        var reference = planned == null ? null : planned + offsetAt.invoke(planned) - d * Clock.DAY;
        if (reference != null && (reference < 16 * 3600 || reference >= Clock.DAY + Bed.CUTOFF)) { reference = null; }
        // Don't prescribe a large jump just to satisfy estimated need.
        if (reference != null && reference - wall > Bed.MAX_MOVE) { return {:limited => true}; }
        var cue = null;
        if (scheduled && input["fresh"] && tz == wz && offsetAt.invoke(latest) == tz &&
            reference != null && reference - wall >= Bed.EARLIER) {
            if (debt != null && debt >= 30 && baseline != null && minutes >= baseline + 15) { cue = "room"; }
            else { cue = start == null ? "earlier" : "window"; }
        }
        return {:bed => latest, :start => start, :wake => wake, :wakeFrom => scheduled ? :schedule : :usual,
            :need => minutes, :debt => debt, :cue => cue};
    }

    function tonight(now) { return choose(inputs(now, Clock.offset(now), Source.schedule())); }

    function choose(input) {
        var tz = input["tz"];
        var offsetAt = new Lang.Method(Clock, :offset);
        var p = fromInputs(input, offsetAt);
        if (p != null || input["schedule"] != null) { return p; }
        // A usual wake is for deliberate planning only, never a notification.
        var d = input["evening"] + 1;
        var wakes = [];
        var lo = Clock.DAY;
        var hi = 0;
        for (var i = 1; i <= 14; i++) {
            if ((Clock.weekday(d - i) >= 5) != (Clock.weekday(d) >= 5)) { continue; }
            var night = Store.day(d - i);
            if (!Bed.sameZone(d - i, tz, night) || night["lt"] == null || night["lt"] <= 0) { continue; }
            var w = wakeOf(night);
            wakes.add(w);
            if (w < lo) { lo = w; }
            if (w > hi) { hi = w; }
        }
        if (wakes.size() < 3 || hi - lo > 3600) { return null; }
        var wake = Clock.start(d, tz) + Stats.median(wakes).toNumber();
        if (Clock.offset(wake) != tz || Clock.offset(wake + 7200) != tz || Clock.offset(wake - 7200) != tz) { return null; }
        input["schedule"] = wake;
        input["usual"] = true;
        return fromInputs(input, offsetAt);
    }
}
}
