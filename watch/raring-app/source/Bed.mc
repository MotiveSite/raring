import Toybox.Lang;

(:background)
module Bed {
    // The night between midnight and 04:00 still belongs to the previous evening.
    const CUTOFF = 4 * 3600;

    // Inputs that can change between passes. sc represents changes to the
    // historical wake and awake readings; reading the history can wait for a miss.
    function inputs(now, tz) {
        var d = Clock.day(now - CUTOFF, tz);
        var dd = Store.day(d);
        var baseline = dd == null ? null : dd["nb"];
        for (var i = 1; baseline == null && i < 7; i++) {
            var past = Store.day(d - i);
            if (past != null) { baseline = past["nb"]; }
        }
        var schedule = Source.schedule();
        var wake = schedule == null ? null : schedule[1];
        return {"evening" => d, "tz" => tz, "baseline" => baseline,
            "next" => dd == null ? null : dd["nx"], "debt" => Collect.debt(dd),
            "sc" => Store.get("sc"),
            "schedule" => wake == null ? null : Clock.secondOf(wake, Clock.offset(wake))};
    }

    // Bedtime is elapsed time before wake. Convert the usual local wake using
    // the offset at the upcoming wake, not the offset when a night was recorded.
    function fromInputs(input, offsetAt) {
        var need = input["next"];
        var debt = input["debt"];
        var baseline = input["baseline"];
        if (baseline != null) {
            var own = baseline + (debt == null ? 0 : debt);
            if (need == null || own > need) { need = own; }
        }
        if (need == null) { return null; }

        var tomorrow = input["evening"] + 1;
        var same = [];
        for (var week = 1; week <= 6; week++) {
            var wake = wakeOf(Store.day(tomorrow - week * 7));
            if (wake != null) { same.add(wake); }
        }
        var group = [];
        var awake = [];
        var weekend = Clock.weekday(tomorrow) >= 5;
        for (var i = 1; i <= 14; i++) {
            var d = tomorrow - i;
            var dd = Store.day(d);
            if (dd == null) { continue; }
            if (dd["ab"] != null) { awake.add(dd["ab"]); }
            if (same.size() < 3 && (Clock.weekday(d) >= 5) == weekend) {
                var wake = wakeOf(dd);
                if (wake != null) { group.add(wake); }
            }
        }
        var usual = same.size() >= 3 ? Stats.median(same) : group.size() >= 3 ? Stats.median(group) : null;
        var wakeSec = usual == null ? input["schedule"] : (usual + 0.5).toNumber();
        if (wakeSec == null) { return null; }
        var wall = Clock.start(tomorrow, 0) + wakeSec;
        var wake = wall - offsetAt.invoke(wall - input["tz"]);
        var awakeMin = awake.size() < 3 ? 0 : Stats.median(awake);
        return {:bed => wake - ((need + awakeMin) * 60 + 0.5).toNumber(),
            :wake => wake, :wakeFrom => usual == null ? :schedule : :usual,
            :need => need, :debt => debt, :awake => awakeMin};
    }

    // A Garmin entry can date the night differently from where it ended.
    // Use its time of day, never its original calendar day.
    function wakeOf(dd) {
        var s = dd == null ? null : dd["be"];
        return s == null ? null : (s % Clock.DAY + Clock.DAY) % Clock.DAY;
    }
}

// Foreground only.
module Bed {
    function tonight(now) { return fromInputs(inputs(now, Clock.offset(now)), new Lang.Method(Clock, :offset)); }
}
