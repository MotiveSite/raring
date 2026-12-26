import Toybox.Lang;

// The weekly goals (design, "Required weekly review" and "Week"): strength
// sessions, Zone 2 minutes and Zone 4-5 minutes, each editable or off. Only
// goals the watch read well enough are scored: a count that could still
// grow from activities it couldn't read is a lower bound, so reaching the
// target holds and falling short is "unscored", never "missed". No sleep
// goal: there is no app-only Sleep Score to count.
module Goals {
    const STRENGTH = 0;
    const ZONE2 = 1;
    const ZONE45 = 2;
    const COUNT = 3;
    // [default target, lowest, highest, step].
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

    // What one activity row adds to goal `g`: sessions or minutes, or -1 when
    // it may add something the watch couldn't read.
    function credit(r, g) {
        if (g == STRENGTH) { return r[2] == Act.STRENGTH ? 1 : r[2] == Act.UNSURE ? -1 : 0; }
        if (r[2] != Act.CARDIO) { return 0; }
        var m = r[g == ZONE2 ? 3 : 4];
        return m < 0 ? -1 : m;
    }

    // The activity rows a day keeps.
    function activities(dd) { return dd == null || !(dd["as"] instanceof Array) ? [] : dd["as"]; }

    // [done, covered, unread] for goal `g` over the week starting on day `ws`.
    function progress(g, ws) {
        var done = 0;
        var unread = 0;
        for (var d = ws; d < ws + 7; d++) {
            var rows = activities(Store.day(d));
            for (var i = 0; i < rows.size(); i++) {
                var c = credit(rows[i], g);
                if (c < 0) { unread++; } else { done += c; }
            }
        }
        return [done, unread == 0, unread];
    }

    // Whether I'm sick was on at any time in the week starting on day `ws`.
    function sick(ws) {
        for (var d = ws; d < ws + 7; d++) {
            var dd = Store.day(d);
            if (dd != null && dd["sk"] == 1) { return true; }
        }
        return false;
    }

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
        var ill = sick(ws);
        for (var g = 0; g < COUNT; g++) {
            if (set[g][0] != 1) { continue; }
            var p = progress(g, ws);
            var status = p[0] >= set[g][1] ? MET : ill ? PAUSED : p[1] ? MISSED : UNSCORED;
            if (status != UNSCORED && status != PAUSED) { scored++; }
            if (status == MET) { met++; }
            rows.add([g, p[0], set[g][1], status]);
        }
        return [rows, met, scored];
    }

    // One confirmation covers any number of missed weeks: the review shows
    // the last closed week and its keeping starts the current one.
    function confirm(today, set) {
        Plan.Week.closeWeeks(today);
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
