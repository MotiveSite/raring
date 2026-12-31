import Toybox.Lang;
import Toybox.Math;
import Toybox.System;

// Top-level foreground scopes also cost space in the service image.
module Weight {
    const HISTORY_KEY = "weightHistory";
    const DAYS = 100;
    const CHUNK = 14;

    function load(revision) {
        var saved = Store.get(HISTORY_KEY);
        if (revision != null && saved instanceof Dictionary && saved["revision"] == revision &&
                saved["days"] instanceof Dictionary) { return saved; }
        return {"revision" => revision, "days" => {}};
    }

    // Garmin's reply for the recent dates, read beside the night's.
    function take(revision, at, body) {
        asked(revision, at);
        var today = PersonalReads.today(at);
        var rows = decode(body, today - CHUNK, today);
        if (rows == null) { failed(revision); return; }
        observe(save(revision, today, today - CHUNK, rows, at), at);
    }

    // The day the closed app read. It fills that date only, not the record of what has been checked,
    // so the open app still reads the recent dates for late corrections.
    function collect() {
        var seen = Store.get("weightSeen");
        if (seen == null) { return; }
        var revision = Weight.revision();
        // [revision, asked at, reply, date asked for]
        if (seen instanceof Array && seen.size() == 4 && seen[0] == revision &&
                seen[1] instanceof Number && seen[3] instanceof Number) {
            var saved = load(revision);
            var checked = saved["checked"];
            var day = seen[3];
            var today = PersonalReads.today(Connect.stamp());
            var rows = decode(seen[2], day, day);
            if (rows != null && day <= today && day >= today - CHUNK && (checked == null || checked < seen[1])) {
                saved["days"][day.toString()] = rows[0];
                Store.put(HISTORY_KEY, saved);
            }
        }
        // Dropped last: a run cut short takes it in again.
        Store.drop("weightSeen");
    }

    // Whether any date of the window has not been read.
    function unread(saved, today) { return next(saved, today, DAYS - 10) != null; }

    // Garmin didn't answer for these dates: ask again after AGAIN.
    function gaveUp(revision, recent, now) {
        if (recent) {
            asked(revision, now);
            failed(revision);
            return;
        }
        var saved = load(revision);
        saved["back"] = now;
        Store.put(HISTORY_KEY, saved);
    }

    function revision() {
        var record = PersonalReads.record();
        return record == null ? null : record["revision"];
    }

    // Keys present with an empty array were checked and had no reading. A
    // missing key is unread, including when a reply couldn't be trusted.
    function decode(body, first, last) {
        var summaries = PersonalReadings.field(body, "dailyWeightSummaries");
        if (!(summaries instanceof Array)) { return null; }
        var rows = (new [last - first + 1]) as Array<Array or Null>;
        var timestamps = (new [rows.size()]) as Array<Long or Null>;
        for (var i = 0; i < summaries.size(); i++) {
            var day = summaries[i];
            if (!(day instanceof Dictionary)) { return null; }
            var d = PersonalForegroundReads.PersonalRanges.exactDate(day["summaryDate"]);
            if (d == null || d < first || d > last) { return null; }
            var latest = day["latestWeight"];
            var at = d - first;
            if (latest == null && day["numOfWeightEntries"] == 0) {
                if (rows[at] != null && rows[at].size() != 0) { return null; }
                rows[at] = [];
                continue;
            }
            if (!(latest instanceof Dictionary) || day["numOfWeightEntries"] == 0 ||
                (latest.hasKey("calendarDate") && PersonalForegroundReads.PersonalRanges.exactDate(latest["calendarDate"]) != d)) { return null; }
            // Garmin's specification says kilograms, but its replies carry grams.
            // Nobody weighs 1000 kg or 1 kg, so the size tells the two apart.
            var mass = Connect.number(latest["weight"]);
            if (mass == null || !(mass >= 0.01 && mass <= 1000000)) { return null; }
            var grams = Math.round(mass > 1000 ? mass : mass * 1000).toNumber();
            var fat = Connect.number(latest["bodyFat"]);
            fat = fat != null && fat >= 0.05 && fat <= 100 ? Math.round(fat * 10).toNumber() : null;
            var stamp = timestamp(latest["timestampGMT"]);
            var prior = rows[at];
            if (prior != null) {
                if (prior.size() == 0) { return null; }
                var old = timestamps[at];
                if (prior[0] == grams && prior[1] == fat) {
                    if (stamp != null && (old == null || stamp > old)) { timestamps[at] = stamp; }
                    continue;
                }
                if (stamp == null || old == null || stamp == old) { return null; }
                if (stamp < old) { continue; }
            }
            rows[at] = [grams, fat];
            timestamps[at] = stamp;
        }
        for (var i = 0; i < rows.size(); i++) {
            if (rows[i] == null) { rows[i] = []; }
        }
        return rows;
    }

    function timestamp(raw) {
        // Float cannot distinguish measurements in contemporary epoch milliseconds.
        if (!(raw instanceof Long || raw instanceof Double || raw instanceof Number)) { return null; }
        var n = raw.toDouble();
        return n > 0 && n < 9007199254740992.0d && n == raw.toLong() ? raw.toLong() : null;
    }

    function save(revision, today, first, rows, now) {
        var saved = load(revision);
        var days = saved["days"];
        var keys = days.keys();
        for (var i = 0; i < keys.size(); i++) {
            var key = keys[i];
            var d = storedDay(key);
            if (d == null || d <= today - DAYS || d > today) { days.remove(key); }
        }
        for (var i = 0; i < rows.size(); i++) { days[(first + i).toString()] = rows[i]; }
        saved.remove("why");
        if (first + rows.size() - 1 == today) {
            saved["checked"] = now;
            saved["first"] = first;
            saved["through"] = today;
            saved["failed"] = false;
        }
        Store.put(HISTORY_KEY, saved);
        return saved;
    }

    // When the recent dates were last asked for, null if that ask gave way.
    function asked(revision, at) {
        var saved = load(revision);
        saved["tried"] = at;
        Store.put(HISTORY_KEY, saved);
    }

    function failed(revision) {
        var saved = load(revision);
        saved["failed"] = true;
        Store.put(HISTORY_KEY, saved);
    }

    function staleText(saved) {
        return saved["failed"] == true ? "Couldn't check Garmin" :
            saved["checked"] instanceof Number ? "Not checked today" : "Not checked yet";
    }

    function fresh(saved, now) {
        var stamp = saved["checked"];
        var first = saved["first"];
        var through = saved["through"];
        return saved["failed"] == false && stamp instanceof Number && stamp <= now && now - stamp < Clock.DAY &&
            through == PersonalReads.today(now) && PersonalReads.today(stamp) == through &&
            first instanceof Number && first <= through && first > through - DAYS;
    }

    function storedDay(key) {
        if (!(key instanceof String)) { return null; }
        var day = key.toNumber();
        return day != null && key.equals(day.toString()) ? day : null;
    }

    function row(saved, day) {
        var reading = saved["days"][day.toString()];
        if (!(reading instanceof Array)) { return null; }
        if (reading.size() == 0) { return reading; }
        if (reading.size() != 2 || !(reading[0] instanceof Number) || reading[0] < 10 || reading[0] > 1000000) { return null; }
        var fat = reading[1];
        return fat == null || (fat instanceof Number && fat >= 1 && fat <= 1000) ? reading : null;
    }

    function latest(saved, today) {
        var days = saved["days"];
        var keys = days.keys();
        var newest = null;
        for (var i = 0; i < keys.size(); i++) {
            var key = keys[i];
            var day = storedDay(key);
            if (day == null || day > today || day <= today - DAYS || (newest != null && day <= newest)) { continue; }
            var reading = row(saved, day);
            if (reading != null && reading.size() > 0) { newest = day; }
        }
        return newest;
    }

    function next(saved, today, span) {
        var first = today - span - 9;
        var end = today;
        while (end >= first && row(saved, end) != null) { end--; }
        if (end < first) { return null; }
        var start = end;
        while (start > first && end - start + 1 < CHUNK && row(saved, start - 1) == null) { start--; }
        return [start, end];
    }

    const WEIGHT = 0;
    const FAT = 1;

    function actual(saved, day, metric) {
        var row = Weight.row(saved, day);
        return row == null || row.size() == 0 ? null : row[metric];
    }

    // Scale grams and body-fat tenths stay separate through smoothing.
    // Clip a reading only in the estimate, not on the plot or in the cache.
    // values holds a reading or null per day; the window ends at index `at`,
    // and weights[age] is a reading's share at that age.
    function point(values, at, day, metric, weights) {
        var value = values[at];
        var raw = values.slice(at - 9, at + 1);
        raw.removeAll(null);
        var n = raw.size();
        var oldest = 9;
        while (oldest > 0 && values[at - oldest] == null) { oldest--; }
        if (n < 3 || oldest < 4) { return [day, value, null, false]; }
        var mid = Stats.median(raw);
        var cap = metric == WEIGHT ? 1000 : 10;
        var lo = mid - cap;
        var hi = mid + cap;
        var total = 0.0;
        var shares = 0.0;
        for (var i = 0; i <= oldest; i++) {
            var x = values[at - i];
            if (x == null) { continue; }
            var w = weights[i];
            total += w * (x < lo ? lo : x > hi ? hi : x);
            shares += w;
        }
        return [day, value, total / shares, n >= 5 && oldest >= 6];
    }

    // Each day is looked up once: a lookup per window trips the watchdog on a
    // full history of daily readings. A window with an unread day has no estimate.
    function series(saved, today, metric) {
        var first = today - Weight.DAYS - 8;
        var values = new [Weight.DAYS + 9];
        var weights = new [10];
        for (var i = 0; i < 10; i++) { weights[i] = Math.pow(0.85, i); }
        var unread = -1;
        var points = [];
        for (var i = 0; i < values.size(); i++) {
            var row = Weight.row(saved, first + i);
            if (row == null) { unread = i; continue; }
            if (row.size() == 0 || row[metric] == null) { continue; }
            values[i] = row[metric];
            if (i < 9) { continue; }
            points.add(i - unread < 10 ? [first + i, values[i], null, false] : point(values, i, first + i, metric, weights));
        }
        return points;
    }

    // Compare to a supported point at or just before the requested date.
    // Don't bridge a week-long gap, or substitute raw readings for estimates.
    function change(saved, points, now, span) {
        var n = points.size();
        if (n == 0) { return null; }
        var last = points[n - 1];
        if (!last[3] || now - last[0] > 3) { return null; }
        var goal = last[0] - span;
        for (var i = n - 2; i >= 0; i--) {
            var p = points[i];
            if (points[i + 1][0] - p[0] > 7 || p[0] < goal - 2) { return null; }
            if (p[0] <= goal && p[3]) {
                for (var d = p[0]; d < last[0]; d++) {
                    if (Weight.row(saved, d) == null) { return null; }
                }
                return [last[2] - p[2], last[0] - p[0]];
            }
        }
        return null;
    }

    const UNIT_KEY = "weightUnits";

    function unitSetting() {
        var unit = Store.get(UNIT_KEY);
        return "kg".equals(unit) || "lb".equals(unit) ? unit : null;
    }

    function setUnit(unit) {
        if ("kg".equals(unit) || "lb".equals(unit)) { Store.put(UNIT_KEY, unit); }
        else { Store.drop(UNIT_KEY); }
    }

    function pounds() {
        var unit = unitSetting();
        return "lb".equals(unit) || (unit == null && System.getDeviceSettings().weightUnits == System.UNIT_STATUTE);
    }

    function units(metric, pounds, change) {
        return metric == WEIGHT ? (pounds ? "lb" : "kg") : change ? "pp" : "%";
    }

    function display(n, metric, pounds) {
        return n / (metric == WEIGHT ? (pounds ? 453.59237 : 1000.0) : 10.0);
    }

    function fmt(n, metric, pounds, signed) {
        var scaled = display(n, metric, pounds);
        var rounded = Math.round(scaled.abs() * 10).toNumber();
        var sign = rounded == 0 ? "" : scaled < 0 ? "-" : signed ? "+" : "";
        return sign + (rounded / 10) + "." + (rounded % 10);
    }

    const COOLDOWN = 7 * Clock.DAY;
    const CONFIRM_FOR = 120;
    const NUDGE_KEY = "weightNudge";
    // These positions are persisted; append new steps rather than reordering them.
    const NUDGE_STEPS = [:ready, :shown, :shownAgain, :snooze, :dismiss];

    function validInterval(days) { return days instanceof Number && (days == 4 || days == 7 || days == 14); }

    function interval() {
        var days = Store.get("weightReminder");
        return validInterval(days) ? days : 0;
    }

    function settings(days) {
        Store.put("weightReminder", validInterval(days) ? days : 0);
    }

    function state() {
        var saved = Store.get(NUDGE_KEY);
        if (!(saved instanceof Array) || saved.size() != 3) { return [:ready, null]; }
        var step = saved[0];
        var at = saved[1];
        var revision = saved[2];
        if (!(step instanceof Number) || step < 0 || step >= NUDGE_STEPS.size() ||
                (at != null && (!(at instanceof Number) || at < 0)) || !(revision instanceof Number)) { return [:ready, null]; }
        return [revision == Weight.revision() ? NUDGE_STEPS[step] : :ready, at];
    }

    function mark(step, at) { Store.put(NUDGE_KEY, [NUDGE_STEPS.indexOf(step), at, Weight.revision()]); }

    function observe(saved, now) {
        var n = interval();
        if (n == 0 || !Weight.fresh(saved, now)) { return; }
        var today = PersonalReads.today(now);
        var latest = Weight.latest(saved, today);
        if (latest != null && latest > today - n) {
            var s = state();
            if (s[0] != :ready) { mark(:ready, s[1]); }
        }
    }

    function ready(now) {
        var s = state();
        return s[1] == null || now - s[1] >= COOLDOWN;
    }

    function checked(saved, now, n) {
        if (n == 0 || Connect.backedOff(now) || !Weight.fresh(saved, now) || now - saved["checked"] >= CONFIRM_FOR) { return null; }
        var today = PersonalReads.today(now);
        var first = today - n + 1;
        if (saved["first"] > first) { return null; }
        for (var d = first; d <= today; d++) {
            if (Weight.row(saved, d) == null) { return null; }
        }
        return first;
    }

    function cue(saved, now, n) {
        var first = checked(saved, now, n);
        if (first == null || !ready(now)) { return null; }
        var today = PersonalReads.today(now);
        var last = Weight.latest(saved, today);
        if (last == null || last >= first) { return null; }
        // Only give a last date if this reply covered it. Otherwise give the
        // dates Garmin actually checked, not a gap inferred from old cache.
        return [last >= saved["first"] ? last : null, state()[0] != :snooze, saved["checked"], first, today];
    }

    function show(saved, now) {
        var reminder = cue(saved, now, interval());
        if (reminder != null) { mark(reminder[1] ? :shown : :shownAgain, now); }
        return reminder;
    }

    // A stale cache can offer a check, but cannot offer a confirmed check-in.
    function dashboard(now) {
        var n = interval();
        if (n == 0 || Connect.backedOff(now)) { return null; }
        var revision = Weight.revision();
        if (revision == null || Store.get(PersonalReads.STOPPED) == revision || !ready(now)) { return null; }
        var saved = Weight.load(revision);
        var today = PersonalReads.today(now);
        var last = Weight.latest(saved, today);
        if (last != null && today - last < n) { return null; }
        return cue(saved, now, n) == null ? :check : :checkIn;
    }

    function finish(action, now) {
        var s = state();
        if (action == :snooze) {
            if (s[0] == :shown) { mark(:snooze, now); }
        } else if (s[0] != :ready) {
            mark(:dismiss, now);
        }
    }
}
