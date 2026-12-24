import Toybox.Lang;

// Decode observations only. The caller admits the job and merges available
// fields into Store after the complete reply has been checked.
(:background)
module PersonalReadings {
    // A plain-text reply keeps only the members mapped here, as the SDK would decode them.
    function sleepRows(body, first, last) {
        if (body instanceof String) {
            var need = {"baseline" => true, "actual" => true, "calendarDate" => true};
            var next = {"actual" => true, "calendarDate" => true,
                "recommendedBedtimeStartMins" => true, "recommendedBedtimeEndMins" => true};
            body = PersonalJson.read(body, {"calendarDate" => true, "sleepTimeSeconds" => true,
                "sleepWindowConfirmed" => true, "napTimeSeconds" => true,
                "awakeSleepSeconds" => true, "sleepEndTimestampLocal" => true, "sleepStartTimestampLocal" => true,
                "sleepStartTimestampGMT" => true, "sleepEndTimestampGMT" => true, "sleepNeed" => need, "nextSleepNeed" => next,
                "sleepScores" => {"overall" => {"value" => true, "qualifierKey" => true}}});
        }
        return batch(body, first, last, true);
    }

    function hrv(body, first, last) { return batch(field(body, "hrvSummaries"), first, last, false); }

    // A valid empty reply yields an empty map; null rejects the entire reply.
    function batch(rows, first, last, isSleep) {
        if (!(rows instanceof Array) || first > last) { return null; }
        var byDay = {};
        var seen = {};
        for (var i = 0; i < rows.size(); i++) {
            var row = rows[i];
            if (!(row instanceof Dictionary)) { return null; }
            var outer = row["calendarDate"];
            var measured = !isSleep || !(outer == null || "".equals(outer));
            var d = exactDate(measured ? outer : field(row["sleepNeed"], "calendarDate"));
            if (d == null || d < first || d > last) { return null; }
            var prior = seen[d];
            if (prior != null) {
                if (isSleep ? !sameSleep(prior, row, measured) : prior["lastNightAvg"] != row["lastNightAvg"]) { return null; }
                if (isSleep && measured) { reconcileTiming(byDay[Store.dayKey(d)], prior, row); }
                continue;
            }
            seen[d] = row;
            var fields = {};
            if (isSleep) { mapSleep(fields, row, d, measured); }
            else { take(fields, "hv", whole(row["lastNightAvg"])); }
            if (fields.size() != 0) { byDay[Store.dayKey(d)] = fields; }
        }
        return byDay;
    }

    function sameSleep(a, b, measured) {
        var aOuter = a["calendarDate"];
        if (measured != (aOuter != null && !"".equals(aOuter))) { return false; }
        var needA = a["sleepNeed"];
        var needB = b["sleepNeed"];
        var nextA = a["nextSleepNeed"];
        var nextB = b["nextSleepNeed"];
        if (!sameField(needA, needB, "baseline") || !sameField(needA, needB, "calendarDate") ||
                !sameField(nextA, nextB, "actual") || !sameField(nextA, nextB, "calendarDate")) { return false; }
        if (!measured) { return true; }
        var main = mainSleep(a);
        if (main != mainSleep(b)) { return false; }
        if (!main) { return true; }
        var scoreA = field(a["sleepScores"], "overall");
        var scoreB = field(b["sleepScores"], "overall");
        return sameField(a, b, "sleepTimeSeconds") && sameField(a, b, "awakeSleepSeconds") &&
            sameField(a, b, "sleepEndTimestampLocal") && sameField(a, b, "sleepStartTimestampGMT") &&
            sameField(a, b, "sleepEndTimestampGMT") && sameField(needA, needB, "actual") && sameField(scoreA, scoreB, "value") &&
            ("INVALID".equals(field(scoreA, "qualifierKey")) == "INVALID".equals(field(scoreB, "qualifierKey")));
    }

    function reconcileTiming(fields, a, b) {
        if (fields == null || !fields.hasKey("lt")) { return; }
        if (b["sleepWindowConfirmed"] != true) { fields["lt"] = 0; fields["pn"] = 0; fields["pr"] = 0; return; }
        if (!sameField(a, b, "sleepStartTimestampLocal")) { fields["lt"] = 0; }
        var x = a["nextSleepNeed"];
        var y = b["nextSleepNeed"];
        if (!sameField(x, y, "recommendedBedtimeStartMins") || !sameField(x, y, "recommendedBedtimeEndMins")) { fields["pr"] = 0; }
    }

    function sameField(a, b, key) { return field(a, key) == field(b, key); }

    function mainSleep(row) {
        if (row["sleepWindowConfirmed"] == false) { return false; }
        // Garmin's main duration excludes naps. A nap-only entry cannot replace the night.
        return whole(row["napTimeSeconds"]) == null || whole(row["sleepTimeSeconds"]) != null;
    }

    function mapSleep(fields, row, d, measured) {
        measured = measured && mainSleep(row);
        var be = null;
        if (measured) {
            // A night whose end can't be read is left unread, its sleep need included, rather than misread or zeroed.
            var raw = row["sleepEndTimestampLocal"];
            be = Connect.wakeSeconds(raw, d);
            if (raw != null && be == null) {
                Log.line("SLEEP end unreadable " + Clock.iso(d));
                return;
            }
        }
        var nb = null;
        var need = row["sleepNeed"];
        if (need instanceof Dictionary && needDate(need, d, false)) {
            nb = Connect.summaryNeed(need["baseline"]);
            if (measured) { take(fields, "nd", need["actual"] == null ? nb : whole(need["actual"])); }
        }
        take(fields, "nb", nb);
        var next = row["nextSleepNeed"];
        if (next instanceof Dictionary && needDate(next, d, true)) { take(fields, "nx", Connect.summaryNeed(next["actual"])); }
        if (!measured) { return; }

        var needs = fields.size();
        var overall = field(row["sleepScores"], "overall");
        var score = field(overall, "value");
        if ((score instanceof Number || score instanceof Long) && score > 0 && score <= 100 &&
                !"INVALID".equals(field(overall, "qualifierKey"))) { fields["ss"] = score.toNumber(); }
        // Round to whole seconds before converting to the nearest minute.
        var seconds = Connect.inRange(Connect.number(row["sleepTimeSeconds"]), 0, 2147483647 - 30);
        if (seconds != null && seconds > 0) { fields["sl"] = ((seconds.toDouble() + 0.5).toNumber() + 30) / 60; }
        // Seconds, as given by Garmin, in whole minutes; 0 is a night spent without waking.
        var awake = row["awakeSleepSeconds"];
        if (Connect.inRange(Connect.number(awake), 0, Connect.AWAKE_MOST * 60) != null) { fields["ab"] = (awake.toDouble() / 60.0 + 0.5).toNumber(); }
        take(fields, "be", be);
        var ws = utcSeconds(row["sleepStartTimestampGMT"]);
        var we = utcSeconds(row["sleepEndTimestampGMT"]);
        if (ws != null && we != null && ws < we && we - ws <= Clock.DAY) {
            fields["ws"] = ws;
            fields["we"] = we;
        } else if (fields.size() > needs) {
            // A sleep row with readings but no usable window: zero retires the old window, which a merge never removes.
            fields["ws"] = 0;
            fields["we"] = 0;
        }
        // Do not change the older need or night readings used by Recovery.
        if (fields.hasKey("sl")) { timing(fields, row, d, next, be, ws, we); }
    }

    function timing(fields, row, d, next, be, ws, we) {
        var confirmed = row["sleepWindowConfirmed"] == true;
        var start = Connect.wakeSeconds(row["sleepStartTimestampLocal"], d);
        var zone = be == null || we == null ? null : d * Clock.DAY + be - we;
        // An actual local start, not UTC rendered with the current watch zone.
        // Exclude a night that crossed an offset change from timing history.
        fields["lt"] = confirmed && ws != null && zone != null && start != null &&
            start >= -8 * 3600 && start < 4 * 3600 && start < be &&
            d * Clock.DAY + start - ws == zone ? start + 8 * 3600 + 1 : 0;
        var dated = confirmed && next instanceof Dictionary && exactDate(next["calendarDate"]) == d + 1;
        fields["pn"] = dated ? Connect.summaryNeed(next["actual"]) : null;
        if (fields["pn"] == null) { fields["pn"] = 0; }
        fields["pr"] = dated ? Bed.packRange(next["recommendedBedtimeStartMins"], next["recommendedBedtimeEndMins"]) : 0;
    }

    function utcSeconds(raw) {
        if (!(raw instanceof Long || raw instanceof Number) || raw < 1000) { return null; }
        var seconds = raw.toLong() / 1000;
        return seconds <= 2147483647l ? seconds.toNumber() : null;
    }

    function needDate(need, d, next) {
        var raw = need["calendarDate"];
        if (raw == null) { return true; }
        var at = exactDate(raw);
        return at == d || (next && at == d + 1);
    }

    function field(row, key) { return row instanceof Dictionary ? row[key] : null; }

    function take(row, key, value) { if (value != null) { row[key] = value; } }

    function whole(raw) {
        var v = Connect.number(raw);
        if (v == null) { return null; }
        v = v.toDouble();
        var rounded = v + 0.5;
        return v >= 0.5 && rounded < 2147483648.0d ? rounded.toNumber() : null;
    }

    // True when the characters of `c` from `first` up to `last` are all digits.
    function digits(c, first, last) {
        for (var i = first; i < last; i++) {
            if (c[i] < '0' || c[i] > '9') { return false; }
        }
        return true;
    }

    function exactDate(s) {
        if (!(s instanceof String) || s.length() != 10) { return null; }
        var c = s.toCharArray();
        if (c[4] != '-' || c[7] != '-' || !digits(c, 0, 4) || !digits(c, 5, 7) || !digits(c, 8, 10)) { return null; }
        var y = s.substring(0, 4).toNumber();
        var m = s.substring(5, 7).toNumber();
        var d = s.substring(8, 10).toNumber();
        if (y == 0 || m < 1 || m > 12 || d < 1) { return null; }
        var leap = m == 2 && y % 4 == 0 && (y % 100 != 0 || y % 400 == 0);
        // Thirty days, plus one for the odd months up to July and the even ones after; February has 28.
        return d <= (m == 2 ? 28 : 30 + ((m + m / 8) & 1)) + (leap ? 1 : 0) ? Clock.civil(y, m, d) : null;
    }

}

module PersonalFitness {
    function age(body, d) {
        if (body instanceof Array && body.size() == 1) { body = body[0]; }
        if (!(body instanceof Dictionary)) { return null; }
        var at = updated(body["lastUpdated"]);
        var reason = body["invalidReason"];
        if (at == null || at != d || (reason != null && !"".equals(reason))) { return null; }
        var years = Connect.number(body["fitnessAge"]);
        if (years == null) { return null; }
        // Preserve Float multiplication before widening for the range check.
        var scaled = years instanceof Float ? years * 10 : years.toDouble() * 10;
        var tenths = scaled.toDouble() + 0.5;
        return tenths >= 1 && tenths < 2147483648.0d ? tenths.toNumber() : null;
    }

    // A date, or a local timestamp as Garmin sends it ("2026-12-21T08:14:31.0"):
    // a valid time with an optional fraction and no zone. Its date is that day.
    function updated(s) {
        if (!(s instanceof String) || s.length() <= 10) { return PersonalReadings.exactDate(s); }
        var n = s.length();
        var c = s.toCharArray();
        if (n < 19 || c[10] != 'T' || c[13] != ':' || c[16] != ':' || !PersonalReadings.digits(c, 11, 13) ||
                !PersonalReadings.digits(c, 14, 16) || !PersonalReadings.digits(c, 17, 19) ||
                s.substring(11, 13).toNumber() > 23 || s.substring(14, 16).toNumber() > 59 || s.substring(17, 19).toNumber() > 59 ||
                (n > 19 && (c[19] != '.' || n == 20 || !PersonalReadings.digits(c, 20, n)))) { return null; }
        return PersonalReadings.exactDate(s.substring(0, 10));
    }

    // In the sport=RUNNING reply, only the dated generic reading is eligible.
    function running(body, first, last) {
        if (!(body instanceof Array) || first > last) { return null; }
        var latest = null;
        var value = null;
        var seen = {};
        for (var i = 0; i < body.size(); i++) {
            var row = body[i];
            var generic = PersonalReadings.field(row, "generic");
            if (!(generic instanceof Dictionary)) { continue; }
            var d = PersonalReadings.exactDate(generic["calendarDate"]);
            if (d == null || d < first || d > last ||
                    (row.hasKey("calendarDate") && PersonalReadings.exactDate(row["calendarDate"]) != d)) { continue; }
            var raw = generic["vo2MaxValue"];
            var point = PersonalReadings.whole(raw);
            if (point == null) { continue; }
            if (seen.hasKey(d) && seen[d] != raw) { return null; }
            seen[d] = raw;
            if (latest == null || d > latest) { latest = d; value = point; }
        }
        return value;
    }
}
