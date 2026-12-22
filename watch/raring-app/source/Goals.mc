import Toybox.Lang;

// The weekly goals (design, "Required weekly review" and "Week"): strength
// sessions, Zone 2 minutes and Zone 4-5 minutes, each editable or off. Only
// goals the watch read well enough are scored: a count that could still
// grow from activities it couldn't read is a lower bound, so reaching the
// target holds and falling short is "unscored", never "missed". No sleep
// goal: there is no app-only Sleep Score to count.
(:background)
module Goals {
    const STRENGTH = 0;
    const ZONE2 = 1;
    const ZONE45 = 2;
    const COUNT = 3;
    // [default target, lowest, highest, step]. Functions, not constants: a
    // module's constant arrays are built in the service's small heap as soon
    // as it touches the module.
    function spec(g) { return g == STRENGTH ? [2, 1, 7, 1] : g == ZONE2 ? [150, 30, 600, 15] : [20, 5, 120, 5]; }

    const MET = 0;
    const MISSED = 1;
    const UNSCORED = 2;
    // Below target in a week with a sick day: it waits, and nothing counts against it.
    const PAUSED = 3;

    // [[on, target] per goal], with defaults for what was never set.
    function settings() {
        var s = Store.get("gl");
        var out = [];
        for (var i = 0; i < COUNT; i++) {
            var g = s instanceof Array && s.size() == COUNT && s[i] instanceof Array ? s[i] : null;
            out.add(g == null ? [1, spec(i)[0]] : [g[0], g[1]]);
        }
        return out;
    }

    // [done, covered, unread] for goal `g` over the week starting on day `ws`.
    function progress(g, ws) {
        var done = 0;
        var unread = 0;
        for (var d = ws; d < ws + 7; d++) {
            var dd = Store.day(d);
            var rows = dd == null || !(dd["as"] instanceof Array) ? [] : dd["as"];
            for (var i = 0; i < rows.size(); i++) {
                var r = rows[i];
                if (g == STRENGTH) {
                    if (r[2] == Act.STRENGTH) { done++; }
                    else if (r[2] == Act.UNSURE) { unread++; }
                } else if (r[2] == Act.CARDIO) {
                    var m = r[g == ZONE2 ? 3 : 4];
                    if (m < 0) { unread++; } else { done += m; }
                }
            }
        }
        return [done, unread == 0, unread];
    }

    // The week a review is owed for: the setting confirmed for week `wk`
    // goes stale on the first open in a later week. Null when nothing is
    // owed. With no confirmed week yet this is the first setup.
    function owed(today) {
        var rv = Store.get("rv");
        var ws = Clock.weekStart(today);
        if (!(rv instanceof Dictionary)) { return ws; }
        return rv["wk"] < ws ? ws : null;
    }
}

// Foreground only: the goal names, the review and goal editing.
module Goals {
    function name(g) { return ["Strength", "Zone 2", "Zone 4–5"][g]; }

    function save(s) { Store.put("gl", s); }

    // How a week went: [[goal, done, target, status], ...] for the goals
    // that were on, and how many of the scored ones were met. A goal below
    // target in a week with a sick day is paused, whether or not the watch
    // read it fully, and is not scored.
    function result(ws, set) {
        var rows = [];
        var met = 0;
        var scored = 0;
        // Whether I'm sick was on at any time in the week starting on day `ws`.
        var sick = false;
        for (var d = ws; d < ws + 7 && !sick; d++) {
            var dd = Store.day(d);
            sick = dd != null && dd["sk"] == 1;
        }
        for (var g = 0; g < COUNT; g++) {
            if (set[g][0] != 1) { continue; }
            var p = progress(g, ws);
            var status = p[0] >= set[g][1] ? MET : sick ? PAUSED : p[1] ? MISSED : UNSCORED;
            if (status != UNSCORED && status != PAUSED) { scored++; }
            if (status == MET) { met++; }
            rows.add([g, p[0], set[g][1], status]);
        }
        return [rows, met, scored];
    }

    // One confirmation covers any number of missed weeks: the review shows
    // the last closed week and its keeping starts the current one.
    function confirm(today, set) {
        save(set);
        Store.put("rv", {"wk" => Clock.weekStart(today), "set" => set});
    }

    // The goals the closed week ran under; null on a first setup.
    function closedSettings() {
        var rv = Store.get("rv");
        return rv instanceof Dictionary ? rv["set"] : null;
    }

    // Off sits between the highest and lowest targets in either direction.
    function step(g, set, direction) {
        var out = [];
        for (var i = 0; i < COUNT; i++) { out.add([set[i][0], set[i][1]]); }
        var limits = spec(g);
        if (set[g][0] != 1) {
            out[g] = [1, direction > 0 ? limits[1] : limits[2]];
        } else {
            var target = set[g][1] + direction * limits[3];
            if (target < limits[1] || target > limits[2]) { out[g][0] = 0; }
            else { out[g][1] = target; }
        }
        return out;
    }
}
