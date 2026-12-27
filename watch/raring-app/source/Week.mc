import Toybox.Lang;

// Nested in Plan: a module or class of its own would take room in the background.
module Plan {
    // The Week topic's numbers (design, "Week" and "Weekly scores"): the targets
    // each closed week was run with, and the two weekly scores. Foreground only.
    class Week {
        // [[week's Monday, goal settings], ...].
        static const KEY = "wg";
        // Weeks of targets kept: as far back as the kept days can be scored.
        static const KEPT = 9;
        // Nights a finished week needs for a sleep share.
        static const NIGHTS = 5;

        // Saves the targets of every week that has closed since they were last
        // confirmed. Called before they can change; a week already saved stays.
        static function closeWeeks(today) {
            var rv = Store.get("rv");
            if (!(rv instanceof Dictionary)) { return; }
            var ws = Clock.weekStart(today);
            var oldest = ws - 7 * KEPT;
            var kept = history();
            var out = [];
            for (var i = 0; i < kept.size(); i++) {
                if (kept[i][0] >= oldest) { out.add(kept[i]); }
            }
            var added = false;
            for (var w = rv["wk"] > oldest ? rv["wk"] : oldest; w < ws; w += 7) {
                if (saved(out, w) == null) {
                    out.add([w, rv["set"]]);
                    added = true;
                }
            }
            if (added) { Store.put(KEY, out); }
        }

        // Whether the watch has read a day's activities: the collector leaves
        // covered heart-rate seconds or activity rows. A `c` of 0 only says it
        // opened the day, and a night imported from Garmin alone says nothing
        // about workouts.
        static function recorded(dd) { return dd != null && (dd["as"] instanceof Array || Score.num(dd["c"]) > 0); }

        // How many days of the week starting on `ws` have been read.
        static function recordedDays(ws) {
            var days = 0;
            for (var d = ws; d < ws + 7; d++) {
                if (recorded(Store.day(d))) { days++; }
            }
            return days;
        }

        static function anyRecorded(ws) { return recordedDays(ws) > 0; }

        // Days of the week starting on `ws`, before `today`, that were not read.
        static function missingDays(ws, today) {
            var days = 0;
            for (var d = ws; d < ws + 7 && d < today; d++) {
                if (!recorded(Store.day(d))) { days++; }
            }
            return days;
        }

        static function history() {
            var h = Store.get(KEY);
            return h instanceof Array ? h : [];
        }

        static function saved(list, ws) {
            for (var i = 0; i < list.size(); i++) {
                if (list[i][0] == ws) { return list[i][1]; }
            }
            return null;
        }

        // The targets the closed week starting on `ws` was run with, or null when
        // none were saved. A week closed since the last confirmation ran under it.
        static function targets(ws, thisWeek) {
            if (ws >= thisWeek) { return null; }
            var set = saved(history(), ws);
            if (set != null) { return set; }
            var rv = Store.get("rv");
            return rv instanceof Dictionary && rv["wk"] <= ws ? rv["set"] : null;
        }

        // Sleep need met: [percent, nights counted, minutes counted, minutes
        // needed]. Only nights with both a duration and that night's need count,
        // each up to its need. The percent is null when a finished week has fewer
        // than NIGHTS of them, or the running one has none.
        static function sleep(ws, thisWeek) {
            var nights = 0;
            var got = 0;
            var need = 0;
            for (var d = ws; d < ws + 7; d++) {
                var n = night(Store.day(d));
                if (n == null || n[1] == null || n[0] == null) { continue; }
                nights++;
                got += n[0] < n[1] ? n[0] : n[1];
                need += n[1];
            }
            var pct = nights >= (ws < thisWeek ? NIGHTS : 1) ? got * 100 / need : null;
            return [pct, nights, got, need];
        }

        // [minutes slept, that night's need] as a day keeps them, either null.
        static function night(dd) {
            if (dd == null) { return null; }
            var slept = dd["sl"] instanceof Number && dd["sl"] > 0 ? dd["sl"] : null;
            var need = dd["nd"] instanceof Number && dd["nd"] > 0 ? dd["nd"] : null;
            return [slept, need];
        }

        // Goals met: [why, percent, at least, parts]. `why` is null when the week
        // is scored, else :sick, :now (still running), :unsaved (no targets were
        // saved for it), :off (no goal was on) or :unread (no day of it was read).
        // `at least` marks a short goal with a workout or a day not read. Parts
        // are [goal, done, target, unread] for each goal that was on.
        static function goals(ws, thisWeek) {
            var now = ws >= thisWeek;
            var set = now ? Goals.settings() : targets(ws, thisWeek);
            var parts = [];
            if (set != null) {
                for (var g = 0; g < Goals.COUNT; g++) {
                    if (set[g][0] != 1) { continue; }
                    var p = Goals.progress(g, ws);
                    parts.add([g, p[0], set[g][1], p[2]]);
                }
            }
            var days = recordedDays(ws);
            var why = Goals.sick(ws) || (now && Snap.sick()) ? :sick : now ? :now : set == null ? :unsaved :
                parts.size() == 0 ? :off : days == 0 ? :unread : null;
            if (why != null) { return [why, null, false, parts]; }
            // The average of each goal's share, each at most 1, rounded down once.
            var num = 0;
            var den = 1;
            var atLeast = false;
            for (var i = 0; i < parts.size(); i++) {
                var done = parts[i][1];
                var target = parts[i][2];
                if (done > target) { done = target; }
                if (done < target && (parts[i][3] > 0 || days < 7)) { atLeast = true; }
                num = num * target + done * den;
                den *= target;
            }
            return [null, num * 100 / (den * parts.size()), atLeast, parts];
        }

        // Saved activities in the week starting on `ws` that leave a goal that
        // was on incomplete: a sport unconfirmed, or heart rate not read.
        static function unread(ws, set) {
            var count = 0;
            for (var d = ws; d < ws + 7; d++) {
                var rows = Goals.activities(Store.day(d));
                for (var i = 0; i < rows.size(); i++) {
                    for (var g = 0; g < Goals.COUNT; g++) {
                        if ((set == null || set[g][0] == 1) && Goals.credit(rows[i], g) < 0) {
                            count++;
                            break;
                        }
                    }
                }
            }
            return count;
        }
    }
}
