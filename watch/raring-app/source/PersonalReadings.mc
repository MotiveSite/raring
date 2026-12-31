import Toybox.Lang;

// Decode observations only. The caller admits the job and merges available
// fields into Store after the complete reply has been checked.
(:background)
module PersonalReadings {
    // A plain-text reply keeps only the members mapped here, as the SDK would decode them.
    function sleepValues(body) {
        if (body instanceof String) {
            // A variable, not `true`: a constant dictionary keeps a second copy of every key in the service image.
            var yes = true;
            var need = {"baseline" => yes, "actual" => yes, "calendarDate" => yes};
            var next = {"actual" => yes, "calendarDate" => yes,
                "recommendedBedtimeStartMins" => yes, "recommendedBedtimeEndMins" => yes};
            body = PersonalJson.read(body, {"calendarDate" => yes, "sleepTimeSeconds" => yes,
                "sleepWindowConfirmed" => yes, "napTimeSeconds" => yes,
                "awakeSleepSeconds" => yes, "sleepEndTimestampLocal" => yes, "sleepStartTimestampLocal" => yes,
                "sleepStartTimestampGMT" => yes, "sleepEndTimestampGMT" => yes, "sleepNeed" => need, "nextSleepNeed" => next,
                "sleepScores" => {"overall" => {"value" => yes, "qualifierKey" => yes}}});
        }
        return body;
    }

    function oneNight(body, d, isSleep) {
        var rows = isSleep ? sleepValues(body) : field(body, "hrvSummaries");
        return batch(rows, d, [Clock.iso(d)], isSleep);
    }

    // Check against the same exact dates used in the request. A valid empty
    // reply yields an empty map; null rejects the entire reply.
    function batch(rows, first, dates, isSleep) {
        if (!(rows instanceof Array)) { return null; }
        var seen = new [dates.size()] as Array<Dictionary or Null>;
        var byDay = {};
        for (var i = 0; i < rows.size(); i++) {
            var row = rows[i];
            if (!(row instanceof Dictionary)) { return null; }
            var outer = row["calendarDate"];
            var measured = !isSleep || !(outer == null || "".equals(outer));
            var date = measured ? outer : field(row["sleepNeed"], "calendarDate");
            var at = dates.indexOf(date);
            if (at < 0) { return null; }
            var d = first + at;
            var key = Store.dayKey(d);
            var prior = seen[at];
            if (prior != null) {
                if (isSleep ? !sameSleep(prior, row, measured) : prior["lastNightAvg"] != row["lastNightAvg"]) { return null; }
                if (isSleep && measured) {
                    // Preserve settled readings; a duplicate is not an unambiguous timing record.
                    var stored = byDay[key];
                    if (stored != null && stored["lt"] != null) { clearTiming(stored); }
                }
                continue;
            }
            seen[at] = row;
            var fields = {};
            if (isSleep) { mapSleep(fields, row, d, dates[at], measured); }
            else { take(fields, "hv", whole(row["lastNightAvg"])); }
            if (fields.size() != 0) { byDay[key] = fields; }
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
        if (!sameDatedValue(needA, needB, "baseline") || !sameDatedValue(nextA, nextB, "actual")) { return false; }
        if (!measured) { return true; }
        var main = mainSleep(a);
        if (main != mainSleep(b)) { return false; }
        if (!main) { return true; }
        var scoreA = field(a["sleepScores"], "overall");
        var scoreB = field(b["sleepScores"], "overall");
        return a["sleepTimeSeconds"] == b["sleepTimeSeconds"] && a["awakeSleepSeconds"] == b["awakeSleepSeconds"] &&
            a["sleepEndTimestampLocal"] == b["sleepEndTimestampLocal"] && a["sleepStartTimestampGMT"] == b["sleepStartTimestampGMT"] &&
            a["sleepEndTimestampGMT"] == b["sleepEndTimestampGMT"] && sameField(needA, needB, "actual") && sameField(scoreA, scoreB, "value") &&
            ("INVALID".equals(field(scoreA, "qualifierKey")) == "INVALID".equals(field(scoreB, "qualifierKey")));
    }

    function sameDatedValue(a, b, key) { return sameField(a, b, key) && sameField(a, b, "calendarDate"); }

    function sameField(a, b, key) { return field(a, key) == field(b, key); }

    function mainSleep(row) {
        if (row["sleepWindowConfirmed"] == false) { return false; }
        // Garmin's main duration excludes naps. A nap-only entry cannot replace the night.
        return whole(row["napTimeSeconds"]) == null || whole(row["sleepTimeSeconds"]) != null;
    }

    function mapSleep(fields, row, d, date, measured) {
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
        if (need instanceof Dictionary && (need["calendarDate"] == null || date.equals(need["calendarDate"]))) {
            nb = Connect.summaryNeed(need["baseline"]);
            if (measured) { take(fields, "nd", need["actual"] == null ? nb : whole(need["actual"])); }
        }
        take(fields, "nb", nb);
        var next = row["nextSleepNeed"];
        var nextDate = field(next, "calendarDate");
        var dated = nextDate != null && Clock.iso(d + 1).equals(nextDate);
        if (dated || nextDate == null || date.equals(nextDate)) { take(fields, "nx", Connect.summaryNeed(field(next, "actual"))); }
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
        if (fields.hasKey("sl")) { timing(fields, row, d, dated ? next : null, be, ws, we); }
    }

    function clearTiming(fields) {
        fields["pn"] = 0;
        fields["pr"] = 0;
        fields["lt"] = 0;
    }

    function timing(fields, row, d, next, be, ws, we) {
        clearTiming(fields);
        if (row["sleepWindowConfirmed"] != true) { return; }
        if (next != null) {
            take(fields, "pn", fields["nx"]);
            fields["pr"] = Bed.packRange(next["recommendedBedtimeStartMins"], next["recommendedBedtimeEndMins"]);
        }
        if (ws == null || we == null || be == null) { return; }
        // Compare the event offsets without deriving a start from the watch's current zone.
        var start = Connect.wakeSeconds(row["sleepStartTimestampLocal"], d);
        if (start != null && start >= -8 * 3600 && start < 4 * 3600 && start < be && start - be == ws - we) {
            fields["lt"] = start + 8 * 3600 + 1;
        }
    }

    function utcSeconds(raw) {
        if (!(raw instanceof Long || raw instanceof Number) || raw < 1000 || raw >= 2147483648000l) { return null; }
        return (raw / 1000).toNumber();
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

}

// Nested only to stay out of the global table the service loads, so left unindented.
module PersonalForegroundReads {
module PersonalRanges {
    function dates(first, last) {
        var days = [];
        for (var d = first; d <= last; d++) { days.add(Clock.iso(d)); }
        return days;
    }

    function sleepRows(body, first, last) {
        return first > last ? null : PersonalReadings.batch(PersonalReadings.sleepValues(body), first, dates(first, last), true);
    }

    function hrv(body, first, last) {
        return first > last ? null : PersonalReadings.batch(PersonalReadings.field(body, "hrvSummaries"), first, dates(first, last), false);
    }

    function decimal(c, first, last) {
        var n = 0;
        for (var i = first; i < last; i++) {
            if (c[i] < '0' || c[i] > '9') { return -1; }
            n = n * 10 + c[i].toNumber() - 48;
        }
        return n;
    }

    function exactDate(s) {
        if (!(s instanceof String) || s.length() != 10) { return null; }
        var c = s.toCharArray();
        if (c[4] != '-' || c[7] != '-') { return null; }
        var y = decimal(c, 0, 4);
        var m = decimal(c, 5, 7);
        var d = decimal(c, 8, 10);
        if (y < 1 || m < 1 || m > 12 || d < 1) { return null; }
        var leap = m == 2 && y % 4 == 0 && (y % 100 != 0 || y % 400 == 0);
        // Thirty days, plus one for the odd months up to July and the even ones after; February has 28.
        return d <= (m == 2 ? 28 : 30 + ((m + m / 8) & 1)) + (leap ? 1 : 0) ? Calendar.civil(y, m, d) : null;
    }

}
}

// Nested only to stay out of the global table the service loads, so left unindented.
module PersonalForegroundReads {
module PersonalFitness {
    // [day, tenths] for a reply dated `d` or before, under Garmin's own date.
    function age(body, d) {
        if (body instanceof Array && body.size() == 1) { body = body[0]; }
        if (!(body instanceof Dictionary)) { return null; }
        var at = updated(body["lastUpdated"]);
        var reason = body["invalidReason"];
        if (at == null || at > d || (reason != null && !"".equals(reason))) { return null; }
        var years = Connect.number(body["fitnessAge"]);
        if (years == null) { return null; }
        // Preserve Float multiplication before widening for the range check.
        var scaled = years instanceof Float ? years * 10 : years.toDouble() * 10;
        var tenths = scaled.toDouble() + 0.5;
        return tenths >= 1 && tenths < 2147483648.0d ? [at, tenths.toNumber()] : null;
    }

    // A date, or a local timestamp as Garmin sends it ("2026-12-21T08:14:31.0"):
    // a valid time with an optional fraction and no zone. Its date is that day.
    function updated(s) {
        if (!(s instanceof String) || s.length() <= 10) { return PersonalForegroundReads.PersonalRanges.exactDate(s); }
        var n = s.length();
        var c = s.toCharArray();
        if (n < 19 || c[10] != 'T' || c[13] != ':' || c[16] != ':' || PersonalForegroundReads.PersonalRanges.decimal(c, 11, 13) < 0 ||
                PersonalForegroundReads.PersonalRanges.decimal(c, 14, 16) < 0 || PersonalForegroundReads.PersonalRanges.decimal(c, 17, 19) < 0 ||
                s.substring(11, 13).toNumber() > 23 || s.substring(14, 16).toNumber() > 59 || s.substring(17, 19).toNumber() > 59 ||
                (n > 19 && (c[19] != '.' || n == 20 || PersonalForegroundReads.PersonalRanges.decimal(c, 20, n) < 0))) { return null; }
        return PersonalForegroundReads.PersonalRanges.exactDate(s.substring(0, 10));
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
            var d = PersonalForegroundReads.PersonalRanges.exactDate(generic["calendarDate"]);
            if (d == null || d < first || d > last ||
                    (row.hasKey("calendarDate") && PersonalForegroundReads.PersonalRanges.exactDate(row["calendarDate"]) != d)) { continue; }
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
}
