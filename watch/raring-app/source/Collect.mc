import Toybox.Activity;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;

// Keeps the day summaries (RAR-93). The temporal event, the completion of a
// saved activity and every open of the app call run(): it reads the heart
// rate the watch kept since the last read (history lasts hours, not days),
// credits steps, reads newly saved activities and records Garmin's VO2 max
// once a month. It runs under the same rules wherever it is called and a
// repeated call over the same history changes nothing, because each pass
// starts where the last ended and an activity is kept once, by its start.
//
// A day's summary (Store.day), by short key:
//   t weighted minutes (Float)       c seconds a heart-rate reading covered
//   s steps seen                     lf lifting points
//   est weighted minutes estimated from Garmin's daily totals
//   aw weighted minutes in saved activities   am activity minutes
//   hm minutes at 70% of reserve or more      sd strength minutes
//   as activity rows (Act), each with its own weighted minutes
//   pa unread-activity count is derived
//   rh hv sl nd ss: last night's resting heart rate, HRV, minutes slept,
//   sleep need and Sleep Score, where a source supplied them (resting heart
//   rate is Raring's overnight estimate, from the ring of heart-rate bins in
//   Storage keys hb and hz; see Overnight);
//   nb nx be ab: Garmin's baseline need and its need for the coming night
//   (minutes), when sleep ended (local seconds of the day) and the minutes spent
//   awake in bed, from Garmin's sleep summaries;
//   ws we: start and end of Garmin's sleep window, in UTC epoch seconds;
//   sdb: sleep debt, measured against nb;
//   rc, rr: Recovery and its raw score; tg: [low, high, provisional, sick] of the
//   aim (stored before sick existed it has three);
//   sk: 1 when I'm sick was on at any time that day;
//   mu, eu: the morning and the evening update were shown.
(:background)
module Collect {
    // The heart-rate history reaches back a few hours at most.
    const LOOKBACK = 21600;
    // Samples one pass reads, so one call stays inside the watchdog.
    const SAMPLES = 360;
    const ACTIVITY_SAMPLES = 720;
    const ACTIVITIES_PER_RUN = 2;
    // Seconds of heart rate past which a pass with other work leaves today's night and summary to the next one.
    const LONG_READ = 3600;
    // The history counts back from its own clock, which has moved on since `now` was read.
    const CLOCK_SLACK = 5;
    // Older saved activities are not read on first run.
    const ACTIVITY_AGE = 14 * 86400;
    // Weighted minutes per 1000 steps heart rate didn't see (numbers, "Exertion" 4).
    const STEP_CREDIT = 0.4;
    const RECEIPTS = 16;
    // The local day whose foreground records have not been settled yet.
    const OWED_NIGHT = "collectNight";

    // One pass. True when it reached `now`; false means call again.
    function run(now) {
        var tz = Clock.offset(now);
        var day = Clock.day(now, tz);
        var owed = Store.get(OWED_NIGHT);
        var owing = owed != null && owed != day;
        if (owing) { night(owed); }
        var read = measure(now, tz);
        var worked = ingest(Source.activities(now), now, tz);
        vo2(now, day);
        if (Store.get("sk") == 1) { markSick(day); }
        // Heart rate expires, so a catch-up reads it and the workouts at once. With a workout to tally
        // or an owed night as well, today's night and summary wait a pass to stay inside the watchdog.
        if (read[3] <= LONG_READ || (worked == 0 && !owing)) {
            night(day);
            Snap.refresh(now, false);
        }
        return read[1];
    }

    // Returns what `beats` read.
    function measure(now, tz) {
        // "at": counted up to here. "by": when the newest reading counted was taken.
        var cs = Store.get("cs");
        if (!(cs instanceof Dictionary)) { cs = {}; }
        var at = cs["at"] instanceof Number ? cs["at"] : null;
        var floor = now - LOOKBACK;
        var from = at == null || at < floor ? floor : at;
        var rest = Source.usualRestingHr();
        var max = Source.maxHr();
        var hour = (now / 3600).toString();
        if (Log.changed("run", hour)) { Log.line("RUN at=" + now + " tz=" + tz + " build=" + BUILD_ID); }
        if (at != null && at < floor) { Log.line("GAP hr " + (floor - at) + "s older than the watch keeps"); }
        if (Log.changed("rest", "" + rest)) { Log.obs("rest_hr_usual", rest, rest == null ? "na" : "est", "profile.averageRestingHeartRate", now, null); }
        if (Log.changed("max", "" + max)) { Log.obs("max_hr", max, max == null ? "na" : "est", "profile.heartRateZones", now, null); }

        var read = beats(now, tz, from, rest, max, hour, cs);
        var cursor = read[0];
        var done = read[1];
        if (at == null) { seedEffort(Clock.day(now, tz), Source.dailyTotals()); }
        cs["at"] = cursor;
        Store.put("cs", cs);
        if (done) { stepCredit(now, tz, read[2], read[3]); }
        return read;
    }

    // Reads the heart rate from `from` toward `now`, a day at a time, into the
    // day summaries: [where it reached, whether that was `now`, minutes under
    // 30% of reserve, seconds covered]. Its working objects end with the call,
    // so they don't sit under what the pass keeps afterwards.
    function beats(now, tz, from, rest, max, hour, cs) {
        var cursor = from;
        var done = true;
        var low = 0;
        var cover = 0;
        // Without a resting and a maximum heart rate nothing can be weighed yet: keep the
        // night's readings for the overnight estimate and leave the time to a later pass.
        var weigh = rest != null && max != null;
        Overnight.open();
        while (cursor < now) {
            var d = Clock.day(cursor, tz);
            var end = weigh ? Clock.start(d + 1, tz) : now;
            if (end > now) { end = now; }
            var tally = new Tally(cursor, end, rest, max, null);
            tally.over = end < now;
            // The newest reading before the cursor may still speak past it. Ask from its time, never
            // more than a hold back: a whole hold of dense readings is too dear for the watchdog.
            var by = cs["by"];
            var back = by == null ? cursor : by - CLOCK_SLACK;
            if (back < cursor - Zones.HOLD) { back = cursor - Zones.HOLD; }
            var it = Source.hr(back, now);
            var reached = end;
            if (it == null) {
                if (Log.changed("hr", hour)) { Log.obs("hr", null, "na", "SensorHistory.getHeartRateHistory", now, null); }
            } else {
                reached = tally.consume(it, SAMPLES);
                if (reached <= cursor) { reached = end; }
            }
            if (!weigh) { break; }
            if (tally.samples > 0) { cs["by"] = tally.last; }
            var dd = Store.dayOrNew(d);
            dd["t"] = Score.num(dd["t"]) + tally.weighted;
            dd["c"] = Score.num(dd["c"]) + tally.covered;
            Store.putDay(d, dd);
            if (Log.changed("hr", hour)) { Log.obs("hr", tally.samples + " samples " + (cursor) + ".." + reached + " widest gap " + tally.widest + "s weighted " + tally.weighted.format("%.2f") + " min",
                tally.covered > 0 ? "est" : "na", "SensorHistory.getHeartRateHistory", reached, (reached > cursor ? tally.covered * 100 / (reached - cursor) : 0) + "%"); }
            low += tally.low;
            cover += tally.covered;
            if (reached < end) {
                cursor = reached;
                done = false;
                break;
            }
            if (end == now) {
                // Time the watch has handed over no reading for yet is read again: its history
                // can trail the clock. A reading speaks for no longer than Zones.HOLD.
                var upto = tally.last + Zones.HOLD;
                if (tally.last > 0) { cursor = upto < end ? upto : end; }
                break;
            }
            cursor = end;
        }
        Overnight.close();
        return [cursor, done, low, cover];
    }

    // Says on today's summary that I'm sick was on today, which is what
    // keeps the day from teaching the aim and pauses the week's goals.
    function markSick(d) {
        var dd = Store.dayOrNew(d);
        if (dd["sk"] == 1) { return; }
        dd["sk"] = 1;
        Store.putDay(d, dd);
    }

    // Only the first pass seeds the week. Keep the estimate separate from
    // collected effort: daily totals can't tell us wear, zones or workouts.
    function seedEffort(today, days) {
        if (days == null) { return; }
        for (var i = 0; i < days.size(); i++) {
            var row = days[i];
            if (row.startOfDay == null) { continue; }
            var at = row.startOfDay.value();
            var d = Clock.day(at, Clock.offset(at));
            if (d >= today || d < today - Score.TREND_DAYS) { continue; }
            var m = row.activeMinutes;
            if (row.steps == null || row.steps < 0 || m == null ||
                m.moderate == null || m.moderate < 0 || m.vigorous == null || m.vigorous < 0) { continue; }
            // With all three totals zero, there is no evidence of wear.
            if (row.steps == 0 && m.moderate == 0 && m.vigorous == 0) { continue; }
            var dd = Store.dayOrNew(d);
            if (dd["est"] != null || Score.closedExertion(dd) != null) { continue; }
            dd["est"] = STEP_CREDIT * row.steps / 1000.0 + m.moderate + 2.0 * m.vigorous;
            Store.putDay(d, dd);
        }
    }

    // Steps heart rate didn't see: STEP_CREDIT weighted minutes per 1000
    // steps since the last pass, for the share of the pass's covered time
    // that sat under 30% of reserve (all of it with no heart rate at all).
    // The first pass of a day has no earlier count, so it credits only
    // when it is within 15 minutes of midnight, when the count is the
    // day's own.
    function stepCredit(now, tz, low, cover) {
        var steps = Source.steps();
        var d = Clock.day(now, tz);
        var dd = Store.dayOrNew(d);
        if (steps == null) {
            if (Log.changed("steps", "na" + (now / 3600))) { Log.obs("steps", null, "na", "ActivityMonitor.getInfo", now, null); }
            return;
        }
        var delta = null;
        if (dd["s"] instanceof Number) {
            delta = steps >= dd["s"] ? steps - dd["s"] : null;
        } else if (now - Clock.start(d, tz) <= 900) {
            delta = steps;
        }
        if (delta != null && delta > 0) {
            var share = cover > 0 ? low.toFloat() / cover : 1.0;
            dd["t"] = Score.num(dd["t"]) + STEP_CREDIT * delta / 1000.0 * share;
        }
        dd["s"] = steps;
        Store.putDay(d, dd);
        if (Log.changed("steps", (now / 3600).toString())) { Log.obs("steps", delta == null ? "total " + steps + ", no earlier count" : "+" + delta, "meas", "ActivityMonitor.getInfo", now, null); }
    }

    // Source sorts saved activities [sport, start, seconds] newest first.
    // A known start isn't tallied again, but a late receipt can settle its class.
    function ingest(list, now, tz) {
        if (list == null) {
            if (Log.changed("acts", (now / 3600).toString())) { Log.obs("activities", null, "na", "UserProfile.getUserActivityHistory", now, null); }
            return 0;
        }
        var receipts = Store.get("cr");
        if (!(receipts instanceof Array)) { receipts = []; }
        var rest = Source.usualRestingHr();
        var max = Source.maxHr();
        var read = 0;
        for (var i = 0; i < list.size() && read < ACTIVITIES_PER_RUN; i++) {
            var sport = list[i][0];
            var start = list[i][1];
            var seconds = list[i][2];
            var end = start + seconds;
            if (end > now || start < now - ACTIVITY_AGE || seconds < Act.MIN_LENGTH) { continue; }
            var d = Clock.day(start, tz);
            var dd = Store.dayOrNew(d);
            var rows = dd["as"] instanceof Array ? dd["as"] : [];
            var seen = null;
            for (var j = 0; j < rows.size(); j++) {
                if (rows[j][0] == start) { seen = rows[j]; break; }
            }
            if (seen != null) {
                if (seen[2] == Act.UNSURE && sport == Activity.SPORT_TRAINING) {
                    var later = Act.classify(sport, start, end, receipts);
                    if (later != Act.UNSURE) {
                        // The kept row follows the receipt: its class, its kind and, for strength, its goal credit.
                        seen[2] = later;
                        if (seen.size() > 7) { seen[7] = Act.kind(sport, later, start, end, receipts); }
                        if (later == Act.STRENGTH) { creditStrength(dd, seen[1]); }
                        Store.putDay(d, dd);
                        Log.line("ACT start=" + seen[0] + " class=" + Act.words(later) + " src=history+completion later");
                    }
                }
                continue;
            }
            var cls = Act.classify(sport, start, end, receipts);
            // A workout is tallied once, so it waits for the heart rates that weigh it.
            if ((rest == null || max == null) && cls != Act.STRENGTH) { continue; }
            read++;
            var tally = new Tally(start, end, rest, max, cls == Act.CARDIO ? Source.zones(sport) : null);
            tally.consume(Source.hr(start, now), ACTIVITY_SAMPLES);
            var row = Act.row(start, seconds, cls, tally, Act.kind(sport, cls, start, end, receipts));
            rows.add(row);
            dd["as"] = rows;
            dd["aw"] = Score.num(dd["aw"]) + tally.weighted;
            dd["am"] = Score.num(dd["am"]) + row[1];
            dd["hm"] = Score.num(dd["hm"]) + (tally.hard + 30) / 60;
            if (cls == Act.STRENGTH) { creditStrength(dd, row[1]); }
            Store.putDay(d, dd);
            Log.line("ACT sport=" + sport + " start=" + start + " min=" + row[1] + " class=" + Act.words(cls) +
                " src=history" + (cls == Act.STRENGTH ? "+completion" : "") + " cov=" + row[5] + "% z2=" + (row[3] < 0 ? "na" : row[3]) +
                " z45=" + (row[4] < 0 ? "na" : row[4]) + " q=" + (row[3] < 0 ? "na" : "est"));
        }
        return read;
    }

    // Exertion points a strength session of `minutes` adds, up to 8.
    function lifting(minutes) { return 4.0 * Stats.clamp(minutes / 45.0, 0.0, 2.0); }

    function creditStrength(dd, minutes) {
        dd["sd"] = Score.num(dd["sd"]) + minutes;
        dd["lf"] = Score.num(dd["lf"]) + lifting(minutes);
    }

    // Log the available night readings when they change and settle the day.
    function night(d) {
        var dd = Store.dayOrNew(d);
        var keys = Night.keys();
        var sig = "";
        for (var i = 0; i < keys.size(); i++) {
            var v = dd[keys[i]];
            sig += v == null ? "na," : "meas" + v + ",";
        }
        if (!sig.equals(dd["ns"])) {
            var names = Night.names();
            for (var i = 0; i < names.size(); i++) {
                var v = dd[keys[i]];
                // The resting heart rate is Raring's own overnight estimate; the rest are Garmin's readings.
                Log.obs("night_" + names[i], v, v == null ? "na" : i == 0 ? "est" : "meas", v == null ? "none" : i == 0 ? "raring-overnight" : "garmin-connect", null, null);
            }
            var sch = Source.schedule();
            Log.line("INFO schedule bed=" + (sch == null ? "-" : sch[0]) + " wake=" + (sch == null ? "-" : sch[1]) + " (a schedule, not sleep)");
            dd["ns"] = sig;
        }
        settle(d, dd, false);
        Store.putDay(d, dd);
        // A replay after the day write recomputes debt from its predecessor.
        if (Store.get(OWED_NIGHT) == d) { Store.drop(OWED_NIGHT); }
    }

    // The sleep debt a day's summary holds, when it is a reading: it needs the
    // night's sleep and the baseline need it was measured against, so a debt stored
    // before the baseline need was kept (worked out from Garmin's need for the
    // night) is no debt. Null otherwise.
    function debt(dd) {
        if (!debtInputs(dd)) { return null; }
        var debt = dd["sdb"];
        return (debt instanceof Number || debt instanceof Float) && debt >= 0 && debt <= 120 ? debt : null;
    }

    function debtInputs(dd) {
        return dd != null && dd["sl"] instanceof Number && dd["sl"] > 0 && dd["nb"] instanceof Number && dd["nb"] > 0;
    }

    // Sleep debt and Recovery for day `d` from the night its summary holds.
    // Debt is measured against the baseline need (nb) and carried only from
    // yesterday's own debt; a night without sleep or baseline need has none.
    // `quiet` leaves out the log line, for a history read of many nights.
    function settle(d, dd, quiet) {
        if (debtInputs(dd)) {
            dd["sdb"] = Score.sleepDebt(debt(Store.readDay(Store.dayKey(d - 1))), dd["nb"], dd["sl"]);
        } else {
            dd.remove("sdb");
        }
        if (dd["rc"] == null && dd["hv"] != null) {
            var nights = Score.nights(d, new Lang.Method(Store, :day));
            var rec = Score.recovery(dd["hv"], dd["rh"], dd["sl"], dd["nd"], nights);
            if (!quiet) { Log.line("RECOVERY " + (rec[0] == null ? "none " + rec[1] : rec[0] + " raw=" + rec[2].format("%.2f"))); }
            if (rec[0] != null) { dd["rc"] = rec[0]; }
        }
    }

    // The saved-activity completion event: sport and sub-sport, with the time
    // it was heard, kept to vouch for a strength session.
    function receipt(sport, sub, at) {
        var list = Store.get("cr");
        if (!(list instanceof Array)) { list = []; }
        list.add([at, sport, sub]);
        if (list.size() > RECEIPTS) { list = list.slice(list.size() - RECEIPTS, null); }
        Store.put("cr", list);
        Log.line("COMPLETE at=" + at + " sport=" + sport + " sub=" + sub);
    }

    // Garmin's running VO2 max once a month, [month, value] pairs, newest last.
    function vo2(now, day) {
        var v = Source.vo2();
        var m = Clock.month(day);
        var list = Store.get("vo");
        if (!(list instanceof Array)) { list = []; }
        if (v == null) {
            if (Log.changed("vo2", "na")) { Log.obs("vo2_run", null, "na", "profile.vo2maxRunning", now, null); }
            return;
        }
        var n = list.size();
        if (n > 0 && list[n - 1][0] == m) {
            if (list[n - 1][1] == v) { return; }
            list[n - 1][1] = v;
        } else {
            list.add([m, v]);
            if (list.size() > 12) { list = list.slice(list.size() - 12, null); }
        }
        Store.put("vo", list);
        Log.obs("vo2_run", v, "est", "profile.vo2maxRunning", now, null);
    }
}
