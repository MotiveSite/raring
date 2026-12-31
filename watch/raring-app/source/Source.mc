import Toybox.Activity;
import Toybox.ActivityMonitor;
import Toybox.Lang;
import Toybox.SensorHistory;
import Toybox.System;
import Toybox.Time;
import Toybox.UserProfile;

// Every read the app makes of the watch, in one place, each returning null
// when the watch doesn't expose it. A read that fails is as unavailable as one that
// isn't there. Nothing here guesses: a value is either what Garmin supplied or null.
(:background)
module Source {
    // The newest saved activities kept, as [sport, start, seconds].
    const ACTIVITY_ROWS = 16;
    // The most rows of the history one read walks; a watch holds ~200.
    const WALK_MAX = 400;
    // Seconds from the Unix epoch to Garmin's FIT epoch, 1989-12-31.
    const FIT_EPOCH = 631065600;

    // Heart-rate samples from `from` to now, oldest first; null without the API.
    // A test sets this to a Method(from, now) returning an iterator.
    var feed = null;
    // The native ActivityMonitor.History array, replaced by fixtures in tests.
    var dailyFeed = null;
    // A test's sleep schedule, [bed, wake].
    var scheduleFeed = null;
    // A test's Method() returning the activity iterator (or null).
    var activityFeed = null;
    // A test's step count for today.
    var stepsFeed = null;

    function hr(from, now) {
        if (feed != null) { return feed.invoke(from, now); }
        try {
            if (!(Toybox has :SensorHistory) || !(SensorHistory has :getHeartRateHistory)) { return null; }
            return SensorHistory.getHeartRateHistory({:period => new Time.Duration(now - from > 60 ? now - from : 60), :order => SensorHistory.ORDER_OLDEST_FIRST});
        } catch (e instanceof Lang.Exception) {
            return null;
        }
    }

    function activities(now) { return activitySlice(now, [null, [], 0, 0, 0, null], WALK_MAX); }

    // Walk state: [iterator, newest rows oldest first, walked, nulls, direction flags, previous start].
    // The service reads in one pass. The foreground yields even after opening
    // the native iterator. False means more to read; null means unavailable.
    function activitySlice(now, walk, limit) {
        try {
            var it = walk[0];
            if (it == null) {
                if (activityFeed != null) {
                    it = activityFeed.invoke();
                } else {
                    if (!(UserProfile has :getUserActivityHistory)) {
                        note(now, "api=none");
                        return null;
                    }
                    it = UserProfile.getUserActivityHistory();
                }
                if (it == null) {
                    note(now, "iterator=null");
                    return null;
                }
                if (limit < WALK_MAX) { walk[0] = it; return false; }
            }
            var rows = walk[1];
            var walked = walk[2];
            var nulls = walk[3];
            var directions = walk[4];
            var prev = walk[5];
            var stop = walked + limit;
            if (stop > WALK_MAX) { stop = WALK_MAX; }
            while (walked < stop) {
                var a = it.next();
                if (a == null) { break; }
                walked++;
                var sport = a.type;
                var begun = a.startTime;
                var length = a.duration;
                if (begun == null || length == null || sport == null) {
                    nulls++;
                    continue;
                }
                var start = begun.value();
                if (now - start > FIT_EPOCH / 2) { start = unixStart(start, now); }
                if (prev != null && start != prev) { directions = directions | (start > prev ? 1 : 2); }
                prev = start;
                // Garmin does not promise an order. Kept sorted, a long history listed oldest first or newest first
                // costs one comparison a row; searching the rows for the oldest each time trips the watchdog.
                var n = rows.size();
                if (n == ACTIVITY_ROWS && start <= rows[0][1]) { continue; }
                var j = n;
                while (j > 0 && rows[j - 1][1] > start) { j--; }
                var row = [sport, start, length.value()];
                if (j == n) {
                    rows.add(row);
                } else {
                    var newer = rows.slice(j, null);
                    rows = rows.slice(0, j);
                    rows.add(row);
                    rows.addAll(newer);
                }
                if (n == ACTIVITY_ROWS) { rows = rows.slice(1, null); }
            }
            if (walked == stop && stop < WALK_MAX) {
                walk[1] = rows;
                walk[2] = walked;
                walk[3] = nulls;
                walk[4] = directions;
                walk[5] = prev;
                return false;
            }
            rows = rows.reverse();
            var order = ["-", "oldest-first", "newest-first", "mixed"][directions];
            var n = rows.size();
            note(now, "rows=" + walked + " kept=" + n + " newest=" + (n == 0 ? "-" : describe(rows[0])) +
                " oldest=" + (n == 0 ? "-" : describe(rows[n - 1])) + " nulls=" + nulls + " order=" + order +
                (walked == WALK_MAX ? " cap=" + WALK_MAX : ""));
            return rows;
        } catch (e instanceof Lang.Exception) {
            note(now, "error=exception");
            if (limit < WALK_MAX) { throw e; }
            return null;
        }
    }

    // [sport, start, seconds] as "start,sport,seconds", the order the log line shows.
    function describe(row) { return row[1] + "," + row[0] + "," + row[2]; }

    // Foreground and background share the last logged summary and its time.
    function note(now, summary) {
        if (Log.off) { return; }
        var last = Store.get("actsrc");
        if (last != null && (summary.equals(last[1]) || (now >= last[0] && now - last[0] < 3600))) { return; }
        Log.line("ACTSRC " + summary);
        Store.put("actsrc", [now, summary]);
    }

    // UserActivity.startTime counts from the FIT epoch, 20 years early, on
    // firmware with Garmin's "Wrong Time Stamp with UserActivity startTime" bug;
    // a start that old is moved to the Unix epoch, unless that puts it ahead of now.
    function unixStart(start, now) {
        return now - start > FIT_EPOCH / 2 && start + FIT_EPOCH <= now ? start + FIT_EPOCH : start;
    }

    // The five zone thresholds for a sport, else the generic ones.
    function zones(sport) {
        try {
            if (UserProfile has :getHeartRateZones2) {
                var z = UserProfile.getHeartRateZones2(sport);
                if (z instanceof Array && z.size() >= 6) { return z; }
            }
            var g = UserProfile.getHeartRateZones(UserProfile.HR_ZONE_SPORT_GENERIC);
            return g instanceof Array && g.size() >= 6 ? g : null;
        } catch (e instanceof Lang.Exception) {
            return null;
        }
    }

    // Garmin's own rolling average resting heart rate: an estimate of the
    // usual, never a reading of any night.
    function usualRestingHr() {
        try { return UserProfile.getProfile().averageRestingHeartRate; } catch (e instanceof Lang.Exception) { return null; }
    }

    // The highest zone threshold the profile holds.
    function maxHr() {
        var z = zones(Activity.SPORT_GENERIC);
        return z == null ? null : z[5];
    }

    function steps() {
        if (stepsFeed != null) { return stepsFeed; }
        try { return ActivityMonitor.getInfo().steps; } catch (e instanceof Lang.Exception) { return null; }
    }

    function dailyTotals() {
        if (dailyFeed != null) { return dailyFeed.invoke(); }
        try {
            if (ActivityMonitor has :getHistory) { return ActivityMonitor.getHistory(); }
        } catch (e instanceof Lang.Exception) {
            return null;
        }
        return null;
    }

    // Garmin's running VO2 max estimate, a profile value read now.
    function vo2() {
        try { return UserProfile.getProfile().vo2maxRunning; } catch (e instanceof Lang.Exception) { return null; }
    }

    // The sleep schedule the person set: [next bedtime, next wake] as UTC
    // seconds, either null. A schedule, not a record of sleep.
    function schedule() {
        if (scheduleFeed != null) { return scheduleFeed; }
        try {
            var p = UserProfile.getProfile();
            // The day-specific schedule is available from Connect IQ 6.
            if (!(p has :upcomingSleepTime)) { return null; }
            var bed = p.upcomingSleepTime;
            var wake = p.upcomingWakeTime;
            return [bed == null ? null : bed.value(), wake == null ? null : wake.value()];
        } catch (e instanceof Lang.Exception) {
            return null;
        }
    }
}
