import Toybox.Lang;
import Toybox.System;
import Toybox.Test;

(:debug)
class ReminderReadings extends PersonalTestReads {
    var available = true;
    var adjusted = 510;
    var score = 78;
    var previousHrv = 46;

    function answer(url, params, options) {
        var d = PersonalReads.today(Nav.now());
        var date = url.substring(url.length() - 10, null);
        if (url.find("dailySleepSummariesByDate") != null) {
            var day = Calendar.parse(date);
            if (day == d && !available) { return [200, []]; }
            var end = (day.toLong() * Clock.DAY + 24300) * 1000l;
            var off = Clock.offset(Nav.now()) * 1000l;
            var start = end - 435 * 60000l;
            return [200, [{"calendarDate" => date, "sleepTimeSeconds" => 420 * 60, "sleepWindowConfirmed" => true,
                "sleepStartTimestampLocal" => start, "sleepEndTimestampLocal" => end,
                "sleepStartTimestampGMT" => start - off, "sleepEndTimestampGMT" => end - off, "awakeSleepSeconds" => 900,
                "sleepNeed" => {"calendarDate" => date, "baseline" => 480, "actual" => 495},
                "nextSleepNeed" => {"calendarDate" => Clock.iso(day + 1), "actual" => day == d ? adjusted : 510,
                    "recommendedBedtimeStartMins" => 1320, "recommendedBedtimeEndMins" => 1365},
                "sleepScores" => {"overall" => {"value" => day == d ? score : 78, "qualifierKey" => "GOOD"}}}]];
        }
        if (url.find("hrv-service") != null) {
            return [200, {"hrvSummaries" => [{"calendarDate" => date, "lastNightAvg" => Calendar.parse(date) == d ? 46 : previousHrv}]}];
        }
        return PersonalTestReads.answer(url, params, options);
    }
}

(:debug)
module ReminderTest {
    var readings;
    var net;
    var sink;

    function noHistory(from, to) { return null; }

    function schedule(d, minute) { Source.scheduleFeed = [local(d, 23, 0), local(d + 1, 6, minute)]; }

    function begin(d) {
        fresh();
        connected(local(d, 6, 0));
        readings = new ReminderReadings();
        net = personalTransport(readings);
        sink = reminderSink();
        Source.feed = new Lang.Method(ReminderTest, :noHistory);
        Source.activityFeed = new Lang.Method(Feed, :noHistory);
        Source.stepsFeed = 100;
        for (var i = 1; i <= 7; i++) {
            var row = sleepNight(d - i, 405, 510, 60.0);
            row["hv"] = 46;
            row["rh"] = 52;
            row["mu"] = 1;
            row["eu"] = 1;
            Store.putDay(d - i, row);
        }
        Goals.confirm(d, Goals.settings());
        Store.put(PersonalForegroundReads.IMPORTED, {"end" => d, "revision" => 1});
        Store.put("fx", local(d, 6, 0));
        schedule(d, 45);
    }

    // The temporal pass uses no foreground cache and checks the cue after account reads.
    function pass(at) {
        gateAt(at);
        Store.keep = false;
        Store.flush();
        new RaringService().collectTemporal(at);
        PersonalReads.morning(at, null, false, true);
        Remind.check(at);
        Store.keep = true;
        Store.flush();
    }

    function passes(from, to) {
        for (var t = from; t <= to; t += 300) { pass(t); }
    }

    function openDashboard(at) {
        gateAt(at);
        PersonalAppHost.enter();
        PersonalAppHost._opened = false;
        var collect = new Nav.ForegroundCollection();
        while (!collect.step(at)) {}
        Pages.SleepStory.refresh(at, Clock.offset(at));
        var pace = pacing();
        PersonalAppHost.opening(at);
        pace.drain();
        PersonalAppHost.exit();
        PersonalAppHost.flow = null;
    }

    function expect(index, day, bed, wake) {
        Test.assertEqual(index + 1, sink.calls.size());
        var data = sink.calls[index][3][:data];
        Test.assertEqual(day, data[1]);
        Test.assertEqual(bed, data[2]);
        Test.assertEqual(wake, data[3]);
    }
}

(:test)
function defaultReminderRunsForFourteenNightsWithoutADailyOpen(logger as Test.Logger) as Boolean {
    var first = Calendar.parse("2026-12-14");
    for (var mode = 0; mode < 3; mode++) {
        ReminderTest.begin(first);
        for (var k = 0; k < 14; k++) {
            var d = first + k;
            ReminderTest.schedule(d, 45);
            Goals.confirm(d, Goals.settings());
            if (mode == 1) { ReminderTest.openDashboard(local(d, 7, 0)); }
            ReminderTest.passes(local(d, 7, 5), local(d, 9, 30));
            if (mode == 2) { ReminderTest.openDashboard(local(d, 19, 0)); }
            var requests = ReminderTest.net.calls.size();
            ReminderTest.passes(local(d, 20, 0), local(d, 23, 0));
            ReminderTest.expect(k, d, local(d, 22, 15), local(d + 1, 6, 45));
            Test.assertEqual(requests, ReminderTest.net.calls.size());
            if (mode == 0) { Test.assert(SnapText.sleep() == null); }
        }
        logger.debug("Reminder fortnight, " + ["no launch", "morning launch", "evening launch"][mode] + ": 14/14");
    }
    fresh();
    return true;
}

(:test)
function closedReminderReevaluatesLateAndChangedReadingsWithoutExtraRequests(logger as Test.Logger) as Boolean {
    var d = Calendar.parse("2026-12-15");
    for (var i = 0; i < 7; i++) {
        ReminderTest.begin(d);
        if (i == 0) { Store.put("sleepPlan", {"bv" => d - 1}); }
        if (i == 1) {
            ReminderTest.readings.available = false;
            ReminderTest.openDashboard(local(d, 6, 50));
            Test.assert(Store.day(d) == null || Store.day(d)["sl"] == null);
            ReminderTest.readings.available = true;
        }
        ReminderTest.passes(local(d, 7, 5), local(d, 7, 25));
        if (i >= 2) { ReminderTest.openDashboard(local(d, 7, 30)); }
        var revision = Store.get("sc");
        if (i == 3) { ReminderTest.readings.adjusted = 515; }
        if (i == 4) { ReminderTest.readings.score = 79; }
        if (i == 5) { ReminderTest.readings.previousHrv = 47; }
        ReminderTest.passes(local(d, 7, 35), local(d, 10, 0));
        if (i >= 3 && i <= 5) { Test.assert(Store.get("sc") > revision); }
        if (i == 6) { ReminderTest.schedule(d, 30); }
        var requests = ReminderTest.net.calls.size();
        ReminderTest.passes(local(d, 20, 0), local(d, 23, 0));
        var bed = i == 6 ? local(d, 22, 0) : i == 3 ? local(d, 22, 10) : local(d, 22, 15);
        var wake = local(d + 1, 6, i == 6 ? 30 : 45);
        ReminderTest.expect(0, d, bed, wake);
        Test.assertEqual(requests, ReminderTest.net.calls.size());
    }
    fresh();
    return true;
}

(:test)
function closedReminderStaysQuietWithoutAnActionableCurrentNight(logger as Test.Logger) as Boolean {
    var d = Calendar.parse("2026-12-15");
    for (var i = 0; i < 10; i++) {
        ReminderTest.begin(d);
        if (i == 0) { ReminderTest.readings.available = false; }
        if (i == 1) { Store.put(Remind.SETTINGS, [0, -1]); }
        if (i == 2) { Store.put(Remind.SETTINGS, [60, 21 * 60]); }
        if (i == 3) { Source.scheduleFeed = [null, null]; }
        if (i == 4) { Source.scheduleFeed = [null, local(d + 1, 6, 45)]; }
        if (i == 5) { Source.scheduleFeed[0] = local(d, 22, 25); } // Bed 22:15: not materially earlier.
        if (i == 6) { ReminderTest.readings.adjusted = 570; } // Bed 21:15: too far ahead of the schedule.
        if (i == 7) { Store.put("sk", 1); }
        if (i == 8) { Store.put("sleepCue", [0, -1]); }
        if (i == 9) { Store.put("br", 0); }
        Store.put("sleepPlan", {"bv" => d, "bt" => local(d, 22, 15)});
        ReminderTest.passes(local(d, 7, 5), local(d, 9, 30));
        ReminderTest.passes(local(d, 20, 0), local(d, 23, 0));
        Test.assertEqual(0, ReminderTest.sink.calls.size());
        Test.assert(Store.get("bm") == null);
        if (i == 6) {
            var p = Plan.sleep(Nav.context());
            Test.assert(p[:limited] && p[:bed] == null);
        }
    }
    fresh();
    return true;
}
