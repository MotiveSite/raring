import Toybox.Application.Storage;
import Toybox.Communications;
import Toybox.Lang;
import Toybox.Test;

(:debug)
module WeightTestData {
    function summary(d, grams, fat, minute) {
        var dto = {"calendarDate" => Clock.iso(d), "weight" => grams.toFloat(), "bodyFat" => fat};
        if (minute != null) { dto["timestampGMT"] = Clock.start(d, 0).toLong() * 1000 + minute * 60000; }
        return {"summaryDate" => Clock.iso(d), "numOfWeightEntries" => 2, "latestWeight" => dto};
    }

    function reply(rows) { return {"dailyWeightSummaries" => rows}; }

    // Garmin's reply for one date as the closed app takes it, as text.
    function closed(d, grams, fat) {
        return "{\"dailyWeightSummaries\":[{\"summaryDate\":\"" + Clock.iso(d) + "\",\"numOfWeightEntries\":1," +
            "\"latestWeight\":{\"calendarDate\":\"" + Clock.iso(d) + "\",\"weight\":" + grams + ",\"bodyFat\":" + fat + "}}]}";
    }

    // Marks the dates older than the recent read as checked and empty, as a finished backfill does.
    function older(day) {
        var saved = Weight.load(Weight.revision());
        for (var d = day - Weight.DAYS + 1; d < day - Weight.CHUNK; d++) { saved["days"][d.toString()] = []; }
        Store.put(Weight.HISTORY_KEY, saved);
    }

    // The whole window checked at `at`: nothing for an automatic read to do.
    function held(day, at) {
        var rows = new [Weight.DAYS];
        for (var i = 0; i < rows.size(); i++) { rows[i] = []; }
        Weight.save(Weight.revision(), day, day - Weight.DAYS + 1, rows, at);
        Weight.asked(Weight.revision(), at);
    }

    function seed(now, revision) {
        var day = PersonalReads.today(now);
        Store.put(PersonalReads.KEY, {"version" => 1, "revision" => revision, "key" => "synthetic-weight-key"});
        Store.put(PersonalForegroundReads.IMPORTED, {"revision" => revision, "end" => day});
        Store.put("ga", now);
        return day;
    }

    function tail(day, since, now, revision) {
        var rows = new [14];
        for (var i = 0; i < 14; i++) { rows[i] = i == 13 - since ? [78200, 210] : []; }
        return Weight.save(revision, day, day - 13, rows, now);
    }
}

// The official read as Garmin answers it: grams, though its specification says
// kilograms. A morning check finds nothing; a later one finds yesterday's entry.
(:test)
function weightShowsALateManualEntryFromAGarminGramReply(logger as Test.Logger) as Boolean {
    fresh();
    var day = WeightTestData.seed(T0, 1);
    var net = new WeightTestTransport();
    Connect.transport = net;
    Connect.clock = T0;
    Nav.clock = T0;
    Weight.setUnit("kg");
    var topic = new Pages.BiggerTopic();
    var tail = Weight.tail(day);
    Test.assert(Weight.start(T0, tail, net.method(:done)));
    net.deliver(200, "header.payload.signature");
    net.deliver(200, WeightTestData.reply([]));
    Test.assert(biggerPage(topic, Nav.context(), :longer).indexOf("Wt scale ›") < 0);
    var empty = biggerPage(topic, Nav.context(), :weight);
    Test.assert(empty.indexOf("No Garmin weight") >= 0 && empty.indexOf("in the last 15 days") >= 0);

    Connect.clock = T0 + 240;
    Nav.clock = Connect.clock;
    Store.put("ga", Connect.clock);
    Test.assert(Weight.start(Connect.clock, tail, net.method(:done)));
    var entry = {"calendarDate" => Clock.iso(day - 1), "weight" => 70443.0, "bodyFat" => null,
        "sourceType" => "MANUAL", "timestampGMT" => Clock.start(day - 1, 0).toLong() * 1000 + 25200000};
    net.deliver(200, {"dailyWeightSummaries" => [{"summaryDate" => Clock.iso(day - 1), "numOfWeightEntries" => 1,
        "latestWeight" => entry}], "totalAverage" => {"weight" => 70443.0}});
    Test.assertEqual(200, net.status);
    var overview = biggerPage(topic, Nav.context(), :longer);
    Test.assert(overview.indexOf("70.4") >= 0 && overview.indexOf("Wt scale ›") >= 0);
    var page = biggerPage(topic, Nav.context(), :weight);
    Test.assert(page.indexOf("70.4 kg") >= 0 && page.indexOf("scale, " + Weight.date(day - 1)) >= 0 &&
        page.indexOf("Not enough for a trend") >= 0);
    Weight.setUnit("lb");
    Test.assert(biggerPage(topic, Nav.context(), :weight).indexOf("155.3 lb") >= 0);

    // After midnight the reading keeps its date and claims no trend.
    Nav.clock = T0 + Clock.DAY;
    page = biggerPage(topic, Nav.context(), :weight);
    Test.assert(page.indexOf("155.3 lb") >= 0 && page.indexOf("scale, " + Weight.date(day - 1)) >= 0 &&
        page.indexOf("Not checked today") >= 0);
    Weight.setUnit(:device);
    Nav.clock = null;
    fresh();
    return true;
}

// Kilograms, as specified, still decode; an impossible mass rejects the reply.
(:test)
function weightDecodesGramsAndKilograms(logger as Test.Logger) as Boolean {
    var day = 20800;
    var masses = [70443, 70443.0d, 70.443, 1000, 1001, 1000001, 0, null];
    var grams = [70443, 70443, 70443, 1000000, 1001, null, null, null];
    for (var i = 0; i < masses.size(); i++) {
        var rows = Weight.decode(WeightTestData.reply([{"summaryDate" => Clock.iso(day), "numOfWeightEntries" => 1,
            "latestWeight" => {"weight" => masses[i]}}]), day, day);
        Test.assert(grams[i] == null ? rows == null : rows[0][0] == grams[i]);
    }
    return true;
}

(:test)
function weightReadsDailyLatestAndOptionalFat(logger as Test.Logger) as Boolean {
    fresh();
    var day = Calendar.civil(2028, 2, 29);
    var early = WeightTestData.summary(day, 78300, 21.1, 360);
    var late = WeightTestData.summary(day, 78500, null, 721);
    var later = WeightTestData.summary(day + 2, 78000, 21.42, 360);
    var input = WeightTestData.reply([late, later, early, late]);
    input["totalAverage"] = {"weight" => 42};
    input["previousDateWeight"] = {"weight" => 50};
    var rows = Weight.decode(input, day, day + 2);
    Test.assert(rows != null && rows[0][0] == 78500 && rows[0][1] == null && rows[1].size() == 0);
    Test.assert(rows[2][0] == 78000 && rows[2][1] == 214);
    Test.assert(Weight.decode(WeightTestData.reply([]), day, day)[0].size() == 0);
    var bad = WeightTestData.summary(day + 2, 77000, 0, null);
    Test.assert(Weight.decode(WeightTestData.reply([bad]), day, day + 2)[2][1] == null);
    Test.assert(Weight.decode(WeightTestData.reply([later, bad]), day, day + 2) == null);
    Test.assert(Weight.decode(WeightTestData.reply([later]), day, day) == null);
    late["latestWeight"]["calendarDate"] = "2028-02-30";
    Test.assert(Weight.decode(WeightTestData.reply([late]), day, day) == null);
    Test.assert(Weight.decode({"totalAverage" => {"weight" => 78}}, day, day) == null);
    Test.assert(Weight.decode(WeightTestData.reply([{"summaryDate" => Clock.iso(day), "numOfWeightEntries" => 1}]), day, day) == null);
    return true;
}

(:test)
function weightHistoryReplacesCoveredDaysAndKeepsUnknownSeparate(logger as Test.Logger) as Boolean {
    fresh();
    var now = T0;
    var d = PersonalReads.today(now);
    var saved = Weight.save(1, d, d - 2, [[80100, 237], [], [79700, null]], now);
    Test.assert(Weight.fresh(saved, now) && !Weight.fresh(saved, now - 1));
    Test.assert(!Weight.fresh(saved, now + Clock.DAY));
    Test.assert(Weight.row(saved, d - 3) == null && Weight.row(saved, d - 1).size() == 0);
    Test.assert(Weight.latest(saved, d) == d && Weight.next(saved, d, 30)[1] == d - 3);
    saved = Weight.save(1, d, d - 1, [[79500, 220], []], now);
    Test.assert(Weight.row(saved, d - 2)[0] == 80100 && Weight.latest(saved, d) == d - 1);
    Weight.failed(1);
    saved = Weight.load(1);
    Test.assert(!Weight.fresh(saved, now) && Weight.row(saved, d - 1)[1] == 220);
    Test.assert(Weight.latest(Weight.load(2), d) == null);
    return true;
}

(:test)
function weightPreferencesAndHistoryRoundTripNativeStorage(logger as Test.Logger) as Boolean {
    fresh();
    var fake = Store.fake;
    var keys = [PersonalReads.KEY, Weight.HISTORY_KEY, Weight.NUDGE_KEY, Weight.UNIT_KEY, "weightReminder", "gb"];
    var previous = new [keys.size()];
    Store.fake = null;
    for (var i = 0; i < keys.size(); i++) { previous[i] = Storage.getValue(keys[i]); }
    try {
        for (var i = 0; i < keys.size(); i++) { Store.drop(keys[i]); }
        var now = T0;
        var d = PersonalReads.today(now);
        Store.put(PersonalReads.KEY, {"version" => 1, "revision" => 1, "key" => "synthetic-weight-storage"});
        var rows = Weight.decode(WeightTestData.reply([
            WeightTestData.summary(d - 8, 79300, null, 720), WeightTestData.summary(d - 7, 78200, 21.0, 720)
        ]), d - 13, d);
        Weight.save(1, d, d - 13, rows, now);
        var saved = Weight.load(1);
        Test.assert(Weight.fresh(saved, now) && Weight.latest(saved, d) == d - 7);
        Test.assert(Weight.row(saved, d - 8)[1] == null && Weight.row(saved, d - 7)[1] == 210);
        Test.assert(Weight.row(saved, d).size() == 0 && Weight.row(saved, d - 14) == null);
        for (var i = 0; i < 2; i++) {
            var unit = i == 0 ? "kg" : "lb";
            Weight.setUnit(unit);
            Test.assert(unit.equals(Storage.getValue(Weight.UNIT_KEY)) && unit.equals(Weight.unitSetting()));
            Test.assert(Weight.pounds() == (i == 1));
        }
        Weight.setUnit(:device);
        Test.assert(Storage.getValue(Weight.UNIT_KEY) == null);
        Test.assertEqual(0, Weight.interval());
        Weight.settings(7);
        Test.assertEqual(7, Storage.getValue("weightReminder"));
        Test.assert(Weight.show(saved, now)[1] && Weight.state()[0] == :shown);
        Test.assert(Storage.getValue(Weight.NUDGE_KEY)[0] instanceof Number);
        Weight.finish(:snooze, now);
        Test.assert(Weight.state()[0] == :snooze && !Weight.ready(now + Weight.COOLDOWN - 1));
        var later = now + Weight.COOLDOWN;
        WeightTestData.tail(d + 7, 7, later, 1);
        Test.assert(!Weight.show(Weight.load(1), later)[1] && Weight.state()[0] == :shownAgain);
        Weight.finish(:dismiss, later);
        Test.assert(Weight.state()[0] == :dismiss && !Weight.ready(later));
        Weight.settings(0);
        Test.assert(Weight.interval() == 0 && Weight.dashboard(later) == null);
        Test.assert(Weight.row(Weight.load(1), d - 8)[0] == 79300);
    } finally {
        for (var i = 0; i < keys.size(); i++) {
            if (previous[i] == null) { Store.drop(keys[i]); }
            else { Store.put(keys[i], previous[i]); }
        }
        Store.fake = fake;
    }
    return true;
}

(:test)
function weightIgnoresInvalidStoredFieldsWithoutLosingValidDates(logger as Test.Logger) as Boolean {
    fresh();
    var now = T0;
    var d = WeightTestData.seed(now, 1);
    var saved = WeightTestData.tail(d, 7, now, 1);
    Store.put(Weight.UNIT_KEY, 1);
    Store.put("weightReminder", "7");
    Store.put(Weight.NUDGE_KEY, [9, now, 1]);
    Test.assert(Weight.unitSetting() == null && Weight.interval() == 0 && Weight.ready(now));
    Store.put(Weight.NUDGE_KEY, [2]);
    Test.assert(Weight.ready(now));
    Store.put(Weight.NUDGE_KEY, [3, now, 2]);
    Test.assert(Weight.state()[0] == :ready && !Weight.ready(now));
    saved["days"][d.toString()] = ["78200", null];
    saved["days"][d - 1] = [79500, 210];
    saved["days"][(d - 2).toString()] = [79500, "21"];
    saved["first"] = "invalid";
    Test.assert(!Weight.fresh(saved, now) && Weight.row(saved, d) == null && Weight.row(saved, d - 2) == null);
    Test.assert(Weight.latest(saved, d) == d - 7);
    saved = Weight.save(1, d, d, [[79800, null]], now);
    Test.assert(!saved["days"].hasKey(d - 1) && Weight.latest(saved, d) == d && Weight.row(saved, d - 7)[0] == 78200);
    Store.put(Weight.HISTORY_KEY, {"revision" => 1, "days" => []});
    Test.assert(Weight.latest(Weight.load(1), d) == null);
    return true;
}

(:test)
function weightAndFatTrendsLimitNoiseAndRequireDatedSupport(logger as Test.Logger) as Boolean {
    fresh();
    var d = PersonalReads.today(T0);
    var rows = new [46];
    for (var i = 0; i < rows.size(); i++) {
        rows[i] = i % 2 == 1 && i != 45 ? [] : [80500 - i * 30, i % 4 == 2 ? null : 240 - i / 2];
    }
    rows[18] = [82500, 270];
    var saved = Weight.save(1, d, d - 45, rows, T0);
    var s = Weight.series(saved, d, Weight.WEIGHT);
    var spike = null;
    for (var i = 0; i < s.size(); i++) { if (s[i][0] == d - 27) { spike = s[i]; } }
    Test.assert(spike[1] == 82500 && spike[2] < 80500 && spike[3]);
    Test.assert(s[s.size() - 1][2] < 79800);
    Test.assert(Weight.change(saved, s, d, 7)[0] < 0 && Weight.change(saved, s, d, 30)[0] < 0);
    Test.assert(Weight.change(saved, s, d + 4, 7) == null);
    saved["days"].remove((d - 12).toString());
    Test.assert(Weight.change(saved, s, d, 30) == null);
    var fat = Weight.series(saved, d, Weight.FAT);
    Test.assert(fat.size() < s.size() && fat[fat.size() - 1][1] == 218);
    Test.assert(Weight.change(saved, fat, d, 30) == null);
    Test.assert(Weight.fmt(78500, Weight.WEIGHT, false, false).equals("78.5"));
    Test.assert(Weight.fmt(78500, Weight.WEIGHT, true, false).equals("173.1"));
    Test.assert(Weight.fmt(-4, Weight.FAT, true, true).equals("-0.4") && Weight.units(Weight.FAT, true, true).equals("pp"));
    Test.assert(Weight.fmt(-10, Weight.WEIGHT, false, true).equals("0.0"));
    saved = WeightTestData.tail(d, 0, T0, 2);
    s = Weight.series(saved, d, Weight.WEIGHT);
    Test.assert(s.size() == 1 && s[0][2] == null && Weight.change(saved, s, d, 7) == null);
    return true;
}

(:test)
function weightNudgesRequireFreshCoverageAndDoNotRepeat(logger as Test.Logger) as Boolean {
    fresh();
    var now = T0;
    var d = WeightTestData.seed(now, 1);
    var saved = WeightTestData.tail(d, 7, now, 1);
    Test.assert(Weight.interval() == 0 && Weight.show(saved, now) == null);
    Weight.settings(7);
    Test.assert(Weight.cue(saved, now + Clock.DAY, 7) == null);
    Weight.failed(1);
    Test.assert(Weight.dashboard(now) == :check);
    saved = Weight.save(1, d, d - 1, [[], []], now);
    Test.assert(Weight.show(saved, now) == null);
    saved = WeightTestData.tail(d, 6, now, 1);
    Test.assert(Weight.show(saved, now) == null);
    saved = WeightTestData.tail(d, 7, now, 1);
    Store.put("gb", now);
    Test.assert(Weight.dashboard(now) == null && Weight.show(saved, now) == null);
    Store.drop("gb");
    Test.assert(Weight.show(saved, now)[1] == true);
    Test.assert(Weight.show(saved, now) == null);
    Weight.finish(:snooze, now);
    Test.assert(Weight.show(saved, now) == null);
    saved = WeightTestData.tail(d + 6, 13, now + 6 * Clock.DAY, 1);
    Test.assert(Weight.show(saved, now + 6 * Clock.DAY) == null);
    saved = WeightTestData.tail(d + 7, 14, now + 7 * Clock.DAY, 1);
    Test.assert(Weight.show(saved, now + 7 * Clock.DAY)[1] == false);
    Test.assert(Weight.show(saved, now + 7 * Clock.DAY) == null);
    Weight.finish(:snooze, now + 7 * Clock.DAY);
    Test.assert(Weight.state()[0] == :shownAgain);
    Weight.finish(:dismiss, now + 7 * Clock.DAY);
    Test.assert(Weight.show(saved, now + 7 * Clock.DAY) == null);
    saved = WeightTestData.tail(d + 7, 0, now + 7 * Clock.DAY, 1);
    Weight.observe(saved, now + 7 * Clock.DAY);
    Test.assert(Weight.state()[0] == :ready);
    Weight.settings(0);
    Test.assert(Weight.show(saved, now + 7 * Clock.DAY) == null);
    Weight.settings(4);
    saved = WeightTestData.tail(d + 14, 4, now + 14 * Clock.DAY, 1);
    Test.assert(Weight.cue(saved, now + 14 * Clock.DAY, Weight.interval())[0] == d + 10);
    Weight.settings(14);
    saved = WeightTestData.tail(d + 24, 14, now + 24 * Clock.DAY, 1);
    var reminder = Weight.cue(saved, now + 24 * Clock.DAY, Weight.interval());
    Test.assert(reminder[0] == null && reminder[3] == d + 11);
    return true;
}

(:test)
function dashboardWeightCheckNeverTakesTheSyncNowSlot(logger as Test.Logger) as Boolean {
    syncDay(true);
    var now = Nav.clock;
    var day = PersonalReads.today(now);
    var revision = Weight.revision();
    Weight.settings(7);
    Test.assert(Weight.dashboard(now) == :check);
    WeightTestData.tail(day - 1, 6, now - Clock.DAY, revision);
    Test.assert(Weight.dashboard(now) == :check);
    var chart = new Weight.Chart();
    chart.onShow();
    chart.range(2);
    chart.onHide();
    Menu._menu = Menu.build(now);
    Test.assertEqual(0, Menu._menu.findItemById(:sync));
    Test.assertEqual(2, Menu._menu.findItemById(:weightCheck));
    var net = Connect.transport;
    Test.assert(net.calls.size() == 0 && Store.get("gh") == null);
    Menu.choose(Menu._menu.getItem(0));
    Test.assert(Menu.syncing);
    Test.assert(!Weight.start(now, Weight.tail(day), null));
    catchUpTicks();
    // Sync now reads the recent weights itself.
    Test.assert(net.calls.size() == 6 && net.count(Weight.PATH) == 1 && !Menu.syncing);
    fresh();
    return true;
}

(:test)
function checkInRejectsOldPartialAndAbandonedWeightEvidence(logger as Test.Logger) as Boolean {
    fresh();
    var day = WeightTestData.seed(T0, 1);
    Weight.settings(14);
    Weight.save(1, day - 30, day - 30, [[78200, 210]], T0 - 30 * Clock.DAY);
    var saved = Weight.save(1, day, day - 1, [[], []], T0);
    Test.assert(Weight.cue(saved, T0, 14) == null && Weight.dashboard(T0) == :check);
    saved = WeightTestData.tail(day, 14, T0, 1);
    var verified = Weight.cue(saved, T0, 14);
    Test.assert(Weight.row(saved, day - 21) == null && verified[0] == null && verified[3] == day - 13);
    var complete = new [15];
    for (var i = 0; i < complete.size(); i++) { complete[i] = i == 0 ? [78200, 210] : []; }
    saved = Weight.save(1, day, day - 14, complete, T0);
    Test.assert(Weight.dashboard(T0) == :checkIn && Weight.cue(saved, T0, 14)[2] == T0);
    Test.assert(Weight.dashboard(T0 + 240) == :check && Weight.cue(saved, T0 + 240, 14) == null);
    Test.assert(Weight.dashboard(T0 + Clock.DAY) == :check);
    var net = new WeightTestTransport();
    Connect.transport = net;
    Connect.clock = T0 + 10;
    Test.assert(Weight.start(Connect.clock, Weight.tail(day), net.method(:done)));
    Test.assert(Weight.dashboard(Connect.clock) == :check);
    net.deliver(200, "header.payload.signature");
    Connect.clock += Connect.HOLD + 1;
    net.deliver(500, null);
    Test.assert(!Weight.fresh(Weight.load(1), Connect.clock));
    Connect.clock = T0 + 240;
    Store.put("ga", Connect.clock);
    Test.assert(Weight.start(Connect.clock, Weight.tail(day), net.method(:done)));
    net.deliver(200, WeightTestData.reply([WeightTestData.summary(day, 77500, null, 600)]));
    Test.assert(Weight.dashboard(Connect.clock) == null);
    fresh();
    return true;
}

(:test)
function dismissAndReopenCanCheckAFutureLapseWithoutWeightChart(logger as Test.Logger) as Boolean {
    fresh();
    var day = WeightTestData.seed(T0, 1);
    Weight.settings(7);
    var later = T0 + 8 * Clock.DAY;
    var saved = WeightTestData.tail(day, 7, T0, 1);
    Test.assert(Weight.show(saved, T0) != null);
    Weight.finish(:dismiss, T0);
    Test.assert(Weight.dashboard(T0 + Weight.COOLDOWN - 1) == null);
    Test.assert(Weight.dashboard(later) == :check && Weight.interval() == 7);
    var net = new WeightTestTransport();
    Connect.transport = net;
    Connect.clock = later;
    Nav.clock = later;
    WeightTestData.seed(later, 1);
    Test.assert(Weight.start(later, Weight.tail(day + 8), net.method(:done)));
    net.deliver(200, "header.payload.signature");
    net.deliver(200, WeightTestData.reply([WeightTestData.summary(day + 1, 78000, null, 500)]));
    Test.assert(Weight.show(Weight.load(1), later)[0] == day + 1);
    Weight.finish(:dismiss, later);
    Weight.settings(0);
    Test.assert(Weight.dashboard(later + 8 * Clock.DAY) == null);
    fresh();
    return true;
}

(:test)
function weightReadLeavesTheSlotForAnImminentMorningRead(logger as Test.Logger) as Boolean {
    fresh();
    var day = WeightTestData.seed(T0, 1);
    var net = new WeightTestTransport();
    Connect.transport = net;
    Nav.clock = T0 + PersonalReads.OPEN_GAP - 1;
    Connect.clock = Nav.clock;
    Test.assert(!PersonalForegroundReads.due(Nav.clock, true) && Weight.morningAt(Nav.clock) == Nav.clock + 1);
    Test.assert(!Weight.start(Nav.clock, Weight.tail(day), net.method(:done)) && net.count == 0);
    Nav.clock++;
    Connect.clock = Nav.clock;
    PersonalForegroundReads.expire();
    Test.assert(net.count == 1 && net.request.find(PersonalReads.TOKEN) != null);
    net.deliver(200, "header.payload.signature");
    Test.assert(net.count == 2 && net.request.find("/sleep-service/") != null);
    fresh();
    return true;
}

(:test)
function morningWakeSurvivesBackToDashboardCatchUp(logger as Test.Logger) as Boolean {
    var net = reserveImminentMorning();
    var due = Nav.clock + 1;
    PersonalForegroundReads.expire();
    Test.assert(PersonalForegroundReads._morningAt == due && net.count == 0);

    // Returning from Check weight reveals the root and starts another catch-up.
    Nav.catchUp();
    Nav.step();
    Test.assert(Nav.boot != null);
    Nav.clock = due;
    Connect.clock = due;
    PersonalForegroundReads.expire();
    PersonalForegroundReads.expire();
    Test.assert(net.count == 0 && PersonalForegroundReads._morningAt == null && PersonalForegroundReads._morning != null);
    Test.assert(catchUpTicks() > 0 && Nav.boot == null);
    Test.assert(net.count == 1 && net.request.find(PersonalReads.TOKEN) != null);
    net.deliver(200, "header.payload.signature");
    Test.assert(net.count == 2 && net.request.find("/sleep-service/") != null);
    net.deliver(503, null);
    Test.assertEqual(due, Store.get("ga"));

    Nav.clock += PersonalReads.OPEN_GAP;
    Connect.clock = Nav.clock;
    Nav.catchUp();
    catchUpTicks();
    PersonalForegroundReads.expire();
    // Still missing: it asked again by itself, on the token it has.
    Test.assert(net.count == 3 && net.request.find("/sleep-service/") != null);
    fresh();
    return true;
}

(:test)
function deferredMorningRespectsNewHoldAndBackoff(logger as Test.Logger) as Boolean {
    checkDeferredMorningGate("gh", Connect.HOLD + 1);
    checkDeferredMorningGate("gb", Connect.BACKOFF);
    fresh();
    return true;
}

(:debug)
function reserveImminentMorning() {
    syncDay(true);
    // An app that has been open for a while.
    PersonalReads.fresh = false;
    var before = Nav.clock;
    var day = WeightTestData.seed(before, Weight.revision());
    Store.drop("personalMorning");
    PersonalAppHost._opened = true;
    var net = new WeightTestTransport();
    Connect.transport = net;
    Nav.clock = before + PersonalReads.OPEN_GAP - 1;
    Connect.clock = Nav.clock;
    Test.assert(!Weight.start(Nav.clock, Weight.tail(day), net.method(:done)));
    return net;
}

(:debug)
function checkDeferredMorningGate(key, wait) {
    var net = reserveImminentMorning();
    var due = Nav.clock + 1;
    Nav.catchUp();
    Nav.clock = due;
    Connect.clock = due;
    PersonalForegroundReads.expire();
    Store.put(key, due);
    catchUpTicks();
    Test.assert(net.count == 0 && PersonalForegroundReads._morningAt == due + wait);
    Nav.clock = due + wait - 1;
    Connect.clock = Nav.clock;
    PersonalForegroundReads.expire();
    Test.assert(net.count == 0 && PersonalForegroundReads._morningAt == due + wait);
    Nav.clock++;
    Connect.clock = Nav.clock;
    PersonalForegroundReads.expire();
    Test.assert(net.count == 1 && net.request.find(PersonalReads.TOKEN) != null);
    net.deliver(200, "header.payload.signature");
    Test.assert(net.count == 2 && net.request.find("/sleep-service/") != null);
    net.deliver(503, null);
    PersonalForegroundReads.expire();
    // Still missing with the app open: the next ask is booked.
    Test.assert(net.count == 2 && PersonalForegroundReads._morningAt == Nav.clock + PersonalReads.OPEN_GAP);
}

(:debug)
function morningWaitingOnAge(net) {
    Store.drop("fx");
    Nav.catchUp();
    Nav.step();
    Test.assert(PersonalForegroundReads.weekly(Nav.clock, net.method(:done), false, true));
    net.deliver(200, "header.payload.signature");
    Test.assert(net.count == 2 && net.request.find("fitnessage-service") != null);
    var gate = Nav.clock + Connect.HOLD + 1;
    Nav.clock++;
    Connect.clock = Nav.clock;
    PersonalForegroundReads.expire();
    Test.assert(PersonalForegroundReads._morningAt == null && PersonalForegroundReads._morning != null);
    catchUpTicks();
    Test.assert(net.count == 2 && PersonalForegroundReads._morningAt == gate);
    return gate;
}

(:test)
function pendingMorningSurvivesLate429AndRevisedDeadline(logger as Test.Logger) as Boolean {
    var net = reserveImminentMorning();
    var gate = morningWaitingOnAge(net);
    var pending = PersonalForegroundReads._morning;
    var stale = net.reply;
    Nav.clock = gate - 1;
    Connect.clock = Nav.clock;
    net.deliver(429, null);
    var backoff = Nav.clock + Connect.BACKOFF;
    Test.assert(PersonalForegroundReads._morning == pending && PersonalForegroundReads._morningAt == backoff);
    Nav.clock = gate;
    Connect.clock = Nav.clock;
    stale.invoke(200, null);
    PersonalForegroundReads.expire();
    Test.assert(net.count == 2 && Store.get("fx") == null && PersonalForegroundReads._morningAt == backoff);

    // Another reader's late 429 extends backoff after our new deadline was set.
    Nav.clock = backoff - 1;
    Connect.clock = Nav.clock;
    Store.put("gb", Nav.clock);
    PersonalForegroundReads.expire();
    Test.assert(net.count == 2 && PersonalForegroundReads._morningAt == backoff);
    var later = Nav.clock + Connect.BACKOFF;
    Nav.clock = backoff;
    Connect.clock = Nav.clock;
    PersonalForegroundReads.expire();
    Test.assert(net.count == 2 && PersonalForegroundReads._morning == pending && PersonalForegroundReads._morningAt == later);

    Nav.catchUp();
    Nav.clock = later - 1;
    Connect.clock = Nav.clock;
    PersonalForegroundReads.expire();
    Test.assert(net.count == 2);
    Nav.clock = later;
    Connect.clock = Nav.clock;
    PersonalForegroundReads.expire();
    PersonalForegroundReads.expire();
    Test.assert(net.count == 2 && PersonalForegroundReads._morning == pending && PersonalForegroundReads._morningAt == null);
    catchUpTicks();
    Test.assert(net.count == 3 && net.request.find("/sleep-service/") != null);
    net.deliver(503, null);
    PersonalForegroundReads.expire();
    Test.assert(net.count == 3 && PersonalForegroundReads._morningAt == Nav.clock + PersonalReads.OPEN_GAP);
    fresh();
    return true;
}

(:test)
function pendingMorningUsesShorterGateAfterAgeReply(logger as Test.Logger) as Boolean {
    var net = reserveImminentMorning();
    var gate = morningWaitingOnAge(net);
    net.deliver(503, null);
    var earlier = gate - Connect.HOLD - 1 + Connect.GAP;
    Test.assert(net.count == 2 && PersonalForegroundReads._morningAt == earlier);
    Nav.clock = earlier - 1;
    Connect.clock = Nav.clock;
    PersonalForegroundReads.expire();
    Test.assert(net.count == 2);
    Nav.clock = earlier;
    Connect.clock = Nav.clock;
    PersonalForegroundReads.expire();
    Test.assert(net.count == 3 && net.request.find("/sleep-service/") != null);
    fresh();
    return true;
}

(:test)
function previousMorningWakeIsSatisfiedByAnotherAttempt(logger as Test.Logger) as Boolean {
    var net = reserveImminentMorning();
    Nav.clock++;
    Connect.clock = Nav.clock;
    Test.assert(openedRead(Nav.clock));
    net.deliver(503, null);
    // A delayed callback cannot turn the old intent into the next morning attempt.
    Nav.clock += PersonalReads.OPEN_GAP;
    Connect.clock = Nav.clock;
    Test.assert(PersonalForegroundReads.due(Nav.clock, true));
    PersonalForegroundReads.expire();
    // The old wake is dropped, and a new one booked from the attempt that was made.
    Test.assert(net.count == 1 && PersonalForegroundReads._morning != null && PersonalForegroundReads._morning.due == Nav.clock);
    fresh();
    return true;
}

(:test)
function pendingMorningCancelsOnStopRotationOrAppExit(logger as Test.Logger) as Boolean {
    for (var i = 0; i < 3; i++) {
        var net = reserveImminentMorning();
        var due = Nav.clock + 1;
        // A stopped connection, different key, or app exit cannot inherit this wake.
        if (i == 0) { Store.put(PersonalReads.STOPPED, Weight.revision()); }
        else if (i == 1) {
            Store.put(PersonalReads.KEY, {"version" => 1, "revision" => Weight.revision() + 1, "key" => "synthetic-rotated-morning"});
        } else { PersonalAppHost.exit(); }
        Nav.clock = due;
        Connect.clock = due;
        PersonalForegroundReads.expire();
        // A new key gets a wake of its own.
        Test.assert(net.count == 0 && (PersonalForegroundReads._morning != null) == (i == 1));
        if (i == 2) {
            // A new app open evaluates its ordinary reads, not the cancelled alarm.
            PersonalAppHost.enter();
            Nav.catchUp();
            catchUpTicks();
            Test.assert(net.count == 1 && net.request.find(PersonalReads.TOKEN) != null);
            net.deliver(503, null);
            PersonalForegroundReads.expire();
            Test.assert(net.count == 1);
        }
    }
    fresh();
    return true;
}

(:test)
function syncNowQueuedBehindWeightWinsAtTheFirstSafeAdmission(logger as Test.Logger) as Boolean {
    syncDay(true);
    PersonalReads.fresh = false;
    var now = Nav.clock;
    var day = PersonalReads.today(now);
    WeightTestData.seed(now, Weight.revision());
    var net = new WeightTestTransport();
    Connect.transport = net;
    Test.assert(Weight.start(now, Weight.tail(day), net.method(:done)));
    net.deliver(200, "header.payload.signature");
    Test.assertEqual(:syncing, Menu.sync(now, null));
    Test.assert(Menu.line(now).equals("Sync queued") && net.count == 2);
    net.deliver(429, null);
    Nav.clock = now + Connect.GAP;
    Connect.clock = Nav.clock;
    PersonalForegroundReads.expire();
    Test.assert(net.count == 2 && Menu.line(Nav.clock).equals("Queued · Garmin wait"));
    Nav.clock = now + Connect.HOLD + 1;
    Connect.clock = Nav.clock;
    PersonalForegroundReads.expire();
    Test.assert(net.count == 2 && PersonalForegroundReads._syncAt == now + Connect.BACKOFF);
    Nav.clock = now + Connect.BACKOFF;
    Connect.clock = Nav.clock;
    PersonalForegroundReads.expire();
    catchUpTicks();
    Test.assert(net.count == 3 && net.request.find("/sleep-service/") != null);
    fresh();
    return true;
}

(:test)
function queuedSyncSharesTheDeadlineOfAnUnansweredWeightRead(logger as Test.Logger) as Boolean {
    checkQueuedSyncAtWeightExpiry(false);
    checkQueuedSyncAtWeightExpiry(true);
    fresh();
    return true;
}

(:debug)
function checkQueuedSyncAtWeightExpiry(failCatchUp) {
    syncDay(true);
    PersonalReads.fresh = false;
    var now = Nav.clock;
    var day = PersonalReads.today(now);
    WeightTestData.seed(now, Weight.revision());
    var net = new WeightTestTransport();
    Connect.transport = net;
    Test.assert(Weight.start(now, Weight.tail(day), net.method(:done)));
    net.deliver(200, "header.payload.signature");
    var late = net.reply;
    Test.assertEqual(:syncing, Menu.sync(now, null));
    Test.assertEqual(now + Connect.HOLD + 1, PersonalForegroundReads._syncAt);
    Nav.clock = now + Connect.HOLD;
    Connect.clock = Nav.clock;
    PersonalForegroundReads.expire();
    Test.assert(net.count == 2 && Store.get("gh") == now && Nav.after == null);
    Store.drop("personalMorning");
    Store.put("ga", now + Connect.HOLD + 1 - PersonalReads.OPEN_GAP);
    PersonalAppHost._opened = true;
    Nav.catchUp();
    Nav.step();
    var collection = Nav.boot;
    Nav.clock++;
    Connect.clock = Nav.clock;
    Test.assert(collection != null && PersonalForegroundReads.due(Nav.clock, true));
    PersonalForegroundReads.expire();
    Test.assert(net.count == 2 && Store.get("gh") == Nav.clock && Nav.after != null && Nav.boot == collection);
    late.invoke(200, WeightTestData.reply([]));
    Test.assert(!Weight.fresh(Weight.load(Weight.revision()), Nav.clock));
    if (failCatchUp) { Nav._collection = new BrokenWeightCatchUp(); }
    catchUpTicks();
    Test.assert(Menu.syncing == !failCatchUp && Nav.after == null);
    Test.assert(net.count == 3 && net.request.find("/sleep-service/") != null);
    net.deliver(500, null);
    Test.assert(!Menu.syncing && Store.get("gh") == null);
    Nav.catchUp();
    catchUpTicks();
    PersonalForegroundReads.expire();
    Test.assert(net.count == 3 && Store.get("ga") == Nav.clock && PersonalForegroundReads._syncAt == null && PersonalForegroundReads._morningAt == Nav.clock + PersonalReads.OPEN_GAP);
}

// A key, a finished import and an open gate, at `t`.
(:debug)
function weightVisitor() {
    fresh();
    WeightTestData.seed(T0, 1);
    var net = new WeightTestTransport();
    Connect.transport = net;
    Weight.setUnit("kg");
    weightVisitAt(T0);
    WeightTestData.older(PersonalReads.today(T0));
    return net;
}

// Moves the clock with last night still just asked for, so no morning read is due.
(:debug)
function weightVisitAt(t) {
    Nav.clock = t;
    Connect.clock = t;
    Store.put("ga", t);
}

(:debug)
function weightAnswer(net, rows) {
    if (net.request.find(PersonalReads.TOKEN) != null) { net.deliver(200, "header.payload.signature"); }
    net.deliver(200, WeightTestData.reply(rows));
}

(:debug)
function weightChecked(day, at, readings) {
    var rows = new [15];
    for (var i = 0; i < 15; i++) {
        var mass = readings[14 - i];
        rows[i] = mass == null ? [] : [mass, null];
    }
    Weight.save(1, day, day - 14, rows, at);
}

(:test)
function weightVisitShowsYesterdaysReadingAfterAnEmptyCheck(logger as Test.Logger) as Boolean {
    var net = weightVisitor();
    var day = PersonalReads.today(T0);
    weightChecked(day - 1, T0 - Clock.DAY, {});
    var topic = new Pages.BiggerTopic();
    var overview = biggerPage(topic, Nav.context(), :longer);
    Test.assert(net.count == 1 && overview.indexOf("checking") >= 0);
    weightAnswer(net, [WeightTestData.summary(day - 1, 70443, null, 420)]);
    Test.assert(net.request.find(Weight.PATH + Clock.iso(day - 14) + "/" + Clock.iso(day)) != null);
    overview = biggerPage(topic, Nav.context(), :longer);
    Test.assert(overview.indexOf("70.4") >= 0 && overview.indexOf("checking") < 0);
    var page = biggerPage(topic, Nav.context(), :weight);
    Test.assert(page.indexOf("70.4 kg") >= 0 && page.indexOf("scale, " + Weight.date(day - 1)) >= 0 &&
        page.indexOf("Checking Garmin") < 0);
    // Today is still empty, but it was just asked for: redraws and navigation ask nothing.
    weightVisitAt(T0 + Connect.GAP);
    biggerPage(topic, Nav.context(), :fat);
    biggerPage(new Pages.BiggerTopic(), Nav.context(), :longer);
    drawn(new Weight.Chart(), new WeekDc());
    Test.assert(net.count == 2);
    weightVisitAt(T0 + Weight.AGAIN);
    biggerPage(topic, Nav.context(), :longer);
    Test.assert(net.count == 3);
    fresh();
    return true;
}

(:test)
function weightVisitKeepsStaleReadingsUpWhileItAsksOnce(logger as Test.Logger) as Boolean {
    var net = weightVisitor();
    var day = PersonalReads.today(T0);
    weightChecked(day - 1, T0 - Clock.DAY, {2 => 71000});
    var topic = new Pages.BiggerTopic();
    var page = biggerPage(topic, Nav.context(), :weight);
    Test.assert(net.count == 1 && page.indexOf("71.0 kg") >= 0 && page.indexOf("Checking Garmin") >= 0);
    biggerPage(topic, Nav.context(), :longer);
    biggerPage(topic, Nav.context(), :fat);
    biggerPage(new Pages.BiggerTopic(), Nav.context(), :weight);
    drawn(new Weight.Chart(), new WeekDc());
    Test.assert(net.count == 1);
    weightAnswer(net, [WeightTestData.summary(day, 70500, null, 420)]);
    page = biggerPage(topic, Nav.context(), :weight);
    Test.assert(page.indexOf("70.5 kg") >= 0 && page.indexOf("Checking Garmin") < 0);
    // Today's reading is held: it is asked about again only after two hours.
    weightVisitAt(T0 + Weight.AGAIN);
    biggerPage(topic, Nav.context(), :weight);
    Test.assert(net.count == 2);
    // Other Bigger picture pages ask for nothing.
    weightVisitAt(T0 + Clock.DAY);
    biggerPage(topic, Nav.context(), :rhr);
    biggerPage(topic, Nav.context(), :vo2);
    Test.assert(net.count == 2);
    biggerPage(topic, Nav.context(), :weight);
    Test.assert(net.count == 3);
    fresh();
    return true;
}

(:test)
function weightVisitSaysWhenThereIsNothingOrTheCheckFailed(logger as Test.Logger) as Boolean {
    var net = weightVisitor();
    var topic = new Pages.BiggerTopic();
    var page = biggerPage(topic, Nav.context(), :weight);
    Test.assert(page.indexOf("No Garmin weight") >= 0 && page.indexOf("Checking Garmin") >= 0);
    weightAnswer(net, []);
    page = biggerPage(topic, Nav.context(), :weight);
    Test.assert(page.indexOf("in the last 100 days") >= 0 && page.indexOf("0.0 kg") < 0);

    weightVisitAt(T0 + Weight.AGAIN);
    biggerPage(topic, Nav.context(), :weight);
    Test.assert(net.count == 3);
    net.deliver(500, null);
    page = biggerPage(topic, Nav.context(), :weight);
    Test.assert(net.count == 3 && page.indexOf("Couldn't check Garmin") >= 0 && page.indexOf("Checking Garmin") < 0);
    // The failure holds through redraws and a reopened app.
    weightVisitAt(T0 + 2 * Weight.AGAIN - 1);
    biggerPage(new Pages.BiggerTopic(), Nav.context(), :longer);
    drawn(new Weight.Chart(), new WeekDc());
    Test.assert(net.count == 3 && PersonalForegroundReads._weightAt == null);
    weightVisitAt(T0 + 2 * Weight.AGAIN);
    biggerPage(topic, Nav.context(), :weight);
    Test.assert(net.count == 4);
    fresh();
    return true;
}

(:test)
function weightVisitNeedsAKeyGarminStillTakes(logger as Test.Logger) as Boolean {
    fresh();
    var net = new WeightTestTransport();
    Connect.transport = net;
    weightVisitAt(T0);
    var topic = new Pages.BiggerTopic();
    var page = biggerPage(topic, Nav.context(), :weight);
    biggerPage(topic, Nav.context(), :longer);
    Test.assert(net.count == 0 && page.indexOf("Connect Garmin") >= 0 && Store.get(Weight.HISTORY_KEY) == null);

    WeightTestData.seed(T0, 1);
    Store.put("gb", T0);
    biggerPage(topic, Nav.context(), :weight);
    Test.assert(net.count == 0 && PersonalForegroundReads._weightAt == null);
    Store.drop("gb");

    biggerPage(topic, Nav.context(), :weight);
    net.deliver(401, null);
    page = biggerPage(topic, Nav.context(), :weight);
    Test.assert(net.count == 1 && page.indexOf("Garmin sync stopped") >= 0);
    weightVisitAt(T0 + Clock.DAY);
    biggerPage(topic, Nav.context(), :longer);
    drawn(new Weight.Chart(), new WeekDc());
    Test.assert(net.count == 1);
    fresh();
    return true;
}

(:test)
function weightVisitWaitsForTheSlotAndEssentialReads(logger as Test.Logger) as Boolean {
    var net = weightVisitor();
    var topic = new Pages.BiggerTopic();
    Store.put("gr", T0 - 10);
    var page = biggerPage(topic, Nav.context(), :weight);
    Test.assert(net.count == 0 && page.indexOf("Checking Garmin") < 0 && page.indexOf("Not checked yet") >= 0);
    Test.assert(PersonalForegroundReads._weightAt != null && Weight.load(1)["tried"] == null);

    weightVisitAt(T0 + Connect.GAP);
    Store.put("gh", Connect.clock);
    biggerPage(topic, Nav.context(), :weight);
    Test.assert(net.count == 0);
    Connect.free();
    Menu.syncing = true;
    biggerPage(topic, Nav.context(), :weight);
    Menu.syncing = false;
    Store.drop(PersonalForegroundReads.IMPORTED);
    biggerPage(topic, Nav.context(), :weight);
    Test.assert(net.count == 0);
    WeightTestData.seed(T0, 1);

    // Last night is due: it keeps its place and the weight read waits.
    Store.put("ga", Connect.clock - PersonalReads.OPEN_GAP);
    biggerPage(topic, Nav.context(), :weight);
    Test.assert(net.count == 0 && PersonalForegroundReads._morning != null);
    PersonalForegroundReads.clearMorning();

    Store.put("ga", Connect.clock);
    page = biggerPage(topic, Nav.context(), :weight);
    Test.assert(net.count == 1 && page.indexOf("Checking Garmin") >= 0);
    fresh();
    return true;
}

(:test)
function checkGarminStillWorksBesideAVisitsRead(logger as Test.Logger) as Boolean {
    var net = weightVisitor();
    var day = PersonalReads.today(T0);
    var topic = new Pages.BiggerTopic();
    var chart = new Weight.Chart();
    chart.check();
    chart.onShow();
    Test.assert(net.count == 1);
    weightAnswer(net, []);
    // The wearer's check stands in for the visit's.
    weightVisitAt(T0 + Connect.GAP);
    biggerPage(topic, Nav.context(), :longer);
    Test.assert(net.count == 2);

    // Chosen while a visit's read is out, it runs once the slot opens.
    var t = T0 + Weight.AGAIN;
    weightVisitAt(t);
    biggerPage(topic, Nav.context(), :longer);
    Test.assert(net.count == 3);
    chart.check();
    chart.onShow();
    var dc = new WeekDc();
    drawn(chart, dc);
    Test.assert(net.count == 3 && weightWrote(dc, "Checking Garmin"));
    net.deliver(200, WeightTestData.reply([]));
    drawn(chart, new WeekDc());
    Test.assert(net.count == 3);
    weightVisitAt(t + Connect.GAP);
    drawn(chart, new WeekDc());
    Test.assert(net.count == 4);
    net.deliver(200, WeightTestData.reply([WeightTestData.summary(day, 70500, null, 420)]));
    weightVisitAt(t + 2 * Connect.GAP);
    drawn(chart, new WeekDc());
    Test.assert(net.count == 4);
    fresh();
    return true;
}

(:debug)
function weightWrote(dc, text) {
    for (var i = 0; i < dc.text.size(); i++) { if (dc.text[i][1].equals(text)) { return true; } }
    return false;
}

(:test)
function checkInOpenedDuringAVisitsReadGetsItsAnswer(logger as Test.Logger) as Boolean {
    var net = weightVisitor();
    var day = PersonalReads.today(T0);
    weightChecked(day - 1, T0 - Clock.DAY, {10 => 71000});
    Weight.settings(7);
    biggerPage(new Pages.BiggerTopic(), Nav.context(), :longer);
    var view = new Weight.CheckIn();
    view.onShow();
    Test.assert(net.count == 1 && Weight.follow != null);
    weightAnswer(net, [WeightTestData.summary(day - 11, 71000, null, 420)]);
    Test.assert(net.count == 2 && Weight.follow == null && Weight.state()[0] == :shown);
    fresh();
    return true;
}

(:test)
function weightVisitLeavesAFreshCacheUntilGarminFails(logger as Test.Logger) as Boolean {
    var net = weightVisitor();
    var day = PersonalReads.today(T0);
    var rows = new [44];
    for (var i = 0; i < rows.size(); i++) { rows[i] = i == 43 ? [] : [80000 - i * 40, null]; }
    Weight.save(1, day, day - 43, rows, T0);
    var topic = new Pages.BiggerTopic();
    var page = biggerPage(topic, Nav.context(), :weight);
    Test.assert(net.count == 1 && page.indexOf("trend, 6 months") < 0);
    topic.tap(null, Nav.context(), 130, 220, :weight);
    page = biggerPage(topic, Nav.context(), :weight);
    Test.assert(page.indexOf("trend, 1 month") >= 0 && page.indexOf("Checking Garmin") < 0);
    net.deliver(200, "header.payload.signature");
    net.deliver(500, null);
    page = biggerPage(topic, Nav.context(), :weight);
    Test.assert(page.indexOf("trend, 1 month") < 0 && page.indexOf("Couldn't check Garmin") >= 0);
    fresh();
    return true;
}

(:test)
function weightVisitThatGivesWayAsksAgain(logger as Test.Logger) as Boolean {
    var net = weightVisitor();
    var topic = new Pages.BiggerTopic();
    biggerPage(topic, Nav.context(), :weight);
    // Essential work arrives between the token and the dates.
    Menu.syncing = true;
    net.deliver(200, "header.payload.signature");
    Menu.syncing = false;
    var page = biggerPage(topic, Nav.context(), :weight);
    Test.assert(net.count == 1 && page.indexOf("Couldn't check Garmin") < 0 && PersonalForegroundReads._weightAt != null);
    weightVisitAt(T0 + Connect.GAP);
    biggerPage(topic, Nav.context(), :weight);
    Test.assert(net.count == 2 && net.request.find(Weight.PATH) != null);

    // A request that never answers is a failure, told once and not asked again within the hour.
    weightVisitAt(T0 + Connect.GAP + Connect.HOLD + 1);
    PersonalForegroundReads.expire();
    page = biggerPage(topic, Nav.context(), :weight);
    Test.assert(net.count == 2 && page.indexOf("Couldn't check Garmin") >= 0);
    fresh();
    return true;
}

// Leaves the app, then drops what a new process wouldn't have.
(:debug)
function weightLeaveAt(t) {
    weightVisitAt(t);
    PersonalAppHost.exit();
    Weight.job = null;
    Weight.follow = null;
}

(:test)
function weightVisitLeftUnansweredAsksAgainOnReopening(logger as Test.Logger) as Boolean {
    for (var i = 0; i < 2; i++) {
        var net = weightVisitor();
        biggerPage(new Pages.BiggerTopic(), Nav.context(), :weight);
        // Left with the token or the dates out.
        if (i == 1) { net.deliver(200, "header.payload.signature"); }
        weightLeaveAt(T0 + 2);
        Test.assert(Store.get("gh") == null && Store.get("gr") == null);
        net = new WeightTestTransport();
        Connect.transport = net;
        weightVisitAt(T0 + 4);
        var page = biggerPage(new Pages.BiggerTopic(), Nav.context(), :weight);
        Test.assert(net.count == 1 && page.indexOf("Checking Garmin") >= 0);
    }
    fresh();
    return true;
}

(:test)
function weightReplyAfterLeavingTouchesNoLaterRead(logger as Test.Logger) as Boolean {
    var codes = [200, 500, 429];
    for (var i = 0; i < codes.size(); i++) {
        var net = weightVisitor();
        var day = PersonalReads.today(T0);
        biggerPage(new Pages.BiggerTopic(), Nav.context(), :weight);
        var late = net.reply;
        weightVisitAt(T0 + 2);
        PersonalAppHost.exit();
        weightVisitAt(T0 + 4);
        biggerPage(new Pages.BiggerTopic(), Nav.context(), :weight);
        var next = Weight.job;
        var held = Store.get("gh");
        Test.assert(net.count == 2 && next != null && held == T0 + 4);
        late.invoke(codes[i], codes[i] == 200 ? "late.payload.signature" : null);
        Test.assert(Weight.job == next && Weight.reading() && Store.get("gh") == held && net.count == 2);
        Test.assert(Weight.load(1)["failed"] != true && Weight.load(1)["tried"] == T0 + 4);
        // Garmin asking to wait still counts, however late it says so.
        Test.assert(Connect.backedOff(T0 + 4) == (codes[i] == 429));
        if (codes[i] != 429) {
            weightAnswer(net, [WeightTestData.summary(day, 70500, null, 420)]);
            late.invoke(500, null);
            Test.assert(Weight.fresh(Weight.load(1), T0 + 4));
        }
    }
    fresh();
    return true;
}

(:test)
function weightLeavingKeepsAnsweredReadsAndOtherRequests(logger as Test.Logger) as Boolean {
    var net = weightVisitor();
    biggerPage(new Pages.BiggerTopic(), Nav.context(), :weight);
    weightAnswer(net, []);
    // Another request holds the slot now.
    Store.put("gh", T0 + 2);
    weightLeaveAt(T0 + 3);
    Test.assert(Store.get("gh") == T0 + 2 && Store.get("gr") == T0 && Weight.load(1)["tried"] == T0);
    Connect.free();
    weightVisitAt(T0 + Weight.AGAIN - 1);
    biggerPage(new Pages.BiggerTopic(), Nav.context(), :weight);
    Test.assert(net.count == 2);

    // Older entries don't book the hour, so leaving them keeps the visit's.
    weightVisitAt(T0 + Connect.GAP);
    var day = PersonalReads.today(T0);
    Test.assert(Weight.start(Connect.clock, [day - 30, day - 15], net.method(:done)));
    weightLeaveAt(T0 + Connect.GAP + 2);
    Test.assert(Weight.load(1)["tried"] == T0);

    // A visit's read that lost the slot gives nothing back.
    weightVisitAt(T0 + Weight.AGAIN);
    biggerPage(new Pages.BiggerTopic(), Nav.context(), :weight);
    var lost = T0 + Weight.AGAIN + Connect.HOLD + 1;
    weightVisitAt(lost);
    Test.assert(Connect.admit(lost));
    weightLeaveAt(lost);
    Test.assert(Store.get("gh") == lost && Weight.load(1)["tried"] == T0 + Weight.AGAIN);
    fresh();
    return true;
}

// Last night is pending at 07:00, asked a minute before a visit that the wearer leaves.
(:debug)
function weightReopenOnPendingNight(answered) {
    var tz = Clock.offset(T0);
    var base = Clock.start(Clock.day(T0, tz), tz) + 7 * 3600;
    fresh();
    WeightTestData.seed(base, 1);
    Store.put(PersonalReads.BEARER, [1, base, "Bearer header.payload.signature"]);
    Store.put("ga", base);
    var net = new WeightTestTransport();
    Connect.transport = net;
    Nav.clock = base + 60;
    Connect.clock = base + 60;
    WeightTestData.older(PersonalReads.today(base));
    Weight.visit(base + 60);
    Test.assert(net.count == 1);
    if (answered) { net.deliver(200, WeightTestData.reply([])); }
    Nav.clock = base + 63;
    Connect.clock = base + 63;
    PersonalAppHost.exit();
    Weight.job = null;
    net = new WeightTestTransport();
    Connect.transport = net;
    Nav.clock = base + 90;
    Connect.clock = base + 90;
    PersonalAppHost.enter();
    PersonalAppHost.opening(base + 90);
    return net;
}

(:test)
function morningAsksOnReopeningAfterAVisitLeftUnanswered(logger as Test.Logger) as Boolean {
    var net = weightReopenOnPendingNight(false);
    Test.assert(net.count == 1 && net.request.find("/sleep-service/") != null);
    fresh();
    return true;
}

(:test)
function morningAsksWhenTheGapOpensAfterReopening(logger as Test.Logger) as Boolean {
    var net = weightReopenOnPendingNight(true);
    Test.assert(net.count == 0);
    // A minute after the answered visit, not five after the last ask.
    Nav.clock += 30;
    Connect.clock = Nav.clock;
    PersonalForegroundReads.expire();
    Test.assert(net.count == 1 && net.request.find("/sleep-service/") != null);
    fresh();
    return true;
}

(:debug)
class BrokenWeightCatchUp extends Nav.ForegroundCollection {
    function step(now) { throw new ActivityHistoryError(); }
}

(:debug)
class WeightTestTransport {
    var request;
    var options;
    var reply;
    var count = 0;
    var status;

    function invoke(path, params, opts, cb) { request = path; options = opts; reply = cb; count++; }
    function deliver(code, response) {
        var current = reply;
        reply = null;
        current.invoke(code, response);
    }
    function done(code) { status = code; }
}

(:test)
function weightTransportUsesTheSharedForegroundGateAndOfficialReads(logger as Test.Logger) as Boolean {
    fresh();
    Connect.clock = T0;
    var d = WeightTestData.seed(T0, 1);
    var net = new WeightTestTransport();
    Connect.transport = net;
    var tail = Weight.tail(d);
    Store.drop(PersonalForegroundReads.IMPORTED);
    Test.assert(!Weight.start(T0, tail, net.method(:done)) && net.count == 0);
    WeightTestData.seed(T0, 1);
    Store.drop("ga");
    Test.assert(!Weight.start(T0, tail, net.method(:done)) && net.count == 0);
    Store.put("ga", T0);
    Test.assert(Weight.start(T0, [d - 2, d], net.method(:done)));
    Test.assert(net.count == 1 && net.status == null && net.request.equals(PersonalReads.HOST + PersonalReads.TOKEN));
    Test.assert(net.options[:method] == Communications.HTTP_REQUEST_METHOD_POST &&
        !Weight.start(T0, tail, net.method(:done)));
    net.deliver(200, "header.payload.signature");
    Test.assert(net.request.equals(PersonalReads.HOST + Weight.PATH + Clock.iso(d - 2) + "/" + Clock.iso(d) + "?includeAll=false") &&
        net.options[:method] == Communications.HTTP_REQUEST_METHOD_GET);
    net.deliver(Communications.NETWORK_RESPONSE_TOO_LARGE, null);
    Test.assert(net.request.find(Clock.iso(d - 2) + "/" + Clock.iso(d - 2)) != null);
    net.deliver(200, WeightTestData.reply([]));
    net.deliver(200, WeightTestData.reply([]));
    Test.assert(!Weight.fresh(Weight.load(1), T0));
    net.deliver(200, WeightTestData.reply([WeightTestData.summary(d, 78500, null, 360)]));
    Test.assert(net.status == 200 && Weight.fresh(Weight.load(1), T0));
    Test.assert(Store.get("gh") == null && Store.get(PersonalReads.BEARER) != null && Store.get("ga") == T0);
    Test.assert(!Weight.start(T0, tail, net.method(:done)));
    Connect.clock = T0 + Connect.GAP;
    Test.assert(Weight.start(Connect.clock, tail, net.method(:done)));
    net.deliver(200, {"unexpected" => []});
    Test.assert(net.status == PersonalReads.INVALID && !Weight.fresh(Weight.load(1), Connect.clock));
    Test.assert(Weight.row(Weight.load(1), d)[0] == 78500);
    fresh();
    return true;
}
// Every date a request asks for, as "first/last".
(:debug)
function weightDates(net) {
    var from = net.request.find(Weight.PATH) + Weight.PATH.length();
    return net.request.substring(from, from + 21);
}

(:debug)
function weightRange(first, last) { return Clock.iso(first) + "/" + Clock.iso(last); }

(:test)
function weightBackfillsTheWindowOnOpeningNewestFirstWithoutRepeating(logger as Test.Logger) as Boolean {
    fresh();
    var day = WeightTestData.seed(T0, 1);
    var net = new WeightTestTransport();
    Connect.transport = net;
    weightVisitAt(T0);
    Weight.visit(T0);
    net.deliver(200, "header.payload.signature");
    var expected = [[day - 14, day], [day - 28, day - 15], [day - 42, day - 29], [day - 56, day - 43],
        [day - 70, day - 57], [day - 84, day - 71], [day - 98, day - 85], [day - 99, day - 99]];
    for (var i = 0; i < expected.size(); i++) {
        Test.assertEqual(weightRange(expected[i][0], expected[i][1]), weightDates(net));
        net.deliver(200, WeightTestData.reply(i == 2 ? [WeightTestData.summary(day - 30, 70000, null, 420)] : []));
    }
    Test.assert(net.count == 9 && !Weight.reading() && Store.get("gh") == null);
    var saved = Weight.load(1);
    Test.assert(!Weight.unread(saved, day) && saved["days"].size() == Weight.DAYS);
    Test.assert(Weight.row(saved, day - 30)[0] == 70000 && Weight.row(saved, day - 31).size() == 0);
    Test.assert(Weight.fresh(saved, T0) && Weight.wanted(T0 + Connect.GAP) == null);
    fresh();
    return true;
}

// A 0.4.2 install holds only what its pages and "Read older entries" fetched.
(:test)
function weightBackfillKeepsAPartialHistoryAndReadsOnlyTheRest(logger as Test.Logger) as Boolean {
    fresh();
    var day = WeightTestData.seed(T0, 1);
    weightChecked(day, T0 - 60, {0 => 71000, 14 => 71500});
    var net = new WeightTestTransport();
    Connect.transport = net;
    weightVisitAt(T0);
    Weight.visit(T0);
    net.deliver(200, "header.payload.signature");
    Test.assertEqual(weightRange(day - 28, day - 15), weightDates(net));
    net.deliver(200, WeightTestData.reply([]));
    Test.assertEqual(weightRange(day - 42, day - 29), weightDates(net));
    var saved = Weight.load(1);
    Test.assert(Weight.row(saved, day)[0] == 71000 && Weight.row(saved, day - 14)[0] == 71500 &&
        Weight.row(saved, day - 28).size() == 0 && Weight.row(saved, day - 29) == null);
    fresh();
    return true;
}

(:test)
function weightBackfillResumesAfterAFailureOrALeftApp(logger as Test.Logger) as Boolean {
    fresh();
    var day = WeightTestData.seed(T0, 1);
    var net = new WeightTestTransport();
    Connect.transport = net;
    weightVisitAt(T0);
    Weight.visit(T0);
    net.deliver(200, "header.payload.signature");
    net.deliver(200, WeightTestData.reply([]));
    net.deliver(500, null);
    var saved = Weight.load(1);
    // The recent dates stay good; the failed older ones stay unread, not empty, and wait an hour.
    Test.assert(Weight.fresh(saved, T0) && saved["failed"] == false && Weight.row(saved, day - 15) == null);
    Test.assert(Store.get("gh") == null && Weight.wanted(T0 + Connect.GAP) == null);
    weightVisitAt(T0 + Weight.AGAIN);
    var range = Weight.wanted(T0 + Weight.AGAIN);
    Test.assert(range[0] == day - 14 && range[1] == day);
    Weight.visit(T0 + Weight.AGAIN);
    net.deliver(200, WeightTestData.reply([]));
    Test.assertEqual(weightRange(day - 28, day - 15), weightDates(net));

    // Left with that chunk out: its late reply changes nothing and the next open asks for it again.
    var late = net.reply;
    weightLeaveAt(T0 + Weight.AGAIN + 2);
    Test.assert(Store.get("gh") == null);
    late.invoke(200, WeightTestData.reply([]));
    saved = Weight.load(1);
    Test.assert(Weight.row(saved, day - 15) == null && saved["tried"] == T0 + Weight.AGAIN);
    net = new WeightTestTransport();
    Connect.transport = net;
    weightVisitAt(T0 + Weight.AGAIN + 4);
    Weight.visit(T0 + Weight.AGAIN + 4);
    Test.assert(net.count == 1);
    Test.assertEqual(weightRange(day - 28, day - 15), weightDates(net));
    fresh();
    return true;
}

(:test)
function weightBackfillGivesWayToSyncNowAndComesBack(logger as Test.Logger) as Boolean {
    fresh();
    var day = WeightTestData.seed(T0, 1);
    var net = new WeightTestTransport();
    Connect.transport = net;
    weightVisitAt(T0);
    Weight.visit(T0);
    net.deliver(200, "header.payload.signature");
    Menu.syncing = true;
    net.deliver(200, WeightTestData.reply([]));
    Menu.syncing = false;
    Test.assert(net.count == 2 && !Weight.reading() && Store.get("gh") == null);
    Test.assert(PersonalForegroundReads._weightAt == T0 + Connect.GAP && Weight.load(1)["back"] == null);
    weightVisitAt(T0 + Connect.GAP);
    PersonalForegroundReads.expire();
    Test.assert(net.count == 3);
    Test.assertEqual(weightRange(day - 28, day - 15), weightDates(net));
    fresh();
    return true;
}

// Sync now picks up a second weigh-in the same day, through the same request slot.
(:test)
function weightSyncNowReadsTheRecentDatesWithTheNights(logger as Test.Logger) as Boolean {
    fresh();
    var day = WeightTestData.seed(T0, 1);
    weightChecked(day, T0 - 60, {0 => 71000});
    var net = new WeightTestTransport();
    Connect.transport = net;
    Connect.clock = T0;
    Nav.clock = T0;
    var told = new SyncTold();
    Test.assert(PersonalForegroundReads.sync(T0, new Lang.Method(told, :note), false, true));
    net.deliver(200, "header.payload.signature");
    weightNightReplies(net, day);
    Test.assert(told.code == null && Store.get("gh") != null);
    Test.assertEqual(weightRange(day - 14, day), weightDates(net));
    net.deliver(200, WeightTestData.reply([WeightTestData.summary(day, 70200, null, 1200)]));
    Test.assert(told.code == 200 && Store.get("gh") == null && net.count == 6);
    Test.assert(Weight.row(Weight.load(1), day)[0] == 70200 && Weight.fresh(Weight.load(1), T0));

    // A failed weight read fails the sync and keeps what was held.
    Connect.clock = T0 + Connect.GAP;
    Nav.clock = Connect.clock;
    told = new SyncTold();
    Test.assert(PersonalForegroundReads.sync(Connect.clock, new Lang.Method(told, :note), false, true));
    weightNightReplies(net, day);
    net.deliver(500, null);
    var saved = Weight.load(1);
    Test.assert(told.code == 500 && saved["failed"] == true && Weight.row(saved, day)[0] == 70200);
    fresh();
    return true;
}

(:debug)
class SyncTold {
    var code = null;
    function note(code, nights) as Void { self.code = code; }
}

(:debug)
function weightNightReplies(net, day) {
    for (var d = day; d >= day - 1; d--) {
        net.deliver(200, [{"calendarDate" => Clock.iso(d), "sleepEndTimestampLocal" => (d.toLong() * 86400 + 24447) * 1000l}]);
        net.deliver(200, {"hrvSummaries" => [{"calendarDate" => Clock.iso(d), "lastNightAvg" => 46}]});
    }
}

// The closed app keeps today's reply unparsed by date; the app checks and takes it in on its next opening.
(:test)
function weightClosedReadWaitsForTheNightAndIsTakenInOnOpening(logger as Test.Logger) as Boolean {
    fresh();
    var day = WeightTestData.seed(T0, 1);
    var net = new WeightTestTransport();
    Connect.transport = net;
    var at = local(day, 7, 0);
    Connect.clock = at;
    Nav.clock = at;
    Store.put("ga", at - Clock.DAY);
    Test.assert(PersonalReads.morning(at, null, false, true));
    net.deliver(200, "header.payload.signature");
    for (var d = day; d >= day - 1; d--) {
        net.deliver(200, "[{\"calendarDate\":\"" + Clock.iso(d) + "\",\"sleepTimeSeconds\":27000,\"sleepNeed\":{\"actual\":480}}]");
        net.deliver(200, {"hrvSummaries" => [{"calendarDate" => Clock.iso(d), "lastNightAvg" => 46}]});
    }
    // The night is kept before today's weight is asked for, once.
    Test.assert(net.count == 6 && Store.get("personalMorning") == day && Store.get("weightSeen") == null);
    Test.assert(net.request.find("/weight-service/weight/range/" + Clock.iso(day) + "/" + Clock.iso(day)) != null);
    net.deliver(200, WeightTestData.closed(day, "81500.0", "null"));
    Test.assert(Store.get("gh") == null && net.count == 6 && Store.get("weightSeen") != null);
    PersonalAppHost.enter();
    var saved = Weight.load(1);
    Test.assert(Store.get("weightSeen") == null);
    Test.assertEqual(81500, Weight.actual(saved, day, Weight.WEIGHT));
    Test.assert(Weight.actual(saved, day, Weight.FAT) == null && saved["checked"] == null);
    // The open app still reads the recent dates.
    Test.assertEqual(day - Weight.CHUNK, Weight.wanted(at + Connect.GAP)[0]);
    fresh();
    return true;
}

(:test)
function weightFailedClosedReadLeavesTheNightAlone(logger as Test.Logger) as Boolean {
    fresh();
    var day = WeightTestData.seed(T0, 1);
    var net = new WeightTestTransport();
    Connect.transport = net;
    var at = local(day, 7, 0);
    Connect.clock = at;
    Nav.clock = at;
    Store.put("ga", at - Clock.DAY);
    Test.assert(PersonalReads.morning(at, null, false, true));
    net.deliver(200, "header.payload.signature");
    for (var d = day; d >= day - 1; d--) {
        net.deliver(200, "[{\"calendarDate\":\"" + Clock.iso(d) + "\",\"sleepTimeSeconds\":27000,\"sleepNeed\":{\"actual\":480}}]");
        net.deliver(200, {"hrvSummaries" => [{"calendarDate" => Clock.iso(d), "lastNightAvg" => 46}]});
    }
    var reply = net.reply;
    net.deliver(500, null);
    Test.assert(Store.get("gh") == null && Store.get("weightSeen") == null);
    Test.assert(Store.get("personalMorning") == day && net.count == 6);
    // A second callback for the same request changes nothing.
    reply.invoke(200, WeightTestData.closed(day, "81500.0", "21.4"));
    Test.assert(Store.get("weightSeen") == null && net.count == 6);
    fresh();
    return true;
}

(:test)
function weightClosedDayNeverReplacesANewerReadOrAnotherKey(logger as Test.Logger) as Boolean {
    fresh();
    var day = WeightTestData.seed(T0, 1);
    var at = local(day, 7, 0);
    var body = {"dailyWeightSummaries" => [WeightTestData.summary(day, 81500, 21.4, null)]};
    var newer = {"dailyWeightSummaries" => [WeightTestData.summary(day, 80000, 20.0, null)]};

    // Body fat is kept in tenths, and taking the same record in twice changes nothing.
    Connect.clock = at;
    Nav.clock = at;
    Store.put("weightSeen", [1, at, body, day]);
    Weight.collect();
    Store.put("weightSeen", [1, at, body, day]);
    Weight.collect();
    Test.assertEqual(214, Weight.actual(Weight.load(1), day, Weight.FAT));

    // The app read after the closed app did: its value stays.
    Weight.take(1, at + 60, newer);
    Store.put("weightSeen", [1, at, body, day]);
    Weight.collect();
    Test.assert(Store.get("weightSeen") == null);
    Test.assertEqual(80000, Weight.actual(Weight.load(1), day, Weight.WEIGHT));

    // A later correction read closed replaces it; a reply that can't be trusted does not.
    Store.put("weightSeen", [1, at + 120, body, day]);
    Weight.collect();
    Store.put("weightSeen", [1, at + 180, null, day]);
    Weight.collect();
    Test.assert(Store.get("weightSeen") == null);
    Test.assertEqual(81500, Weight.actual(Weight.load(1), day, Weight.WEIGHT));

    // A date with no weigh-in is held as checked and empty.
    Store.put("weightSeen", [1, at + 240, {"dailyWeightSummaries" => []}, day]);
    Weight.collect();
    Test.assertEqual(0, Weight.row(Weight.load(1), day).size());

    // Past midnight the record still belongs to the date it was read for.
    Store.put("weightSeen", [1, at + 300, body, day]);
    Connect.clock = at + Clock.DAY;
    Nav.clock = at + Clock.DAY;
    Weight.collect();
    Test.assertEqual(81500, Weight.actual(Weight.load(1), day, Weight.WEIGHT));
    Test.assert(Weight.row(Weight.load(1), day + 1) == null);

    // A record that can't be checked is dropped: no date asked for, or one that hasn't come yet.
    var held = Weight.load(1)["days"].size();
    var bad = [[1, at + 330, newer], [1, at + 330, newer, null], "weight", [1, at + 330, newer, day + 2]];
    for (var i = 0; i < bad.size(); i++) {
        Store.put("weightSeen", bad[i]);
        Weight.collect();
        Test.assert(Store.get("weightSeen") == null);
        Test.assertEqual(held, Weight.load(1)["days"].size());
        Test.assertEqual(81500, Weight.actual(Weight.load(1), day, Weight.WEIGHT));
    }

    // Another key: dropped unread.
    WeightTestData.seed(T0, 2);
    Store.put("weightSeen", [1, at + 360, newer, day]);
    Weight.collect();
    Test.assert(Store.get("weightSeen") == null && Weight.load(2)["days"].size() == 0);
    fresh();
    return true;
}

(:test)
function weightIsPartOfTheImportsProgressAndItsFailureLeavesTheNightsDone(logger as Test.Logger) as Boolean {
    var codes = [null, 500, 429];
    for (var i = 0; i < codes.size(); i++) {
        var run = importOfSixtyDaysWithTwoEmpty();
        var d = run[0];
        var server = run[3];
        var actions = PersonalAppHost.actions;
        server.weightCode = codes[i];
        Test.assert(actions.history(run[1], false));
        run[2].drain();
        var status = actions.historyStatus();
        var saved = Weight.load(Weight.revision());
        Test.assertEqual("Reading your weight", server.shown[0][0]);
        Test.assertEqual("0 of 100 days", server.shown[0][1]);
        if (codes[i] == null) { Test.assertEqual("14 of 100 days", server.shown[1][1]); }
        if (codes[i] == null) {
            Test.assert(actions.historyDone() && !Weight.unread(saved, d) && status.indexOf("Weight not all read") < 0);
        } else if (codes[i] == 500) {
            Test.assert(actions.historyDone() && !PersonalForegroundReads.historyDue(run[1]));
            Test.assert(Weight.unread(saved, d) && saved["days"].size() == 0 && saved["failed"] == true);
            Test.assert(status.indexOf("Weight not all read") > 0);
        } else {
            var q = Store.get(PersonalForegroundReads.CURSOR);
            Test.assert(actions.historyRetry() && q["phase"] == 5 && q["next"] == 0);
        }
    }
    fresh();
    return true;
}

(:test)
function weightOpeningPicksUpALaterReadingFromTheSameDay(logger as Test.Logger) as Boolean {
    var net = weightVisitor();
    var day = PersonalReads.today(T0);
    weightChecked(day, T0, {0 => 71000});
    weightVisitAt(T0 + PersonalReads.RECHECK_GAP - 1);
    Weight.visit(Connect.clock);
    Test.assert(net.count == 0);
    weightVisitAt(T0 + PersonalReads.RECHECK_GAP);
    Weight.visit(Connect.clock);
    Test.assertEqual(Clock.iso(day - 14), weightDatesAfterToken(net));
    net.deliver(200, WeightTestData.reply([WeightTestData.summary(day, 70600, null, 1200)]));
    Test.assert(Weight.row(Weight.load(1), day)[0] == 70600);
    fresh();
    return true;
}

(:debug)
function weightDatesAfterToken(net) {
    if (net.request.find(PersonalReads.TOKEN) != null) { net.deliver(200, "header.payload.signature"); }
    return weightDates(net).substring(0, 10);
}

(:test)
function weightImportWorksOutRecoveryBeforeItReadsWeight(logger as Test.Logger) as Boolean {
    var codes = [null, 429];
    for (var i = 0; i < codes.size(); i++) {
        var run = importOfSixtyDaysWithTwoEmpty();
        var d = run[0];
        var server = run[3];
        server.weightCode = codes[i];
        server.scored = true;
        Test.assert(PersonalAppHost.actions.history(run[1], false));
        run[2].drain();
        Test.assert(server.recovery.size() > 0 && server.recovery[0] != null);
        Test.assertEqual(Store.day(d)["rc"], server.recovery[0]);
        Test.assert(codes[i] != null || PersonalAppHost.actions.historyDone());
    }
    fresh();
    return true;
}

// The night frees the slot: weight follows after the gap, not after the hold an unanswered request gets.
(:test)
function weightFollowsTheOpeningsNightAfterTheGap(logger as Test.Logger) as Boolean {
    var tz = Clock.offset(T0);
    var base = Clock.start(Clock.day(T0, tz), tz) + 7 * 3600;
    fresh();
    var day = WeightTestData.seed(base, 1);
    Store.put(PersonalReads.BEARER, [1, base, "Bearer header.payload.signature"]);
    Store.put("ga", base - Clock.DAY);
    Store.put("fx", base);
    var net = new WeightTestTransport();
    Connect.transport = net;
    Nav.clock = base;
    Connect.clock = base;
    WeightTestData.older(day);
    // Nothing earlier is missing, so weight follows the morning read at once.
    Store.putDay(day - 2, {"sl" => 450, "nd" => 480, "hv" => 46});
    var pace = pacing();
    PersonalAppHost.enter();
    PersonalAppHost.opening(base);
    Test.assert(net.count == 1 && net.request.find("/sleep-service/") != null);
    Nav.clock = base + 5;
    Connect.clock = base + 5;
    for (var d = day; net.request.find(Weight.PATH) == null && Store.get("gh") != null; d--) {
        net.deliver(200, [{"calendarDate" => Clock.iso(d), "sleepTimeSeconds" => 27000, "sleepNeed" => {"actual" => 480}}]);
        net.deliver(200, {"hrvSummaries" => [{"calendarDate" => Clock.iso(d), "lastNightAvg" => 46}]});
        pace.drain();
    }
    Test.assert(Store.get("gh") == null);
    Nav.clock = base + 5 + Connect.GAP;
    Connect.clock = Nav.clock;
    PersonalForegroundReads.expire();
    Test.assert(net.request.find(Weight.PATH) != null);
    fresh();
    return true;
}

// The closed read for today, up to the weight request.
(:debug)
function weightClosedMorning(day) {
    var net = new WeightTestTransport();
    Connect.transport = net;
    var at = local(day, 7, 0);
    Connect.clock = at;
    Nav.clock = at;
    Store.put("ga", at - Clock.DAY);
    Test.assert(PersonalReads.morning(at, null, false, true));
    net.deliver(200, "header.payload.signature");
    for (var d = day; d >= day - 1; d--) {
        net.deliver(200, "[{\"calendarDate\":\"" + Clock.iso(d) + "\",\"sleepTimeSeconds\":27000,\"sleepNeed\":{\"actual\":480}}]");
        net.deliver(200, {"hrvSummaries" => [{"calendarDate" => Clock.iso(d), "lastNightAvg" => 46}]});
    }
    Test.assert(net.request.find(Weight.PATH) != null);
    return net;
}

(:test)
function weightClosedReadingDatedToAnotherDayIsNotTaken(logger as Test.Logger) as Boolean {
    fresh();
    var day = WeightTestData.seed(T0, 1);
    var net = weightClosedMorning(day);
    net.deliver(200, "{\"dailyWeightSummaries\":[{\"summaryDate\":\"" + Clock.iso(day) + "\",\"latestWeight\":{\"calendarDate\":\"" +
        Clock.iso(day - 1) + "\",\"weight\":81500.0}}]}");
    PersonalAppHost.enter();
    var saved = Weight.load(1);
    Test.assert(Store.get("weightSeen") == null && saved["checked"] == null);
    Test.assert(Weight.row(saved, day) == null && Weight.row(saved, day - 1) == null);
    fresh();
    return true;
}

// The date asked for goes with the reply: the watch's zone may have changed by the time it is taken in.
(:test)
function weightClosedEmptyReplyMarksOnlyTheDateAskedFor(logger as Test.Logger) as Boolean {
    fresh();
    var day = WeightTestData.seed(T0, 1);
    var net = weightClosedMorning(day);
    net.deliver(200, "{\"dailyWeightSummaries\":[]}");
    var seen = Store.get("weightSeen");
    seen[1] += Clock.DAY;
    Store.put("weightSeen", seen);
    Connect.clock += Clock.DAY;
    Nav.clock = Connect.clock;
    Weight.collect();
    var saved = Weight.load(1);
    Test.assert(Weight.row(saved, day + 1) == null && Weight.row(saved, day) != null);
    fresh();
    return true;
}

// A morning read says nothing of the rest of its day: past the recent dates the app re-reads, it isn't kept.
(:test)
function weightClosedReadTooOldToBeReadAgainIsLeftUnread(logger as Test.Logger) as Boolean {
    fresh();
    var day = WeightTestData.seed(T0, 1);
    var at = local(day, 7, 0);
    var ages = [Weight.CHUNK, Weight.CHUNK + 1];
    for (var i = 0; i < ages.size(); i++) {
        Connect.clock = at + ages[i] * Clock.DAY;
        Nav.clock = Connect.clock;
        Store.drop(Weight.HISTORY_KEY);
        Store.put("weightSeen", [1, at, {"dailyWeightSummaries" => []}, day]);
        Weight.collect();
        Test.assert(Store.get("weightSeen") == null);
        Test.assertEqual(i == 0, Weight.row(Weight.load(1), day) != null);
    }
    fresh();
    return true;
}

(:test)
function historyImportIgnoresAnOrdinaryDaysUnreadDates(logger as Test.Logger) as Boolean {
    fresh();
    var day = PersonalReads.today(T0);
    var rows = new [99];
    for (var i = 0; i < rows.size(); i++) { rows[i] = []; }
    Weight.save(1, day, day - 99, rows, T0);
    var saved = Weight.load(1);
    Test.assert(PersonalAppHost.weightChecked(saved, day) == 99 && !PersonalAppHost.weightLeft(saved, day));
    fresh();
    Weight.save(1, day, day - 41, rows.slice(0, 42), T0);
    Test.assert(PersonalAppHost.weightLeft(Weight.load(1), day));
    fresh();
    return true;
}

// The recent dates read, then an older read of the import answered with `code`.
(:debug)
function importWeightRead(code) {
    fresh();
    var day = WeightTestData.seed(T0, 1);
    PersonalAppHost._weightTries = 0;
    var net = new WeightTestTransport();
    Connect.transport = net;
    weightVisitAt(T0);
    Weight.visit(T0);
    net.deliver(200, "header.payload.signature");
    net.deliver(200, WeightTestData.reply([]));
    net.deliver(code, null);
    return [net, day];
}

(:test)
function aFailedImportWeightReadIsTriedThreeTimesWhileOpenThenLeft(logger as Test.Logger) as Boolean {
    var run = importWeightRead(500);
    var net = run[0];
    var waits = [60, 300, 900];
    var at = T0;
    for (var i = 0; i < waits.size(); i++) {
        Test.assertEqual(at + waits[i], PersonalForegroundReads._retryAt);
        at += waits[i];
        weightVisitAt(at);
        Store.put("ga", at);
        PersonalForegroundReads.expire();
        Test.assert(Weight.reading());
        // The recent dates, already good, are not read again.
        Test.assertEqual(weightRange(run[1] - 28, run[1] - 15), weightDates(net));
        net.deliver(500, null);
    }
    Test.assert(PersonalForegroundReads._retryAt == null && !Weight.reading() && net.count == 6);
    var s = PersonalAppHost.historyImport(at);
    Test.assert(s[0].equals("Paused") && s[3].equals("Garmin read failed") && s[6]);
    Test.assertEqual("Import paused ›", PersonalAppHost.todayImport(at)[0]);
    // The wearer's retry reads at once, and a good reply clears the reason.
    weightVisitAt(at + Connect.GAP);
    Store.put("ga", at + Connect.GAP);
    var view = new PersonalAppHost.KeyView(new LayoutFlow(:idle), new PersonalAppHost.PersonalAccountActions());
    view.followHistory();
    PersonalAppHost.actions = new PersonalAppHost.PersonalAccountActions();
    Test.assert(view.start() && net.count == 7);
    // The pause leaves the screen at once.
    Test.assert(!PersonalAppHost.historyImport(at + Connect.GAP)[0].equals("Paused"));
    Test.assertEqual(weightRange(run[1] - 28, run[1] - 15), weightDates(net));
    net.deliver(200, WeightTestData.reply([]));
    Test.assert(Weight.load(1)["why"] == null);
    fresh();
    return true;
}

(:debug)
class StartCountingFlow extends LayoutFlow {
    var starts = 0;
    function initialize() { LayoutFlow.initialize(:idle); }
    function start() { starts++; }
}

(:test)
function aRefusedKeyLeavesTheImportScreenForTheAccount(logger as Test.Logger) as Boolean {
    importWeightRead(500);
    var flow = new StartCountingFlow();
    PersonalAppHost.actions = new PersonalAppHost.PersonalAccountActions();
    var view = new PersonalAppHost.KeyView(flow, PersonalAppHost.actions);
    view.followHistory();
    Test.assert(view.start() && flow.starts == 0);
    Store.put(PersonalReads.STOPPED, Weight.revision());
    Test.assert(view.start() && flow.starts == 1);
    fresh();
    return true;
}

(:test)
function aRefusedImportWeightReadIsNotTriedAgainByItself(logger as Test.Logger) as Boolean {
    var run = importWeightRead(403);
    Test.assert(PersonalForegroundReads._retryAt == null && run[0].count == 3);
    // Nor on the next open, inside the hour.
    PersonalAppHost.resumeImport(T0 + 60);
    Test.assert(Weight.wanted(T0 + 60) == null);
    fresh();
    run = importWeightRead(503);
    PersonalAppHost.resumeImport(T0 + 60);
    Test.assert(Weight.wanted(T0 + 60) != null);
    fresh();
    return true;
}

(:test)
function aRateLimitedImportWeightReadWaitsOutTheBackoff(logger as Test.Logger) as Boolean {
    var run = importWeightRead(429);
    Test.assertEqual(T0 + Connect.BACKOFF + 1, PersonalForegroundReads._retryAt);
    Test.assertEqual("Garmin says wait", PersonalAppHost.historyImport(T0 + 1)[3]);
    Test.assert(!PersonalAppHost.historyImport(T0 + 1)[6]);
    fresh();
    return true;
}

(:test)
function aFinishedImportStaysFinishedAfterWeeksAwayUntilTheKeyChanges(logger as Test.Logger) as Boolean {
    fresh();
    var day = WeightTestData.seed(T0, 1);
    Test.assert(PersonalAppHost.historyPending(T0));
    WeightTestData.held(day, T0);
    PersonalAppHost.settleImport(T0);
    Test.assert(PersonalAppHost.importDone() && !PersonalAppHost.historyPending(T0));
    var later = T0 + 21 * Clock.DAY;
    Test.assert(PersonalAppHost.weightLeft(Weight.load(1), PersonalReads.today(later)));
    Test.assert(!PersonalAppHost.historyPending(later) && PersonalAppHost.todayImport(later) == null);
    WeightTestData.seed(T0, 2);
    Test.assert(!PersonalAppHost.importDone() && PersonalAppHost.historyPending(T0));
    Test.assert(PersonalAppHost.historyImport(T0)[1].equals("0 of 100"));
    fresh();
    return true;
}

(:test)
function anImportLeftFromAnEarlierDayLetsThisMorningGoFirst(logger as Test.Logger) as Boolean {
    fresh();
    var now = local(PersonalReads.today(T0), 8, 0);
    var d = PersonalReads.today(now);
    connected(now);
    var server = new PersonalTestReads();
    server.everyNight = true;
    server.vo2 = true;
    var net = personalTransport(server);
    var cursor = {"end" => d, "first" => d - 59, "next" => d - 30, "phase" => 0, "width" => 5, "revision" => 1};
    Store.put(PersonalForegroundReads.CURSOR, cursor);
    PersonalAppHost.enter();
    Test.assert(PersonalAppHost.holdsMorning(now) && !PersonalAppHost.olderImport(now));
    cursor["end"] = d - 1;
    cursor["first"] = d - 60;
    Store.put(PersonalForegroundReads.CURSOR, cursor);
    PersonalAppHost.enter();
    var retry = new QueuedPace();
    PersonalAppHost.retryPace = retry;
    var pace = pacing();
    Test.assert(!PersonalAppHost.holdsMorning(now));
    PersonalAppHost.opening(now);
    pace.drain();
    Test.assert(net.count("startDate=" + Clock.iso(d) + "&") == 1 && net.count("startDate=" + Clock.iso(d - 30)) == 0);
    Test.assertEqual(1, retry.queue.size());
    gateAt(now + Connect.GAP + 1);
    retry.next();
    pace.drain();
    Test.assert(net.count("startDate=" + Clock.iso(d - 30)) == 1);
    Test.assert(Store.get(PersonalForegroundReads.CURSOR) == null);
    fresh();
    return true;
}
