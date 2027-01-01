import Toybox.Lang;
import Toybox.Test;

// Catching up earlier nights on open (invented data, fake transport and clock).

// Garmin with a night for every date but the ones told to be missing.
(:debug)
class LateNights {
    var noSleep = {};
    var noHrv = {};
    // :sleep, :hrv or :hr => the code answered instead.
    var code = {};
    // Sleep ranges of more dates than this are too large for the watch; null takes any.
    var widest = null;
    // date => the code for any sleep range holding it, and for its heart rate.
    var bad = {};
    var badHr = {};
    // Seconds slept on a date, where it differs from 7 h 30.
    var slept = {};
    // [kind, first, last] of each night request, in order.
    var asked = [];
    var tz;

    function initialize(now) { tz = Clock.offset(now); }

    function sleepRow(d) {
        var start = Clock.start(d, tz);
        return {"calendarDate" => Clock.iso(d), "sleepTimeSeconds" => slept[d] == null ? 27000 : slept[d],
            "sleepNeed" => {"actual" => 480, "baseline" => 470},
            "sleepStartTimestampGMT" => (start - 3600).toLong() * 1000l, "sleepEndTimestampGMT" => (start + 25200).toLong() * 1000l,
            "sleepEndTimestampLocal" => (d.toLong() * 86400 + 25200) * 1000l};
    }

    function answer(url, params, options) {
        if (url.find(PersonalReads.TOKEN) != null) { return [200, "synthetic.watch.token"]; }
        var date = url.substring(url.length() - 10, null);
        if (url.find("dailySleepSummariesByDate") != null) {
            var a = url.find("startDate=") + 10;
            var first = Calendar.parse(url.substring(a, a + 10));
            var last = Calendar.parse(date);
            asked.add([:sleep, first, last]);
            if (code[:sleep] != null) { return [code[:sleep], null]; }
            if (widest != null && last - first >= widest) { return [-402, null]; }
            for (var d = first; d <= last; d++) { if (bad[d] != null) { return [bad[d], null]; } }
            var rows = [];
            for (var d = first; d <= last; d++) { if (noSleep[d] == null) { rows.add(sleepRow(d)); } }
            return [200, rows];
        }
        if (url.find("hrv-service") != null) {
            var a = url.find("/daily/") + 7;
            var first = Calendar.parse(url.substring(a, a + 10));
            var last = Calendar.parse(date);
            asked.add([:hrv, first, last]);
            if (code[:hrv] != null) { return [code[:hrv], null]; }
            var rows = [];
            for (var d = first; d <= last; d++) {
                if (noHrv[d] == null) { rows.add({"calendarDate" => Clock.iso(d), "lastNightAvg" => 40 + d % 9}); }
            }
            return [200, {"hrvSummaries" => rows}];
        }
        if (url.find("dailyHeartRate") != null) {
            var d = Calendar.parse(date);
            asked.add([:hr, d, d]);
            if (badHr[d] != null) { return [badHr[d], null]; }
            return code[:hr] != null ? [code[:hr], null] : [200, {"heartRateValues" => dayHeart(d, tz, 52)}];
        }
        if (url.find("fitnessage") != null) { return [200, [{"lastUpdated" => date, "fitnessAge" => 41.4}]]; }
        if (url.find("maxmet") != null) { return [200, []]; }
        if (url.find(Weight.PATH) != null) {
            asked.add([:weight, 0, 0]);
            return [200, {"dailyWeightSummaries" => []}];
        }
        return [404, null];
    }

    // How many requests of `kind` covered night `d`.
    function times(kind, d) {
        var n = 0;
        for (var i = 0; i < asked.size(); i++) {
            if (asked[i][0] == kind && asked[i][1] <= d && d <= asked[i][2]) { n++; }
        }
        return n;
    }
}

(:debug)
module Repair {
    var NIGHTS = 30;

    function today() { return PersonalReads.today(T0); }

    function full(d, tz) {
        var start = Clock.start(d, tz);
        return {"hv" => 40 + d % 9, "rh" => 52, "sl" => 450, "nd" => 480, "nb" => 470,
            "ws" => start - 3600, "we" => start + 25200};
    }

    // A connected watch, imported `ago` days before `d`, whose earlier nights are whole but those of `missing`,
    // which hold nothing. Every day is scored as it was read, in order.
    function setUp(d, ago, missing) {
        fresh();
        var now = local(d, 8, 0);
        connected(now);
        var tz = Clock.offset(now);
        for (var k = d - NIGHTS; k < d; k++) {
            if (missing.indexOf(k) >= 0) { continue; }
            Store.putDay(k, full(k, tz));
            PersonalReads.settle(k, true, false);
        }
        Store.put(PersonalForegroundReads.IMPORTED, {"end" => d - ago, "revision" => 1});
        Store.put("fx", now);
        WeightTestData.held(d, now);
        var server = new LateNights(now);
        personalTransport(server);
        return server;
    }

    // Today's night is in already, so opening asks for no morning read.
    function morningDone(d) {
        var tz = Clock.offset(local(d, 8, 0));
        Store.putDay(d, full(d, tz));
        PersonalReads.settle(d, true, false);
        Store.put("personalMorning", d);
    }

    // A new process: storage is what it kept.
    function restart() {
        var kept = Store.fake;
        var transport = Connect.transport;
        fresh();
        Store.fake = kept;
        Store.flush();
        Connect.transport = transport;
    }

    function start(now) {
        restart();
        gateAt(now);
        PersonalAppHost.enter();
        var pace = pacing();
        PersonalAppHost.opening(now);
        return pace;
    }

    function open(now) { start(now).drain(); }

    // The app stays open until `now`, when its timer fires.
    function stay(pace, now) {
        gateAt(now);
        PersonalForegroundReads.expire();
        pace.drain();
    }

    function scores(from, to) {
        var out = [];
        for (var d = from; d <= to; d++) {
            var dd = Store.day(d);
            out.add(dd == null ? null : dd["rc"]);
        }
        return out;
    }

    function recovered(d) {
        var dd = Store.day(d);
        return dd != null && dd["sl"] == 450 && dd["hv"] == 40 + d % 9 && dd["rh"] == 52 && dd["rc"] != null;
    }
}

(:test)
function aLateNightIsReadAndScoredOnTheNextOpenEvenWhileTodayIsMissing(logger as Test.Logger) as Boolean {
    var d = Repair.today();
    var server = Repair.setUp(d, 10, [d - 1]);
    server.noSleep[d] = true;
    var saved = Repair.scores(d - 29, d - 2);
    Repair.open(local(d, 8, 0));
    // Today is asked for first and stays pending; yesterday is then recovered without Read again.
    Test.assert(server.asked[0][0] == :sleep && server.asked[0][1] == d && server.asked[0][2] == d);
    Test.assert(server.times(:sleep, d - 1) == 1 && server.times(:hrv, d - 1) == 1 && server.times(:sleep, d) == 1);
    Test.assert(Repair.recovered(d - 1));
    Test.assertEqual(saved.toString(), Repair.scores(d - 29, d - 2).toString());
    Test.assert(Store.get("gh") == null && Store.get("fillSettle") == null && Store.get(PersonalForegroundReads.PENDING) == null);
    Test.assert(Store.get(PersonalForegroundReads.CURSOR) == null);
    return true;
}

(:test)
function threeDaysOfflineAreRecoveredAfterTodayWithDebtAsIfUninterrupted(logger as Test.Logger) as Boolean {
    var d = Repair.today();
    // What the debt of an uninterrupted watch would be.
    var server = Repair.setUp(d, 10, []);
    Repair.open(local(d, 8, 0));
    var debt = [];
    for (var k = d - 3; k <= d; k++) { debt.add(Store.day(k)["sdb"]); }
    server = Repair.setUp(d, 10, [d - 3, d - 2, d - 1]);
    var saved = Repair.scores(d - 29, d - 4);
    Repair.open(local(d, 8, 0));
    // Today and yesterday are the morning read's; the two before follow in one request a half.
    Test.assert(server.asked[0][1] == d && server.asked[1][1] == d && server.asked[2][1] == d - 1 && server.asked[3][1] == d - 1);
    Test.assert(server.asked[4][0] == :sleep && server.asked[4][1] == d - 3 && server.asked[4][2] == d - 2);
    Test.assert(server.asked[5][0] == :hrv && server.asked[5][1] == d - 3 && server.asked[5][2] == d - 2);
    Test.assert(Repair.recovered(d - 3) && Repair.recovered(d - 2) && Store.day(d - 1)["rc"] != null);
    Test.assertEqual(saved.toString(), Repair.scores(d - 29, d - 4).toString());
    for (var k = d - 3; k <= d; k++) { Test.assertEqual(debt[k - d + 3], Store.day(k)["sdb"]); }
    Test.assertEqual(Store.day(d)["rc"], SnapText.get()["r"]);
    return true;
}

(:test)
function onlyTheMissingHalfIsAskedAndSavedScoresStay(logger as Test.Logger) as Boolean {
    var d = Repair.today();
    var server = Repair.setUp(d, 10, []);
    var tz = Clock.offset(local(d, 8, 0));
    var noHrv = Repair.full(d - 4, tz);
    noHrv.remove("hv");
    Store.putDay(d - 4, noHrv);
    Store.putDay(d - 6, {"hv" => 40 + (d - 6) % 9});
    Repair.morningDone(d);
    var later = Repair.scores(d - 3, d);
    Repair.open(local(d, 8, 0));
    // A late HRV asks for HRV alone, a late sleep for sleep and the heart rate of its window.
    Test.assertEqual(1, server.times(:hrv, d - 4));
    Test.assert(server.times(:sleep, d - 4) == 0 && server.times(:sleep, d - 6) == 1 && server.times(:hrv, d - 6) == 0);
    Test.assert(server.times(:hr, d - 4) == 0 && server.times(:hr, d - 6) == 1);
    Test.assert(Repair.recovered(d - 6) && Repair.recovered(d - 4));
    Test.assertEqual(later.toString(), Repair.scores(d - 3, d).toString());
    return true;
}

(:test)
function aNightGarminNeverGivesIsAskedOnceADayThreeTimes(logger as Test.Logger) as Boolean {
    var d = Repair.today();
    var server = Repair.setUp(d, 10, [d - 5]);
    server.noSleep[d - 5] = true;
    server.noHrv[d - 5] = true;
    var opens = [local(d, 8, 0), local(d, 14, 0), local(d + 1, 8, 0), local(d + 2, 8, 0), local(d + 3, 8, 0)];
    var times = [1, 1, 2, 3, 3];
    for (var i = 0; i < opens.size(); i++) {
        Repair.open(opens[i]);
        Test.assertEqual(times[i], server.times(:sleep, d - 5));
        Test.assertEqual(times[i], server.times(:hrv, d - 5));
    }
    // It was never made into a day, and a new key starts the count again.
    Test.assert(Store.day(d - 5) == null);
    Store.put(PersonalAppHost.KeyStorage.ACCEPTED, {"version" => 1, "revision" => 2, "key" => "invented-personal-key"});
    Store.put(PersonalForegroundReads.IMPORTED, {"end" => d + 4, "revision" => 2});
    Store.put(PersonalForegroundReads.FIRST, d - 10);
    Repair.open(local(d + 4, 8, 0));
    Test.assertEqual(4, server.times(:sleep, d - 5));
    return true;
}

(:test)
function aFailureThatMayPassUsesUpNoAsk(logger as Test.Logger) as Boolean {
    var d = Repair.today();
    var server = Repair.setUp(d, 10, [d - 5]);
    Repair.morningDone(d);
    var codes = [500, 429, -104, 401];
    for (var i = 0; i < codes.size(); i++) {
        server.code[:sleep] = codes[i];
        Repair.open(local(d, 8 + i, 0));
        Test.assertEqual(i + 1, server.times(:sleep, d - 5));
        Test.assert(Store.get(PersonalForegroundReads.ASKS) == null && Store.get("gh") == null);
    }
    server.code.remove(:sleep);
    Repair.open(local(d, 12, 0));
    Test.assert(Repair.recovered(d - 5));
    return true;
}

(:test)
function aRefusedRequestCountsAndARangeTooLargeIsSplit(logger as Test.Logger) as Boolean {
    var d = Repair.today();
    var missing = [d - 7, d - 6, d - 5, d - 4, d - 3];
    var server = Repair.setUp(d, 10, missing);
    Repair.morningDone(d);
    server.code[:sleep] = 400;
    server.code[:hrv] = 404;
    Repair.open(local(d, 8, 0));
    Repair.open(local(d, 14, 0));
    // The refused range counts against no night; each is then asked by itself, and that counts.
    Test.assert(server.times(:sleep, d - 5) == 2 && server.times(:hrv, d - 5) == 2);
    Test.assertEqual(1, Store.get(PersonalForegroundReads.ASKS)[1][d - 5][0]);
    server.code = {};
    server.widest = 2;
    Repair.open(local(d + 1, 8, 0));
    for (var i = 0; i < missing.size(); i++) { Test.assert(Repair.recovered(missing[i])); }
    return true;
}

(:test)
function aNightWaitsForItsHeartRateBeforeItIsScored(logger as Test.Logger) as Boolean {
    var d = Repair.today();
    var server = Repair.setUp(d, 10, [d - 3]);
    Repair.morningDone(d);
    var saved = Repair.scores(d - 2, d);
    server.code[:hr] = 500;
    Repair.open(local(d, 8, 0));
    var dd = Store.day(d - 3);
    Test.assert(dd["sl"] == 450 && dd["hv"] != null && dd["rh"] == null && dd["rc"] == null);
    Test.assert(Store.get("fillSettle") == d - 3 && Store.get(PersonalForegroundReads.PENDING).indexOf(d - 3) == 0);
    server.code = {};
    Repair.open(local(d, 14, 0));
    Test.assert(Repair.recovered(d - 3));
    Test.assert(Store.get("fillSettle") == null && Store.get(PersonalForegroundReads.PENDING) == null);
    Test.assertEqual(saved.toString(), Repair.scores(d - 2, d).toString());
    return true;
}

(:test)
function aRepairCutOffAfterAnyStepIsFinishedByALaterOpen(logger as Test.Logger) as Boolean {
    var d = Repair.today();
    var whole = false;
    // Growing gaps between the cuts and a short history keep this within the simulator's object limit.
    Repair.NIGHTS = 20;
    for (var steps = 0; !whole; steps += 1 + steps / 3) {
        var server = Repair.setUp(d, 10, [d - 4, d - 3]);
        Repair.morningDone(d);
        var pace = Repair.start(local(d, 8, 0));
        for (var i = 0; i < steps && pace.queue.size() > 0; i++) { pace.next(); }
        whole = pace.queue.size() == 0;
        Repair.open(local(d, 14, 0));
        Repair.open(local(d + 1, 8, 0));
        Test.assert(Repair.recovered(d - 4) && Repair.recovered(d - 3));
        Test.assert(Store.get("fillSettle") == null && Store.get(PersonalForegroundReads.PENDING) == null);
    }
    Repair.NIGHTS = 30;
    return true;
}

(:test)
function leavingOrANewKeyMidRequestDropsTheReplyAndALaterOpenFinishes(logger as Test.Logger) as Boolean {
    var d = Repair.today();
    var server = Repair.setUp(d, 10, [d - 3]);
    Repair.morningDone(d);
    var net = new Stalled();
    Connect.transport = net;
    var pace = Repair.start(local(d, 8, 0));
    pace.drain();
    Test.assert(net.calls == 1 && Store.get("gh") != null);
    PersonalAppHost.exit();
    Test.assert(Store.get("gh") == null);
    net.reply.invoke(200, "synthetic.watch.token");
    pace.drain();
    Test.assert(net.calls == 1 && Store.day(d - 3) == null);
    // A new key while a night request is out.
    Connect.transport = net;
    Store.put(PersonalReads.BEARER, [1, local(d, 8, 0), "Bearer synthetic.watch.token"]);
    pace = Repair.start(local(d, 8, 1));
    pace.drain();
    Test.assertEqual(2, net.calls);
    Store.put(PersonalAppHost.KeyStorage.ACCEPTED, {"version" => 1, "revision" => 2, "key" => "invented-personal-key"});
    net.reply.invoke(200, [server.sleepRow(d - 3)]);
    pace.drain();
    Test.assert(net.calls == 2 && Store.day(d - 3) == null);
    personalTransport(server);
    Store.put(PersonalForegroundReads.IMPORTED, {"end" => d - 10, "revision" => 2});
    Repair.open(local(d, 14, 0));
    Test.assert(Repair.recovered(d - 3));
    return true;
}

(:test)
function nightsBeforeTheFirstImportAreNotAskedAndAnUpdatedInstallRecoversItsGaps(logger as Test.Logger) as Boolean {
    var d = Repair.today();
    var server = Repair.setUp(d, 3, [d - 12, d - 4]);
    Repair.morningDone(d);
    Repair.open(local(d, 8, 0));
    Test.assert(server.times(:sleep, d - 12) == 0 && server.times(:hrv, d - 12) == 0 && Repair.recovered(d - 4));
    // An install that imported weeks ago and was then updated.
    server = Repair.setUp(d, 20, [d - 12]);
    Repair.morningDone(d);
    Repair.open(local(d, 8, 0));
    Test.assert(Repair.recovered(d - 12));
    // A later import keeps where the first one ended.
    Store.put(PersonalForegroundReads.IMPORTED, {"end" => d - 20, "revision" => 0});
    gateAt(local(d, 12, 0));
    var pace = pacing();
    Test.assert(PersonalForegroundReads.history(local(d, 12, 0), null, null, false, true, false));
    pace.drain();
    Test.assert(Store.get(PersonalForegroundReads.FIRST) == d - 20);
    return true;
}

(:test)
function noRepairWhileAnImportSyncCatchUpOrMissingKeyIsInTheWay(logger as Test.Logger) as Boolean {
    var d = Repair.today();
    var now = local(d, 8, 0);
    var server = Repair.setUp(d, 10, [d - 3]);
    PersonalAppHost.enter();
    Menu.syncing = true;
    Test.assert(!PersonalAppHost.repair(now, false));
    Menu.syncing = false;
    Store.put(PersonalForegroundReads.CURSOR, {"end" => d, "first" => d - 4, "next" => d - 4, "phase" => 2, "width" => 5, "revision" => 1});
    Test.assert(!PersonalAppHost.repair(now, false) && !PersonalForegroundReads.fillDue(now));
    Store.drop(PersonalForegroundReads.CURSOR);
    Store.put(PersonalReads.STOPPED, 1);
    Test.assert(!PersonalAppHost.repair(now, false));
    Store.drop(PersonalReads.STOPPED);
    Test.assert(server.asked.size() == 0 && Store.get("gh") == null);
    var pace = pacing();
    Test.assert(PersonalAppHost.repair(now, false));
    // Once an open.
    pace.drain();
    Test.assert(!PersonalAppHost.repair(now + 120, false));
    return true;
}

(:test)
function weightAndSyncNowFollowARepair(logger as Test.Logger) as Boolean {
    var d = Repair.today();
    var server = Repair.setUp(d, 10, [d - 3]);
    Repair.morningDone(d);
    Store.drop(Weight.HISTORY_KEY);
    var now = local(d, 8, 0);
    var pace = Repair.start(now);
    Test.assertEqual(:syncing, Menu.sync(now, null));
    Test.assert(Menu.syncing && server.times(:weight, 0) == 0);
    pace.drain();
    Test.assert(Repair.recovered(d - 3) && Store.get("gh") == null);
    Menu._sync = null;
    Menu.syncing = false;
    gateAt(now + Connect.HOLD + 1);
    PersonalForegroundReads.expire();
    Test.assert(server.times(:weight, 0) > 0);
    return true;
}

(:test)
function anAutomaticCatchUpOfYesterdayKeepsEverySavedScore(logger as Test.Logger) as Boolean {
    var d = Repair.today();
    var server = Repair.setUp(d, 10, []);
    var tz = Clock.offset(local(d, 8, 0));
    var early = Repair.full(d - 1, tz);
    early["hv"] = 70;
    early["rc"] = 1;
    Store.putDay(d - 1, early);
    var today = Repair.full(d, tz);
    today["hv"] = 70;
    today["rc"] = 2;
    today.remove("ws");
    today.remove("we");
    Store.putDay(d, today);
    server.noSleep[d] = true;
    // Yesterday is read again by the morning read, with other HRV than it was scored with.
    var now = local(d, 8, 0);
    Repair.restart();
    gateAt(now);
    PersonalReads.fresh = true;
    server.noSleep = {};
    Store.put("ga", now - Clock.DAY);
    var pace = pacing();
    PersonalAppHost.enter();
    PersonalAppHost.opening(now);
    pace.drain();
    Test.assert(Store.day(d - 1)["hv"] == 40 + (d - 1) % 9 && Store.day(d - 1)["rc"] == 1);
    // Today's own night changed, so its score is worked out again.
    Test.assert(Store.day(d)["rc"] != 2);
    return true;
}

// Recovery of day `d` against exactly the nights of d - `count` to d - 1, built here rather than read by Store:
// the night 60 before has the low HRV that moves the median.
(:debug)
function scoreOver(count) {
    var nights = new [Score.HISTORY * 4];
    for (var back = 1; back <= count; back++) {
        var k = (Score.HISTORY - back) * 4;
        nights[k] = priorHrv(back);
        nights[k + 1] = 52;
        nights[k + 2] = 450;
        nights[k + 3] = 480;
    }
    return Score.recovery(50, 52, 450, 480, nights)[0];
}

(:debug)
function priorHrv(back) { return back % 2 == 0 && back < 60 || back == 1 ? 60 : 40; }

// Stores the nights `from` to `to` days before `d`, oldest first, as daily writes would.
(:debug)
function priorNights(d, from, to) {
    for (var back = from; back >= to; back--) {
        Store.putDay(d - back, {"hv" => priorHrv(back), "rh" => 52, "sl" => 450, "nd" => 480});
    }
}

(:debug)
function scoreToday(d) {
    Store.putDay(d, {"hv" => 50, "rh" => 52, "sl" => 450, "nd" => 480});
    PersonalReads.settle(d, true, false);
    return Store.day(d)["rc"];
}

(:test)
function recoveryComparesWithUpToSixtyNightsBeforeToday(logger as Test.Logger) as Boolean {
    var d = Repair.today();
    var sixty = scoreOver(60);
    var fiftyNine = scoreOver(59);
    Test.assert(sixty != null && fiftyNine != null && sixty != fiftyNine);
    var stored = [59, 60, 61];
    for (var i = 0; i < stored.size(); i++) {
        fresh();
        priorNights(d, stored[i], 1);
        Test.assertEqual(stored[i] == 59 ? fiftyNine : sixty, scoreToday(d));
        // The store never holds more than today and the 60 dates before it.
        Test.assertEqual(stored[i] == 59 ? 60 : 61, Store.days().size());
        Test.assert(Store.days()[0] == d - (stored[i] == 59 ? 59 : 60));
    }
    return true;
}

(:test)
function theFirstDayAfterTheUpdateStillHasTheOldestOfSixtyNights(logger as Test.Logger) as Boolean {
    var d = Repair.today();
    // The earlier build, keeping 60 dates, last wrote yesterday: d - 60 to d - 1 are stored.
    fresh();
    var idx = [];
    for (var back = 60; back >= 1; back--) {
        Store.put(Store.dayKey(d - back), {"hv" => priorHrv(back), "rh" => 52, "sl" => 450, "nd" => 480});
        idx.add(d - back);
    }
    Store.put("idx", idx);
    Test.assertEqual(scoreOver(60), scoreToday(d));
    // Had it written today before the update, d - 60 was already gone: 59 that day, 60 from the next.
    fresh();
    idx = [];
    for (var back = 59; back >= 1; back--) {
        Store.put(Store.dayKey(d - back), {"hv" => priorHrv(back), "rh" => 52, "sl" => 450, "nd" => 480});
        idx.add(d - back);
    }
    Store.put("idx", idx);
    Test.assertEqual(scoreOver(59), scoreToday(d));
    Store.putDay(d + 1, {});
    Test.assert(Store.days()[0] == d - 59 && Store.days().size() == 61);
    return true;
}

(:test)
function theFirstImportStillReadsSixtyDates(logger as Test.Logger) as Boolean {
    var d = Repair.today();
    var now = local(d, 8, 0);
    fresh();
    connected(now);
    personalTransport(new LateNights(now));
    pacing();
    Test.assert(PersonalForegroundReads.history(now, null, null, false, true, false));
    Test.assert(Store.get(PersonalForegroundReads.CURSOR)["first"] == d - 59);
    return true;
}

// Face holds: 1 is Exertion, 3 is Stress.
(:test)
function aShortcutLaunchKeepsItsPageAndRepairsOnlyAfterCatchingUp(logger as Test.Logger) as Boolean {
    var d = Repair.today();
    var now = local(d, 8, 0);
    var holds = [1, 3];
    var topics = [:dashboard, :stress];
    for (var i = 0; i < holds.size(); i++) {
        var server = Repair.setUp(d, 10, [d - 3]);
        Repair.morningDone(d);
        Goals.confirm(d, [[1, 3], [1, 150], [1, 20]]);
        Repair.restart();
        gateAt(now);
        var pace = pacing();
        RaringApp.launchState = {:launchedFromComplication => holds[i]};
        var view = new RaringApp().getInitialView()[0];
        view.onShow();
        var page = view.side;
        Test.assert(view.id == topics[i] && Nav.boot != null && server.asked.size() == 0);
        catchUpTicks();
        Test.assert(Nav.boot == null);
        pace.drain();
        Test.assert(Repair.recovered(d - 3) && view.id == topics[i] && view.side == page);
        coldForeground();
    }
    fresh();
    return true;
}

(:test)
function lateNightsUpdateSleepNeedMetForEndedWeeksButNoSavedScoreOrGoal(logger as Test.Logger) as Boolean {
    var d = Repair.today();
    var week = Clock.weekStart(d);
    // One ended week holds too few nights for a share; the one before it has a share that the late nights change.
    var last = week - 7;
    var before = week - 14;
    var missing = [last + 1, last + 2, last + 3, before + 1, before + 2];
    var server = Repair.setUp(d, 25, missing);
    for (var i = 0; i < missing.size(); i++) { server.slept[missing[i]] = 14400; }
    // A day with activity rows makes each week's goals scorable.
    var read = [last + 4, before + 4];
    for (var i = 0; i < read.size(); i++) {
        var dd = Store.day(read[i]);
        dd["as"] = [];
        Store.putDay(read[i], dd);
    }
    Goals.confirm(before, [[1, 3], [1, 135], [0, 25]]);
    Goals.confirm(d, [[1, 3], [1, 135], [0, 25]]);
    Repair.morningDone(d);
    Test.assert(Plan.Week.sleep(last, week)[0] == null && Plan.Week.sleep(last, week)[1] == 4);
    Test.assertEqual(93, Plan.Week.sleep(before, week)[0]);
    var goals = [Plan.Week.goals(last, week), Plan.Week.goals(before, week)];
    Test.assert(goals[0][0] == null && goals[1][0] == null);
    var scores = Repair.scores(d - 29, d);
    Repair.open(local(d, 8, 0));
    // 4 nights of 7 h 30 and 3 of 4 h against 8 h a night; 5 and 2.
    Test.assertEqual(75, Plan.Week.sleep(last, week)[0]);
    Test.assertEqual(81, Plan.Week.sleep(before, week)[0]);
    Test.assertEqual(goals.toString(), [Plan.Week.goals(last, week), Plan.Week.goals(before, week)].toString());
    // Days too early to have a baseline hold no score; every score that was saved stays.
    var after = Repair.scores(d - 29, d);
    var kept = 0;
    for (var i = 0; i < after.size(); i++) {
        if (scores[i] == null) { continue; }
        Test.assertEqual(scores[i], after[i]);
        kept++;
    }
    Test.assert(kept > 5 && Store.day(last + 1)["rc"] != null);
    return true;
}

(:test)
function theRepairFollowsADueFitnessAgeReadInTheSameOpen(logger as Test.Logger) as Boolean {
    var d = Repair.today();
    var server = Repair.setUp(d, 10, [d - 3]);
    Repair.morningDone(d);
    var now = local(d, 8, 0);
    Store.put("fx", now - Pages.Reads.WEEK);
    var pace = Repair.start(now);
    pace.drain();
    Test.assert(server.times(:sleep, d - 3) == 0 && PersonalForegroundReads._repairAt != null);
    Repair.stay(pace, now + Connect.GAP);
    Test.assert(Repair.recovered(d - 3));
    Test.assert(PersonalForegroundReads._repairAt == null && Store.get("gh") == null);
    return true;
}

(:test)
function theRepairWaitsOutTheRequestGapABackoffAndSyncNowInTheSameOpen(logger as Test.Logger) as Boolean {
    var d = Repair.today();
    var now = local(d, 8, 0);
    var held = [["gr", now - 1, now - 1 + Connect.GAP], ["gb", now - 10, now - 10 + Connect.BACKOFF]];
    for (var i = 0; i < held.size(); i++) {
        var server = Repair.setUp(d, 10, [d - 3]);
        Repair.morningDone(d);
        Store.put(held[i][0], held[i][1]);
        var pace = Repair.start(now);
        pace.drain();
        Repair.stay(pace, held[i][2] - 1);
        Test.assertEqual(0, server.asked.size());
        Menu.syncing = true;
        Repair.stay(pace, held[i][2]);
        Test.assertEqual(0, server.asked.size());
        Menu.syncing = false;
        Repair.stay(pace, held[i][2] + Connect.GAP);
        Test.assert(Repair.recovered(d - 3));
    }
    // Leaving drops the wait.
    var server = Repair.setUp(d, 10, [d - 3]);
    Repair.morningDone(d);
    Store.put("gr", now - 1);
    var pace = Repair.start(now);
    pace.drain();
    PersonalAppHost.exit();
    Repair.stay(pace, now + Connect.GAP);
    Test.assert(server.asked.size() == 0 && PersonalForegroundReads._repairAt == null);
    return true;
}

(:test)
function aSleepDateThatErrorsHoldsNoOtherNightBack(logger as Test.Logger) as Boolean {
    var d = Repair.today();
    var server = Repair.setUp(d, 10, [d - 6, d - 5, d - 4, d - 3]);
    Repair.morningDone(d);
    server.bad[d - 6] = 500;
    Repair.open(local(d, 8, 0));
    Repair.open(local(d, 14, 0));
    // One request a failing run: the range, then the bad date alone.
    Test.assertEqual(2, server.times(:sleep, d - 6));
    Repair.open(local(d + 1, 8, 0));
    for (var k = d - 5; k <= d - 3; k++) { Test.assert(Repair.recovered(k)); }
    Test.assertEqual(3, server.times(:sleep, d - 6));
    var dd = Store.day(d - 6);
    Test.assert(dd["sl"] == null && dd["rc"] == null);
    // A server error uses up no ask, and once it passes the night is read.
    Test.assert(PersonalForegroundReads.asks(1)[d - 6] == null);
    server.bad = {};
    Repair.open(local(d + 2, 8, 0));
    Test.assert(Repair.recovered(d - 6));
    Test.assert(Store.get(PersonalForegroundReads.FAILS) == null);
    return true;
}

(:test)
function aSleepDateWithNoUsableReplyCountsAloneAndTheRestAreRead(logger as Test.Logger) as Boolean {
    var d = Repair.today();
    var codes = [204, 400, -400, -403];
    for (var c = 0; c < codes.size(); c++) {
        var server = Repair.setUp(d, 10, [d - 6, d - 5, d - 4, d - 3]);
        Repair.morningDone(d);
        server.bad[d - 6] = codes[c];
        Repair.open(local(d, 8, 0));
        Repair.open(local(d, 14, 0));
        for (var k = d - 5; k <= d - 3; k++) { Test.assert(Repair.recovered(k)); }
        var asks = Store.get(PersonalForegroundReads.ASKS)[1];
        Test.assertEqual(1, asks[d - 6][0]);
        var dd = Store.day(d - 6);
        Test.assert(asks[d - 5] == null && dd["sl"] == null && dd["rc"] == null);
        var sent = server.times(:sleep, d - 6);
        Repair.open(local(d, 20, 0));
        Test.assertEqual(sent, server.times(:sleep, d - 6));
    }
    return true;
}

(:test)
function aWatchOutOfMemoryEndsTheRunAtTheSecondDateItCannotRead(logger as Test.Logger) as Boolean {
    var d = Repair.today();
    var server = Repair.setUp(d, 10, [d - 7, d - 6, d - 5, d - 4, d - 3]);
    Repair.morningDone(d);
    server.code[:sleep] = -403;
    server.code[:hrv] = -403;
    Repair.open(local(d, 8, 0));
    // Five dates, two, one; four, two, one.
    Test.assertEqual(6, server.asked.size());
    Test.assert(Store.day(d - 7) == null && Store.day(d - 6) == null && Store.get("gh") == null);
    return true;
}

(:test)
function aHeartRateDateThatKeepsFailingStopsHoldingLaterNightsAndIsScoredOnceItAnswers(logger as Test.Logger) as Boolean {
    var d = Repair.today();
    // The date later answers with readings, or with a refusal that gives the night's estimate up.
    var ends = [null, 400];
    for (var i = 0; i < ends.size(); i++) {
        var server = Repair.setUp(d, 10, [d - 4, d - 3]);
        Repair.morningDone(d);
        var saved = Repair.scores(d - 2, d);
        // Only night d - 4 reads d - 5.
        server.badHr[d - 5] = 500;
        Repair.open(local(d, 8, 0));
        Test.assert(Store.day(d - 3)["rc"] == null);
        Repair.open(local(d, 14, 0));
        var dd = Store.day(d - 4);
        Test.assert(Repair.recovered(d - 3) && dd["rh"] == null && dd["rc"] == null && dd["sdb"] != null);
        // Nothing is left for a later open to settle before it reads today.
        Test.assert(Store.get("fillSettle") == null && Store.get(PersonalForegroundReads.PENDING).indexOf(d - 4) == 0);
        Test.assertEqual(2, server.times(:hr, d - 5));
        server.badHr = ends[i] == null ? {} : {d - 5 => ends[i]};
        Repair.morningDone(d + 1);
        Repair.open(local(d + 1, 8, 0));
        dd = Store.day(d - 4);
        Test.assert(dd["rc"] != null && (dd["rh"] == null) == (ends[i] != null));
        Test.assert(Store.get("fillSettle") == null && Store.get(PersonalForegroundReads.PENDING) == null);
        Test.assertEqual(saved.toString(), Repair.scores(d - 2, d).toString());
    }
    return true;
}

(:test)
function twoHeartRateDatesOfOneWindowThatFailedAreBothReadAgain(logger as Test.Logger) as Boolean {
    var d = Repair.today();
    var server = Repair.setUp(d, 10, [d - 3]);
    Repair.morningDone(d);
    server.badHr[d - 3] = 500;
    Repair.open(local(d, 8, 0));
    server.badHr = {d - 4 => 500};
    Repair.open(local(d, 14, 0));
    server.badHr = {};
    Repair.open(local(d + 1, 8, 0));
    Test.assert(Repair.recovered(d - 3));
    return true;
}
