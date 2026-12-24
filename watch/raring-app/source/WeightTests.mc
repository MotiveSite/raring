import Toybox.Communications;
import Toybox.Lang;
import Toybox.Test;

(:debug)
module WeightTestData {
    function summary(d, grams, fat, minute) {
        var dto = {"calendarDate" => Clock.iso(d), "weight" => grams / 1000.0, "bodyFat" => fat};
        if (minute != null) { dto["timestampGMT"] = Clock.start(d, 0).toLong() * 1000 + minute * 60000; }
        return {"summaryDate" => Clock.iso(d), "numOfWeightEntries" => 2, "latestWeight" => dto};
    }

    function reply(rows) { return {"dailyWeightSummaries" => rows}; }

    function seed(now, revision) {
        var day = PersonalReads.today(now);
        Store.put(PersonalReads.KEY, {"version" => 1, "revision" => revision, "key" => "synthetic-weight-key"});
        Store.put(PersonalReads.IMPORTED, {"revision" => revision, "end" => day});
        Store.put("ga", now);
        return day;
    }

    function tail(day, since, now, revision) {
        var rows = new [14];
        for (var i = 0; i < 14; i++) { rows[i] = i == 13 - since ? [78200, 210] : []; }
        return WeightHistory.save(revision, day, day - 13, rows, now);
    }
}

(:test)
function weightReadsDailyLatestAndOptionalFat(logger as Test.Logger) as Boolean {
    fresh();
    var day = Clock.civil(2028, 2, 29);
    var early = WeightTestData.summary(day, 78300, 21.1, 360);
    var late = WeightTestData.summary(day, 78500, null, 721);
    var later = WeightTestData.summary(day + 2, 78000, 21.42, 360);
    var input = WeightTestData.reply([late, later, early, late]);
    input["totalAverage"] = {"weight" => 42};
    input["previousDateWeight"] = {"weight" => 50};
    var rows = WeightHistory.decode(input, day, day + 2);
    Test.assert(rows != null && rows[0][0] == 78500 && rows[0][1] == null && rows[1].size() == 0);
    Test.assert(rows[2][0] == 78000 && rows[2][1] == 214);
    Test.assert(WeightHistory.decode(WeightTestData.reply([]), day, day)[0].size() == 0);
    var bad = WeightTestData.summary(day + 2, 77000, 0, null);
    Test.assert(WeightHistory.decode(WeightTestData.reply([bad]), day, day + 2)[2][1] == null);
    Test.assert(WeightHistory.decode(WeightTestData.reply([later, bad]), day, day + 2) == null);
    Test.assert(WeightHistory.decode(WeightTestData.reply([later]), day, day) == null);
    late["latestWeight"]["calendarDate"] = "2028-02-30";
    Test.assert(WeightHistory.decode(WeightTestData.reply([late]), day, day) == null);
    Test.assert(WeightHistory.decode({"totalAverage" => {"weight" => 78}}, day, day) == null);
    Test.assert(WeightHistory.decode(WeightTestData.reply([{"summaryDate" => Clock.iso(day), "numOfWeightEntries" => 1}]), day, day) == null);
    return true;
}

(:test)
function weightHistoryReplacesCoveredDaysAndKeepsUnknownSeparate(logger as Test.Logger) as Boolean {
    fresh();
    var now = T0;
    var d = PersonalReads.today(now);
    var saved = WeightHistory.save(1, d, d - 2, [[80100, 237], [], [79700, null]], now);
    Test.assert(WeightHistory.fresh(saved, now) && !WeightHistory.fresh(saved, now - 1));
    Test.assert(!WeightHistory.fresh(saved, now + Clock.DAY));
    Test.assert(WeightHistory.row(saved, d - 3) == null && WeightHistory.row(saved, d - 1).size() == 0);
    Test.assert(WeightHistory.latest(saved, d) == d && WeightHistory.next(saved, d, 30)[1] == d - 3);
    saved = WeightHistory.save(1, d, d - 1, [[79500, 220], []], now);
    Test.assert(WeightHistory.row(saved, d - 2)[0] == 80100 && WeightHistory.latest(saved, d) == d - 1);
    WeightHistory.failed(1);
    saved = WeightHistory.load(1);
    Test.assert(!WeightHistory.fresh(saved, now) && WeightHistory.row(saved, d - 1)[1] == 220);
    Test.assert(WeightHistory.latest(WeightHistory.load(2), d) == null);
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
    var saved = WeightHistory.save(1, d, d - 45, rows, T0);
    var s = WeightTrend.series(saved, d, WeightTrend.WEIGHT);
    var spike = WeightTrend.point(saved, d - 27, 82500, WeightTrend.WEIGHT);
    Test.assert(spike[1] == 82500 && spike[2] < 80500 && spike[3]);
    Test.assert(s[s.size() - 1][2] < 79800);
    Test.assert(WeightTrend.change(saved, s, d, 7)[0] < 0 && WeightTrend.change(saved, s, d, 30)[0] < 0);
    Test.assert(WeightTrend.change(saved, s, d + 4, 7) == null);
    saved["days"].remove((d - 12).toString());
    Test.assert(WeightTrend.change(saved, s, d, 30) == null);
    var fat = WeightTrend.series(saved, d, WeightTrend.FAT);
    Test.assert(fat.size() < s.size() && fat[fat.size() - 1][1] == 218);
    Test.assert(WeightTrend.change(saved, fat, d, 30) == null);
    Test.assert(WeightTrend.fmt(78500, WeightTrend.WEIGHT, false, false).equals("78.5"));
    Test.assert(WeightTrend.fmt(78500, WeightTrend.WEIGHT, true, false).equals("173.1"));
    Test.assert(WeightTrend.fmt(-4, WeightTrend.FAT, true, true).equals("-0.4") && WeightTrend.units(WeightTrend.FAT, true, true).equals("pp"));
    Test.assert(WeightTrend.fmt(-10, WeightTrend.WEIGHT, false, true).equals("0.0"));
    saved = WeightTestData.tail(d, 0, T0, 2);
    s = WeightTrend.series(saved, d, WeightTrend.WEIGHT);
    Test.assert(s.size() == 1 && s[0][2] == null && WeightTrend.change(saved, s, d, 7) == null);
    return true;
}

(:test)
function weightNudgesRequireFreshCoverageAndDoNotRepeat(logger as Test.Logger) as Boolean {
    fresh();
    var now = T0;
    var d = WeightTestData.seed(now, 1);
    var saved = WeightTestData.tail(d, 7, now, 1);
    Test.assert(WeightNudges.interval() == 0 && WeightNudges.show(saved, now) == null);
    WeightNudges.settings(7);
    Test.assert(WeightNudges.cue(saved, now + Clock.DAY, 7) == null);
    WeightHistory.failed(1);
    Test.assert(WeightNudges.dashboard(now) == :check);
    saved = WeightHistory.save(1, d, d - 1, [[], []], now);
    Test.assert(WeightNudges.show(saved, now) == null);
    saved = WeightTestData.tail(d, 6, now, 1);
    Test.assert(WeightNudges.show(saved, now) == null);
    saved = WeightTestData.tail(d, 7, now, 1);
    Store.put("gb", now);
    Test.assert(WeightNudges.dashboard(now) == null && WeightNudges.show(saved, now) == null);
    Store.drop("gb");
    Test.assert(WeightNudges.show(saved, now)[1] == true);
    Test.assert(WeightNudges.show(saved, now) == null);
    WeightNudges.finish(:snooze, now);
    Test.assert(WeightNudges.show(saved, now) == null);
    saved = WeightTestData.tail(d + 6, 13, now + 6 * Clock.DAY, 1);
    Test.assert(WeightNudges.show(saved, now + 6 * Clock.DAY) == null);
    saved = WeightTestData.tail(d + 7, 14, now + 7 * Clock.DAY, 1);
    Test.assert(WeightNudges.show(saved, now + 7 * Clock.DAY)[1] == false);
    Test.assert(WeightNudges.show(saved, now + 7 * Clock.DAY) == null);
    WeightNudges.finish(:snooze, now + 7 * Clock.DAY);
    Test.assert(WeightNudges.state()[0] == :shownAgain);
    WeightNudges.finish(:dismiss, now + 7 * Clock.DAY);
    Test.assert(WeightNudges.show(saved, now + 7 * Clock.DAY) == null);
    saved = WeightTestData.tail(d + 7, 0, now + 7 * Clock.DAY, 1);
    WeightNudges.observe(saved, now + 7 * Clock.DAY);
    Test.assert(WeightNudges.state()[0] == :ready);
    WeightNudges.settings(0);
    Test.assert(WeightNudges.show(saved, now + 7 * Clock.DAY) == null);
    WeightNudges.settings(4);
    saved = WeightTestData.tail(d + 14, 4, now + 14 * Clock.DAY, 1);
    Test.assert(WeightNudges.cue(saved, now + 14 * Clock.DAY, WeightNudges.interval())[0] == d + 10);
    WeightNudges.settings(14);
    saved = WeightTestData.tail(d + 24, 14, now + 24 * Clock.DAY, 1);
    var reminder = WeightNudges.cue(saved, now + 24 * Clock.DAY, WeightNudges.interval());
    Test.assert(reminder[0] == null && reminder[3] == d + 11);
    return true;
}

(:test)
function dashboardWeightCheckNeverTakesTheSyncNowSlot(logger as Test.Logger) as Boolean {
    syncDay(true);
    var now = Nav.clock;
    var day = PersonalReads.today(now);
    var revision = WeightHistory.revision();
    WeightNudges.settings(7);
    Test.assert(WeightNudges.dashboard(now) == :check);
    WeightTestData.tail(day - 1, 6, now - Clock.DAY, revision);
    Test.assert(WeightNudges.dashboard(now) == :check);
    var chart = new WeightView();
    chart.onShow();
    chart.range(2);
    chart.onHide();
    Menu._menu = Menu.build(now);
    Test.assertEqual(0, Menu._menu.findItemById(:sync));
    Test.assertEqual(1, Menu._menu.findItemById(:weightCheck));
    var net = Connect.transport;
    Test.assert(net.calls.size() == 0 && Store.get("gh") == null);
    Menu.choose(Menu._menu.getItem(0));
    Test.assert(Menu.syncing && !Menu.refused);
    Test.assert(!WeightReads.start(now, WeightReads.tail(day), null));
    catchUpTicks();
    Test.assert(net.calls.size() == 5 && net.count(WeightReads.PATH) == 0 && !Menu.syncing);
    fresh();
    return true;
}

(:test)
function checkInRejectsOldPartialAndAbandonedWeightEvidence(logger as Test.Logger) as Boolean {
    fresh();
    var day = WeightTestData.seed(T0, 1);
    WeightNudges.settings(14);
    WeightHistory.save(1, day - 30, day - 30, [[78200, 210]], T0 - 30 * Clock.DAY);
    var saved = WeightHistory.save(1, day, day - 1, [[], []], T0);
    Test.assert(WeightNudges.cue(saved, T0, 14) == null && WeightNudges.dashboard(T0) == :check);
    saved = WeightTestData.tail(day, 14, T0, 1);
    var verified = WeightNudges.cue(saved, T0, 14);
    Test.assert(WeightHistory.row(saved, day - 21) == null && verified[0] == null && verified[3] == day - 13);
    var complete = new [15];
    for (var i = 0; i < complete.size(); i++) { complete[i] = i == 0 ? [78200, 210] : []; }
    saved = WeightHistory.save(1, day, day - 14, complete, T0);
    Test.assert(WeightNudges.dashboard(T0) == :checkIn && WeightNudges.cue(saved, T0, 14)[2] == T0);
    Test.assert(WeightNudges.dashboard(T0 + 240) == :check && WeightNudges.cue(saved, T0 + 240, 14) == null);
    Test.assert(WeightNudges.dashboard(T0 + Clock.DAY) == :check);
    var net = new WeightTestTransport();
    Connect.transport = net;
    Connect.clock = T0 + 10;
    Test.assert(WeightReads.start(Connect.clock, WeightReads.tail(day), net.method(:done)));
    Test.assert(WeightNudges.dashboard(Connect.clock) == :check);
    net.deliver(200, "header.payload.signature");
    Connect.clock += Connect.HOLD + 1;
    net.deliver(500, null);
    Test.assert(!WeightHistory.fresh(WeightHistory.load(1), Connect.clock));
    Connect.clock = T0 + 240;
    Store.put("ga", Connect.clock);
    Test.assert(WeightReads.start(Connect.clock, WeightReads.tail(day), net.method(:done)));
    net.deliver(200, "header.payload.signature");
    net.deliver(200, WeightTestData.reply([WeightTestData.summary(day, 77500, null, 600)]));
    Test.assert(WeightNudges.dashboard(Connect.clock) == null);
    fresh();
    return true;
}

(:test)
function dismissAndReopenCanCheckAFutureLapseWithoutWeightChart(logger as Test.Logger) as Boolean {
    fresh();
    var day = WeightTestData.seed(T0, 1);
    WeightNudges.settings(7);
    var later = T0 + 8 * Clock.DAY;
    var saved = WeightTestData.tail(day, 7, T0, 1);
    Test.assert(WeightNudges.show(saved, T0) != null);
    WeightNudges.finish(:dismiss, T0);
    Test.assert(WeightNudges.dashboard(T0 + WeightNudges.COOLDOWN - 1) == null);
    Test.assert(WeightNudges.dashboard(later) == :check && WeightNudges.interval() == 7);
    var net = new WeightTestTransport();
    Connect.transport = net;
    Connect.clock = later;
    Nav.clock = later;
    WeightTestData.seed(later, 1);
    Test.assert(WeightReads.start(later, WeightReads.tail(day + 8), net.method(:done)));
    net.deliver(200, "header.payload.signature");
    net.deliver(200, WeightTestData.reply([WeightTestData.summary(day + 1, 78000, null, 500)]));
    Test.assert(WeightNudges.show(WeightHistory.load(1), later)[0] == day + 1);
    WeightNudges.finish(:dismiss, later);
    WeightNudges.settings(0);
    Test.assert(WeightNudges.dashboard(later + 8 * Clock.DAY) == null);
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
    Test.assert(!PersonalReads.due(Nav.clock, true) && WeightReads.morningAt(Nav.clock) == Nav.clock + 1);
    Test.assert(!WeightReads.start(Nav.clock, WeightReads.tail(day), net.method(:done)) && net.count == 0);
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
function syncNowQueuedBehindWeightWinsAtTheFirstSafeAdmission(logger as Test.Logger) as Boolean {
    syncDay(true);
    var now = Nav.clock;
    var day = PersonalReads.today(now);
    WeightTestData.seed(now, WeightHistory.revision());
    var net = new WeightTestTransport();
    Connect.transport = net;
    Test.assert(WeightReads.start(now, WeightReads.tail(day), net.method(:done)));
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
    Test.assert(net.count == 2 && PersonalForegroundReads._wakeAt == now + Connect.BACKOFF);
    Nav.clock = now + Connect.BACKOFF;
    Connect.clock = Nav.clock;
    PersonalForegroundReads.expire();
    catchUpTicks();
    Test.assert(net.count == 3 && net.request.find(PersonalReads.TOKEN) != null);
    net.deliver(200, "header.payload.signature");
    Test.assert(net.count == 4 && net.request.find("/sleep-service/") != null);
    fresh();
    return true;
}

(:test)
function queuedSyncSharesTheDeadlineOfAnUnansweredWeightRead(logger as Test.Logger) as Boolean {
    syncDay(true);
    var now = Nav.clock;
    var day = PersonalReads.today(now);
    WeightTestData.seed(now, WeightHistory.revision());
    var net = new WeightTestTransport();
    Connect.transport = net;
    Test.assert(WeightReads.start(now, WeightReads.tail(day), net.method(:done)));
    net.deliver(200, "header.payload.signature");
    var late = net.reply;
    Test.assertEqual(:syncing, Menu.sync(now, null));
    Test.assertEqual(now + Connect.HOLD + 1, PersonalForegroundReads._wakeAt);
    Nav.clock = now + Connect.HOLD;
    Connect.clock = Nav.clock;
    PersonalForegroundReads.expire();
    Test.assert(net.count == 2 && Store.get("gh") == now && Nav.after == null);
    Nav.clock = now + Connect.HOLD + 1;
    Connect.clock = Nav.clock;
    PersonalForegroundReads.expire();
    Test.assert(net.count == 2 && Store.get("gh") == Nav.clock && Nav.after != null);
    late.invoke(200, WeightTestData.reply([]));
    Test.assert(!WeightHistory.fresh(WeightHistory.load(WeightHistory.revision()), Nav.clock));
    catchUpTicks();
    Test.assert(net.count == 3 && net.request.find(PersonalReads.TOKEN) != null);
    net.deliver(200, "header.payload.signature");
    Test.assert(net.count == 4 && net.request.find("/sleep-service/") != null);
    net.deliver(500, null);
    Test.assert(!Menu.syncing && Store.get("gh") == null);
    fresh();
    return true;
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
    var tail = WeightReads.tail(d);
    Store.drop(PersonalReads.IMPORTED);
    Test.assert(!WeightReads.start(T0, tail, net.method(:done)) && net.count == 0);
    WeightTestData.seed(T0, 1);
    Store.drop("ga");
    Test.assert(!WeightReads.start(T0, tail, net.method(:done)) && net.count == 0);
    Store.put("ga", T0);
    Test.assert(WeightReads.start(T0, [d - 2, d], net.method(:done)));
    Test.assert(net.count == 1 && net.status == null && net.request.equals(PersonalReads.HOST + PersonalReads.TOKEN));
    Test.assert(net.options[:method] == Communications.HTTP_REQUEST_METHOD_POST &&
        !WeightReads.start(T0, tail, net.method(:done)));
    net.deliver(200, "header.payload.signature");
    Test.assert(net.request.equals(PersonalReads.HOST + WeightReads.PATH + Clock.iso(d - 2) + "/" + Clock.iso(d) + "?includeAll=false") &&
        net.options[:method] == Communications.HTTP_REQUEST_METHOD_GET);
    net.deliver(Communications.NETWORK_RESPONSE_TOO_LARGE, null);
    Test.assert(net.request.find(Clock.iso(d - 2) + "/" + Clock.iso(d - 2)) != null);
    net.deliver(200, WeightTestData.reply([]));
    net.deliver(200, WeightTestData.reply([]));
    Test.assert(!WeightHistory.fresh(WeightHistory.load(1), T0));
    net.deliver(200, WeightTestData.reply([WeightTestData.summary(d, 78500, null, 360)]));
    Test.assert(net.status == 200 && WeightHistory.fresh(WeightHistory.load(1), T0));
    Test.assert(Store.get("gh") == null && Store.get(PersonalReads.BEARER) == null && Store.get("ga") == T0);
    Test.assert(!WeightReads.start(T0, tail, net.method(:done)));
    Connect.clock = T0 + Connect.GAP;
    Test.assert(WeightReads.start(Connect.clock, tail, net.method(:done)));
    net.deliver(200, "header.payload.signature");
    net.deliver(200, {"unexpected" => []});
    Test.assert(net.status == PersonalReads.INVALID && !WeightHistory.fresh(WeightHistory.load(1), Connect.clock));
    Test.assert(WeightHistory.row(WeightHistory.load(1), d)[0] == 78500);
    fresh();
    return true;
}