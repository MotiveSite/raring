import Toybox.Lang;

(:background)
module Bed {
    const CUTOFF = 4 * 3600;
    function evening(now, tz) { return Clock.day(now + tz - CUTOFF, 0); }

    // A Garmin entry can date the night differently from where it ended.
    function wakeOf(dd) {
        var s = dd == null ? null : dd["be"];
        return s == null ? null : (s % Clock.DAY + Clock.DAY) % Clock.DAY;
    }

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
}

module Bed {
    const STEP = 5 * 60;
    const EARLIER = 15 * 60;

    function inputs(now, tz) {
        var d = evening(now, tz);
        var dd = Store.day(d);
        var zone = zoneOf(d, dd);
        var fresh = dd != null && dd["sl"] != null && zone == tz && Clock.day(dd["we"], tz) == d && dd["we"] <= now;
        var debt = fresh ? Collect.debt(dd) : null;
        var baseline = fresh ? dd["nb"] : null;
        for (var i = 1; baseline == null && i <= 3; i++) {
            var past = Store.day(d - i);
            if (zoneOf(d - i, past) == tz && past["sl"] != null) { baseline = past["nb"]; }
        }
        var schedule = Source.schedule();
        return {"evening" => d, "tz" => tz, "baseline" => baseline, "fresh" => fresh,
            "next" => fresh && dd["pn"] instanceof Number && dd["pn"] > 0 ? dd["pn"] : null,
            "range" => fresh ? dd["pr"] : null, "debt" => debt,
            "sc" => Store.get("sc"), "schedule" => schedule == null ? null : schedule[1],
            "scheduledBed" => schedule == null ? null : schedule[0]};
    }

    function zoneOf(d, dd) {
        if (dd == null || !(dd["be"] instanceof Number) || !(dd["we"] instanceof Number) || dd["we"] <= 0) { return null; }
        var z = d * Clock.DAY + dd["be"] - dd["we"];
        return z >= -12 * 3600 && z <= 14 * 3600 && z % 60 == 0 ? z : null;
    }

    function fromInputs(input, offsetAt) {
        var d = input["evening"];
        var tz = input["tz"];
        var wake = input["schedule"];
        if (wake == null) { return null; }
        var wz = offsetAt.invoke(wake);
        if (Clock.day(wake, wz) != d + 1) { return null; }
        var scheduled = input["usual"] != true;
        var need = input["next"];
        var debt = input["debt"];
        var baseline = input["baseline"];
        if (need == null) {
            if (baseline == null) { return null; }
            var previous = Store.day(d - 1);
            need = baseline;
            if (debt != null && Collect.debt(previous) != null && zoneOf(d - 1, previous) == tz) {
                need += debt > 30 ? 30 : debt;
            }
        }
        if (need < 240 || need > 720) { return null; }
        var latest = wake - (need * 60 + 0.5).toNumber();
        latest = latest / STEP * STEP;
        var start = null;
        var range = input["range"];
        // On an offset transition use elapsed time from the dated wake only.
        if (range != null && range > 0 && tz == wz) {
            var a = Clock.start(d, tz) + (range / 2048) * 60;
            var b = Clock.start(d, tz) + (range % 2048) * 60;
            if (offsetAt.invoke(a) == tz && offsetAt.invoke(b) == tz && a <= latest) {
                if (b < latest) { latest = b / STEP * STEP; }
                a = (a + STEP - 1) / STEP * STEP;
                if (a < latest) { start = a; }
            }
        }
        var wall = latest + offsetAt.invoke(latest) - d * Clock.DAY;
        if (wall < 16 * 3600 || wall >= Clock.DAY + CUTOFF) { return null; }
        var planned = input["scheduledBed"];
        var reference = planned == null ? null : planned + offsetAt.invoke(planned) - d * Clock.DAY;
        if (reference != null && (reference < 16 * 3600 || reference >= Clock.DAY + CUTOFF)) { reference = null; }
        // Don't prescribe a large jump just to satisfy estimated need.
        if (reference != null && reference - wall > 90 * 60) { return null; }
        var cue = null;
        if (scheduled && input["fresh"] && tz == wz && offsetAt.invoke(latest) == tz &&
            reference != null && reference - wall >= EARLIER) {
            if (debt != null && debt >= 30 && baseline != null && need >= baseline + 15) { cue = "room"; }
            else { cue = start == null ? "earlier" : "window"; }
        }
        return {:bed => latest, :start => start, :wake => wake, :wakeFrom => scheduled ? :schedule : :usual,
            :need => need, :debt => debt, :cue => cue};
    }

    function tonight(now) { return choose(inputs(now, Clock.offset(now))); }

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
            if (zoneOf(d - i, night) != tz || night["lt"] == null || night["lt"] <= 0) { continue; }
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
