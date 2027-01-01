import Toybox.Communications;
import Toybox.Lang;
import Toybox.Test;

// The morning promise: ask soon and often enough, never lose a read or an hour of heart rate, and say
// what happened.

// The watch's heart-rate history trails the clock by ten minutes.
(:debug)
module TrailingFeed {
    function pulse(from, now) {
        var out = [];
        for (var t = from; t < now - 600; t += 120) { out.add(new FakeSample(t, 110)); }
        return new FakeIter(out);
    }
}

// Holds each reply until the test delivers it.
(:debug)
class HeldNet {
    var queue = [];
    var calls = 0;
    var server;
    function initialize(server) { self.server = server; }
    // The number of a request the SDK refuses to start.
    var refuse = null;
    function invoke(url, params, options, callback) {
        calls++;
        if (refuse == calls) { throw new Lang.InvalidValueException("refused"); }
        queue.add([callback, url, params, options]);
    }
    function deliver() {
        while (queue.size() > 0) {
            var next = queue[0];
            queue = queue.slice(1, null);
            var answer = server.answer(next[1], next[2], next[3]);
            next[0].invoke(answer[0], answer[1]);
        }
    }
    // Delivers every reply, answering the one at `n` from here with `code` and `body`.
    function failAt(n, code, body) {
        for (var i = 0; queue.size() > 0; i++) {
            var next = queue[0];
            queue = queue.slice(1, null);
            var answer = i == n ? [code, body] : server.answer(next[1], next[2], next[3]);
            next[0].invoke(answer[0], answer[1]);
        }
    }
    // Delivers the oldest reply at `t`, as `code` and `body` when a code is given.
    function at(t, code, body) {
        var next = queue[0];
        queue = queue.slice(1, null);
        gateAt(t);
        var answer = code == null ? server.answer(next[1], next[2], next[3]) : [code, body];
        next[0].invoke(answer[0], answer[1]);
        return next[0];
    }
}

// A morning whose every night is in, so a closed read asks for token, sleep, HRV, the day before's two
// and weight.
(:debug)
function heldNights() {
    var net = heldMorning(6, 0);
    net.server.emptyToday = false;
    net.server.everyNight = true;
    net.server.scored = true;
    return net;
}

(:debug)
function closedRead(net, t, n, code, body) {
    gateAt(t);
    Test.assert(PersonalReads.morning(t, null, false, true));
    net.failAt(n, code, body);
}

// [stage, code, time] of the row's first and latest failure.
(:debug)
function openedRead(now) {
    var r = PersonalForegroundReads.due(now, true) ? PersonalReads.ready(now) : null;
    if (r == null) { return false; }
    new PersonalMorning(now, r, null, true, true, false).start(r["key"]);
    return true;
}

(:debug)
function assertFailures(r, first, latest) {
    Test.assertEqual(17, r.size());
    var want = [first, latest];
    for (var i = 0; i < 2; i++) {
        for (var k = 0; k < 3; k++) { Test.assertMessage(r[15 + i][k] == want[i][k], "failure " + i + " field " + k + ": " + r[15 + i][k]); }
    }
}

(:debug)
function heldMorning(h, m) {
    fresh();
    var now = local(PersonalReads.today(T0), h, m);
    connected(now);
    // The first import of past nights is done.
    Store.put(PersonalForegroundReads.IMPORTED, {"revision" => 1, "end" => PersonalReads.today(now)});
    var server = new PersonalTestReads();
    server.emptyToday = true;
    var net = new HeldNet(server);
    Connect.transport = net;
    PersonalAppHost.enter();
    Source.feed = new Lang.Method(Feed, :steady);
    return net;
}

(:debug)
function leaveApp() {
    PersonalAppHost.exit();
    PersonalAppHost._opened = false;
    PersonalAppHost.flow = null;
}

(:test)
function lateArrivingHeartRateIsCountedWhenItComes(logger as Test.Logger) as Boolean {
    fresh();
    var d = Clock.day(T0, Clock.offset(T0));
    var start = Clock.start(d, Clock.offset(T0));
    Store.put("cs", {"at" => start});
    Source.feed = new Lang.Method(TrailingFeed, :pulse);
    Source.stepsFeed = 0;
    Source.scheduleFeed = [null, null];
    try {
        for (var t = start + 300; t <= start + 8 * 3600; t += 300) { Collect.run(t); }
        var c = Store.day(d)["c"];
        Test.assert(c >= 8 * 3600 - 900 && c <= 8 * 3600);
        Test.assert(Score.exertion(Store.day(d)) != null);
        return true;
    } finally {
        Source.feed = null;
        Source.stepsFeed = null;
        Source.scheduleFeed = null;
    }
}

(:test)
function closedPassesAskEveryOtherPassInTheMorningAndHourlyOtherwise(logger as Test.Logger) as Boolean {
    fresh();
    var d = PersonalReads.today(T0);
    connected(local(d, 3, 0));
    var at = [[3, 0, 3, 55, false], [3, 0, 4, 0, true], [5, 0, 5, 5, false], [5, 0, 5, 10, true],
        [11, 55, 12, 5, false], [13, 0, 13, 55, false], [13, 0, 14, 0, true]];
    for (var i = 0; i < at.size(); i++) {
        var c = at[i];
        Store.put("ga", local(d, c[0], c[1]));
        Test.assertEqual(c[4], PersonalForegroundReads.due(local(d, c[2], c[3]), false));
    }
    // An ask still out, or one that never ended, holds nothing up.
    Store.put("ga", -local(d, 5, 0));
    Test.assert(PersonalForegroundReads.due(local(d, 5, 5), false));
    return true;
}

(:test)
function anOpenAppAsksAgainByItselfWhileTheNightIsMissing(logger as Test.Logger) as Boolean {
    var net = heldMorning(7, 0);
    var now = Nav.clock;
    Nav.catchUp();
    catchUpTicks();
    Test.assert(net.calls == 1 && PersonalForegroundReads.checking(now));
    Test.assertEqual("Checking…", Menu.line(now));
    Test.assertEqual(:checking, Menu.sync(now, null));
    net.deliver();
    Test.assert(!PersonalForegroundReads.checking(now));
    var asked = net.calls;
    Test.assertEqual(now + PersonalReads.OPEN_GAP, PersonalForegroundReads._morningAt);
    gateAt(now + PersonalReads.OPEN_GAP);
    PersonalForegroundReads.expire();
    Test.assert(net.calls > asked && PersonalForegroundReads.checking(now + PersonalReads.OPEN_GAP));
    Connect.transport = null;
    Source.feed = null;
    return true;
}

(:test)
function leavingBeforeTheReplyAsksAgainAtTheNextOpen(logger as Test.Logger) as Boolean {
    var net = heldMorning(7, 0);
    var now = Nav.clock;
    Nav.catchUp();
    catchUpTicks();
    leaveApp();
    Test.assert(Store.get("gh") == null && PersonalReads.lastAttempt(now + 10) == null);
    net.queue = [];
    net.calls = 0;
    gateAt(now + 10);
    PersonalAppHost.enter();
    Nav.catchUp();
    catchUpTicks();
    Test.assertEqual(1, net.calls);
    Connect.transport = null;
    Source.feed = null;
    return true;
}

(:test)
function thisMorningKeepsThreeDaysAndSaysWhatHappened(logger as Test.Logger) as Boolean {
    fresh();
    var d = PersonalReads.today(T0);
    connected(local(d, 6, 0));
    for (var i = 4; i >= 0; i--) { PersonalReads.note(local(d - i, 5, 0), 4, false); }
    Test.assert(Pages.MorningPage.rows().size() == 3 && Pages.MorningPage.row(d - 2) != null && Pages.MorningPage.row(d - 3) == null);
    PersonalReads.note(local(d, 6, 0), 2, null);
    PersonalReads.note(local(d, 6, 1), 3, Communications.BLE_CONNECTION_UNAVAILABLE);
    Store.putDay(d, {"sl" => 420, "nd" => 480});
    PersonalReads.note(local(d, 6, 10), 2, null);
    PersonalReads.note(local(d, 6, 11), 3, 200);
    var r = Pages.MorningPage.row(d);
    Test.assert(r[2] == 2 && r[3] == 2 && r[13] == Communications.BLE_CONNECTION_UNAVAILABLE && r[7] != null && r[8] == null && r[9] == null);
    var lines = Pages.MorningPage.lines(r, d);
    Test.assertEqual("Today", lines[0]);
    Test.assertEqual("Asked 2×, first 06:00", lines[1]);
    Test.assertEqual("Answered 06:11", lines[2]);
    Test.assertEqual("Earlier: No phone", lines[3]);
    Test.assertEqual("No phone", Pages.MorningPage.result(Communications.BLE_HOST_TIMEOUT));
    Test.assertEqual("Failed -102", Pages.MorningPage.result(Communications.BLE_REQUEST_TOO_LARGE));
    Test.assertEqual("Failed -300", Pages.MorningPage.result(Communications.NETWORK_REQUEST_TIMED_OUT));
    Test.assertEqual("Failed -1002", Pages.MorningPage.result(Communications.UNSUPPORTED_CONTENT_TYPE_IN_RESPONSE));
    Test.assert(lines.indexOf("Recovery not ready") >= 0 && lines.indexOf("Exertion blank") >= 0);
    // A closed read Garmin's reply could not be taken from, then the app opened and left with an ask out.
    PersonalReads.note(local(d, 6, 20), 2, null);
    PersonalReads.note(local(d, 6, 21), 3, Communications.INVALID_HTTP_BODY_IN_NETWORK_RESPONSE);
    PersonalReads.note(local(d, 6, 30), 2, null);
    PersonalReads.note(local(d, 6, 31), 3, 200);
    PersonalReads.note(local(d, 6, 32), 2, null);
    Test.assertEqual("1 unanswered · Failed -400", Pages.MorningPage.lines(Pages.MorningPage.row(d), d)[3]);
    return true;
}

(:test)
function openingKeepsWhatTheClosedReadsEndedOn(logger as Test.Logger) as Boolean {
    var net = heldMorning(6, 0);
    var now = Nav.clock;
    var d = PersonalReads.today(now);
    try {
        Test.assert(PersonalReads.morning(now, null, false, true));
        net.deliver();
        gateAt(now + 600);
        Nav.catchUp();
        catchUpTicks();
        net.deliver();
        var r = Pages.MorningPage.row(d);
        Test.assert(r[2] == 2 && r[6] == 1 && r.size() == 15 && r[14][0] == 200 && r[14][1] == 6 * 3600);
        Test.assert(Pages.MorningPage.lines(r, d).indexOf("1 asked · 200 06:00") >= 0);
        gateAt(now + 600 + PersonalReads.OPEN_GAP);
        PersonalForegroundReads.expire();
        net.deliver();
        r = Pages.MorningPage.row(d);
        Test.assert(r[2] == 3 && r[14][1] == 6 * 3600);
        return true;
    } finally {
        Connect.transport = null;
        Source.feed = null;
        leaveApp();
    }
}

(:test)
function thisMorningNamesEachClosedRequestThatFailed(logger as Test.Logger) as Boolean {
    var names = ["token", "sleep", "HRV", "prior sleep", "prior HRV", "weight"];
    try {
        for (var i = 0; i < names.size(); i++) {
            var net = heldNights();
            var now = Nav.clock;
            var d = PersonalReads.today(now);
            closedRead(net, now, i, Communications.BLE_REQUEST_TOO_LARGE, null);
            Test.assertEqual(i + 1, net.calls);
            var r = Pages.MorningPage.row(d);
            assertFailures(r, [i, -102, now], [i, -102, now]);
            var out = Pages.MorningPage.failures(r);
            Test.assertEqual(2, out.size());
            Test.assertEqual("First failed 06:00", out[0]);
            Test.assertEqual(names[i] + " -102", out[1]);
            // The night's own answer and failure read as before; weight's is only in the new record.
            Test.assert(i == 5 ? r[11] == 200 && r[13] == null : r[11] == -102 && r[13] == -102);
            Test.assert(Store.get("gh") == null);
            // Nights read before the refusal are kept: today's from its sleep on, yesterday's likewise.
            var today = Store.day(d);
            var prior = Store.day(d - 1);
            Test.assert(i < 2 ? today == null : today["sl"] == 420 && (i == 2 || today["hv"] != null));
            Test.assert(i < 4 ? prior == null : prior["sl"] == 420 && (i == 4 || prior["hv"] != null));
            // The next pass due reads the whole morning and leaves the record as it was.
            closedRead(net, now + 7200, 99, 0, null);
            Test.assertEqual(now + 7200, Store.get("ga"));
            Test.assert(Store.day(d)["hv"] != null && Store.day(d - 1)["hv"] != null && Store.get("personalMorning") == d);
            assertFailures(Pages.MorningPage.row(d), [i, -102, now], [i, -102, now]);
            leaveApp();
        }
        return true;
    } finally {
        Connect.transport = null;
        Source.feed = null;
        leaveApp();
    }
}

(:test)
function theFirstClosedFailureOutlivesLaterOnes(logger as Test.Logger) as Boolean {
    var net = heldNights();
    var now = Nav.clock;
    var d = PersonalReads.today(now);
    try {
        closedRead(net, now, 1, Communications.BLE_REQUEST_TOO_LARGE, null);
        var sleep = [1, -102, now];
        // The token is held now. A reply the job itself rejects is named for its own request.
        closedRead(net, now + 600, 1, 200, "not a night");
        assertFailures(Pages.MorningPage.row(d), sleep, [2, -400, now + 600]);
        closedRead(net, now + 1200, 4, 500, null);
        var r = Pages.MorningPage.row(d);
        assertFailures(r, sleep, [5, 500, now + 1200]);
        var out = Pages.MorningPage.failures(r);
        Test.assertEqual("sleep -102", out[1]);
        Test.assertEqual("Latest failed 06:20", out[2]);
        Test.assertEqual("weight 500", out[3]);
        // Tomorrow starts its own record and leaves today's.
        closedRead(net, now + 86400, 0, 429, null);
        assertFailures(Pages.MorningPage.row(d), sleep, [5, 500, now + 1200]);
        var next = Pages.MorningPage.row(d + 1);
        Test.assertEqual(429, next[16][1]);
        return true;
    } finally {
        Connect.transport = null;
        Source.feed = null;
        leaveApp();
    }
}

(:test)
function eachFailureKeepsTheTimeItsOwnReplyArrived(logger as Test.Logger) as Boolean {
    var net = heldNights();
    var d = PersonalReads.today(Nav.clock);
    try {
        // The prior night's sleep is refused, each reply in its own minute.
        var t = local(d, 5, 59) + 50;
        gateAt(t);
        Test.assert(PersonalReads.morning(t, null, false, true));
        net.at(t + 5, null, null);
        net.at(t + 20, null, null);
        net.at(t + 40, null, null);
        net.at(t + 75, Communications.BLE_REQUEST_TOO_LARGE, null);
        var first = [3, -102, local(d, 6, 1) + 5];
        assertFailures(Pages.MorningPage.row(d), first, first);
        // The recheck's weight fails a minute after the last reply of the night.
        t = local(d, 8, 2);
        gateAt(t);
        Test.assert(PersonalReads.morning(t, null, false, true));
        net.at(t + 5, null, null);
        net.at(t + 10, null, null);
        net.at(t + 20, null, null);
        var reply = net.at(t + 30, null, null);
        Test.assertEqual(1, net.queue.size());
        net.at(t + 95, 500, null);
        var r = Pages.MorningPage.row(d);
        assertFailures(r, first, [5, 500, local(d, 8, 3) + 35]);
        // The answer the screen already shows is untouched: the night's, at its own time.
        Test.assert(r[11] == 200 && r[12] == 8 * 3600 + 2 * 60 + 30 && r[13] == -102);
        var out = Pages.MorningPage.failures(r);
        Test.assertEqual("First failed 06:01", out[0]);
        Test.assertEqual("Latest failed 08:03", out[2]);
        // A reply handed over twice counts once.
        gateAt(t + 100);
        reply.invoke(500, null);
        assertFailures(Pages.MorningPage.row(d), first, [5, 500, local(d, 8, 3) + 35]);
        return true;
    } finally {
        Connect.transport = null;
        Source.feed = null;
        leaveApp();
    }
}

(:test)
function aRequestHeldBackTakesNoPlace(logger as Test.Logger) as Boolean {
    var net = heldNights();
    var now = Nav.clock;
    var d = PersonalReads.today(now);
    try {
        // Garmin throttles another read mid-pass: HRV is held back after a good sleep reply.
        Test.assert(PersonalReads.morning(now, null, false, true));
        net.at(now + 5, null, null);
        Store.put("gb", now + 10);
        net.at(now + 10, null, null);
        Test.assertEqual(0, net.queue.size());
        var r = Pages.MorningPage.row(d);
        Test.assert(r.size() == 14 && r[11] == 429 && r[13] == 429);
        // A real refusal then takes the first place, and a later held-back request leaves it the latest.
        Store.drop("gb");
        closedRead(net, now + 3600, 0, Communications.BLE_REQUEST_TOO_LARGE, null);
        var sleep = [1, -102, now + 3600];
        assertFailures(Pages.MorningPage.row(d), sleep, sleep);
        gateAt(now + 7200);
        Test.assert(PersonalReads.morning(now + 7200, null, false, true));
        Store.put("gb", now + 7200);
        net.at(now + 7200, null, null);
        Test.assertEqual(0, net.queue.size());
        r = Pages.MorningPage.row(d);
        Test.assertEqual(429, r[11]);
        assertFailures(r, sleep, sleep);
        return true;
    } finally {
        Connect.transport = null;
        Source.feed = null;
        leaveApp();
    }
}

(:test)
function aRequestWithoutItsTokenTakesNoPlace(logger as Test.Logger) as Boolean {
    var net = heldNights();
    var now = Nav.clock;
    var d = PersonalReads.today(now);
    try {
        Test.assert(PersonalReads.morning(now, null, false, true));
        net.at(now + 5, null, null);
        Store.drop(PersonalReads.BEARER);
        net.at(now + 10, null, null);
        Test.assertEqual(0, net.queue.size());
        var r = Pages.MorningPage.row(d);
        Test.assert(r.size() == 14 && r[11] == PersonalReads.INVALID);
        return true;
    } finally {
        Connect.transport = null;
        Source.feed = null;
        leaveApp();
    }
}

(:test)
function aRequestTheSdkWillNotStartIsListed(logger as Test.Logger) as Boolean {
    var net = heldNights();
    var now = Nav.clock;
    var d = PersonalReads.today(now);
    try {
        // The second request, sleep, is refused as it is made.
        net.refuse = 2;
        Test.assert(PersonalReads.morning(now, null, false, true));
        net.at(now + 5, null, null);
        var refused = [1, Communications.UNKNOWN_ERROR, now + 5];
        assertFailures(Pages.MorningPage.row(d), refused, refused);
        return true;
    } finally {
        Connect.transport = null;
        Source.feed = null;
        leaveApp();
    }
}

(:test)
function aFailureAfterMidnightStaysWithItsMorning(logger as Test.Logger) as Boolean {
    var net = heldNights();
    var d = PersonalReads.today(Nav.clock);
    try {
        var t = local(d, 23, 59) + 30;
        gateAt(t);
        Test.assert(PersonalReads.morning(t, null, false, true));
        net.at(t + 5, null, null);
        net.at(t + 45, Communications.BLE_REQUEST_TOO_LARGE, null);
        var first = [1, -102, local(d + 1, 0, 0) + 15];
        assertFailures(Pages.MorningPage.row(d), first, first);
        Test.assertEqual("First failed 00:00", Pages.MorningPage.failures(Pages.MorningPage.row(d))[0]);
        Test.assert(Pages.MorningPage.row(d + 1).size() == 14);
        // The next morning's own first failure is its own.
        t = local(d + 1, 6, 0);
        gateAt(t);
        Test.assert(PersonalReads.morning(t, null, false, true));
        net.at(t + 5, 500, null);
        var next = Pages.MorningPage.row(d + 1);
        Test.assert(next[15][1] == 500 && next[15][2] == t + 5);
        assertFailures(Pages.MorningPage.row(d), first, first);
        return true;
    } finally {
        Connect.transport = null;
        Source.feed = null;
        leaveApp();
    }
}

(:test)
function midnightLeavingTheWeightUnaskedTakesNoPlace(logger as Test.Logger) as Boolean {
    var net = heldNights();
    var d = PersonalReads.today(Nav.clock);
    try {
        for (var day = 0; day < 2; day++) {
            var failure = null;
            if (day == 1) {
                // A real refusal earlier that day, of sleep: the token is held by now.
                closedRead(net, local(d + day, 6, 0), 0, Communications.BLE_REQUEST_TOO_LARGE, null);
                failure = [1, -102, local(d + day, 6, 0)];
            }
            var t = local(d + day, 23, 59) + 20;
            gateAt(t);
            Test.assert(PersonalReads.morning(t, null, false, true));
            var asks = net.queue[0][1].find(PersonalReads.TOKEN) != null ? 4 : 3;
            for (var i = 0; i < asks; i++) { net.at(t + 5 * i, null, null); }
            // The prior night's HRV arrives after midnight, so today's weight is never asked.
            net.at(t + 50, null, null);
            Test.assertEqual(0, net.queue.size());
            var r = Pages.MorningPage.row(d + day);
            if (failure == null) { Test.assert(r.size() == 14); }
            else { assertFailures(r, failure, failure); }
        }
        return true;
    } finally {
        Connect.transport = null;
        Source.feed = null;
        leaveApp();
    }
}

(:test)
function theFailureRecordStopsWhenTheAppReads(logger as Test.Logger) as Boolean {
    var net = heldNights();
    var now = Nav.clock;
    var d = PersonalReads.today(now);
    try {
        closedRead(net, now, 1, Communications.BLE_REQUEST_TOO_LARGE, null);
        gateAt(now + 7200);
        Test.assertEqual(:syncing, Menu.sync(now + 7200, null));
        catchUpTicks();
        net.failAt(0, Communications.BLE_CONNECTION_UNAVAILABLE, null);
        closedRead(net, now + 9000, 0, 500, null);
        var r = Pages.MorningPage.row(d);
        Test.assert(r[11] == 500 && r[14][0] == -102);
        assertFailures(r, [1, -102, now], [1, -102, now]);
        // A morning the app read first gets none.
        var t = local(d + 1, 6, 0);
        gateAt(t);
        Test.assertEqual(:syncing, Menu.sync(t, null));
        catchUpTicks();
        net.failAt(0, Communications.BLE_CONNECTION_UNAVAILABLE, null);
        closedRead(net, t + 1800, 0, 500, null);
        Test.assert(Pages.MorningPage.failures(Pages.MorningPage.row(d + 1)) == null);
        return true;
    } finally {
        Connect.transport = null;
        Source.feed = null;
        leaveApp();
    }
}

(:test)
function aClosedReplyNoLongerWantedIsNotRecorded(logger as Test.Logger) as Boolean {
    var net = heldNights();
    var now = Nav.clock;
    var d = PersonalReads.today(now);
    try {
        // Past its hold.
        Test.assert(PersonalReads.morning(now, null, false, true));
        gateAt(now + Connect.HOLD + 5);
        net.failAt(0, Communications.BLE_REQUEST_TOO_LARGE, null);
        var r = Pages.MorningPage.row(d);
        Test.assert(r.size() == 14 && r[11] == null);
        // Overtaken: a later job holds the lease when the reply comes.
        var t = now + 600;
        gateAt(t);
        Test.assert(PersonalReads.morning(t, null, false, true));
        Store.put("personalLease", Store.get("personalLease") + 1);
        net.failAt(0, Communications.BLE_REQUEST_TOO_LARGE, null);
        r = Pages.MorningPage.row(d);
        Test.assert(r.size() == 14 && r[11] == null);
        return true;
    } finally {
        Connect.transport = null;
        Source.feed = null;
        leaveApp();
    }
}

(:test)
function aMorningKeptByAnEarlierBuildTakesTheRecord(logger as Test.Logger) as Boolean {
    var net = heldNights();
    var now = Nav.clock;
    var d = PersonalReads.today(now);
    try {
        var t = 5 * 3600;
        var yesterday = [d - 1, t, 1, 1, 1, t, 1, null, null, null, null, -102, t, -102];
        Store.put("tm", [yesterday, [d, t, 1, 1, 1, t, 1, null, null, null, null, -400, t, -400]]);
        Test.assert(Pages.MorningPage.failures(Pages.MorningPage.row(d)) == null);
        closedRead(net, now, 1, Communications.BLE_REQUEST_TOO_LARGE, null);
        var r = Pages.MorningPage.row(d);
        Test.assert(r[14] == null && r[4] == 2 && r[13] == -102);
        assertFailures(r, [1, -102, now], [1, -102, now]);
        Test.assert(Pages.MorningPage.row(d - 1).size() == 14);
        Test.assert(Pages.MorningPage.lines(r, d).indexOf("Closed: 2, last 06:00") >= 0);
        // The app's first read still keeps how the closed reads ended beside it.
        gateAt(now + 7200);
        Test.assertEqual(:syncing, Menu.sync(now + 7200, null));
        catchUpTicks();
        net.deliver();
        r = Pages.MorningPage.row(d);
        Test.assert(r.size() == 17 && r[14][0] == -102);
        assertFailures(r, [1, -102, now], [1, -102, now]);
        return true;
    } finally {
        Connect.transport = null;
        Source.feed = null;
        leaveApp();
    }
}

(:test)
function detailsOpenTheClosedFailuresWhenThereAreAny(logger as Test.Logger) as Boolean {
    fresh();
    var d = PersonalReads.today(Nav.now());
    var bare = [d - 1, 14460, 1, 1, 1, 20000, 1, null, null, null, null, 200, 30000, null];
    Store.put(Pages.MorningPage.KEY, [bare, [d, 14460, 2, 2, 2, 20000, 2, null, null, null, null, 200, 30000, null, null,
        [1, -102, local(d, 6, 0)], [5, 500, local(d, 8, 3)]]]);
    var view = new Pages.MorningPage.MorningView();
    var input = new Pages.MorningPage.MorningDelegate(view);
    Test.assert(pressStart(input) && view.details && !view.failed && !wrote(view, "sleep -102"));
    Test.assert(pressStart(input) && view.failed && wrote(view, "First failed 06:00") && wrote(view, "sleep -102") &&
        wrote(view, "Latest failed 08:03") && wrote(view, "weight 500"));
    input.onBack();
    Test.assert(view.details && !view.failed);
    view.tap(130, 100);
    Test.assert(view.failed);
    input.onNextPage();
    Test.assert(view.details && !view.failed && view.page == 1);
    // A morning with no failure has nothing behind its details.
    view.tap(130, 100);
    Test.assert(pressStart(input) && view.details && !view.failed);
    input.onBack();
    Test.assert(!view.details);
    return true;
}

// This morning with last night's closed failures open, late at night on `d`.
(:debug)
function openFailures(net, d) {
    closedRead(net, local(d, 23, 30), 1, Communications.BLE_REQUEST_TOO_LARGE, null);
    var view = new Pages.MorningPage.MorningView();
    var input = new Pages.MorningPage.MorningDelegate(view);
    Test.assert(pressStart(input) && pressStart(input) && view.failed && wrote(view, "sleep -102"));
    return view;
}

// A new morning's row, with no failures, took the page's place: its details, and Back goes on as from them.
(:debug)
function assertFellBackToDetails(view) {
    var input = new Pages.MorningPage.MorningDelegate(view);
    Test.assertEqual(2, Pages.MorningPage.rows().size());
    Test.assert(wrote(view, "This morning") && !wrote(view, "Closed app") && !view.failed && view.details && view.page == 0);
    // Nothing is behind these details, and the morning before still opens its failures.
    Test.assert(pressStart(input) && view.details && !view.failed);
    input.onNextPage();
    Test.assert(view.page == 1 && pressStart(input) && view.failed && wrote(view, "sleep -102"));
    input.onBack();
    Test.assert(view.details && !view.failed && view.page == 1);
    input.onPreviousPage();
    input.onBack();
    Test.assert(!view.details && view.page == 0 && wrote(view, "Sleep data"));
}

(:test)
function openFailuresGiveWayToTheAppsOwnNewMorning(logger as Test.Logger) as Boolean {
    var net = heldNights();
    var d = PersonalReads.today(Nav.clock);
    try {
        var view = openFailures(net, d);
        var t = local(d + 1, 6, 0);
        gateAt(t);
        Test.assert(PersonalForegroundReads.opening(t, null));
        assertFellBackToDetails(view);
        return true;
    } finally {
        Connect.transport = null;
        Source.feed = null;
        leaveApp();
    }
}

(:test)
function openFailuresGiveWayToAClosedPassAfterMidnight(logger as Test.Logger) as Boolean {
    var net = heldNights();
    var d = PersonalReads.today(Nav.clock);
    try {
        var view = openFailures(net, d);
        gateAt(local(d + 1, 0, 5));
        PersonalReads.morning(local(d + 1, 0, 5), null, false, true);
        assertFellBackToDetails(view);
        return true;
    } finally {
        Connect.transport = null;
        Source.feed = null;
        leaveApp();
    }
}

(:test)
function syncNowKeepsWhatTheClosedReadsEndedOn(logger as Test.Logger) as Boolean {
    var net = heldMorning(6, 0);
    var now = Nav.clock;
    var d = PersonalReads.today(now);
    try {
        PersonalReads.note(now, 4, true);
        PersonalReads.note(now, 2, null);
        PersonalReads.note(now, 3, Communications.INVALID_HTTP_BODY_IN_NETWORK_RESPONSE);
        gateAt(now + 600);
        Test.assertEqual(:syncing, Menu.sync(now + 600, null));
        catchUpTicks();
        net.deliver();
        var r = Pages.MorningPage.row(d);
        Test.assert(r.size() == 15);
        Test.assert(Pages.MorningPage.lines(r, d).indexOf("1 asked · -400 06:00") >= 0);
        return true;
    } finally {
        Connect.transport = null;
        Source.feed = null;
        leaveApp();
    }
}
