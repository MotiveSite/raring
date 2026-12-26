import Toybox.Lang;
import Toybox.System;
import Toybox.Test;
import Toybox.Time;

class BoundarySample {
    var when;
    var data = 175;
    function initialize(at) { when = new Time.Moment(at); }
}

class BoundaryIter {
    var sample;
    function initialize(at) { sample = new BoundarySample(at); }
    function next() {
        var result = sample;
        sample = null;
        return result;
    }
}

(:background :glance)
class FixtureSendError extends Lang.Exception {
    function initialize() { Exception.initialize(); }

    function getErrorMessage() as String or Null { return "synthetic exception detail"; }
}

// Only the Garmin SDK delivery call is replaced. Snap still computes the
// same numbers as the app and constructs the actual complication values.
(:background :glance)
module CompanionFixture {
    var wire = {};
    var throwFirst = false;

    function capture(id, row) {
        if (id == 0 && throwFirst) { throw new FixtureSendError(); }
        wire[id] = row[:value];
    }

    function noSamples(from, now) { return null; }
    function endpoint(from, now) { return new BoundaryIter(now); }
    function noActivities() { return null; }
}

function checkDashboardWire(now) {
    var m = Plan.dashboard(Nav.context());
    Test.assert(m[:rec] == 72 && m[:e] == 45 && m[:lo] == 40 && m[:hi] == 64 && m[:prov]);
    Test.assertEqual("1|" + now + "|" + m[:rec] + "|green|X:" + m[:e] + "," +
        m[:lo] + "," + m[:hi] + "," + (m[:prov] ? "1" : "0") + "|—", CompanionFixture.wire[0]);
    Test.assertEqual("1|" + now + "|" + m[:e] + "|" + m[:lo] + "|" + m[:hi] +
        "|R:" + m[:rec] + "|—|—|—|—|—|—|" + m[:prov], CompanionFixture.wire[1]);
    Test.assertEqual("1|" + now + "|—|—|—|—", CompanionFixture.wire[2]);
    Test.assert(!CompanionFixture.wire.hasKey(3));
}

(:test)
function openingTheRealDashboardAndPagelessCollectPublishBothSummaries(logger as Test.Logger) as Boolean {
    var now = 1800000000;
    var oldStore = Store.fake;
    var oldOff = Log.off;
    var oldFeeds = [Source.feed, Source.activityFeed, Source.stepsFeed, Source.scheduleFeed];
    var oldClock = Nav.clock;
    try {
        Test.assert(DEMO == null && Nav.boot == null);
        Store.fake = {};
        Store.flush();
        Log.off = true;
        Nav.clock = now;
        Source.feed = new Lang.Method(CompanionFixture, :noSamples);
        Source.activityFeed = new Lang.Method(CompanionFixture, :noActivities);
        Source.stepsFeed = 0;
        Source.scheduleFeed = [null, null];
        var d = Clock.day(now, Clock.offset(now));
        Store.put("rv", {"wk" => Clock.weekStart(d)});
        Store.put("cs", {"at" => now - 300});
        Store.putDay(d, {"rc" => 72, "t" => 22, "c" => 3600, "tg" => [40, 64, true], "mu" => 1, "eu" => 1});
        Test.assert(PersonalReads.record() == null && Snap.reviewOwed(d) == null && Nav.dueUpdate(Nav.context()) == null);

        CompanionFixture.wire = {};
        PersonalAppHost.enter();
        var page = new PageView(:dashboard);
        page.onShow();
        Test.assert(Nav.boot != null);
        var ticks = 0;
        while (Nav.boot != null && ticks < 50) {
            Nav.step();
            ticks++;
        }
        // With no heart rate read, that time is left for a later pass.
        Test.assert(ticks > 0 && Nav.boot == null && Store.get("cs")["at"] == now - 300);
        checkDashboardWire(now);
        var rec = CompanionFixture.wire[0];
        var exe = CompanionFixture.wire[1];
        page.onHide();

        CompanionFixture.wire = {};
        Nav.clock = now + 300;
        Test.assert(Collect.run(Nav.clock));
        checkDashboardWire(Nav.clock);

        // A window with only an endpoint still publishes Recovery and unavailable Exertion.
        CompanionFixture.wire = {};
        Nav.clock += 300;
        Store.putDay(Clock.day(Nav.clock, Clock.offset(Nav.clock)), {"rc" => 72});
        Source.feed = new Lang.Method(CompanionFixture, :endpoint);
        Test.assert(Collect.run(Nav.clock));
        Test.assertEqual("1|" + Nav.clock + "|72|green|X:—,—,—,—|—", CompanionFixture.wire[0]);
        Test.assertEqual("1|" + Nav.clock + "|—|—|—|R:72|—|—|—|—|—|—|—", CompanionFixture.wire[1]);

        System.println("COMPANION_REC " + rec);
        System.println("COMPANION_EXE " + exe);
        return true;
    } finally {
        PersonalAppHost.exit();
        if (Nav.boot != null) { Nav.boot.stop(); Nav.boot = null; }
        Nav.clock = oldClock;
        Source.feed = oldFeeds[0];
        Source.activityFeed = oldFeeds[1];
        Source.stepsFeed = oldFeeds[2];
        Source.scheduleFeed = oldFeeds[3];
        Store.fake = oldStore;
        Store.flush();
        Log.off = oldOff;
        CompanionFixture.wire = {};
    }
}

(:test)
function aFirstSendThrowDoesNotSkipOtherPacketsAndOnlyOutcomesAreLogged(logger as Test.Logger) as Boolean {
    var now = 1800000000;
    var oldStore = Store.fake;
    var oldOff = Log.off;
    var oldCapture = Log.capture;
    try {
        Store.fake = {};
        Store.flush();
        Log.off = false;
        Log.capture = [];
        var d = Clock.day(now, Clock.offset(now));
        Store.putDay(d, {"rc" => 72, "t" => 22, "c" => 3600, "tg" => [40, 64, true]});

        CompanionFixture.wire = {};
        CompanionFixture.throwFirst = true;
        var s = Snap.refresh(now, true);
        Test.assert(!CompanionFixture.wire.hasKey(0));
        Test.assertEqual("1|1800000000|45|40|64|R:72|—|—|—|—|—|—|true", CompanionFixture.wire[1]);
        Test.assertEqual("1|1800000000|—|—|—|—", CompanionFixture.wire[2]);
        Test.assertEqual(3, Log.capture.size());
        Test.assertEqual("PUBLISH 0 threw", Log.capture[0]);
        Test.assertEqual("PUBLISH 1 returned", Log.capture[1]);
        Test.assertEqual("PUBLISH 2 returned", Log.capture[2]);

        Snap.publish(s);
        Test.assertEqual(3, Log.capture.size());
        CompanionFixture.throwFirst = false;
        Snap.publish(s);
        Test.assertEqual(4, Log.capture.size());
        Test.assertEqual("PUBLISH 0 returned", Log.capture[3]);

        Snap.refresh(now + 3600, true);
        Test.assertEqual(7, Log.capture.size());
        Test.assertEqual("PUBLISH 0 returned", Log.capture[4]);
        Test.assertEqual("PUBLISH 1 returned", Log.capture[5]);
        Test.assertEqual("PUBLISH 2 returned", Log.capture[6]);
        return true;
    } finally {
        CompanionFixture.throwFirst = false;
        CompanionFixture.wire = {};
        Log.off = oldOff;
        Log.capture = oldCapture;
        Store.fake = oldStore;
        Store.flush();
    }
}

// Exertion and its aim stay usable by the face when the stored Recovery is not: both packets say Recovery is
// missing, which the face reads. The consumer tests decode the printed packets.
(:test)
function anUnreadableRecoveryIsPublishedAsMissingBesideExertionOnTheRefreshPath(logger as Test.Logger) as Boolean {
    var now = 1800000000;
    var oldStore = Store.fake;
    var oldOff = Log.off;
    var oldCapture = Log.capture;
    try {
        Store.fake = {};
        Store.flush();
        Log.off = false;
        Log.capture = [];
        var d = Clock.day(now, Clock.offset(now));
        // The kept aim means the refresh needs no Recovery. A string and a number the face would refuse are both unreadable.
        var unreadable = ["unreadable", 72.5];
        for (var i = 0; i < unreadable.size(); i++) {
            Store.putDay(d, {"rc" => unreadable[i], "t" => 22, "c" => 3600, "tg" => [40, 64, true]});
            CompanionFixture.wire = {};
            Log.capture = [];
            Snap.refresh(now, true);
            Test.assertEqual("1|1800000000|—|—|X:45,40,64,1|—", CompanionFixture.wire[0]);
            Test.assertEqual("1|1800000000|45|40|64|R:—|—|—|—|—|—|—|true", CompanionFixture.wire[1]);
            Test.assertEqual("1|1800000000|—|—|—|—", CompanionFixture.wire[2]);
            Test.assertEqual("PUBLISH 0 returned", Log.capture[0]);
            Test.assertEqual("PUBLISH 1 returned", Log.capture[1]);
            Test.assertEqual("PUBLISH 2 returned", Log.capture[2]);
            Store.fake = {};
            Store.flush();
        }
        System.println("COMPANION_UNREADABLE_REC " + CompanionFixture.wire[0]);
        System.println("COMPANION_UNREADABLE_EXE " + CompanionFixture.wire[1]);
        return true;
    } finally {
        CompanionFixture.wire = {};
        Log.off = oldOff;
        Log.capture = oldCapture;
        Store.fake = oldStore;
        Store.flush();
    }
}

(:test)
function complicationPacketsKeepMissingMembersAndCompactWorstCaseLengths(logger as Test.Logger) as Boolean {
    var oldOff = Log.off;
    try {
        Log.off = true;
        CompanionFixture.wire = {};
        // Three-digit scores and the longest timestamp; an em dash is three UTF-8 bytes.
        Snap.publish({"t" => 2147483647, "r" => 100, "e" => 100});
        Test.assertEqual("1|2147483647|100|green|X:100,—,—,—|—", CompanionFixture.wire[0]);
        Test.assertEqual(44, CompanionFixture.wire[0].toUtf8Array().size());
        Snap.publish({"t" => 2147483647, "r" => 100, "e" => 100, "lo" => 100, "hi" => 100, "pv" => false});
        Test.assertEqual("1|2147483647|100|100|100|R:100|—|—|—|—|—|—|false", CompanionFixture.wire[1]);
        Test.assertEqual(60, CompanionFixture.wire[1].toUtf8Array().size());
        Test.assertEqual("1|2147483647|100|green|X:100,100,100,0|—", CompanionFixture.wire[0]);

        Snap.publish({"t" => 1800000000, "r" => 0, "e" => 0});
        Test.assertEqual("1|1800000000|0|red|X:0,—,—,—|—", CompanionFixture.wire[0]);
        Snap.publish({"t" => 1800000000});
        Test.assertEqual("1|1800000000|—|—|X:—,—,—,—|—", CompanionFixture.wire[0]);
        Test.assertEqual("1|1800000000|—|—|—|R:—|—|—|—|—|—|—|—", CompanionFixture.wire[1]);
        return true;
    } finally {
        CompanionFixture.wire = {};
        Log.off = oldOff;
    }
}
