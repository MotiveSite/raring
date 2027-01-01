import Toybox.Activity;
import Toybox.Application.Storage;
import Toybox.Communications;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.Test;
import Toybox.Time;
import Toybox.Time.Gregorian;
import Toybox.WatchUi;

// The standalone app's numbers and words (RAR-93). Every test runs on a fresh
// fake store and a silent log, and drives the same functions the watch runs.

(:debug)
const T0 = 1800000000;
(:debug)
const TZ = -18000;

(:debug)
class FakeMoment {
    var _v;
    function initialize(v) { _v = v; }
    function value() { return _v; }
}

(:debug)
class FakeSample {
    var when;
    var data;
    function initialize(t, hr) { when = new FakeMoment(t); data = hr; }
}

(:debug)
class FakeActivity {
    var type;
    var startTime;
    var duration;
    function initialize(sport, start, seconds) {
        type = sport;
        startTime = start == null ? null : new FakeMoment(start);
        duration = seconds == null ? null : new FakeMoment(seconds);
    }
}

(:debug)
class FakeIter {
    var _s;
    var _i = 0;
    function initialize(s) { _s = s; }
    function next() {
        if (_i >= _s.size()) { return null; }
        _i++;
        return _s[_i - 1];
    }
}

(:debug)
class ActivityHistoryError extends Lang.Exception {
    function initialize() { Exception.initialize(); }
}

(:debug)
class BrokenActivityIter {
    function next() { throw new ActivityHistoryError(); }
}

(:debug)
function fresh() {
    Nav.clock = null;
    Nav.failed = false;
    Nav._pendingReminder = null;
    Nav._openedReminder = null;
    RaringApp.launchState = null;
    Remind.notifier = null;
    Remind.probe = null;
    Store.fake = {};
    Store.keep = true;
    Store.flush();
    Log.off = true;
    Log.capture = null;
    Source.scheduleFeed = null;
    Source.stepsFeed = null;
    Source.activityFeed = null;
    Pages.SleepStory._emptyAt = null;
    if (Pages.SleepStory._again != null) { Pages.SleepStory._again.stop(); }
    Connect.transport = null;
    Connect.clock = null;
    PersonalAppHost.exit();
    PersonalAppHost._opened = false;
    PersonalAppHost._repaired = false;
    PersonalAppHost._handover = false;
    PersonalAppHost.flow = null;
    Menu.probe = null;
    Menu.syncing = false;
    Menu.shut();
    Menu._sync = null;
    PersonalReads.fresh = false;
    if (Nav.boot != null) { Nav.stop(); }
    Nav.after = null;
    PersonalForegroundReads.pace = null;
    PersonalForegroundReads.stage = null;
    PersonalAppHost.retryPace = null;
    if (Weight.retry != null) { Weight.retry.stop(); }
    Weight.retry = null;
    Weight.job = null;
    Weight.follow = null;
}

// Samples every `every` seconds from `a` up to (not including) `b`, all at `hr`.
(:debug)
function samples(a, b, every, hr) {
    var out = [];
    for (var t = a; t < b; t += every) { out.add(new FakeSample(t, hr)); }
    return new FakeIter(out);
}

(:test)
function appLocalDaysAndWeeks(logger as Test.Logger) as Boolean {
    var d = Clock.day(T0, TZ);
    Test.assert(Clock.start(d, TZ) <= T0 && Clock.start(d + 1, TZ) > T0);
    Test.assert(Clock.weekday(d) >= 0 && Clock.weekday(d) < 7);
    Test.assert(Clock.weekday(Clock.weekStart(d)) == 0 && d - Clock.weekStart(d) < 7);
    Test.assert(Calendar.hhmm(21 * 3600 + 45 * 60).equals("21:45"));
    return true;
}

(:test)
function clockOffsetUsesTheCalendarDateOnBothSidesOfMidnight(logger as Test.Logger) as Boolean {
    // These instants straddle New Year in western and eastern time zones.
    // Run in UTC+13 and UTC−11 to distinguish offsets with the same clock hours.
    var times = [1798747200, 1798776000]; // 2026-12-31 20:00, 2027-01-01 04:00 UTC.
    for (var i = 0; i < times.size(); i++) {
        var t = times[i];
        var loc = Gregorian.info(new Time.Moment(t), Time.FORMAT_SHORT);
        var wall = Gregorian.moment({:year => loc.year, :month => loc.month, :day => loc.day,
            :hour => loc.hour, :minute => loc.min, :second => loc.sec}).value();
        logger.debug("Calendar offset at " + t + " is " + (wall - t));
        Test.assert(Clock.offset(t) == wall - t);
    }
    return true;
}

(:test)
function appHeartRateGapsAreNotEffort(logger as Test.Logger) as Boolean {
    // 10 minutes of samples every 10 s at 80% of reserve (rest 50, max 190: 162 bpm), then silence.
    var t = new Tally(T0, T0 + 3600, 50, 190, null);
    t.consume(samples(T0, T0 + 600, 10, 162), 360);
    Test.assert(t.covered == 600 + Zones.HOLD - 10 || t.covered == 600 + 10 || t.covered > 590);
    // The last sample speaks for at most HOLD seconds: an hour window is nowhere near covered.
    Test.assert(t.covered <= 600 + Zones.HOLD);
    // 80% of reserve weighs 4 per minute: about 10-12 minutes of it.
    Test.assert(t.weighted > 38.0 && t.weighted < 50.0);
    // A glitch reading is a gap, not a zero.
    var g = new Tally(T0, T0 + 600, 50, 190, null);
    g.consume(samples(T0, T0 + 600, 10, 5), 360);
    Test.assert(g.covered == 0 && g.weighted == 0.0);
    // Nothing known of rest and maximum: seconds are read but no effort is claimed.
    var n = new Tally(T0, T0 + 600, null, null, null);
    n.consume(samples(T0, T0 + 600, 10, 150), 360);
    Test.assert(n.covered > 0 && n.weighted == 0.0);
    return true;
}

(:test)
function appEmptyHeartRateWindowsStillReachTheEnd(logger as Test.Logger) as Boolean {
    var end = T0 + 600;
    var inputs = [[new FakeSample(end, 175)], [new FakeSample(end + 1, 175)],
        [new FakeSample(T0 - 1, 120), new FakeSample(end + 1, 175)], []];
    for (var i = 0; i < inputs.size(); i++) {
        var t = new Tally(T0, end, 50, 190, [90, 110, 130, 150, 170, 190]);
        Test.assertEqual(end, t.consume(new FakeIter(inputs[i]), 360));
        Test.assert(t.samples == 0 && t.weighted == 0.0 && t.covered == 0);
        Test.assert(t.low == 0 && t.hard == 0 && t.z2 == 0 && t.z45 == 0);
    }
    return true;
}

(:test)
function appOddHeartRatesNeverThrowFromTheOvernightRing(logger as Test.Logger) as Boolean {
    fresh();
    var end = T0 + 600;
    // Null, below 30 and above 240 bpm are gaps for the ring as for the tally; an endpoint ends the walk.
    var odd = [new FakeSample(T0, null), new FakeSample(T0 + 10, 29), new FakeSample(T0 + 20, 241),
        new FakeSample(T0 + 30, 120), new FakeSample(end, null), new FakeSample(end + 1, 120)];
    Overnight.open();
    try {
        var t = new Tally(T0, end, 50, 190, null);
        Test.assertEqual(end, t.consume(new FakeIter(odd), 360));
        Test.assert(t.samples == 4 && t.covered == Zones.HOLD);
    } finally {
        Overnight.close();
    }
    return true;
}

(:test)
function appEndpointClosesOnlyOneCappedHeartRateHold(logger as Test.Logger) as Boolean {
    var end = T0 + 600;
    var t = new Tally(T0, end, 50, 190, [90, 110, 130, 150, 170, 190]);
    Test.assertEqual(end, t.consume(new FakeIter([new FakeSample(T0, 120), new FakeSample(end, 175)]), 360));
    Test.assert(t.samples == 1 && t.covered == 120 && t.weighted == 2.0);
    Test.assert(t.z2 == 120 && t.z45 == 0);
    return true;
}

(:test)
function appZoneSecondsNeedThresholds(logger as Test.Logger) as Boolean {
    var bounds = [90, 110, 130, 150, 170, 190];
    var t = new Tally(T0, T0 + 600, 50, 190, bounds);
    t.consume(samples(T0, T0 + 600, 10, 120), 360);
    Test.assert(t.z2 > 590 && t.z45 == 0);
    var h = new Tally(T0, T0 + 600, 50, 190, bounds);
    h.consume(samples(T0, T0 + 600, 10, 175), 360);
    Test.assert(h.z45 > 590 && h.z2 == 0);
    return true;
}

(:test)
function appLongWindowReadsInPasses(logger as Test.Logger) as Boolean {
    var all = [];
    for (var i = 0; i < 100; i++) { all.add(new FakeSample(T0 + i * 10, 100)); }
    var t = new Tally(T0, T0 + 1000, 50, 190, null);
    var reached = t.consume(new FakeIter(all), 40);
    Test.assert(reached == T0 + 400 && t.samples == 40);
    var next = new Tally(reached, T0 + 1000, 50, 190, null);
    next.consume(new FakeIter(all), 360);
    // No second is counted twice across the passes.
    Test.assert(t.covered + next.covered == 1000);
    return true;
}

// A heart-rate history on a grid from `start` to `stop`, less its holes, handed over `lag` seconds late.
// Like the watch's, it holds the same samples wherever a read starts.
(:debug)
module PassFeed {
    var start;
    var stop;
    var every;
    var lag;
    var varied;
    var holes;
    // What the last read asked for.
    var asked;
    // The offset of a reading with no value, and whether each time holds a second, different reading.
    var blank;
    var twice;

    function begin(from, to, spacing) {
        fresh();
        start = from;
        stop = to;
        every = spacing;
        lag = 0;
        varied = true;
        holes = [];
        blank = null;
        twice = false;
        Store.put("cs", {"at" => from});
        Source.feed = new Lang.Method(PassFeed, :feed);
        Source.stepsFeed = 0;
    }

    function end() {
        Source.feed = null;
        Source.stepsFeed = null;
    }

    function feed(from, now) {
        asked = from;
        var t = from <= start ? start : start + (from - start + every - 1) / every * every;
        return new PassIter(t, now - lag < stop ? now - lag : stop);
    }

    // One uninterrupted tally up to `to` of every reading, however late it came.
    function whole(to) {
        var late = lag;
        lag = 0;
        var t = new Tally(start, to, Source.usualRestingHr(), Source.maxHr(), null);
        t.consume(feed(start, to), 100000);
        lag = late;
        return t;
    }

    // Passes at `first`, then every `step` seconds up to `last`. After each, the days hold what one tally
    // up to the cursor holds.
    function run(first, step, last) {
        var tz = Clock.offset(start);
        var d = Clock.day(start, tz);
        var midnight = Clock.start(d + 1, tz);
        var cursor = start;
        for (var now = first; now <= last; now += step) {
            // Each pass reads its cursor and days back from storage, as after a restart.
            Store.flush();
            var read = Collect.measure(now, tz);
            while (!read[1]) { read = Collect.measure(now, tz); }
            cursor = read[0];
            var one = whole(cursor);
            var a = Store.day(d);
            var b = Store.day(d + 1);
            var c = Score.num(a == null ? null : a["c"]) + Score.num(b == null ? null : b["c"]);
            var w = Score.num(a == null ? null : a["t"]) + Score.num(b == null ? null : b["t"]);
            Test.assertEqualMessage(one.covered, c.toNumber(), "covered " + every + "/" + step + " at " + (now - start));
            Test.assertMessage((w - one.weighted).abs() < 0.01, "weighted " + every + "/" + step + " at " + (now - start));
            if (cursor > midnight) {
                Test.assertEqualMessage(whole(midnight).covered, a["c"].toNumber(), "covered before midnight");
            }
        }
        return cursor;
    }

    // Each pass offset in the temporal event's five minutes, over an hour.
    function offsets(spacing) {
        var at = [0, 1, 17, 59, 119];
        for (var i = 0; i < at.size(); i++) {
            begin(T0, T0 + 3600, spacing);
            run(T0 + 300 + at[i], 300, T0 + 4200);
        }
        end();
    }
}

(:debug)
class PassIter {
    var _t;
    var _last;
    var _again = null;
    function initialize(t, last) {
        _t = t;
        _last = last;
    }
    function next() {
        var again = _again;
        if (again != null) {
            _again = null;
            return new FakeSample(again, 140);
        }
        while (_t <= _last) {
            var t = _t;
            _t += PassFeed.every;
            var held = true;
            for (var i = 0; i < PassFeed.holes.size(); i++) {
                var s = t - PassFeed.start;
                if (s >= PassFeed.holes[i][0] && s < PassFeed.holes[i][1]) { held = false; }
            }
            if (held) {
                if (PassFeed.twice) { _again = t; }
                var bpm = !PassFeed.varied || (t - PassFeed.start) / PassFeed.every % 5 == 0 ? 165 : 110;
                return new FakeSample(t, PassFeed.blank == t - PassFeed.start ? null : bpm);
            }
        }
        return null;
    }
}

(:test)
function appPassesLoseNothingBetweenOneAnother(logger as Test.Logger) as Boolean {
    // A reading a minute and a pass at 17 s past it: none of the 43 s to the next reading is lost.
    PassFeed.begin(T0, T0 + 3600, 60);
    PassFeed.varied = false;
    var cursor = PassFeed.run(T0 + 317, 300, T0 + 3917);
    var d = Clock.day(T0, Clock.offset(T0));
    logger.debug("covered " + Store.day(d)["c"] + " of " + (cursor - T0) + " s");
    Test.assertEqual(cursor - T0, Store.day(d)["c"]);
    PassFeed.end();
    return true;
}

(:test)
function appSplitPassesMatchOneTallyOfFrequentReadings(logger as Test.Logger) as Boolean {
    PassFeed.offsets(10);
    PassFeed.offsets(30);
    return true;
}

(:test)
function appSplitPassesMatchOneTallyOfReadingsWithinTheHold(logger as Test.Logger) as Boolean {
    PassFeed.offsets(60);
    PassFeed.offsets(90);
    PassFeed.offsets(120);
    return true;
}

(:test)
function appSplitPassesMatchOneTallyOfReadingsBeyondTheHold(logger as Test.Logger) as Boolean {
    PassFeed.offsets(150);
    PassFeed.offsets(300);
    return true;
}

(:test)
function appPassesWithoutAReadingCountNothingTwice(logger as Test.Logger) as Boolean {
    // Passes closer together than the readings, some of them exactly on one.
    var steps = [[60, 30, 0], [60, 30, 17], [90, 40, 0], [150, 50, 0], [60, 100, 40]];
    for (var i = 0; i < steps.size(); i++) {
        PassFeed.begin(T0, T0 + 900, steps[i][0]);
        PassFeed.run(T0 + steps[i][1] + steps[i][2], steps[i][1], T0 + 1200);
    }
    PassFeed.end();
    return true;
}

(:test)
function appSplitPassesLeaveRealGapsEmpty(logger as Test.Logger) as Boolean {
    var d = Clock.day(T0, Clock.offset(T0));
    var at = [0, 17, 119];
    for (var i = 0; i < at.size(); i++) {
        // Dropouts, one across a pass, and twenty minutes off the wrist.
        PassFeed.begin(T0, T0 + 3600, 60);
        PassFeed.varied = false;
        PassFeed.holes = [[240, 480], [600, 780], [1500, 2700]];
        var cursor = PassFeed.run(T0 + 300 + at[i], 300, T0 + 3900 + at[i]);
        // No reading follows the one at the hour, so the pass that first read it counted what had
        // passed of its hold and the rest waits. A pass exactly on it reads it the next time.
        var end = 3600 + (at[i] == 0 ? Zones.HOLD : at[i]);
        Test.assertEqual(T0 + end, cursor);
        // Holes of four, three and twenty minutes, less the hold of the reading before each.
        Test.assertEqual(end - 180 - 120 - 1140, Store.day(d)["c"]);
    }
    PassFeed.end();
    return true;
}

(:test)
function appSplitPassesDivideAReadingAtMidnight(logger as Test.Logger) as Boolean {
    var tz = Clock.offset(T0);
    var midnight = Clock.start(Clock.day(T0, tz) + 1, tz);
    var holes = [[], [[1740, 1860]], [[1740, 2400]]];
    var at = [0, 17, 100];
    for (var i = 0; i < holes.size(); i++) {
        for (var j = 0; j < at.size(); j++) {
            // Readings 43 s either side of midnight.
            PassFeed.begin(midnight - 1757, midnight + 1800, 60);
            PassFeed.holes = holes[i];
            PassFeed.run(midnight - 1500 + at[j], 300, midnight + 2100 + at[j]);
        }
    }
    PassFeed.end();
    return true;
}

(:test)
function appLateReadingsAreNotCountedTwice(logger as Test.Logger) as Boolean {
    var d = Clock.day(T0, Clock.offset(T0));
    var late = [17, 60, 130, 600];
    var every = [60, 90];
    var tz = Clock.offset(T0);
    for (var i = 0; i < late.size(); i++) {
        for (var j = 0; j < every.size(); j++) {
            PassFeed.begin(T0, T0 + 3600, every[j]);
            PassFeed.lag = late[i];
            PassFeed.varied = false;
            var cursor = 0;
            for (var now = T0 + 317; now <= T0 + 4517; now += 300) { cursor = Collect.measure(now, tz)[0]; }
            // Never more than one tally of every reading, and short of it by no more than the
            // twelve passes' readings that came too late.
            var c = Store.day(d)["c"];
            var whole = PassFeed.whole(cursor).covered;
            logger.debug("late " + late[i] + " every " + every[j] + ": " + c + " of " + whole);
            Test.assert(c <= whole && c >= whole - 12 * Zones.HOLD);
        }
    }
    // Readings that turn up after later ones add nothing behind the cursor, neither twice nor at all.
    PassFeed.begin(T0, T0 + 1800, 60);
    PassFeed.varied = false;
    PassFeed.holes = [[480, 600]];
    Collect.measure(T0 + 617, tz);
    var before = Store.day(d)["c"];
    PassFeed.holes = [];
    Collect.measure(T0 + 617, tz);
    Test.assertEqual(before, Store.day(d)["c"]);
    var end = Collect.measure(T0 + 917, tz)[0];
    // The minute before the reading at 600 s was empty when the cursor passed it, and stays so.
    Test.assertEqual(end - T0 - 60, Store.day(d)["c"]);
    PassFeed.end();
    return true;
}

(:test)
function appAPassWithNoNewReadingLeavesALateOneToBeRead(logger as Test.Logger) as Boolean {
    // The app is opened while the reading at 360 s is still on its way: the cursor waits, so the
    // reading is read when it arrives, and reaches the night's bins.
    PassFeed.begin(T0, T0 + 3600, 60);
    var tz = Clock.offset(T0);
    Test.assertEqual(T0 + 347, Collect.measure(T0 + 347, tz)[0]);
    PassFeed.lag = 30;
    Test.assertEqual(T0 + 347, Collect.measure(T0 + 380, tz)[0]);
    PassFeed.lag = 0;
    Test.assertEqual(T0 + 410, Collect.measure(T0 + 410, tz)[0]);
    Test.assertEqual(410, Store.day(Clock.day(T0, tz))["c"]);
    PassFeed.end();
    return true;
}

(:test)
function appAHoldEndingADayIsCountedWithoutALaterReading(logger as Test.Logger) as Boolean {
    // The last reading is 90 s before midnight and the watch is off the wrist after it.
    var tz = Clock.offset(T0);
    var d = Clock.day(T0, tz);
    var midnight = Clock.start(d + 1, tz);
    PassFeed.begin(midnight - 690, midnight - 90, 60);
    PassFeed.varied = false;
    Test.assertEqual(midnight - 60, Collect.measure(midnight - 60, tz)[0]);
    Test.assertEqual(midnight, Collect.measure(midnight + 240, tz)[0]);
    Test.assertEqual(690, Store.day(d)["c"]);
    PassFeed.end();
    return true;
}

(:test)
function appSampleLimitedPassesCountEachSecondOnce(logger as Test.Logger) as Boolean {
    // A dense backlog read a limit at a time, some limits ending between readings of a hold.
    PassFeed.begin(T0, T0 + 1800, 1);
    var tz = Clock.offset(T0);
    var d = Clock.day(T0, tz);
    var passes = 1;
    while (!Collect.measure(T0 + 1917, tz)[1]) { passes++; }
    var one = PassFeed.whole(Store.get("cs")["at"]);
    Test.assert(passes == 6 && Store.day(d)["c"] == one.covered);
    Test.assert((Store.day(d)["t"] - one.weighted).abs() < 0.05);
    PassFeed.end();
    return true;
}

(:test)
function appAPassReadsNothingBehindItsCursor(logger as Test.Logger) as Boolean {
    // Reading dense history a second time is too dear for the watchdog: what is left of the newest
    // reading's hold comes from what was saved with the cursor.
    var tz = Clock.offset(T0);
    var d = Clock.day(T0, tz);
    PassFeed.begin(T0, T0 + 900, 60);
    PassFeed.varied = false;
    var cursor = Collect.measure(T0 + 317, tz)[0];
    var cs = Store.get("cs");
    Test.assert(cs["by"] == T0 + 300 && cs["hr"] == 165);
    Collect.measure(T0 + 617, tz);
    Test.assertEqual(cursor, PassFeed.asked);
    // A cursor saved without a reading, as before this was: nothing is credited for the time behind it.
    Store.put("cs", {"at" => T0 + 617});
    var before = Store.day(d)["c"];
    Collect.measure(T0 + 917, tz);
    Test.assertEqual(T0 + 617, PassFeed.asked);
    Test.assertEqual(before + 917 - 660, Store.day(d)["c"]);
    PassFeed.end();
    return true;
}

(:test)
function appTheNewestReadingIsCarriedWhateverItHolds(logger as Test.Logger) as Boolean {
    // The newest reading before a pass has no value.
    PassFeed.begin(T0, T0 + 900, 10);
    PassFeed.blank = 310;
    PassFeed.run(T0 + 317, 300, T0 + 1217);
    // Two readings at each time.
    PassFeed.begin(T0, T0 + 1800, 60);
    PassFeed.twice = true;
    PassFeed.run(T0 + 317, 300, T0 + 2117);
    PassFeed.end();
    return true;
}

(:test)
function appAReadingStampedAfterThePassCarriesNothingYet(logger as Test.Logger) as Boolean {
    // The clock moved on between the pass starting and the history being read: counting the hold now,
    // with the cursor waiting, would count it again.
    PassFeed.begin(T0, T0 + 3600, 60);
    Overnight.open();
    var tally = new Tally(T0 + 317, T0 + 350, 50, 190, null);
    tally.last = T0 + 300;
    tally.value = 165;
    tally.consume(PassFeed.feed(T0 + 317, T0 + 3600), 360);
    Overnight.close();
    Test.assert(tally.covered == 0 && tally.samples == 0 && tally.last == T0 + 300);
    PassFeed.end();
    return true;
}

(:test)
function appAWorkoutCountsNoReadingFromBeforeItsStart(logger as Test.Logger) as Boolean {
    var tz = Clock.offset(T0);
    var d = Clock.day(T0, tz);
    // Readings at 43 s before the start and 17 s after it.
    PassFeed.begin(T0 - 1243, T0 + 3600, 60);
    Collect.ingest([[Activity.SPORT_RUNNING, T0, 1800]], T0 + 3600, tz);
    var row = Store.day(d)["as"][0];
    // Also when the history hands over the reading before the start.
    var one = new Tally(T0, T0 + 1800, Source.usualRestingHr(), Source.maxHr(), null);
    one.consume(PassFeed.feed(T0 - Zones.HOLD, T0 + 3600), 100000);
    Test.assert(one.covered == 1783 && row[6] == one.weighted);
    // The ring of overnight bins takes a pass's own readings, not the one carried into it.
    Overnight.open();
    var next = new Tally(T0, T0 + 20, 50, 190, null);
    next.consume(PassFeed.feed(T0 - Zones.HOLD, T0 + 60), 360);
    Test.assert(next.covered == 20 && next.samples == 1 && Overnight._n == 1);
    Overnight.close();
    PassFeed.end();
    return true;
}

(:test)
function appExertionAndTheAim(logger as Test.Logger) as Boolean {
    fresh();
    Test.assert(Score.exertion(null) == null && Score.exertion({"t" => 100.0}) == null);
    Test.assert(Score.exertion({"c" => 1000, "nw" => 1, "t" => 50.0}) == null);
    var e = Score.exertion({"c" => 80000, "t" => 150.0});
    Test.assert(e > 71.0 && e < 74.0);
    Test.assert(Score.exertion({"c" => 80000, "t" => 100000.0}) == 100.0);
    // Strength adds its lifting points on top.
    Test.assert(Score.exertion({"c" => 80000, "t" => 150.0, "lf" => 4.0}) - e > 3.9);
    // The aim is not invented before days taught it.
    var d = Clock.day(T0, TZ);
    var load = new Lang.Method(Store, :day);
    Test.assert(Score.aim(d, null, load, false) == null);
    for (var k = 1; k <= 5; k++) { Store.putDay(d - k, {"c" => 80000, "t" => 60.0 + k * 10.0}); }
    var a = Score.aim(d, null, load, false);
    Test.assert(a != null && a[1] - a[0] == 14 && a[2] == true);
    // A poor Recovery lowers it; the day's own coverage gates what teaches.
    var low = Score.aim(d, 20, load, false);
    Test.assert(low[0] < a[0]);
    Store.putDay(d - 1, {"c" => 5000, "t" => 500.0});
    Test.assert(!Score.teaches(Store.day(d - 1)));
    return true;
}

(:test)
function appFirstOpenShowsThePastWeekAndAnAimWithoutTodayHeartRate(logger as Test.Logger) as Boolean {
    fresh();
    var tz = Clock.offset(T0);
    var d = Clock.day(T0, tz);
    for (var k = 1; k <= 7; k++) { Store.putDay(d - k, {"est" => 24.0}); }
    Store.putDay(d, {});
    Snap.refresh(T0, false);
    var c = Plan.ctx(T0, tz);
    var days = Pages.RaringPages.fit(c);
    Test.assert(days.size() == 14 && days[7][:day] == d - 7 && days[13][:day] == d - 1);
    for (var i = 7; i < 14; i++) {
        Test.assert(days[i][:e] == 46 && days[i][:est]);
    }
    var t = Plan.todayScores(c);
    Test.assert(t[:e] == null && t[:lo] == 59 && t[:hi] == 73 && t[:prov]);
    return true;
}

(:test)
function appReadEffortTakesPrecedenceOverTheEstimate(logger as Test.Logger) as Boolean {
    fresh();
    var d = Clock.day(T0, TZ);
    Store.putDay(d - 1, {"est" => 24.0, "c" => 5000, "t" => 100.0});
    var c = Plan.ctx(T0, TZ);
    Test.assert(Pages.RaringPages.fit(c)[13][:e] == 46 && Pages.RaringPages.fit(c)[13][:est]);
    Store.putDay(d - 1, {"est" => 24.0, "c" => 80000, "t" => 100.0});
    var read = Pages.RaringPages.fit(c)[13];
    Test.assert(read[:e] == 66 && !read[:est]);
    return true;
}

(:test)
function appThreeReadDaysTakeOverTeachingTheAim(logger as Test.Logger) as Boolean {
    fresh();
    var d = Clock.day(T0, TZ);
    var load = new Lang.Method(Store, :day);
    for (var k = 3; k <= 7; k++) { Store.putDay(d - k, {"est" => 24.0}); }
    for (var k = 1; k <= 2; k++) { Store.putDay(d - k, {"c" => 80000, "t" => 150.0}); }
    Test.assert(Score.aim(d, null, load, false) != null);
    Store.putDay(d - 3, {"est" => 24.0, "c" => 80000, "t" => 150.0});
    var aim = Score.aim(d, null, load, false);
    Test.assert(aim[0] == 93 && aim[1] == 100);
    Test.assert(Pages.RaringPages.fit(Plan.ctx(T0, TZ))[7][:est]);
    return true;
}

(:test)
function appActivitiesAreReadOnceAndZonesNeedCoverage(logger as Test.Logger) as Boolean {
    Test.assert(Act.classify(Activity.SPORT_RUNNING, 0, 100, []) == Act.CARDIO);
    Test.assert(Act.classify(Activity.SPORT_GENERIC, 0, 100, []) == Act.OTHER);
    // Generic training is strength only when a completion event said so.
    Test.assert(Act.classify(Activity.SPORT_TRAINING, 1000, 3000, []) == Act.UNSURE);
    var rec = [[3500, Activity.SPORT_TRAINING, Activity.SUB_SPORT_STRENGTH_TRAINING]];
    Test.assert(Act.classify(Activity.SPORT_TRAINING, 1000, 3000, rec) == Act.STRENGTH);
    var other = [[3500, Activity.SPORT_TRAINING, Activity.SUB_SPORT_CARDIO_TRAINING]];
    Test.assert(Act.classify(Activity.SPORT_TRAINING, 1000, 3000, other) == Act.OTHER);
    var late = [[90000, Activity.SPORT_TRAINING, Activity.SUB_SPORT_STRENGTH_TRAINING]];
    Test.assert(Act.classify(Activity.SPORT_TRAINING, 1000, 3000, late) == Act.UNSURE);
    // Zone minutes only across covered heart rate; otherwise unavailable, not zero.
    var bounds = [90, 110, 130, 150, 170, 190];
    var full = new Tally(T0, T0 + 1800, 50, 190, bounds);
    full.consume(samples(T0, T0 + 1800, 10, 120), 360);
    var r = Act.row(T0, 1800, Act.CARDIO, full, Act.K_RUN);
    Test.assert(r[1] == 30 && r[3] == 30 && r[4] == 0 && r[6] == full.weighted && r[7] == Act.K_RUN);
    var sparse = new Tally(T0, T0 + 1800, 50, 190, bounds);
    sparse.consume(samples(T0, T0 + 300, 10, 120), 360);
    r = Act.row(T0, 1800, Act.CARDIO, sparse, Act.K_RUN);
    Test.assert(r[3] == -1 && r[4] == -1);
    return true;
}

(:test)
function appGoalsKeepAnHonestCount(logger as Test.Logger) as Boolean {
    fresh();
    var d = Clock.day(T0, TZ);
    var ws = Clock.weekStart(d);
    var set = Goals.settings();
    Test.assert(set[Goals.STRENGTH][1] == 2 && set[Goals.ZONE2][1] == 150);
    Store.putDay(ws, {"as" => [[1, 45, Act.STRENGTH, -1, -1, 80], [2, 60, Act.CARDIO, 40, 5, 90]]});
    Store.putDay(ws + 1, {"as" => [[3, 30, Act.UNSURE, -1, -1, 80], [4, 50, Act.CARDIO, -1, -1, 10]]});
    var s = Goals.progress(Goals.STRENGTH, ws);
    Test.assert(s[0] == 1 && s[2] == 1 && !s[1]);
    var z = Goals.progress(Goals.ZONE2, ws);
    Test.assert(z[0] == 40 && z[2] == 1);
    // A count that could still grow is "unscored" when short, "met" once it is reached.
    var res = Goals.result(ws, set);
    Test.assert(res[0][0][3] == Goals.UNSCORED && res[2] == 0);
    Store.putDay(ws + 2, {"as" => [[5, 45, Act.STRENGTH, -1, -1, 80]]});
    res = Goals.result(ws, set);
    Test.assert(res[0][0][3] == Goals.MET && res[1] == 1);
    // A review is owed until the week's goals are kept; keeping them closes it.
    Test.assert(Snap.reviewOwed(d) == ws);
    Goals.confirm(d, set);
    Test.assert(Snap.reviewOwed(d) == null && Snap.reviewOwed(d + 7) == ws + 7);
    // Off sits between the highest and lowest targets in both directions.
    var next = Goals.step(Goals.STRENGTH, set, 1);
    Test.assert(next[Goals.STRENGTH][1] == 3 && set[Goals.STRENGTH][1] == 2);
    var off = Goals.step(Goals.STRENGTH, [[1, 7], [1, 150], [1, 20]], 1);
    Test.assert(off[Goals.STRENGTH][0] == 0);
    var lowest = Goals.step(Goals.STRENGTH, off, 1);
    Test.assert(lowest[Goals.STRENGTH][0] == 1 && lowest[Goals.STRENGTH][1] == 1);
    off = Goals.step(Goals.STRENGTH, lowest, -1);
    Test.assert(off[Goals.STRENGTH][0] == 0);
    var highest = Goals.step(Goals.STRENGTH, off, -1);
    Test.assert(highest[Goals.STRENGTH][0] == 1 && highest[Goals.STRENGTH][1] == 7);
    return true;
}

(:test)
function nightLogsRestingHeartRateAsOurEstimateAndGarminsReadingsAsMeasured(logger as Test.Logger) as Boolean {
    fresh();
    var d = Clock.day(T0, TZ);
    Store.putDay(d, {"rh" => 55, "hv" => 46});
    Log.off = false;
    Log.capture = [];
    Collect.night(d);
    var text = "";
    for (var i = 0; i < Log.capture.size(); i++) { text += Log.capture[i] + "\n"; }
    Log.off = true;
    Log.capture = null;
    Test.assert(text.find("OBS night_rhr v=55 q=est src=raring-overnight ") != null);
    Test.assert(text.find("OBS night_hrv v=46 q=meas src=garmin-connect ") != null);
    Test.assert(text.find("night_rhr v=55 q=meas") == null);
    return true;
}

(:test)
function appNeverInventsAMorning(logger as Test.Logger) as Boolean {
    fresh();
    var d = Clock.day(T0, TZ);
    var c = {:now => T0, :tz => TZ, :d => d, :dd => null};
    Test.assert(Plan.morning(c) == null);
    // No source gives the watch a night: every reading is unavailable, none is zero.
    Log.off = false;
    Log.capture = [];
    Collect.night(d);
    var seen = 0;
    var names = Night.names();
    for (var i = 0; i < Log.capture.size(); i++) {
        for (var k = 0; k < names.size(); k++) {
            if (Log.capture[i].find("OBS night_" + names[k] + " v=- q=na src=none ") == 0) { seen++; }
        }
    }
    Test.assert(seen == names.size());
    var kept = Store.day(d);
    for (var k = 0; k < names.size(); k++) { Test.assert(kept[Night.keys()[k]] == null); }
    Log.off = true;
    Log.capture = null;
    c[:dd] = {"c" => 1000, "t" => 5.0};
    Test.assert(Plan.morning(c) == null);
    Test.assert(Score.recovery(null, null, null, null, [])[0] == null);
    return true;
}

(:test)
function appMorningLeadsWithRecoveryAndLeavesGapsOut(logger as Test.Logger) as Boolean {
    fresh();
    var d = Clock.day(T0, TZ);
    // Six prior nights: enough to call a resting heart rate usual, none for HRV.
    for (var k = 1; k <= 6; k++) { Store.putDay(d - k, {"rh" => 50 + k % 2}); }
    var dd = {"rc" => 72, "rh" => 52, "sl" => 441, "nd" => 480, "nb" => 480, "sdb" => 39.0};
    var c = {:now => T0, :tz => TZ, :d => d, :dd => dd};
    var rows = Plan.morning(c);
    Test.assert(rows[0][0].equals("Recovery") && rows[0][1].equals("72"));
    Test.assert(rows[1][0].equals("Resting HR") && rows[1][2] != null);
    var labels = [];
    for (var i = 0; i < rows.size(); i++) { labels.add(rows[i][0]); }
    Test.assert(samePlan(labels, ["Recovery", "Resting HR", "Est. sleep debt"]));
    // A debt stored before the baseline need was kept is not a reading.
    c[:dd] = {"rc" => 72, "rh" => 52, "sl" => 441, "nd" => 480, "sdb" => 39.0};
    rows = Plan.morning(c);
    labels = [];
    for (var i = 0; i < rows.size(); i++) { labels.add(rows[i][0]); }
    Test.assert(samePlan(labels, ["Recovery", "Resting HR"]));
    // One trustworthy reading is enough, and with no baseline it stands alone.
    c[:dd] = {"hv" => 61};
    rows = Plan.morning(c);
    Test.assert(rows.size() == 1 && rows[0][0].equals("HRV") && rows[0][2] == null);
    // Debt of zero is not a row.
    c[:dd] = {"sdb" => 0.0, "rh" => 50};
    Test.assert(Plan.morning(c).size() == 1);
    return true;
}

(:test)
function appRecoveryNeedsABaseline(logger as Test.Logger) as Boolean {
    fresh();
    var nights = [];
    for (var k = 0; k < 10; k++) { nights.addAll([60 + k, 50, 450, 480]); }
    var r = Score.recovery(65, 50, 450, 480, nights);
    Test.assert(r[0] == null && r[1].equals("calibrating"));
    for (var k = 10; k < 20; k++) { nights.addAll([60 + k % 10, 50 + k % 3, 440 + k, 480]); }
    var typical = Score.recovery(65, 51, 455, 480, nights);
    Test.assert(typical[0] != null && typical[0] > 40 && typical[0] < 85);
    // A better night against the same baseline reads higher, a worse one lower.
    var good = Score.recovery(90, 46, 520, 480, nights);
    var bad = Score.recovery(40, 60, 300, 480, nights);
    Test.assert(good[0] > typical[0] && bad[0] < typical[0]);
    Test.assert(Score.band(good[0]) >= Score.band(bad[0]));
    // Without HRV there is no Recovery, whatever else was read.
    Test.assert(Score.recovery(null, 50, 450, 480, nights)[0] == null);
    return true;
}

(:test)
function appSleepDebtRunsAndRepays(logger as Test.Logger) as Boolean {
    Test.assert(Score.sleepDebt(null, 480, 420) == 30.0);
    Test.assert(Score.sleepDebt(60, 480, 420) == 66.0);
    Test.assert(Score.sleepDebt(10, 480, 600) == 0.0);
    Test.assert(Score.sleepDebt(120, 480, 300) == 120.0);
    Test.assert(Score.sleepDebt(30, null, 400) == null);
    return true;
}

(:test)
function appSleepDebtIsMeasuredAgainstTheBaselineNeed(logger as Test.Logger) as Boolean {
    fresh();
    var d = Clock.day(T0, TZ);
    // Garmin's need for the night (nd) already holds its own debt: debt uses nb, while Recovery keeps nd.
    var dd = {"sl" => 420, "nd" => 540, "nb" => 480};
    Collect.settle(d, dd, true);
    Test.assert(dd["sdb"] == 30.0);
    // It carries only from yesterday, and only from a day with sleep, a baseline need and debt.
    Store.putDay(d - 1, {"sl" => 400, "nb" => 480, "sdb" => 50.0});
    dd = {"sl" => 420, "nb" => 480};
    Collect.settle(d, dd, true);
    Test.assert(dd["sdb"] == 60.0);
    Store.putDay(d - 1, {"sl" => 400, "nd" => 480, "sdb" => 50.0});
    dd = {"sl" => 420, "nb" => 480};
    Collect.settle(d, dd, true);
    Test.assert(dd["sdb"] == 30.0);
    Store.putDay(d - 1, {"nb" => 480, "sdb" => 50.0});
    Collect.settle(d, dd, true);
    Test.assert(dd["sdb"] == 30.0);
    Store.putDay(d - 2, {"sl" => 400, "nb" => 480, "sdb" => 50.0});
    Test.assert(Collect.debt(Store.day(d - 2)) == 50.0 && Collect.debt(Store.day(d - 1)) == null);
    // Without a baseline need, or without sleep, a night has no debt, and a legacy one is cleared.
    dd = {"sl" => 420, "nd" => 540, "sdb" => 45.0};
    Collect.settle(d, dd, true);
    Test.assert(dd["sdb"] == null && dd.hasKey("sdb") == false);
    dd = {"nb" => 480, "sdb" => 45.0};
    Collect.settle(d, dd, true);
    Test.assert(!dd.hasKey("sdb"));
    return true;
}

(:test)
function appLogIsBoundedAndHoldsNoSecrets(logger as Test.Logger) as Boolean {
    fresh();
    Log.off = false;
    Log.capture = [];
    Log.obs("max_hr", 190, "est", "profile.heartRateZones", T0, null);
    Test.assert(Log.capture.size() == 1);
    var l = Log.capture[0];
    Test.assert(l.find("OBS max_hr") == 0 && l.find("q=est") != null && l.find("src=profile.heartRateZones") != null && l.find("at=" + T0) != null);
    // A very long line is cut.
    Log.line("x" + "y".toString() + "012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789");
    Test.assert(Log.capture[1].length() <= Log.LINE_MAX);
    // Past a day's allowance the log says so once and then prints nothing.
    for (var i = 0; i < 400; i++) { Log.line("OBS filler " + i + " 0123456789012345678901234567890123456789"); }
    var full = 0;
    var bytes = 0;
    for (var i = 0; i < Log.capture.size(); i++) {
        if (Log.capture[i].find("LOG full") == 0) { full++; } else { bytes += Log.capture[i].length() + 1; }
    }
    Test.assert(full == 1 && bytes <= Log.DAY_MAX);
    Test.assertEqual("LOG full " + bytes + " today, " + bytes + " in all; no more until tomorrow",
        Log.capture[Log.capture.size() - 1]);
    var budget = Store.get("lg");
    Test.assert(budget[2] == bytes && budget[3] == bytes && budget[4] == 1);
    // The saved full marker suppresses later lines, even with a new sink.
    Log.capture = [];
    Log.line("again");
    Test.assertEqual(0, Log.capture.size());
    var total = Log.TOTAL_MAX - 1;
    Store.put("lg", [BUILD_ID, budget[1], 5, total, 0]);
    Log.line("again");
    Log.line("again");
    Test.assertEqual(1, Log.capture.size());
    Test.assertEqual("LOG full 5 today, " + total + " in all; no more until a new build", Log.capture[0]);
    budget = Store.get("lg");
    Test.assert(budget[2] == 5 && budget[3] == total && budget[4] == 1);
    Log.off = true;
    Log.capture = null;
    return true;
}

(:test)
function appCollectCreditsReceiptsOnceAndKeepsTheLast(logger as Test.Logger) as Boolean {
    fresh();
    for (var i = 0; i < Collect.RECEIPTS + 5; i++) { Collect.receipt(Activity.SPORT_TRAINING, Activity.SUB_SPORT_STRENGTH_TRAINING, T0 + i); }
    var list = Store.get("cr");
    Test.assert(list.size() == Collect.RECEIPTS && list[list.size() - 1][0] == T0 + Collect.RECEIPTS + 4);
    return true;
}

(:test)
function appGlanceShowsRecoveryAndExertionAgainstTheAim(logger as Test.Logger) as Boolean {
    var d = Clock.day(T0, Clock.offset(T0));
    var today = {"d" => d, "e" => 45, "lo" => 50, "hi" => 64, "pv" => false, "rv" => false, "r" => 49};
    var g = SnapText.glance(today, T0);
    Test.assert(g[:words] == null && g[:rec] == 49 && g[:word].equals("STEADY") && g[:e] == 45);
    Test.assert(g[:left].equals("5 to aim") && g[:lo] == 50 && g[:hi] == 64 && !g[:prov]);
    today["e"] = 50;
    Test.assert(SnapText.glance(today, T0)[:left].equals("In aim"));
    today["e"] = 70;
    Test.assert(SnapText.glance(today, T0)[:left].equals("6 past"));
    // Recovery's three bands have their words.
    today["r"] = 80;
    Test.assert(SnapText.glance(today, T0)[:word].equals("READY"));
    today["r"] = 20;
    Test.assert(SnapText.glance(today, T0)[:word].equals("LOW"));
    // No Recovery is dashes, not a number and not a word.
    today["r"] = null;
    g = SnapText.glance(today, T0);
    Test.assert(g[:words] == null && g[:rec] == null && g[:word] == null && g[:e] == 70);
    // An aim still being learned says so and keeps its box; none yet has no box.
    today["pv"] = true;
    g = SnapText.glance(today, T0);
    Test.assert(g[:left].equals("Learning") && g[:prov] && g[:lo] == 50);
    today["lo"] = null;
    today["hi"] = null;
    g = SnapText.glance(today, T0);
    Test.assert(g[:left].equals("Learning") && g[:lo] == null);
    // Another day's summary says nothing about today; nothing read says so.
    Test.assert(SnapText.glance(today, T0 + 3 * 86400)[:words][0].equals("Raring"));
    Test.assert(SnapText.glance(null, T0)[:words][1].equals("Open for today"));
    today["e"] = null;
    Test.assert(SnapText.glance(today, T0)[:words][0].equals("Raring"));
    return true;
}

// Unit tests don't present pushed views; the simulator walk checks the real stack.
(:debug)
class PageInputView extends PageView {
    var pushedTo = null;

    function initialize(page) { PageView.initialize(page); }

    function push(which) { pushedTo = which; }
    function openPages(names) { pushedTo = names; }
}

// A night's HRV and resting heart rate on each of the eight days before today's.
(:debug)
function usualNights(hv, rh) {
    var d = Clock.day(T0, TZ);
    for (var k = 1; k <= 8; k++) { Store.putDay(d - k, {"hv" => hv, "rh" => rh}); }
}

(:test)
function appTopicsAreInOrder(logger as Test.Logger) as Boolean {
    var want = [:dashboard, :stress, :sleep, :week, :bigger];
    Test.assert(Pages.Topics.ORDER.size() == want.size());
    for (var i = 0; i < want.size(); i++) { Test.assert(Pages.Topics.ORDER[i] == want[i]); }
    return true;
}

(:test)
function appUpAndDownWalkTheTopicsAtTheirFirstPages(logger as Test.Logger) as Boolean {
    fresh();
    Nav.clock = T0;
    Goals.confirm(Nav.context()[:d], Goals.settings());
    var v = new PageInputView(:dashboard);
    var input = new Pages.PageDelegate(v);
    var want = [:dashboard, :stress, :sleep, :week, :bigger, :dashboard];
    for (var i = 0; i < want.size(); i++) {
        Test.assert(v.id == want[i] && v.side == 0);
        input.onNextPage();
    }
    // Up from the first goes round to the last.
    Test.assert(v.id == :stress);
    input.onPreviousPage();
    input.onPreviousPage();
    Test.assert(v.id == :bigger);
    Nav.clock = null;
    return true;
}

(:test)
function appTopicPagesRunLeftToRightAndResetOnReentry(logger as Test.Logger) as Boolean {
    fresh();
    var d = Calendar.parse("2026-12-13");
    var bed = local(d, 22, 10);
    Nav.clock = bed - 60;
    Goals.confirm(d, Goals.settings());
    Store.put("sleepPlan", reminderSnap(d, bed));
    var v = new PageInputView(:dashboard);
    var input = new Pages.PageDelegate(v);
    input.onNextPage();
    input.onNextPage();
    Test.assert(v.id == :sleep && v.side == 0);
    v.start();
    Test.assertEqual("Last night", v.pushedTo[1]);
    Test.assert(input.onSwipe(new PageSwipe(WatchUi.SWIPE_LEFT) as WatchUi.SwipeEvent) && v.side == 1);
    // The last page doesn't wrap.
    Test.assert(v.selectSide(5) && v.nextSide() && v.side == 5);
    v.selectSide(1);
    Test.assert(input.onSwipe(new PageSwipe(WatchUi.SWIPE_RIGHT) as WatchUi.SwipeEvent) && v.id == :sleep && v.side == 0);
    v.selectSide(1);
    input.onNextPage();
    Test.assert(v.id == :week && v.side == 0 && v.pageNames().size() == 4);
    input.onPreviousPage();
    Test.assert(v.id == :sleep && v.side == 0);
    Test.assert(input.onBack() && v.id == :dashboard);
    Test.assert(!input.onBack());
    Nav.clock = null;
    return true;
}

(:test)
function appBackReturnsToWhereAPageWasOpenedFrom(logger as Test.Logger) as Boolean {
    fresh();
    Nav.clock = T0;
    Goals.confirm(Nav.context()[:d], Goals.settings());
    var v = new PageInputView(:dashboard);
    v.go(:sleep, :tonight);
    v.selectSide(1);
    // Moving across keeps the way back; moving up or down drops it.
    Test.assert(v.back() && v.id == :dashboard && v.side == 0);
    v.go(:week, :week);
    v.turn(1);
    Test.assert(v.id == :bigger && v.back() && v.id == :dashboard);
    Nav.clock = null;
    return true;
}

(:test)
function sleepTimingPreservesSparseStartsAndDoesNotTreatGapsAsZero(logger as Test.Logger) as Boolean {
    fresh();
    var d = Calendar.parse("2026-12-13");
    Nav.clock = local(d, 20, 30);
    Store.putDay(d, sleepNight(d, 440, 495, 0));
    Store.putDay(d - 2, sleepNight(d - 2, 440, 495, 60));
    var p = Pages.SleepStory.history(Nav.context());
    Test.assert(p[:starts][6] != null && p[:starts][5] == null && p[:starts][4] != null);
    Test.assert(p[:debt][6] == 0 && p[:debt][5] == null && p[:prior] == null && p[:change] == null);
    Store.putDay(d - 1, sleepNight(d - 1, 440, 495, 30));
    for (var i = 7; i <= 9; i++) { Store.putDay(d - i, sleepNight(d - i, 440, 495, 60)); }
    p = Pages.SleepStory.history(Nav.context());
    Test.assert(p[:prior][6] != null && p[:prior][5] != null && p[:prior][4] != null && p[:prior][3] == null);
    Nav.clock = null;
    return true;
}

(:test)
function sleepPageShowsTheBedtimeAndOnlyTheReadingsItHas(logger as Test.Logger) as Boolean {
    fresh();
    var d = Calendar.parse("2026-12-13");
    Nav.clock = local(d, 21, 25);
    var wake = local(d + 1, 7, 20);
    Source.scheduleFeed = [local(d, 23, 20), wake];
    var night = sleepNight(d, 440, 505, 75);
    night["pr"] = Bed.packRange(1355, 1395);
    Store.putDay(d, night);
    Store.putDay(d - 1, sleepNight(d - 1, 440, 495, 95));
    var p = Pages.plan(:sleep, Nav.context());
    Test.assertEqual(local(d, 22, 55), p[:bed]);
    Test.assertEqual(local(d, 22, 35), p[:start]);
    Test.assertEqual(wake, p[:wake]);
    Test.assert(p[:scheduled] && p[:debt] == 75 && p[:change].equals("20 min lower"));
    Store.putDay(d - 1, {});
    Test.assert(Pages.plan(:sleep, Nav.context())[:change] == null);
    Store.putDay(d, {});
    Store.drop("sleepPlan");
    p = Pages.plan(:sleep, Nav.context());
    Test.assert(p[:bed] == null && p[:wake] == null && p[:debt] == null);
    return true;
}

(:test)
function sleepPageExplainsWhatsMissingInOrder(logger as Test.Logger) as Boolean {
    fresh();
    var d = Calendar.parse("2026-12-13");
    Nav.clock = local(d + 1, 0, 2);
    var p = Pages.plan(:sleep, Nav.context());
    Test.assert(p[:bed] == null && p[:debt] == null && p[:status].equals("Connect Garmin"));
    connected(Nav.clock);
    Store.put(PersonalReads.STOPPED, 1);
    Test.assertEqual("Sync stopped", Pages.plan(:sleep, Nav.context())[:status]);
    Store.drop(PersonalReads.STOPPED);
    Test.assert(Pages.plan(:sleep, Nav.context())[:bed] == null);
    return true;
}

(:test)
function glanceIgnoresLegacyBedtimeAndReviewFields(logger as Test.Logger) as Boolean {
    fresh();
    var d = Calendar.parse("2026-12-13");
    var bed = local(d, 22, 10);
    var s = {"t" => bed - 3600, "d" => d, "e" => 20, "r" => 72, "bt" => bed, "bn" => 480, "bd" => 60};
    var g = SnapText.glance(s, bed - 3600);
    Test.assert(g[:words] == null && g[:rec] == 72 && g[:e] == 20);
    // A summary saved by an earlier build while a review was due.
    s["rv"] = true;
    g = SnapText.glance(s, bed - 3600);
    Test.assert(g[:words] == null && g[:rec] == 72 && g[:e] == 20);
    return true;
}

(:test)
function tonightsBedtimeGoesAtBed(logger as Test.Logger) as Boolean {
    fresh();
    var d = Calendar.parse("2026-12-13");
    var bed = local(d, 22, 10);
    Nav.clock = local(d, 19, 20);
    Store.putDay(d, {"c" => 30000, "t" => 40.0});
    seedWind(d, bed);
    Test.assert(Pages.plan(:sleep, Nav.context())[:bed] != null);
    Nav.clock = bed;
    Test.assert(Pages.plan(:sleep, Nav.context())[:bed] == null);
    return true;
}

(:test)
function appStoreReadsADayOnceUntilItIsWritten(logger as Test.Logger) as Boolean {
    fresh();
    var d = Clock.day(T0, TZ);
    Store.putDay(d, {"hv" => 48});
    var before = Store.reads;
    var a = Store.day(d);
    Test.assert(a["hv"] == 48 && Store.reads == before + 1);
    // Read again, it comes from memory.
    Test.assert(Store.day(d)["hv"] == 48 && Store.reads == before + 1);
    // A day with nothing is remembered as nothing, until something is kept for it.
    Test.assert(Store.day(d - 1) == null && Store.day(d - 1) == null && Store.reads == before + 2);
    Store.putDay(d - 1, {"rh" => 52});
    Test.assert(Store.day(d - 1)["rh"] == 52 && Store.day(d)["hv"] == 48);
    // A change to a day is seen by the next read.
    var dd = Store.day(d);
    dd["hv"] = 50;
    Store.putDay(d, dd);
    Test.assert(Store.day(d)["hv"] == 50);
    // Flushed, the days are read from storage again.
    var held = Store.reads;
    Store.flush();
    Test.assert(Store.day(d)["hv"] == 50 && Store.reads == held + 1);
    // A write bumps the version a page is built against.
    var v = Store.version;
    Store.put("gl", [[1, 2], [1, 150], [1, 20]]);
    Test.assert(Store.version != v);
    // The background service and the glance keep nothing.
    Store.keep = false;
    Store.flush();
    held = Store.reads;
    Store.day(d);
    Store.day(d);
    Test.assert(Store.reads == held + 2);
    Store.keep = true;
    return true;
}

(:test)
function appPagesAreBuiltOncePerChangeAndMinute(logger as Test.Logger) as Boolean {
    fresh();
    Nav.clock = T0;
    var d = Nav.context()[:d];
    Goals.confirm(d, Goals.settings());
    usualNights(44, 54);
    Store.putDay(d, {"rh" => 52, "hv" => 48, "rc" => 72});
    var ids = [:dashboard, :today, :week, :trends, :bigger, :morning, :evening];
    for (var i = 0; i < ids.size(); i++) { Pages.plan(ids[i], Nav.context()); }
    // Going round the pages again reads nothing from storage.
    var reads = Store.reads;
    for (var i = 0; i < ids.size(); i++) { Pages.plan(ids[i], Nav.context()); }
    Test.assert(Store.reads == reads);
    // A change to the store is seen by every page.
    var dd = Store.day(d);
    dd["rc"] = 40;
    Store.putDay(d, dd);
    Test.assert(Pages.plan(:dashboard, Nav.context())[:rec] == 40 && Pages.plan(:morning, Nav.context())[0][1].equals("40"));
    // So is the next minute: the page is built again, from the days held.
    Pages.plan(:dashboard, Nav.context());
    reads = Store.reads;
    Nav.clock = T0 + 60;
    Pages.plan(:dashboard, Nav.context());
    Test.assert(Store.reads > reads);
    // Five minutes on, the days themselves are read again.
    reads = Store.reads;
    Pages.plan(:bigger, Nav.context());
    var held = Store.reads - reads;
    Nav.clock = T0 + 300;
    reads = Store.reads;
    Pages.plan(:bigger, Nav.context());
    Test.assert(Store.reads - reads > held);
    Nav.clock = null;
    return true;
}

// Keep the synthetic storage but discard the foreground process's days and pages.
(:debug)
function coldForeground() {
    Store.flush();
    Store.keep = false;
    Pages._plans = {};
    Pages._planVersion = -1;
    Pages._planMinute = -1;
    if (Nav.boot != null) { Nav.boot.stop(); }
    Nav.boot = null;
}

(:debug)
function openDashboard(dc) {
    var initial = new RaringApp().getInitialView();
    var view = initial[0];
    Test.assert(view instanceof PageView && view.id == :dashboard);
    view.onShow();
    drawn(view, dc);
    return view;
}

(:debug)
function samePlan(a, b) {
    if (a instanceof Dictionary) {
        if (!(b instanceof Dictionary) || a.size() != b.size()) { return false; }
        var keys = a.keys();
        for (var i = 0; i < keys.size(); i++) {
            if (!b.hasKey(keys[i]) || !samePlan(a[keys[i]], b[keys[i]])) { return false; }
        }
        return true;
    }
    if (a instanceof Array) {
        if (!(b instanceof Array) || a.size() != b.size()) { return false; }
        for (var i = 0; i < a.size(); i++) { if (!samePlan(a[i], b[i])) { return false; } }
        return true;
    }
    return a instanceof String ? a.equals(b) : a == b;
}

(:debug)
function repeatColdDashboard(logger, aim) {
    fresh();
    // Sunday afternoon: all week's days count, with no update due.
    var d = Calendar.civil(2027, 1, 17);
    Nav.clock = local(d, 14, 0);
    for (var k = 59; k > 0; k--) { Store.putDay(d - k, {"hv" => 44, "rh" => 54, "est" => 20.0}); }
    Store.putDay(d, {"hv" => 48, "rh" => 52, "rc" => 72, "t" => 18.0, "c" => 30000,
        "as" => [[Nav.clock - 3600, 45, Act.STRENGTH, -1, -1, 80]], "tg" => aim});
    Goals.confirm(d, [[1, 3], [1, 150], [1, 20]]);
    Store.put("sleepPlan", reminderSnap(d, Nav.clock + 1800));
    coldForeground();
    openDashboard(new PageDc());
    var uncached = Pages._plans[:dashboard];
    Test.assert(uncached[:rec] == 72 && uncached[:bed] == Nav.clock + 1800);
    Test.assert(uncached[:lo] == (aim == null ? null : aim[0]));
    coldForeground();
    var dc = new PageDc();
    var before = Store.reads;
    var view = openDashboard(dc);
    var reads = Store.reads - before;
    var matching = samePlan(Pages._plans[:dashboard], uncached);
    // A live bedtime does not change the first-frame tap or the vertical order.
    Test.assert(Nav.boot != null && view.tap(180, 130) && view.side == 1);
    Test.assert(view.back() && view.side == 0 && view.turn(1) && view.id == :stress);
    fresh();
    logger.debug("Repeat cold dashboard reads: " + reads);
    Test.assert(matching && reads <= 20);
    return true;
}

(:test)
function appColdDashboardReadsAtMostTwentyWithLearnedAim(logger as Test.Logger) as Boolean {
    return repeatColdDashboard(logger, [55, 69, false]);
}

(:test)
function appColdDashboardReadsAtMostTwentyWithoutAim(logger as Test.Logger) as Boolean {
    return repeatColdDashboard(logger, null);
}

(:test)
function usualSurvivesTodayWritesButRebuildsAfterLateNights(logger as Test.Logger) as Boolean {
    fresh();
    var d = Calendar.civil(2027, 1, 17);
    for (var k = 6; k > 0; k--) { Store.putDay(d - k, {"hv" => 40 + k, "rh" => 52}); }
    // Six nights, 43.5 truncated to 43. Current readings never teach the usual.
    var u = Plan.usual(d);
    Test.assert(u[2] == 43 && u[3] == 52);
    Store.putDay(d, {"hv" => 49, "rh" => 51, "rc" => 75});
    var before = Store.reads;
    Test.assert(samePlan(Plan.usual(d), u) && Store.reads - before <= 1);
    // A late night rebuilds it.
    Store.putDay(d - 5, {"hv" => 31, "rh" => 52});
    Store.putDay(d - 6, {"hv" => 32, "rh" => 52});
    Test.assert(Plan.usual(d)[2] == 41);
    fresh();
    return true;
}

(:test)
function usualExpiresAndKeepsMissingMetricsIndependent(logger as Test.Logger) as Boolean {
    fresh();
    var d = Calendar.civil(2027, 1, 17);
    for (var k = 60; k > 0; k--) {
        if (k == 60 || k <= 4) { Store.putDay(d - k, {"hv" => 50, "rh" => k == 60 ? null : 60}); }
    }
    // No summary today yet: d-60 still belongs to the prior-night window.
    var u = Plan.usual(d);
    Test.assert(u[2] == 50 && u[3] == null);
    Store.flush();
    var before = Store.reads;
    Test.assert(samePlan(Plan.usual(d), u));
    Test.assert(Store.reads - before <= 20);
    // Today's summary keeps the sixtieth night. It also supplies the fifth RHR reading for tomorrow
    // without teaching today's usual.
    Store.putDay(d, {"hv" => 48, "rh" => 58});
    Test.assert(Store.day(d - 60) != null && Plan.usual(d)[2] == 50);
    // Tomorrow's summary evicts it, and the fifth HRV night with it.
    Store.putDay(d + 1, {});
    Test.assert(Store.day(d - 60) == null && Plan.usual(d)[2] == null);
    var next = Plan.usual(d + 1);
    Test.assert(next[2] == 50 && next[3] == 60);
    fresh();
    return true;
}

(:test)
function usualRebuildsAfterAnInterruptedWriteOrMalformedEntry(logger as Test.Logger) as Boolean {
    fresh();
    var d = Calendar.civil(2027, 1, 17);
    for (var k = 5; k > 0; k--) { Store.putDay(d - k, {"hv" => 44, "rh" => 54}); }
    Store.putDay(d, {"hv" => 48, "rh" => 52});
    var expected = [d, true, 44, 54];
    Test.assert(samePlan(Plan.usual(d), expected));
    // Interrupted after historical invalidation, before the day write.
    Store.invalidateUsual(d - 1);
    Test.assert(Store.get(Store.USUAL) == null);
    coldForeground();
    var before = Store.reads;
    Test.assert(samePlan(Plan.usual(d), expected));
    Test.assert(Store.reads - before > 20);
    var invalid = [{}, [d, true, 99], [d, false, 99, 99], [d.toFloat(), true, 99, 99], [d, true, "bad", 99]];
    for (var i = 0; i < invalid.size(); i++) {
        Store.put(Store.USUAL, invalid[i]);
        coldForeground();
        Test.assert(samePlan(Plan.usual(d), expected));
    }
    fresh();
    return true;
}

(:test)
function appBackStepsBackThroughATopicAndLeavesFromRaringToday(logger as Test.Logger) as Boolean {
    fresh();
    Goals.confirm(Nav.context()[:d], Goals.settings());
    var v = new PageInputView(:trends);
    var input = new Pages.PageDelegate(v);
    Test.assert(v.id == :dashboard && v.side == 2);
    Test.assert(input.onBack() && v.side == 1 && input.onBack() && v.side == 0);
    // Raring Today doesn't handle Back: the system leaves the app.
    Test.assert(!input.onBack() && v.id == :dashboard);
    return true;
}

(:test)
function appDashboardTapsOpenTheirOwnPages(logger as Test.Logger) as Boolean {
    fresh();
    Nav.clock = T0;
    var d = Nav.context()[:d];
    Goals.confirm(d, Goals.settings());
    Store.putDay(d, {"rh" => 52, "hv" => 48, "rc" => 72});
    var v = new PageInputView(:dashboard);
    var input = new Pages.PageDelegate(v);
    // Garmin offers the tap to onSelect before the coordinate-bearing handler.
    Test.assert(!input.onSelect());
    // Beyond the round screen is nothing.
    Test.assert(!v.tap(3, 3) && v.id == :dashboard && v.pushedTo == null);
    // Recovery: Readiness. Effort: Today. The bottom line: Sleep.
    Test.assert(v.tap(80, 130) && v.id == :sleep && v.side == 0 && v.pushedTo == null);
    v = new PageInputView(:dashboard);
    Test.assert(v.tap(180, 130) && v.id == :dashboard && v.side == 1 && v.pushedTo == null);
    v = new PageInputView(:dashboard);
    Test.assert(v.tap(130, 210) && v.id == :sleep);
    // With a synced night the headline opens nothing.
    v = new PageInputView(:dashboard);
    Test.assert(v.tap(130, 60) && v.id == :dashboard && v.pushedTo == null);
    // While sick the bottom line is Week.
    Store.put("sk", 1);
    v = new PageInputView(:dashboard);
    Test.assert(v.tap(130, 210) && v.id == :week);
    Store.drop("sk");
    // Without a night, Recovery's place opens Readiness and the account's words open the Garmin account's page.
    Store.putDay(d, {});
    v = new PageInputView(:dashboard);
    Test.assert(v.tap(80, 130) && v.id == :sleep && v.side == 0);
    Test.assert(v.tap(130, 90) && v.pushedTo == :garmin);
    v = new PageInputView(:dashboard);
    Test.assert(v.tap(130, 60) && v.pushedTo == :garmin);
    Nav.clock = null;
    return true;
}

(:test)
function appDashboardStartOpensTheMenu(logger as Test.Logger) as Boolean {
    fresh();
    Nav.clock = T0;
    Goals.confirm(Nav.context()[:d], Goals.settings());
    var v = new PageInputView(:dashboard);
    var handled = pressStart(new Pages.PageDelegate(v));
    Nav.clock = null;
    Test.assert(handled && v.pushedTo == :menu && v.id == :dashboard);
    return true;
}

(:test)
function appDashboardSaysWhereEffortStands(logger as Test.Logger) as Boolean {
    fresh();
    var d = Clock.day(T0, TZ);
    // Exertion 12, 62, 76 and 100 against 55-69.
    var cases = [[1.3, 0, "Room to move"], [73.0, 1, "Effort fits"], [206.0, 2, "Enough today"], [2000.0, 3, "Enough today"]];
    for (var i = 0; i < cases.size(); i++) {
        Store.putDay(d, {"c" => 30000, "t" => cases[i][0], "tg" => [55, 69, false], "rc" => 72});
        var t = Plan.dashboard(Plan.ctx(T0, TZ));
        Test.assert(t[:state] == cases[i][1] && t[:head].equals(cases[i][2]) && t[:aim].equals("Aim 55–69"));
    }
    return true;
}

(:test)
function appDashboardSaysSoWhileTheAimIsLearningOrExertionUnread(logger as Test.Logger) as Boolean {
    fresh();
    var d = Clock.day(T0, TZ);
    // No aim yet: words, not a number to reach.
    Store.putDay(d, {"c" => 30000, "t" => 1.3, "rc" => 72});
    var t = Plan.dashboard(Plan.ctx(T0, TZ));
    Test.assert(t[:e] == 12 && t[:aim] == null && t[:state] == null && t[:head].equals("Aim needs more days"));
    // A provisional aim is shown but not judged.
    Store.putDay(d, {"c" => 30000, "t" => 1.3, "tg" => [59, 73, true], "rc" => 72});
    t = Plan.dashboard(Plan.ctx(T0, TZ));
    Test.assert(t[:aim].equals("Early aim 59–73") && t[:state] == null && t[:head].equals("Learning your aim"));
    // No heart rate: Exertion is absent, never 0, and the aim stands on its own.
    Store.putDay(d, {"tg" => [55, 69, false], "rc" => 72});
    t = Plan.dashboard(Plan.ctx(T0, TZ));
    Test.assert(t[:e] == null && t[:aim].equals("Aim 55–69") && t[:head].equals("Not read yet"));
    t = Plan.dashboard({:now => T0, :tz => TZ, :d => d, :dd => null});
    Test.assert(t[:e] == null && t[:rec] == null && t[:bed] == null);
    return true;
}

(:test)
function appRecoveryWordsFollowTheBands(logger as Test.Logger) as Boolean {
    Test.assert(SnapText.recWord(100).equals("READY") && SnapText.recWord(67).equals("READY"));
    Test.assert(SnapText.recWord(66).equals("STEADY") && SnapText.recWord(34).equals("STEADY"));
    Test.assert(SnapText.recWord(33).equals("LOW") && SnapText.recWord(0).equals("LOW"));
    return true;
}

(:test)
function appUsualNeedsEnoughNights(logger as Test.Logger) as Boolean {
    fresh();
    var d = Clock.day(T0, TZ);
    usualNights(44, 54);
    var u = Plan.usual(d);
    Test.assert(u[2] == 44 && u[3] == 54);
    // Without enough nights there is no usual.
    fresh();
    u = Plan.usual(d);
    Test.assert(u[2] == null && u[3] == null);
    return true;
}

(:test)
function appDashboardTellsOfTheGarminAccountOnlyWithoutRecoveryOrReadings(logger as Test.Logger) as Boolean {
    fresh();
    var d = Clock.day(T0, TZ);
    Store.putDay(d, {});
    Test.assert(Plan.dashboard(Plan.ctx(T0, TZ))[:status].equals("Connect Garmin"));
    connected(T0);
    Store.put(PersonalReads.STOPPED, 1);
    Test.assert(Plan.dashboard(Plan.ctx(T0, TZ))[:status].equals("Sync stopped"));
    Store.putDay(d, {"rc" => 72});
    Test.assert(Plan.dashboard(Plan.ctx(T0, TZ))[:status] == null);
    Store.putDay(d, {"hv" => 48});
    Test.assert(Plan.dashboard(Plan.ctx(T0, TZ))[:status] == null);
    return true;
}

(:test)
function appMorningWaitsForRequiredNightInputsAndTellsTheFace(logger as Test.Logger) as Boolean {
    fresh();
    var d = Clock.day(T0, TZ);
    var morning = local(d, 7, 0);
    Store.putDay(d, {});
    Store.putDay(d - 1, {"rc" => 82, "hv" => 62, "sl" => 420, "nd" => 480});
    // Not connected: nothing to wait for.
    Test.assert(!Snap.refresh(morning, false)["w"]);
    connected(morning);
    // Early wakes can see what is missing without a time-of-day gate.
    Test.assert(Plan.dashboard(Plan.ctx(local(d, 3, 59), TZ))[:head].equals("Sleep + HRV due"));
    Test.assertEqual(PersonalAppHost.WAITING, Plan.dashboard(Plan.ctx(morning, TZ))[:status]);
    var snap = Snap.refresh(morning, false);
    Test.assert(snap["w"] == true && snap["r"] == null);
    var value = Snap.recoveryValue(snap);
    Test.assert(value.find("1|" + morning + "|—|—|X:") == 0 && value.find("|W") == value.length() - 2);
    // Sleep without HRV is still waiting, even with the night's resting heart rate in.
    Store.putDay(d, {"sl" => 420, "ss" => 80, "rh" => 52});
    var plan = Plan.dashboard(Plan.ctx(morning, TZ));
    Test.assert(PersonalAppHost.WAITING.equals(plan[:status]) && plan[:head].equals("HRV due"));
    Test.assert(Snap.refresh(morning, false)["w"] == true);
    Store.putDay(d, {"sl" => 420, "hv" => 48});
    Test.assert(Plan.dashboard(Plan.ctx(morning, TZ))[:head].equals("Sleep need due"));
    Test.assert(Snap.refresh(morning, false)["w"] == true);
    Store.putDay(d, {"sl" => 420, "hv" => 48, "nd" => 480});
    Test.assert(PersonalAppHost.status(morning) == null);
    snap = Snap.refresh(morning, false);
    value = Snap.recoveryValue(snap);
    Test.assert(snap["w"] == false && value.find("|W") == null && value.substring(value.length() - 2, value.length()).equals("|—"));
    // A stopped key isn't waiting either.
    Store.putDay(d, {});
    Store.put(PersonalReads.STOPPED, 1);
    Test.assert(Snap.refresh(morning, false)["w"] == false);
    Test.assertEqual("Sync stopped", PersonalAppHost.status(morning));
    return true;
}

(:test)
function appChangesAreGreenWhenBetterAmberWhenWorseGreyWhenSame(logger as Test.Logger) as Boolean {
    // HRV and VO2 max are better up, resting heart rate and fitness age better down.
    Test.assert(Plan.change(4, true)[1] == 1 && Plan.change(4, true)[0].equals("+4"));
    Test.assert(Plan.change(-2, true)[1] == -1 && Plan.change(-2, true)[0].equals("−2"));
    Test.assert(Plan.change(3, false)[1] == -1 && Plan.change(-3, false)[1] == 1);
    Test.assert(Plan.change(0, true)[1] == 0 && Plan.change(0, false)[1] == 0 && Plan.change(0, true)[0].equals("0"));
    return true;
}

(:test)
function appPictureMeansAreOverSevenNightsAndNeedFourOfThem(logger as Test.Logger) as Boolean {
    fresh();
    var d = Clock.day(T0, TZ);
    for (var k = 0; k < 7; k++) { Store.putDay(d - k, {"hv" => 44 + k}); }
    Test.assert(Plan.mean("hv", d) == 47.0);
    // The window ends where it is asked to: four nights fall in the one before.
    Test.assert(Plan.mean("hv", d - 3) == 48.5);
    // Other readings, empty nights and nulls don't count.
    Store.putDay(d - 1, {"rh" => 50});
    Store.putDay(d - 2, {});
    Store.putDay(d - 3, {"hv" => null});
    Test.assert(Plan.mean("hv", d) == 47.75);
    // Three nights are too few to call a mean.
    Store.putDay(d - 4, {});
    Test.assert(Plan.mean("hv", d) == null);
    return true;
}

(:test)
function appPictureWeeklyPointsStepBackAWeekAtATime(logger as Test.Logger) as Boolean {
    fresh();
    var d = Clock.day(T0, TZ);
    // Each week a point higher: 40 for the oldest of eight weeks to 47 for this one.
    for (var k = 0; k <= 55; k++) { Store.putDay(d - k, {"hv" => 40 + 7 - k / 7, "rh" => 60 - 7 + k / 7}); }
    var b = Plan.bigger(Plan.ctx(T0, TZ));
    var hrv = b[:rows][1];
    Test.assert(hrv[:name].equals("HRV") && hrv[:span].equals("8 wk") && hrv[:points].size() == 8);
    for (var j = 0; j < 8; j++) { Test.assert(hrv[:points][j] == 40.0 + j); }
    Test.assert(hrv[:v] == 47 && hrv[:change][0].equals("+7") && hrv[:change][1] == 1 && hrv[:line] && hrv[:at] == 7);
    // Resting heart rate fell from 60 to 53: better.
    var rhr = b[:rows][0];
    Test.assert(rhr[:name].equals("RHR") && rhr[:v] == 53 && rhr[:change][0].equals("−7") && rhr[:change][1] == 1);
    // Rising resting heart rate and falling HRV are worse.
    for (var k = 0; k <= 55; k++) { Store.putDay(d - k, {"hv" => 47 - 7 + k / 7, "rh" => 50 + 7 - k / 7}); }
    b = Plan.bigger(Plan.ctx(T0, TZ));
    Test.assert(b[:rows][1][:change][0].equals("−7") && b[:rows][1][:change][1] == -1);
    Test.assert(b[:rows][0][:change][0].equals("+7") && b[:rows][0][:change][1] == -1);
    return true;
}

(:test)
function appPictureHasNoValueWithoutNightsAndNoLineWithFewPoints(logger as Test.Logger) as Boolean {
    fresh();
    var d = Clock.day(T0, TZ);
    var b = Plan.bigger(Plan.ctx(T0, TZ));
    Test.assert(b[:vo][:v] == null && b[:vo][:change] == null && b[:vo][:months].size() == 6);
    for (var i = 0; i < 2; i++) { Test.assert(b[:rows][i][:v] == null && b[:rows][i][:change] == null && !b[:rows][i][:line]); }
    Test.assert(b[:age] != null && b[:age][:v] == null && b[:age][:change] == null);
    // Only this week's nights: a value, but one point is no change and no line.
    for (var k = 0; k < 7; k++) { Store.putDay(d - k, {"hv" => 46, "rh" => 52}); }
    b = Plan.bigger(Plan.ctx(T0, TZ));
    Test.assert(b[:rows][1][:v] == 46 && b[:rows][1][:change] == null && !b[:rows][1][:line] && b[:rows][1][:at] == 7);
    // Two weeks: a change, still no line.
    for (var k = 7; k < 14; k++) { Store.putDay(d - k, {"hv" => 44}); }
    b = Plan.bigger(Plan.ctx(T0, TZ));
    Test.assert(b[:rows][1][:change][0].equals("+2") && !b[:rows][1][:line]);
    // Three: a line.
    for (var k = 14; k < 21; k++) { Store.putDay(d - k, {"hv" => 44}); }
    Test.assert(Plan.bigger(Plan.ctx(T0, TZ))[:rows][1][:line]);
    return true;
}

(:test)
function appPictureReadsSixMonthsOfVo2(logger as Test.Logger) as Boolean {
    fresh();
    var m = Clock.month(Clock.day(T0, TZ));
    Store.put("vo", [[m - 9, 40], [m - 5, 50], [m - 4, 51], [m - 2, 52], [m, 53]]);
    var b = Plan.bigger(Plan.ctx(T0, TZ));
    var vo = b[:vo];
    // The six months to this one; a month between is empty and the older one is out.
    Test.assert(vo[:points].size() == 6 && vo[:points][0] == 50 && vo[:points][2] == null && vo[:points][5] == 53);
    Test.assert(vo[:v] == 53 && vo[:at] == 5 && vo[:change][0].equals("+3") && vo[:change][1] == 1 && vo[:line]);
    Test.assert(vo[:months][5].equals(Calendar.monthName(m).substring(0, 1)) && vo[:months][0].equals(Calendar.monthName(m - 5).substring(0, 1)));
    // VO2 max that fell is amber.
    Store.put("vo", [[m - 5, 53], [m, 51]]);
    vo = Plan.bigger(Plan.ctx(T0, TZ))[:vo];
    Test.assert(vo[:change][0].equals("−2") && vo[:change][1] == -1);
    // Only an old reading: nothing in the six months, so dashes.
    Store.put("vo", [[m - 9, 40]]);
    Test.assert(Plan.bigger(Plan.ctx(T0, TZ))[:vo][:v] == null);
    return true;
}

(:test)
function appFitnessAgeUsesThePointNearestThirtyDaysBeforeTheReading(logger as Test.Logger) as Boolean {
    fresh();
    var c = Plan.ctx(T0, TZ);
    // Latest reading was four days ago. The point 30 days before today is not the nearest.
    var d = c[:d] - 4;
    Store.put("fa", {"days" => [[d - 35, 390], [d - 31, 430], [d - 26, 400], [d, 416]]});
    var age = Plan.bigger(c)[:age];
    Test.assert(age != null && age[:v] == 42 && age[:change][0].equals("−1 in 30d"));
    // Both edges of the comparison window are inclusive; a day outside is not history.
    var offsets = [23, 37, 22, 38];
    for (var i = 0; i < offsets.size(); i++) {
        Store.put("fa", {"days" => [[d - offsets[i], 430], [d, 416]]});
        age = Plan.bigger(c)[:age];
        Test.assert(age[:v] == 42 && (age[:change] != null) == (i < 2));
    }
    return true;
}

(:test)
function appFitnessAgeArrowsUseTheHalfYearThresholdAndStatusColours(logger as Test.Logger) as Boolean {
    fresh();
    var c = Plan.ctx(T0, TZ);
    var d = c[:d];
    var diffs = [-6, 6, -5, 5, 0];
    var labels = ["−1 in 30d", "+1 in 30d", "0 in 30d", "0 in 30d", "0 in 30d"];
    var directions = [1, -1, 0, 0, 0];
    var colours = [Draw.good, Draw.caution, Draw.ink, Draw.ink, Draw.ink];
    for (var i = 0; i < diffs.size(); i++) {
        Store.put("fa", {"days" => [[d - 30, 420], [d, 420 + diffs[i]]]});
        var dc = new ChartsDc();
        Pages.bigger(dc, c);
        Test.assert(dc.textAt(229, labels[i], colours[i]));
        Test.assert(dc.segments.size() == 3);
        var shaft = dc.segments[0];
        var dy = shaft[3] - shaft[1];
        Test.assert(shaft[2] > shaft[0] && (dy > 0 ? 1 : dy < 0 ? -1 : 0) == directions[i] && shaft[4] == colours[i]);
    }
    Store.put("fa", {"days" => [[d, 420]]});
    var dc = new ChartsDc();
    Pages.bigger(dc, c);
    Test.assert(dc.textAt(202, "42", Draw.ink) && dc.segments.size() == 0);
    return true;
}

(:test)
function appPagesPaintWithAndWithoutReadings(logger as Test.Logger) as Boolean {
    fresh();
    Nav.clock = T0;
    var d = Nav.context()[:d];
    Goals.confirm(d, Goals.settings());
    // Nothing read at all.
    paint(new PageView(:dashboard));
    paint(new PageView(:bigger));
    // Everything read.
    var m = Clock.month(d);
    usualNights(44, 54);
    for (var k = 0; k <= 55; k++) { Store.putDay(d - k, {"hv" => 40 + 7 - k / 7, "rh" => 60 - 7 + k / 7}); }
    var today = Store.day(d);
    today["c"] = 30000;
    today["t"] = 1.3;
    today["tg"] = [55, 69, false];
    today["rc"] = 72;
    Store.putDay(d, today);
    Store.put("vo", [[m - 5, 50], [m - 4, 51], [m - 3, 51], [m - 2, 52], [m - 1, 52], [m, 53]]);
    Store.put("fa", {"days" => [[d - 30, 420], [d, 410]]});
    paint(new PageView(:dashboard));
    paint(new PageView(:trends));
    paint(new PageView(:bigger));
    Nav.clock = null;
    return true;
}

(:test)
function appCollectorRunsOnWhateverTheWatchHolds(logger as Test.Logger) as Boolean {
    fresh();
    Log.off = false;
    Log.capture = [];
    var now = Time.now().value();
    var done = Collect.run(now);
    var text = "";
    for (var i = 0; i < Log.capture.size(); i++) { text += Log.capture[i] + "\n"; }
    Log.off = true;
    Log.capture = null;
    logger.debug(text);
    Test.assert(done);
    // The run says what it read and how well, including what it could not read.
    Test.assert(text.find("RUN at=" + now) != null && text.find("OBS night_hrv v=- q=na") != null && text.find("OBS night_score v=- q=na") != null);
    // A second pass in the same hour repeats nothing in the log.
    Log.off = false;
    Log.capture = [];
    Collect.run(now);
    Test.assert(Log.capture.size() == 0);
    Log.off = true;
    Log.capture = null;
    // A second pass over the same history changes nothing it kept.
    var before = Store.get("cs");
    Collect.run(now);
    Test.assert(Store.get("cs")["at"] >= before["at"]);
    // Nothing in the log names a person or an account.
    Test.assert(text.find("@") == null && text.find("token") == null);
    return true;
}

(:debug)
module Feed {
    function steady(from, now) { return samples(from, now, 10, 120); }
    function minutely(from, now) { return samples(from, now, 60, 120); }
    // As the watch keeps it: nothing older than six hours.
    function kept(from, now) { return minutely(from > now - 21600 ? from : now - 21600, now); }
    function silent(from, now) { return null; }
    function endpoint(from, now) { return new FakeIter([new FakeSample(now, 175)]); }
    // The watch's activity history, in whatever order a test gives it.
    var history = [];
    function activityHistory() { return new FakeIter(history); }
    function noHistory() { return null; }
    function brokenHistory() { return new BrokenActivityIter(); }
    var days = [];
    function daily() { return days; }
}

(:debug)
class FakeDaily {
    var startOfDay;
    var steps;
    var activeMinutes;
    function initialize(at, count, minutes) {
        startOfDay = at == null ? null : new FakeMoment(at);
        steps = count;
        activeMinutes = minutes;
    }
}

(:debug)
class FakeActiveMinutes {
    var moderate;
    var vigorous;
    function initialize(m, v) { moderate = m; vigorous = v; }
}

(:test)
function appCollectorImportsOnlyAvailableClosedDaysOnFirstPass(logger as Test.Logger) as Boolean {
    fresh();
    var tz = Clock.offset(T0);
    var d = Clock.day(T0, tz);
    var start = Clock.start(d, tz);
    Store.putDay(d - 3, {"c" => 80000, "t" => 100.0});
    Feed.days = [new FakeDaily(start, 5000, new FakeActiveMinutes(10, 6)),
        new FakeDaily(start - 86400, 5000, new FakeActiveMinutes(10, 6)),
        new FakeDaily(start - 2 * 86400, 0, new FakeActiveMinutes(0, 0)),
        new FakeDaily(start - 3 * 86400, 8000, new FakeActiveMinutes(20, 10)),
        new FakeDaily(start - 4 * 86400, 5000, null),
        new FakeDaily(start - 6 * 86400, 0, new FakeActiveMinutes(0, 10)),
        new FakeDaily(start - 8 * 86400, 5000, new FakeActiveMinutes(10, 6))];
    Source.dailyFeed = new Lang.Method(Feed, :daily);
    Collect.run(start + 43200);
    Feed.days = [new FakeDaily(start - 5 * 86400, 5000, new FakeActiveMinutes(10, 6))];
    Collect.run(start + 43260);
    Source.dailyFeed = null;
    var days = Pages.RaringPages.fit(Plan.ctx(start + 43260, tz));
    Test.assert(days[13][:e] == 46 && days[13][:est]);
    // All zero totals don't establish that the watch was worn.
    Test.assert(days[12][:e] == null && !days[12][:est]);
    // Recorded intensity is evidence even with no steps (for example, cycling).
    Test.assert(days[8][:e] == 43 && days[8][:est]);
    Test.assert(days[11][:e] == 66 && !days[11][:est] && Store.day(d - 3)["est"] == null);
    Test.assert(days[10][:e] == null && days[9][:e] == null);
    Test.assert(Store.day(d)["est"] == null && Store.day(d - 8) == null);
    Test.assert(Plan.morning(Plan.ctx(start + 43260, tz)) == null);
    return true;
}

(:test)
function appCollectorReadsWorkoutsBeforeTheirHeartRateExpires(logger as Test.Logger) as Boolean {
    fresh();
    var tz = Clock.offset(T0);
    var d = Clock.day(T0, tz);
    var now = Clock.start(d, tz) + 8 * 3600;
    var runs = [now - 21600, now];
    Source.feed = new Lang.Method(Feed, :kept);
    Source.stepsFeed = 0;
    Source.scheduleFeed = [null, null];
    Source.activityFeed = new Lang.Method(Feed, :activityHistory);
    try {
        // Six hours behind, twice running, with a run at the oldest heart rate the watch still holds.
        for (var i = 0; i < runs.size(); i++) {
            var at = runs[i] + 21600;
            Feed.history.add(new FakeActivity(Activity.SPORT_RUNNING, runs[i], 2700));
            Test.assert(Collect.run(at));
            var rows = Store.day(d)["as"];
            Test.assert(rows.size() == i + 1 && rows[i][0] == runs[i] && rows[i][5] == 100);
            // With a workout to tally as well, the summary waits.
            Test.assert(SnapText.get() == null);
        }
        // A catch-up with no workout is summed up in the same pass.
        var third = now + 21600;
        Test.assert(Collect.run(third));
        Test.assertEqual(third, SnapText.get()["t"]);
        var next = third + 300;
        Test.assert(Collect.run(next));
        Test.assertEqual(next, SnapText.get()["t"]);
        Test.assertEqual(2, Store.day(d)["as"].size());
        // An hour behind is summed up in the same pass.
        Test.assert(Collect.run(next + Collect.LONG_READ));
        Test.assertEqual(next + Collect.LONG_READ, SnapText.get()["t"]);
        return true;
    } finally {
        Source.feed = null;
        Source.stepsFeed = null;
        Source.scheduleFeed = null;
        Source.activityFeed = null;
        Feed.history = [];
    }
}

(:test)
function appCollectorReadsAnEmptyHeartRateWindowAgain(logger as Test.Logger) as Boolean {
    fresh();
    var tz = Clock.offset(T0);
    var d = Clock.day(T0, tz);
    var now = Clock.start(d, tz) + 43200;
    Store.put("cs", {"at" => now - 300});
    Store.put("sn", {"t" => now - 300});
    Source.feed = new Lang.Method(Feed, :endpoint);
    Source.stepsFeed = 0;
    Source.activityFeed = new Lang.Method(Feed, :noHistory);
    Source.scheduleFeed = [null, null];
    try {
        Test.assert(Collect.run(now));
        Test.assertEqual(now - 300, Store.get("cs")["at"]);
        Test.assert(Store.day(d)["c"] == 0 && Store.day(d)["t"] == 0.0);
        Test.assert(SnapText.get()["t"] == now && SnapText.get()["e"] == null);

        Source.feed = new Lang.Method(Feed, :steady);
        var later = now + 300;
        Test.assert(Collect.run(later));
        Test.assertEqual(later, Store.get("cs")["at"]);
        // The window nothing was read for is read again with the next one.
        Test.assertEqual(600, Store.day(d)["c"]);
        Test.assertEqual(later, SnapText.get()["t"]);
        return true;
    } finally {
        Source.feed = null;
        Source.stepsFeed = null;
        Source.activityFeed = null;
        Source.scheduleFeed = null;
    }
}

(:test)
function appSavedCardioWithOnlyLaterHeartRatesKeepsZonesUnread(logger as Test.Logger) as Boolean {
    fresh();
    var d = Clock.day(T0, TZ);
    var start = Clock.start(d, TZ) + 3600;
    Source.feed = new Lang.Method(Feed, :endpoint);
    try {
        Collect.ingest([[Activity.SPORT_RUNNING, start, 1800]], start + 3600, TZ);
        var rows = Store.day(d)["as"];
        Test.assertEqual(1, rows.size());
        var row = rows[0];
        Test.assert(row[1] == 30 && row[2] == Act.CARDIO && row[5] == 0 && row[6] == 0.0);
        Test.assert(row[3] == -1 && row[4] == -1);
        return true;
    } finally {
        Source.feed = null;
    }
}

(:test)
function appARestartDoesNotCountAnActivityTwice(logger as Test.Logger) as Boolean {
    fresh();
    Source.feed = new Lang.Method(Feed, :steady);
    var d = Clock.day(T0, TZ);
    var start = Clock.start(d, TZ) + 3600;
    var list = [[Activity.SPORT_RUNNING, start, 1800]];
    Collect.ingest(list, start + 7200, TZ);
    var once = Store.day(d);
    Test.assert(once["as"].size() == 1 && once["am"] == 30);
    var weighted = once["aw"];
    // A restart reads the same history again.
    Collect.ingest(list, start + 7300, TZ);
    var again = Store.day(d);
    Source.feed = null;
    Test.assert(again["as"].size() == 1 && again["am"] == 30 && again["aw"] == weighted);
    return true;
}

// Exercise the actual app entry and onShow without letting watch catch-up run.
(:debug)
function showInitialPage() {
    var first = new RaringApp().getInitialView();
    first[0].onShow();
    if (Nav.boot != null) { Nav.boot.stop(); }
    Nav.boot = null;
    return first;
}

(:debug)
class PageSwipe {
    var direction;
    function initialize(d) { direction = d; }
    function getDirection() { return direction; }
}

(:test)
function appColdOpenSetsUpFirstThenStaysOnTodayWithAReviewDue(logger as Test.Logger) as Boolean {
    fresh();
    var d = Calendar.civil(2027, 1, 18); // Monday.
    Nav.clock = local(d, 8, 0);
    Store.putDay(d, {"hv" => 45, "c" => 30000, "t" => 20.0});
    var app = new RaringApp();
    var setup = app.getInitialView()[0];
    Test.assert(setup instanceof Pages.ReviewView && !setup.results);
    Goals.confirm(d - 1, Goals.settings());
    // Monday: last week's review is due and nothing stands before Today, on the
    // first open of the morning with last night in, or on the next one.
    for (var i = 0; i < 2; i++) {
        coldForeground();
        var page = openDashboard(new PageDc());
        Test.assert(page.id == :dashboard && page.side == 0 && page.trail.size() == 0);
    }
    Test.assert(Plan.morning(Nav.context()) != null && Snap.reviewOwed(d) != null);
    fresh();
    return true;
}

(:test)
function directLaunchesKeepTheirDestinationsWithAReviewDue(logger as Test.Logger) as Boolean {
    fresh();
    var d = Calendar.civil(2027, 1, 18); // Monday.
    var bed = local(d, 22, 10);
    Goals.confirm(d - 1, Goals.settings());
    var app = new RaringApp();
    app.onStart(sentReminder(d, bed));
    var reminded = app.getInitialView()[0] as PageView;
    Test.assert(reminded.id == :sleep && wrote(reminded, "Put the phone down"));
    coldForeground();
    app = new RaringApp();
    app.onStart({:launchedFromComplication => 0});
    var held = app.getInitialView()[0] as PageView;
    held.onShow();
    Test.assert(held.id == :sleep && held.key() == :recovery && Snap.reviewOwed(d) != null);
    fresh();
    return true;
}

(:test)
function appReviewWaitsAcrossWeekBoundaries(logger as Test.Logger) as Boolean {
    fresh();
    var d = Clock.day(T0, TZ);
    var ws = Clock.weekStart(d);
    var set = Goals.settings();
    Store.putDay(ws, {"as" => [[1, 45, Act.STRENGTH, -1, -1, 80], [2, 45, Act.STRENGTH, -1, -1, 80]]});
    Goals.confirm(d, set);
    Test.assert(Snap.reviewOwed(ws + 6) == null);
    // The first open in a later week owes a review, however many weeks passed;
    // one Keep settles all of them and measurement of the days went on meanwhile.
    Test.assert(Snap.reviewOwed(d + 7) == ws + 7);
    Test.assert(Snap.reviewOwed(d + 24) == Clock.weekStart(d + 24));
    var later = d + 24;
    Goals.confirm(later, set);
    Test.assert(Snap.reviewOwed(later) == null && Snap.reviewOwed(later + 3) == null);
    // The review after a one-week gap reports the week just closed.
    Goals.confirm(d, set);
    Store.put("rv", {"wk" => ws, "set" => set});
    var c = {:now => T0, :tz => TZ, :d => d + 7, :dd => null};
    var r = Plan.review(c);
    Test.assert(!r[:first] && r[:met] == 1 && r[:scored] == 3);
    // Edits kept at the review are what the next week runs under.
    var edited = Goals.step(Goals.ZONE45, set, 1);
    Goals.confirm(d + 7, edited);
    Test.assert(Goals.settings()[Goals.ZONE45][1] == 25);
    return true;
}

// The Start button's key event, as a delegate reads it.
(:debug)
class StartKey {
    function initialize() {}
    function getKey() { return WatchUi.KEY_ENTER; }
}

(:debug)
function pressStart(buttons) { return buttons.onKey(new StartKey()); }

// Paints a view once off-screen, as the watch would before a tap.
(:debug)
function paint(view) {
    var screen = System.getDeviceSettings();
    view.onUpdate(Graphics.createBufferedBitmap({:width => screen.screenWidth, :height => screen.screenHeight}).get().getDc());
}

(:test)
function appReviewEditsTheSelectedGoalAndSavesIt(logger as Test.Logger) as Boolean {
    fresh();
    var review = Nav.reviewScreen();
    var view = review[0];
    var buttons = review[1];
    var day = Nav.context()[:d];
    buttons.onNextPage();
    Test.assert(view.editor.at == Goals.ZONE2);
    pressStart(buttons);
    buttons.onPreviousPage();
    Test.assert(view.editor.at == Goals.ZONE2);
    buttons.onPreviousPage();
    buttons.onNextPage();
    pressStart(buttons);
    Test.assert(Goals.settings()[Goals.ZONE2][1] == 150 && Snap.reviewOwed(day) != null);
    buttons.onNextPage();
    buttons.onNextPage();
    Test.assert(view.editor.at == Goals.COUNT);
    pressStart(buttons);
    var saved = Goals.settings();
    Test.assert(saved[Goals.ZONE2][1] == 165);
    Test.assert(saved[Goals.STRENGTH][1] == 2 && saved[Goals.ZONE45][1] == 20);
    Test.assert(Snap.reviewOwed(day) == null);
    return true;
}

(:test)
function appReviewStartWithoutAnAdjustmentKeepsTheTarget(logger as Test.Logger) as Boolean {
    fresh();
    var buttons = Nav.reviewScreen()[1];
    pressStart(buttons);
    pressStart(buttons);
    buttons.onPreviousPage();
    pressStart(buttons);
    Test.assert(Goals.settings()[Goals.STRENGTH][1] == 2);
    Test.assert(Snap.reviewOwed(Nav.context()[:d]) == null);
    return true;
}

(:test)
function appPublishesOnlyWhatItHasInTheFacesFormat(logger as Test.Logger) as Boolean {
    // The face reads "1|<time>|" and positional fields, "—" for a missing one.
    Test.assert(Snap.fields(T0, [72, "green", null, null]).equals("1|" + T0 + "|72|green|—|—"));
    Test.assert(Snap.fields(T0, [null, null, null, null]).equals("1|" + T0 + "|—|—|—|—"));
    // Exertion's complication carries the aim's edges and whether it is still being learned last.
    var e = Snap.fields(T0, [45, 50, 64, null, null, null, null, null, null, null, true]);
    Test.assert(e.equals("1|" + T0 + "|45|50|64|—|—|—|—|—|—|—|true"));
    return true;
}

(:test)
function appReviewListsWhatCouldNotBeScored(logger as Test.Logger) as Boolean {
    fresh();
    var d = Clock.day(T0, TZ);
    var ws = Clock.weekStart(d) - 7;
    var set = Goals.settings();
    Store.put("rv", {"wk" => ws, "set" => set});
    Store.putDay(ws, {"as" => [[1, 45, Act.STRENGTH, -1, -1, 80], [2, 40, Act.CARDIO, -1, -1, 10]]});
    var r = Plan.review({:now => T0, :tz => TZ, :d => d, :dd => null});
    // Strength is short and fully read: a miss. Zone minutes on one activity the watch
    // could not read are unscored, listed apart and left out of the count.
    Test.assert(r[:rows].size() == 1 && r[:rows][0][:status] == Goals.MISSED);
    Test.assert(r[:unscored].size() == 2 && r[:scored] == 1 && r[:met] == 0);
    // What was read still shows, as a floor.
    Test.assert(r[:unscored][0][:text].equals("0+ of 150 min"));
    return true;
}

(:test)
function appTrendsLeaveOutDaysTheWatchWasMostlyOff(logger as Test.Logger) as Boolean {
    fresh();
    var d = Clock.day(T0, TZ);
    Store.putDay(d - 1, {"c" => 80000, "t" => 100.0});
    Store.putDay(d - 2, {"c" => 5000, "t" => 3.0});
    Store.putDay(d, {"c" => 5000, "t" => 3.0});
    var t = Pages.RaringPages.fit(Plan.ctx(T0, TZ));
    // A closed day under a quarter worn is not a low day; today isn't one of them.
    Test.assert(t[13][:e] != null && t[12][:e] == null && t[13][:day] == d - 1);
    return true;
}

// The goal editor's places with Strength large: its minus and plus, then
// the two small rows.
(:test)
function appReviewTapChangesTheSelectedGoalAndPicksAnother(logger as Test.Logger) as Boolean {
    fresh();
    var review = Nav.reviewScreen();
    var view = review[0];
    paint(view);
    // Plus and minus change at once; the number between them does nothing.
    view.tap(206, 98);
    view.tap(130, 98);
    Test.assert(view.editor.set[Goals.STRENGTH][1] == 3);
    view.tap(54, 98);
    view.tap(206, 98);
    // Beside the rows is no row.
    view.tap(8, 180);
    Test.assert(view.editor.at == Goals.STRENGTH);
    // A tap picks Zone 4-5, which then has the minus and plus.
    view.tap(130, 180);
    Test.assert(view.editor.at == Goals.ZONE45 && view.editor.set[Goals.ZONE45][1] == 20);
    view.tap(206, 166);
    // Nothing is kept before the pill, and a tap beside it does nothing.
    view.tap(20, 222);
    Test.assert(Snap.reviewOwed(Nav.context()[:d]) != null && Goals.settings()[Goals.ZONE45][1] == 20);
    view.tap(130, 222);
    Test.assert(Goals.settings()[Goals.ZONE45][1] == 25 && Goals.settings()[Goals.STRENGTH][1] == 3);
    Test.assert(Snap.reviewOwed(Nav.context()[:d]) == null);
    return true;
}

// One selection and one value, whichever way they were reached.
(:test)
function appGoalEditorTakesButtonsAndTouchTogether(logger as Test.Logger) as Boolean {
    fresh();
    var review = Nav.reviewScreen();
    var view = review[0];
    var input = review[1];
    // Start edits Strength, a tap on plus adds to the same edit, Up adds
    // again, and Back drops all of it.
    pressStart(input);
    view.tap(206, 98);
    input.onPreviousPage();
    Test.assert(view.editor.editing && view.editor.set[Goals.STRENGTH][1] == 4);
    Test.assert(input.onBack() && !view.editor.editing && view.editor.set[Goals.STRENGTH][1] == 2);
    // The pill finishes an edit without saving the week.
    pressStart(input);
    input.onPreviousPage();
    view.tap(130, 222);
    Test.assert(!view.editor.editing && view.editor.set[Goals.STRENGTH][1] == 3 && Snap.reviewOwed(Nav.context()[:d]) != null);
    // Picking another goal by touch keeps what is on screen; buttons go on from there.
    pressStart(input);
    input.onPreviousPage();
    view.tap(130, 145);
    Test.assert(!view.editor.editing && view.editor.at == Goals.ZONE2 && view.editor.set[Goals.STRENGTH][1] == 4);
    pressStart(input);
    input.onNextPage();
    pressStart(input);
    input.onNextPage();
    input.onNextPage();
    Test.assert(view.editor.at == Goals.COUNT);
    view.tap(130, 222);
    var saved = Goals.settings();
    Test.assert(saved[Goals.STRENGTH][1] == 4 && saved[Goals.ZONE2][1] == 135);
    return true;
}

(:test)
function appReviewBackUndoesOnlyTheEditInProgress(logger as Test.Logger) as Boolean {
    fresh();
    var review = Nav.reviewScreen();
    var input = review[1];
    // Strength up one and confirmed; Zone 2 down two, then Back.
    pressStart(input);
    input.onPreviousPage();
    pressStart(input);
    input.onNextPage();
    pressStart(input);
    input.onNextPage();
    input.onNextPage();
    Test.assert(input.onBack());
    input.onNextPage();
    input.onNextPage();
    pressStart(input);
    var saved = Goals.settings();
    Test.assert(saved[Goals.STRENGTH][1] == 3 && saved[Goals.ZONE2][1] == 150);
    Test.assert(Snap.reviewOwed(Nav.context()[:d]) == null);
    return true;
}

(:test)
function appSaveIsForTheWeekTheScreenOpenedFor(logger as Test.Logger) as Boolean {
    fresh();
    Nav.clock = T0;
    var d = Nav.context()[:d];
    var ws = Clock.weekStart(d);
    Store.put("rv", {"wk" => ws - 7, "set" => [[1, 2], [1, 150], [1, 20]]});
    var review = Nav.reviewScreen();
    var view = review[0];
    var input = review[1];
    pressStart(input);
    pressStart(input);
    input.onPreviousPage();
    pressStart(input);
    input.onPreviousPage();
    // Monday comes while the goals are open: Save shows the week that just
    // closed instead of keeping anything.
    Nav.clock = T0 + 7 * 86400;
    pressStart(input);
    Test.assert(view.results && Snap.reviewOwed(Nav.context()[:d]) != null && Goals.settings()[Goals.STRENGTH][1] == 2);
    // The Week editor opened in a confirmed week saves nothing after it closes.
    Goals.confirm(Nav.context()[:d], Goals.settings());
    var editor = new Pages.WeekGoalsView();
    editor.tap(202, 72);
    Nav.clock = T0 + 14 * 86400;
    editor.tap(130, 227);
    Test.assert(Snap.reviewOwed(Nav.context()[:d]) != null && Goals.settings()[Goals.STRENGTH][1] == 2);
    Nav.clock = null;
    return true;
}

(:test)
function appTodayKeepsTheWorkoutsZoneCredit(logger as Test.Logger) as Boolean {
    var now = T0;
    Test.assert(Plan.workouts(null)[0] == null);
    var one = Plan.workouts({"as" => [[now, 62, Act.CARDIO, 40, 6, 90]]});
    Test.assert(one[0].equals("Cardio 1 h 02") && one[1].equals("Zone 2 40 min"));
    var two = Plan.workouts({"as" => [[now, 62, Act.CARDIO, 40, 6, 90], [now - 9000, 30, Act.CARDIO, -1, -1, 10]]});
    Test.assert(two[0].equals("2 workouts · 1 h 32") && two[1].equals("Zone 2 40+ min"));
    var lift = Plan.workouts({"as" => [[now, 45, Act.STRENGTH, -1, -1, 80]]});
    Test.assert(lift[0].equals("Strength 45 min") && lift[1] == null);
    return true;
}

// A day of `t` weighted minutes of which `aw` were in the saved `rows`.
(:debug)
function workoutDay(t, aw, lf, rows) {
    var d = Clock.day(T0, Clock.offset(T0));
    Store.putDay(d, {"c" => 30000, "t" => t, "aw" => aw, "lf" => lf, "as" => rows});
    return Plan.ctx(T0, Clock.offset(T0));
}

// A saved workout at `h`:`m` local as the collector keeps it.
(:debug)
function savedRow(h, m, minutes, cls, weighted, kind) {
    return [Clock.start(Clock.day(T0, Clock.offset(T0)), Clock.offset(T0)) + h * 3600 + m * 60, minutes, cls, -1, -1, 90, weighted, kind];
}

(:debug)
function madeSum(m) {
    var sum = 0;
    for (var i = 0; i < m[:rows].size(); i++) { sum += m[:rows][i][:share]; }
    return sum;
}

(:test)
function appWhatMadeExertionAddsUpToTheExertionShown(logger as Test.Logger) as Boolean {
    fresh();
    var sizes = [5.0, 33.3, 90.0, 150.0, 400.0, 1018.0, 5000.0];
    for (var i = 0; i < sizes.size(); i++) {
        var t = sizes[i];
        var rows = [savedRow(6, 30, 20, Act.CARDIO, t * 0.2, Act.K_ROW), savedRow(12, 10, 32, Act.CARDIO, t * 0.3, Act.K_RUN),
            savedRow(17, 0, 41, Act.STRENGTH, t * 0.1, Act.K_LIFT), savedRow(19, 0, 30, Act.OTHER, t * 0.07, Act.K_YOGA)];
        var c = workoutDay(t, t * 0.67, Collect.lifting(41), rows);
        var m = Plan.made(c);
        Test.assert(m[:total] == Score.exertion(c[:dd]).toNumber());
        Test.assert(madeSum(m) == m[:total]);
        Test.assert(m[:rows].size() == 5 && m[:rows][4][:every] && m[:rows][4][:share] > 0);
        // Whatever is shown is the share, so it adds up too.
        var shown = 0;
        for (var k = 0; k < m[:rows].size(); k++) { shown += m[:rows][k][:pts]; }
        Test.assert(shown == m[:total]);
    }
    return true;
}

(:test)
function appWhatMadeExertionRoundsToTheLargestRemainders(logger as Test.Logger) as Boolean {
    fresh();
    // Exertion 34.6: three workouts of 3 weighted minutes and 1 outside them
    // are 10.39 each and 3.46; rounded down they are 33, so Everyday, with
    // the largest remainder, takes the spare point.
    var rows = [savedRow(6, 0, 10, Act.CARDIO, 3.0, Act.K_RUN), savedRow(9, 0, 10, Act.CARDIO, 3.0, Act.K_BIKE),
        savedRow(12, 0, 10, Act.CARDIO, 3.0, Act.K_SWIM)];
    var m = Plan.made(workoutDay(10.0, 9.0, 0.0, rows));
    Test.assert(m[:total] == 34);
    Test.assert(m[:rows][0][:pts] == 10 && m[:rows][1][:pts] == 10 && m[:rows][2][:pts] == 10);
    Test.assert(m[:rows][3][:every] && m[:rows][3][:pts] == 4);
    // Past the scale's top the parts are scaled to the 100 shown.
    m = Plan.made(workoutDay(5000.0, 2500.0, 0.0, [savedRow(6, 0, 60, Act.CARDIO, 2500.0, Act.K_RUN)]));
    Test.assert(m[:total] == 100 && madeSum(m) == 100 && m[:rows][0][:pts] == 50 && m[:rows][1][:pts] == 50);
    return true;
}

(:test)
function appWhatMadeExertionIsInTheOrderOfTimeWithEverydayLast(logger as Test.Logger) as Boolean {
    fresh();
    // Kept newest first, as the collector adds them.
    var rows = [savedRow(19, 0, 30, Act.OTHER, 6.0, Act.K_YOGA), savedRow(6, 30, 20, Act.CARDIO, 14.0, Act.K_ROW),
        savedRow(12, 10, 65, Act.CARDIO, 24.0, Act.K_RUN)];
    var m = Plan.made(workoutDay(100.0, 44.0, 0.0, rows));
    Test.assert(m[:rows].size() == 4);
    Test.assert(m[:rows][0][:name].equals("Rowing") && m[:rows][0][:when].equals("06:30 · 20m"));
    Test.assert(m[:rows][1][:name].equals("Run") && m[:rows][1][:when].equals("12:10 · 1h05"));
    Test.assert(m[:rows][2][:name].equals("Yoga") && m[:rows][2][:when].equals("19:00 · 30m"));
    Test.assert(m[:rows][3][:every] && m[:rows][3][:name].equals("Everyday") && m[:rows][3][:when].equals("outside workouts"));
    // The names of the other sports, and a generic one for the rest.
    var names = ["Workout", "Run", "Cycling", "Swim", "Rowing", "Strength", "Yoga", "Walk", "Hike"];
    for (var k = 0; k < names.size(); k++) {
        m = Plan.made(workoutDay(50.0, 20.0, 0.0, [savedRow(8, 0, 30, Act.CARDIO, 20.0, k)]));
        Test.assert(m[:rows][0][:name].equals(names[k]) && m[:rows][0][:kind] == k);
    }
    return true;
}

(:test)
function appWhatMadeExertionNeverInventsAWorkoutsShareFromOldRows(logger as Test.Logger) as Boolean {
    fresh();
    // One workout saved before rows kept their weighted minutes: the day's
    // workout minutes are its own, so it has its exact share.
    var old = [Clock.start(Clock.day(T0, Clock.offset(T0)), Clock.offset(T0)) + 12 * 3600, 30, Act.CARDIO, -1, -1, 90];
    var m = Plan.made(workoutDay(100.0, 60.0, 0.0, [old]));
    Test.assert(m[:total] == 66 && m[:rows][0][:pts] == 40 && m[:rows][1][:every] && m[:rows][1][:pts] == 26);
    Test.assert(m[:rows][0][:name].equals("Workout") && m[:rows][0][:kind] == Act.K_GENERIC);
    // Two of them: their split is unknown, so each says "–" and the bar
    // draws the total between them, but Everyday keeps only what was
    // outside every workout (40 of 100 weighted minutes) and absorbs nothing.
    var first = [Clock.start(Clock.day(T0, Clock.offset(T0)), Clock.offset(T0)) + 9 * 3600, 20, Act.CARDIO, -1, -1, 90];
    m = Plan.made(workoutDay(100.0, 60.0, 0.0, [old, first]));
    Test.assert(m[:rows][0][:pts] == null && m[:rows][1][:pts] == null);
    Test.assert(m[:rows][0][:when].equals("09:00 · 20m") && m[:rows][1][:when].equals("12:00 · 30m"));
    Test.assert(m[:rows][2][:every] && m[:rows][2][:pts] == 26 && madeSum(m) == 66);
    // An old strength row has its lifting from its minutes alone.
    var lift = [Clock.start(Clock.day(T0, Clock.offset(T0)), Clock.offset(T0)) + 17 * 3600, 45, Act.STRENGTH, -1, -1, 80];
    m = Plan.made(workoutDay(40.0, 20.0, Collect.lifting(45), [lift]));
    Test.assert(m[:rows][0][:name].equals("Strength") && m[:rows][0][:kind] == Act.K_LIFT && m[:rows][0][:pts] > 4);
    Test.assert(madeSum(m) == m[:total]);
    // A workout whose heart rate wasn't read at all says "–", not +0.
    var unread = [Clock.start(Clock.day(T0, Clock.offset(T0)), Clock.offset(T0)) + 8 * 3600, 30, Act.CARDIO, -1, -1, 0, 0.0, Act.K_RUN];
    m = Plan.made(workoutDay(50.0, 0.0, 0.0, [unread]));
    Test.assert(m[:rows][0][:pts] == null && m[:rows][0][:share] == 0 && m[:rows][1][:every] && madeSum(m) == m[:total]);
    return true;
}

(:test)
function appWhatMadeExertionWithoutWorkoutsOrExertion(logger as Test.Logger) as Boolean {
    fresh();
    var m = Plan.made(workoutDay(100.0, 0.0, 0.0, []));
    Test.assert(m[:total] == 66 && m[:rows].size() == 1 && m[:rows][0][:every] && m[:rows][0][:pts] == 66);
    // Nothing read: no total, and Everyday has nothing to claim.
    var d = Clock.day(T0, Clock.offset(T0));
    Store.putDay(d, {"as" => [savedRow(8, 0, 30, Act.CARDIO, 0.0, Act.K_RUN)]});
    m = Plan.made(Plan.ctx(T0, Clock.offset(T0)));
    Test.assert(m[:total] == null && m[:rows].size() == 1 && m[:rows][0][:pts] == null && !m[:rows][0][:every]);
    Store.putDay(d, {});
    m = Plan.made(Plan.ctx(T0, Clock.offset(T0)));
    Test.assert(m[:total] == null && m[:rows].size() == 0);
    Store.drop("d" + d);
    m = Plan.made(Plan.ctx(T0, Clock.offset(T0)));
    Test.assert(m[:total] == null && m[:rows].size() == 0);
    return true;
}

// A page painted into a recording screen. The screen is a stand-in for Dc,
// so it goes in untyped.
(:debug)
function drawn(view, dc) {
    var held = {:dc => dc};
    view.onUpdate(held[:dc]);
}

// Paints a page into a recording screen and says whether it wrote `t`.
(:debug)
function wrote(view, t) {
    var dc = new PageDc();
    drawn(view, dc);
    for (var i = 0; i < dc.text.size(); i++) { if (dc.text[i][1].equals(t)) { return true; } }
    return false;
}

(:debug)
class PageDc extends ChartsDc {
    function initialize() { ChartsDc.initialize(); }
    function setAntiAlias(on) {}
    function clear() {}
    function fillPolygon(points) {}
}

(:test)
function stressDiscardsAnInFlightReadWhenTheClockRewinds(logger as Test.Logger) as Boolean {
    fresh();
    var s = new Stress.Session();
    try {
        var now = local(Calendar.civil(2027, 1, 19), 12, 0);
        Nav.clock = now;
        s.start(now, Clock.offset(now), :stress);
        s.step();
        Test.assert(s.pending && s.result == null);
        Nav.clock = now + 20;
        s.step();
        // Still after the read's start, but before the last observed time.
        var rewound = now + 10;
        Nav.clock = rewound;
        s.step();
        Test.assert(s.pending && s.result == null);
        for (var i = 0; s.pending && i < 60; i++) { s.step(); }
        Test.assert(!s.pending && s.result != null && s.result.at == rewound);
        var moved = Clock.offset(rewound) + 3600;
        s.start(rewound, moved, :stress);
        // Only the hour read as the page reappears, under the new offset.
        Test.assert(s.pending && s.result == null && (s.hour == null || s.hour.tz == moved));
        return true;
    } finally { s.stop(); fresh(); }
}

(:debug)
function stressWrote(dc, text) {
    for (var i = 0; i < dc.text.size(); i++) {
        if (dc.text[i][1].equals(text)) { return true; }
    }
    return false;
}

(:test)
function appWhatMadeListScrollsThreeRowsAtATimeWithinBounds(logger as Test.Logger) as Boolean {
    fresh();
    Nav.clock = T0;
    var rows = [savedRow(6, 30, 20, Act.CARDIO, 14.0, Act.K_ROW), savedRow(8, 0, 30, Act.CARDIO, 10.0, Act.K_WALK),
        savedRow(12, 10, 32, Act.CARDIO, 24.0, Act.K_RUN), savedRow(17, 0, 41, Act.STRENGTH, 12.0, Act.K_LIFT)];
    workoutDay(120.0, 60.0, Collect.lifting(41), rows);
    var v = new PageInputView(:made);
    // Four workouts and Everyday: five rows, three at a time.
    Test.assert(wrote(v, "1–3 of 5") && wrote(v, "Rowing") && wrote(v, "Run") && !wrote(v, "Strength"));
    // Up at the top goes nowhere.
    Test.assert(v.turn(-1) && wrote(v, "1–3 of 5"));
    Test.assert(v.turn(1) && wrote(v, "2–4 of 5"));
    Test.assert(v.turn(1) && wrote(v, "3–5 of 5") && wrote(v, "Everyday") && wrote(v, "outside workouts"));
    // Down at the end goes nowhere.
    Test.assert(v.turn(1) && wrote(v, "3–5 of 5"));
    Test.assert(v.turn(-1) && wrote(v, "2–4 of 5"));
    // The caption names the total, and each row's points are in the left column.
    var dc = new PageDc();
    drawn(v, dc);
    var total = Plan.made(Nav.context())[:total];
    Test.assert(wrote(v, "What made " + total.toString()));
    for (var i = 0; i < dc.text.size(); i++) {
        if (dc.text[i][1].find("+") == 0) { Test.assert(dc.text[i][0] == 72); }
    }
    // A list that fits has no position line.
    workoutDay(120.0, 14.0, 0.0, [rows[0]]);
    Pages.plan(:made, Nav.context());
    Store.flush();
    v = new PageInputView(:made);
    Test.assert(wrote(v, "Rowing") && !wrote(v, "1–2 of 2") && !wrote(v, "1–3 of 2"));
    Nav.clock = null;
    return true;
}

(:test)
function appActKindNamesTheSportFromTheHistoryAndTheCompletionEvent(logger as Test.Logger) as Boolean {
    var none = [];
    Test.assert(Act.kind(Activity.SPORT_RUNNING, Act.CARDIO, 1000, 3000, none) == Act.K_RUN);
    Test.assert(Act.kind(Activity.SPORT_CYCLING, Act.CARDIO, 1000, 3000, none) == Act.K_BIKE);
    Test.assert(Act.kind(Activity.SPORT_SWIMMING, Act.CARDIO, 1000, 3000, none) == Act.K_SWIM);
    Test.assert(Act.kind(Activity.SPORT_ROWING, Act.CARDIO, 1000, 3000, none) == Act.K_ROW);
    Test.assert(Act.kind(Activity.SPORT_WALKING, Act.CARDIO, 1000, 3000, none) == Act.K_WALK);
    Test.assert(Act.kind(Activity.SPORT_HIKING, Act.CARDIO, 1000, 3000, none) == Act.K_HIKE);
    Test.assert(Act.kind(Activity.SPORT_GENERIC, Act.OTHER, 1000, 3000, none) == Act.K_GENERIC);
    Test.assert(Act.kind(Activity.SPORT_TRAINING, Act.UNSURE, 1000, 3000, none) == Act.K_GENERIC);
    Test.assert(Act.kind(Activity.SPORT_TRAINING, Act.STRENGTH, 1000, 3000, none) == Act.K_LIFT);
    var yoga = [[3500, Activity.SPORT_TRAINING, Activity.SUB_SPORT_YOGA]];
    Test.assert(Act.kind(Activity.SPORT_TRAINING, Act.OTHER, 1000, 3000, yoga) == Act.K_YOGA);
    var rower = [[3500, Activity.SPORT_FITNESS_EQUIPMENT, Activity.SUB_SPORT_INDOOR_ROWING]];
    Test.assert(Act.kind(Activity.SPORT_FITNESS_EQUIPMENT, Act.CARDIO, 1000, 3000, rower) == Act.K_ROW);
    // A completion event from another time says nothing about this one.
    Test.assert(Act.kind(Activity.SPORT_TRAINING, Act.OTHER, 1000, 3000, [[90000, Activity.SPORT_TRAINING, Activity.SUB_SPORT_YOGA]]) == Act.K_GENERIC);
    // A collected activity keeps its own weighted minutes and its kind.
    fresh();
    Source.feed = new Lang.Method(Feed, :steady);
    var d = Clock.day(T0, TZ);
    var start = Clock.start(d, TZ) + 3600;
    Collect.ingest([[Activity.SPORT_RUNNING, start, 1800]], start + 7200, TZ);
    var day = Store.day(d);
    Test.assert(day["as"][0][6] == day["aw"] && day["as"][0][6] > 0.0 && day["as"][0][7] == Act.K_RUN);
    Source.feed = null;
    return true;
}

(:test)
function appReviewShowsLastWeekBeforeTheGoals(logger as Test.Logger) as Boolean {
    fresh();
    var d = Nav.context()[:d];
    Store.put("rv", {"wk" => Clock.weekStart(d) - 7, "set" => [[1, 2], [1, 150], [1, 20]]});
    var review = Nav.reviewScreen();
    var view = review[0];
    var input = review[1];
    Test.assert(view.results);
    // Down or Start moves on to the goals; Back returns to the results, and
    // Back from the results leaves (the system pops the app's first screen).
    input.onNextPage();
    Test.assert(!view.results && view.editor.at == Goals.STRENGTH);
    Test.assert(input.onBack() && view.results);
    Test.assert(!input.onBack());
    pressStart(input);
    Test.assert(!view.results);
    return true;
}

(:test)
function appPagesCarryOnWhenTheWeekClosesAndWeekOffersTheReview(logger as Test.Logger) as Boolean {
    fresh();
    Nav.clock = T0;
    Goals.confirm(Nav.context()[:d], Goals.settings());
    var page = new PageInputView(:today);
    var input = new Pages.PageDelegate(page);
    Test.assert(wrote(new PageView(:week), "Goals ›"));
    Nav.clock = T0 + 7 * 86400;
    input.onNextPage();
    Test.assert(page.id == :stress);
    Test.assert(wrote(new PageView(:week), "Review ›") && Snap.reviewOwed(Nav.context()[:d]) != null);
    Nav.clock = null;
    return true;
}

// Last night from the Garmin account (RAR-101), driven through the same
// functions the watch runs with a transport that answers from fixtures. The
// readings are invented.

// Answers each request from `reply`, a Method(url, params, options) giving
// [code, data], and keeps what was asked. A reply made while another is being
// delivered waits its turn, as the watch's would: a callback never runs inside
// the request that caused it.
(:debug)
class FakeNet {
    var calls = [];
    var reply;
    private var _queue = [];
    private var _delivering = false;
    function initialize(reply) { self.reply = reply; }
    function invoke(url, params, options, callback) {
        calls.add([url, params, options]);
        _queue.add([callback, url, params, options]);
        if (_delivering) { return; }
        _delivering = true;
        while (_queue.size() > 0) {
            var next = _queue[0];
            _queue = _queue.slice(1, null);
            var answer = reply.invoke(next[1], next[2], next[3]);
            next[0].invoke(answer[0], answer[1]);
        }
        _delivering = false;
    }
    function count(part) {
        var n = 0;
        for (var i = 0; i < calls.size(); i++) { if (calls[i][0].find(part) != null) { n++; } }
        return n;
    }
}

(:debug)
class TextDc {
    var lines = {};
    private var _dc;

    function initialize() { _dc = Graphics.createBufferedBitmap({:width => 260, :height => 260}).get().getDc(); }
    function getWidth() { return _dc.getWidth(); }
    function setAntiAlias(enabled) {}
    function setColor(fg, bg) {}
    function clear() {}
    function getTextWidthInPixels(t, font) { return _dc.getTextWidthInPixels(t, font); }
    function drawText(x, y, font, t, just) { lines[t] = true; }
}

(:debug)
class ChartsDc extends TextDc {
    var text = [];
    var colours = {};
    var bars = [];
    var segments = [];
    var circles = [];
    var rects = [];
    var outlines = 0;
    var _colour;

    function initialize() { TextDc.initialize(); }
    function setColor(fg, bg) { _colour = fg; }
    function setPenWidth(w) {}
    function fillRectangle(x, y, w, h) { rects.add([x, y, w, h, _colour]); }
    function drawRectangle(x, y, w, h) { outlines++; }
    function drawCircle(x, y, r) {}
    function drawArc(x, y, r, direction, from, to) {}
    function fillRoundedRectangle(x, y, w, h, r) { bars.add([x, y, w, _colour]); }
    function drawLine(x, y, tx, ty) { segments.add([x, y, tx, ty, _colour]); }
    function fillCircle(x, y, r) { circles.add([x, y, _colour]); }
    function drawText(x, y, font, t, just) {
        text.add([x, t, _colour]);
        colours[t] = _colour;
    }

    function textAt(x, t, colour) {
        for (var i = 0; i < text.size(); i++) {
            var row = text[i];
            if (row[0] == x && row[1].equals(t) && row[2] == colour) { return true; }
        }
        return false;
    }
}

// The UTC second at `h`:`m` local on day `d`.
(:debug)
function local(d, h, m) {
    var probe = Clock.start(d, 0) + 43200;
    return Clock.start(d, Clock.offset(probe)) + h * 3600 + m * 60;
}

(:test)
function connectDatesRoundTrip(logger as Test.Logger) as Boolean {
    var d = Calendar.parse("2026-12-10");
    Test.assert(Clock.iso(d).equals("2026-12-10"));
    Test.assert(Calendar.parse("2024-02-29") + 1 == Calendar.parse("2024-03-01"));
    Test.assert(Calendar.parse("1970-01-01") == 0 && Calendar.parse("2000-03-01") == 11017);
    Test.assert(Calendar.parse("12/10/2026") == null && Calendar.parse(null) == null && Calendar.parse("2026-13-01") == null);
    for (var k = 0; k < 800; k += 37) { Test.assert(Calendar.parse(Clock.iso(d - k)) == d - k); }
    return true;
}

(:test)
function savedActivityStartsAreUnixTimeEvenWhenGarminCountsFromItsEpoch(logger as Test.Logger) as Boolean {
    var now = T0;
    Test.assert(Source.unixStart(now - 3600 - Source.FIT_EPOCH, now) == now - 3600);
    Test.assert(Source.unixStart(now - 3600, now) == now - 3600);
    Test.assert(Source.unixStart(now - 13 * 86400, now) == now - 13 * 86400);
    return true;
}

// Half-hour runs every two hours, starting 20 days ago.
(:debug)
function oldHistory(now, count) {
    var out = [];
    for (var i = 0; i < count; i++) { out.add(new FakeActivity(Activity.SPORT_RUNNING, now - 20 * 86400 + i * 7200, 1800)); }
    return out;
}

(:debug)
function isNewestFirst(list) {
    for (var i = 1; i < list.size(); i++) { if (list[i - 1][1] < list[i][1]) { return false; } }
    return true;
}

(:test)
function appSourceKeepsTheNewestActivitiesInAnyOrder(logger as Test.Logger) as Boolean {
    fresh();
    var recent = [T0 - 3600, T0 - 7200, T0 - 10800];
    Source.activityFeed = new Lang.Method(Feed, :activityHistory);
    var oldestFirst = oldHistory(T0, 37);
    for (var i = 2; i >= 0; i--) { oldestFirst.add(new FakeActivity(Activity.SPORT_RUNNING, recent[i], 1800)); }
    var newestFirst = [];
    var shuffled = [];
    for (var i = 0; i < 40; i++) {
        newestFirst.add(oldestFirst[39 - i]);
        shuffled.add(oldestFirst[(i * 13) % 40]);
    }
    for (var i = 0; i < 3; i++) {
        Feed.history = [oldestFirst, newestFirst, shuffled][i];
        var list = Source.activities(T0);
        Test.assert(list.size() == 16 && isNewestFirst(list));
        Test.assert(list[0][1] == recent[0] && list[1][1] == recent[1] && list[2][1] == recent[2]);
        Test.assert(list[3][1] == T0 - 17 * 86400 && list[15][1] == T0 - 18 * 86400);
    }
    Source.activityFeed = null;
    Feed.history = [];
    return true;
}

(:test)
function appSourceResumesTheSameActivityWalkAcrossSlices(logger as Test.Logger) as Boolean {
    fresh();
    Source.activityFeed = new Lang.Method(Feed, :activityHistory);
    var history = oldHistory(T0, 70);
    Feed.history = [];
    for (var i = 0; i < history.size(); i++) { Feed.history.add(history[(i * 17) % 70]); }
    var full = Source.activities(T0);
    var cursor = [null, [], 0, 0, 0, null];
    var partial = Source.activitySlice(T0, cursor, 9);
    // Opening the iterator is not itself a scan.
    Test.assert(partial == false && cursor[2] == 0);
    var steps = 0;
    while (partial == false && steps < 9) {
        partial = Source.activitySlice(T0, cursor, 9);
        steps++;
    }
    Test.assert(steps == 8 && partial instanceof Array && partial.size() == full.size());
    for (var i = 0; i < full.size(); i++) {
        for (var j = 0; j < full[i].size(); j++) { Test.assertEqual(full[i][j], partial[i][j]); }
    }
    Source.activityFeed = null;
    Feed.history = [];
    return true;
}

(:test)
function appSourceEvictsTheFirstOfTwoTiedOldestActivities(logger as Test.Logger) as Boolean {
    fresh();
    Source.activityFeed = new Lang.Method(Feed, :activityHistory);
    Log.off = false;
    Log.capture = [];
    // A and B share the oldest start; fourteen newer ones fill the list; C is newer than all of them.
    var s0 = T0 - 20 * 86400;
    Feed.history = [new FakeActivity(Activity.SPORT_CYCLING, s0, 1100), new FakeActivity(Activity.SPORT_WALKING, s0, 2200)];
    for (var i = 1; i <= 14; i++) { Feed.history.add(new FakeActivity(Activity.SPORT_RUNNING, s0 + i * 3600, 1800)); }
    Feed.history.add(new FakeActivity(Activity.SPORT_SWIMMING, s0 + 15 * 3600, 3300));
    var list = Source.activities(T0);
    // The first of the tied pair (A) goes; B stays as the oldest row.
    Test.assert(list.size() == 16 && isNewestFirst(list));
    Test.assert(list[0][0] == Activity.SPORT_SWIMMING && list[0][2] == 3300);
    Test.assert(list[15][0] == Activity.SPORT_WALKING && list[15][1] == s0 && list[15][2] == 2200);
    Test.assert(Log.capture.size() == 1 && Log.capture[0].find("oldest=" + s0 + "," + Activity.SPORT_WALKING + ",2200 ") != null);
    Log.off = true;
    Log.capture = null;
    Source.activityFeed = null;
    Feed.history = [];
    return true;
}

(:test)
function appSourceKeepsTheSlotOrderForTiedNewestActivities(logger as Test.Logger) as Boolean {
    fresh();
    Source.activityFeed = new Lang.Method(Feed, :activityHistory);
    Log.off = false;
    Log.capture = [];
    // The oldest activity fills the first slot and B, the newest, the second; C is added with B's start
    // and takes the oldest one's slot, so it comes before B.
    var s0 = T0 - 20 * 86400;
    var top = s0 + 20 * 3600;
    Feed.history = [new FakeActivity(Activity.SPORT_CYCLING, s0, 1100), new FakeActivity(Activity.SPORT_WALKING, top, 2200)];
    for (var i = 1; i <= 14; i++) { Feed.history.add(new FakeActivity(Activity.SPORT_RUNNING, s0 + i * 3600, 1800)); }
    Feed.history.add(new FakeActivity(Activity.SPORT_SWIMMING, top, 3300));
    var list = Source.activities(T0);
    Test.assert(list.size() == 16 && isNewestFirst(list));
    Test.assert(list[0][0] == Activity.SPORT_SWIMMING && list[0][1] == top && list[0][2] == 3300);
    Test.assert(list[1][0] == Activity.SPORT_WALKING && list[1][1] == top && list[1][2] == 2200);
    Test.assert(list[15][1] == s0 + 3600);
    Test.assert(Log.capture.size() == 1 && Log.capture[0].find("newest=" + top + "," + Activity.SPORT_SWIMMING + ",3300 ") != null);
    Log.off = true;
    Log.capture = null;
    Source.activityFeed = null;
    Feed.history = [];
    return true;
}

(:test)
function appSourceSkipsIncompleteRowsAndAllowsEmptyHistory(logger as Test.Logger) as Boolean {
    fresh();
    Source.activityFeed = new Lang.Method(Feed, :activityHistory);
    // Fewer than the buffer holds, rows without a start, a duration or a sport.
    Feed.history = [new FakeActivity(Activity.SPORT_RUNNING, T0 - 100, 600), new FakeActivity(null, T0 - 50, 600),
        new FakeActivity(Activity.SPORT_RUNNING, null, 600), new FakeActivity(Activity.SPORT_RUNNING, T0 - 20, null),
        new FakeActivity(Activity.SPORT_CYCLING, T0 - 200, 900)];
    var list = Source.activities(T0);
    Test.assert(list.size() == 2 && list[0][1] == T0 - 100 && list[1][1] == T0 - 200 && list[1][0] == Activity.SPORT_CYCLING && list[1][2] == 900);
    Feed.history = [];
    Test.assert(Source.activities(T0).size() == 0);
    Source.activityFeed = null;
    return true;
}

(:test)
function appSourceLimitsTheWalkAndLogsTheCap(logger as Test.Logger) as Boolean {
    fresh();
    Source.activityFeed = new Lang.Method(Feed, :activityHistory);
    Log.off = false;
    Log.capture = [];
    var long = [];
    for (var i = 0; i < 420; i++) { long.add(new FakeActivity(Activity.SPORT_RUNNING, T0 - 3000 + i, 600)); }
    Feed.history = long;
    var list = Source.activities(T0);
    Test.assert(list[0][1] == T0 - 2601);
    Test.assert(Log.capture.size() == 1 && Log.capture[0].find(" cap=400") != null);
    Log.off = true;
    Log.capture = null;
    Source.activityFeed = null;
    Feed.history = [];
    return true;
}

(:test)
function appSavedWorkoutsCountFromTheEndOfOldestFirstHistory(logger as Test.Logger) as Boolean {
    fresh();
    Source.feed = new Lang.Method(Feed, :steady);
    Source.activityFeed = new Lang.Method(Feed, :activityHistory);
    var ws = Clock.weekStart(Clock.day(T0, TZ));
    var d = ws + 3;
    var now = Clock.start(d, TZ) + 20 * 3600;
    var strength = now - 9 * 3600;
    Collect.receipt(Activity.SPORT_TRAINING, Activity.SUB_SPORT_STRENGTH_TRAINING, strength + 1900);
    // Oldest first, as the watch lists them: the 3 recent ones are last.
    Feed.history = oldHistory(now, 37);
    Feed.history.add(new FakeActivity(Activity.SPORT_TRAINING, strength, 1800));
    Feed.history.add(new FakeActivity(Activity.SPORT_RUNNING, now - 2 * 3600, 1800));
    Feed.history.add(new FakeActivity(Activity.SPORT_RUNNING, now - 3600, 1800));
    Test.assert(Goals.progress(Goals.STRENGTH, ws)[0] == 0);
    Collect.ingest(Source.activities(now), now, TZ);
    Collect.ingest(Source.activities(now), now, TZ);
    var saved = Store.day(d);
    Test.assert(saved != null);
    var rows = saved["as"];
    Test.assert(rows.size() == 3);
    Test.assert(rows[0][2] == Act.CARDIO && rows[1][2] == Act.CARDIO && rows[2][2] == Act.STRENGTH);
    Test.assert(Goals.progress(Goals.STRENGTH, ws)[0] == 1);
    var sd = Store.day(d)["sd"];
    Test.assert(sd == 30 && Store.day(d)["am"] == 90);
    // Reading the same history again counts nothing twice.
    Collect.ingest(Source.activities(now), now, TZ);
    Test.assert(Store.day(d)["as"].size() == 3 && Store.day(d)["sd"] == sd);
    Source.feed = null;
    Source.activityFeed = null;
    Feed.history = [];
    return true;
}

(:test)
function appSourceLogsWhatItWalkedOncePerHourAndWhenItFails(logger as Test.Logger) as Boolean {
    fresh();
    Source.activityFeed = new Lang.Method(Feed, :activityHistory);
    Feed.history = oldHistory(T0, 39);
    Feed.history.add(new FakeActivity(Activity.SPORT_RUNNING, T0 - 3600, 1800));
    Log.off = false;
    Log.capture = [];
    Source.activities(T0);
    var lines = Log.capture;
    Test.assert(lines.size() == 1);
    Test.assert(lines[0].find("ACTSRC rows=40 kept=16 newest=" + (T0 - 3600) + "," + Activity.SPORT_RUNNING + ",1800 oldest=") == 0);
    Test.assert(lines[0].find("nulls=0 order=oldest-first") != null);
    // A changed summary waits an hour; an unchanged one doesn't repeat.
    Feed.history = oldHistory(T0, 10);
    Source.activities(T0 + 3599);
    Test.assert(Log.capture.size() == 1);
    Source.activities(T0 + 3600);
    Test.assert(Log.capture.size() == 2 && Log.capture[1].find("ACTSRC rows=10 kept=10") == 0);
    Source.activities(T0 + 7200);
    Test.assert(Log.capture.size() == 2);
    // No FIT files: a null iterator is unavailable, said so, and doesn't throw.
    Source.activityFeed = new Lang.Method(Feed, :noHistory);
    Test.assert(Source.activities(T0 + 7200) == null);
    Test.assert(Log.capture.size() == 3 && Log.capture[2].equals("ACTSRC iterator=null"));
    Source.activityFeed = new Lang.Method(Feed, :brokenHistory);
    Test.assert(Source.activities(T0 + 10800) == null);
    Test.assert(Log.capture.size() == 4 && Log.capture[3].equals("ACTSRC error=exception"));
    Log.off = true;
    Log.capture = null;
    Source.activityFeed = null;
    Feed.history = [];
    return true;
}

(:test)
function appSourceCorrectsFitEpochStartsInTheHistory(logger as Test.Logger) as Boolean {
    fresh();
    Source.activityFeed = new Lang.Method(Feed, :activityHistory);
    Feed.history = oldHistory(T0, 16);
    Feed.history.add(new FakeActivity(Activity.SPORT_RUNNING, T0 - 7200, 1800));
    Feed.history.add(new FakeActivity(Activity.SPORT_RUNNING, T0 - 3600 - Source.FIT_EPOCH, 1800));
    var list = Source.activities(T0);
    Test.assert(list.size() == 16 && list[0][1] == T0 - 3600 && list[1][1] == T0 - 7200);
    Source.activityFeed = null;
    Feed.history = [];
    return true;
}

(:test)
function appAStrengthSessionVouchedForLaterIsCountedOnce(logger as Test.Logger) as Boolean {
    fresh();
    Source.feed = new Lang.Method(Feed, :steady);
    var ws = Clock.weekStart(Clock.day(T0, TZ));
    var d = ws + 2;
    var start = Clock.start(d, TZ) + 9 * 3600;
    var list = [[Activity.SPORT_TRAINING, start, 2700]];
    var now = start + 3000;
    // The history lists the save before its completion event arrives.
    Collect.ingest(list, now, TZ);
    var p = Goals.progress(Goals.STRENGTH, ws);
    Test.assert(p[0] == 0 && p[2] == 1 && Store.day(d)["as"][0][2] == Act.UNSURE && Store.day(d)["sd"] == null);
    Test.assert(Store.day(d)["as"][0][7] == Act.K_GENERIC);
    Collect.receipt(Activity.SPORT_TRAINING, Activity.SUB_SPORT_STRENGTH_TRAINING, now + 30);
    Store.flush();
    Collect.ingest(list, now + 60, TZ);
    p = Goals.progress(Goals.STRENGTH, ws);
    Test.assert(p[0] == 1 && p[2] == 0 && Store.day(d)["as"][0][2] == Act.STRENGTH && Store.day(d)["as"][0][7] == Act.K_LIFT);
    var dd = Store.day(d);
    Test.assert(dd["sd"] == 45 && dd["lf"] > 3.9 && dd["lf"] < 4.1 && dd["am"] == 45 && dd["as"].size() == 1);
    // Reading it again changes nothing.
    var lf = dd["lf"];
    Collect.ingest(list, now + 120, TZ);
    Test.assert(Store.day(d)["sd"] == 45 && Store.day(d)["lf"] == lf);
    Source.feed = null;
    return true;
}

// What a request's done-callback was told.
(:debug)
class Told {
    var code = null;
    function note(code) as Void { self.code = code; }
}

(:test)
function readsKeepMonthsInOrderReplacedAndBounded(logger as Test.Logger) as Boolean {
    fresh();
    Pages.Reads.put("vo", 5, 44, 7);
    Pages.Reads.put("vo", 7, 42, 7);
    Pages.Reads.put("vo", 6, 43, 7);
    Test.assert(Store.get("vo").size() == 3 && Store.get("vo")[0][0] == 5 && Store.get("vo")[1][0] == 6 && Store.get("vo")[2][0] == 7);
    // A month is kept once, at its newest value.
    Pages.Reads.put("vo", 6, 40, 7);
    Test.assert(Store.get("vo").size() == 3 && Store.get("vo")[1][1] == 40);
    // Past the limit the oldest go.
    for (var m = 8; m <= 14; m++) { Pages.Reads.put("vo", m, 40, 7); }
    var vo = Store.get("vo");
    Test.assert(vo.size() == 7 && vo[0][0] == 8 && vo[6][0] == 14);
    // A month older than the rest slots in at the front, and drops out when full.
    Pages.Reads.put("vo", 1, 50, 7);
    Test.assert(Store.get("vo")[0][0] == 8);
    Test.assert(Pages.Reads.kept("vo", 14) && !Pages.Reads.kept("vo", 1) && !Pages.Reads.kept("fa", 14));
    return true;
}

(:test)
function readsTakeFitnessAgeTenthsAndTheLatestVo2MaxOnly(logger as Test.Logger) as Boolean {
    Test.assert(Pages.Reads.age({"fitnessAge" => 41.4, "chronologicalAge" => 48}) == 414);
    Test.assert(Pages.Reads.age({"fitnessAge" => 40.56}) == 406);
    // Nothing, zero or another shape is not a reading.
    Test.assert(Pages.Reads.age({"chronologicalAge" => 48}) == null && Pages.Reads.age({"fitnessAge" => 0}) == null);
    Test.assert(Pages.Reads.age({"fitnessAge" => null}) == null && Pages.Reads.age(null) == null && Pages.Reads.age([]) == null);
    // The shape the retired phone app read.
    Test.assert(Pages.Reads.maxmet([{"generic" => {"vo2MaxValue" => 52.0}}]) == 52);
    var days = [{"calendarDate" => "2026-12-05", "generic" => {"vo2MaxValue" => 51.0}},
        {"calendarDate" => "2026-12-07", "generic" => {"vo2MaxValue" => 53.0}},
        {"calendarDate" => "2026-12-06", "generic" => {"vo2MaxValue" => 52.0}}];
    Test.assert(Pages.Reads.maxmet(days) == 53);
    // Days without a value, and rows of another shape, are skipped.
    var sparse = [{"calendarDate" => "2026-12-05", "generic" => {"vo2MaxValue" => 51.0}},
        {"calendarDate" => "2026-12-06", "generic" => {"vo2MaxValue" => null}}, {"calendarDate" => "2026-12-07", "generic" => null}, 7];
    Test.assert(Pages.Reads.maxmet(sparse) == 51);
    Test.assert(Pages.Reads.maxmet([]) == null && Pages.Reads.maxmet(null) == null && Pages.Reads.maxmet({"generic" => {"vo2MaxValue" => 52.0}}) == null);
    return true;
}

// The last day of month `m`, or `today` for the month it is in.
(:test)
function appOldMonthlyAgeIsAValueWithoutAnInventedComparison(logger as Test.Logger) as Boolean {
    fresh();
    var d = Calendar.parse("2026-12-08");
    var m = Clock.month(d);
    var now = local(d, 12, 0);
    var c = Plan.ctx(now, Clock.offset(now));
    var server = new PersonalTestReads();
    personalTransport(server);
    connected(now);
    var rows = [null, null, null, [], null];
    rows[0] = new [2];
    rows[0][0] = m - 1;
    rows[0][1] = 42;
    rows[2] = new [2];
    rows[2][0] = m;
    rows[2][1] = 41;
    rows[4] = new [2];
    rows[4][0] = m;
    rows[4][1] = "not a reading";
    Store.put("fa", rows);
    var age = Plan.bigger(c)[:age];
    Test.assert(age != null && age[:v] == 41 && age[:change] == null);
    server.error = [500, null];
    Test.assert(PersonalForegroundReads.weekly(now, null, false, true) && Store.get("fa") instanceof Array);
    Test.assert(Plan.bigger(c)[:age][:v] == 41);
    server.error = null;
    gateAt(now + Pages.Reads.WEEK);
    Test.assert(PersonalForegroundReads.weekly(now + Pages.Reads.WEEK, null, false, true));
    var ageData = Store.get("fa")["days"];
    Test.assert(ageData.size() == 1 && ageData[0][0] == d + 7 && ageData[0][1] == 414);
    age = Plan.bigger(c)[:age];
    Test.assert(age[:v] == 41 && age[:change] == null);
    Store.put("fa", 42);
    Test.assert(Plan.bigger(c)[:age][:v] == null);
    return true;
}

// The Start menu and the one gate for Garmin requests. The gate's clock and the
// app's move together; a request is stamped with the one, admitted by the other.

(:debug)
function gateAt(t) {
    Nav.clock = t;
    Connect.clock = t;
}

// Keeps Garmin's reply pending until the test delivers it.
(:debug)
class Stalled {
    var calls = 0;
    var reply;
    function invoke(url, params, options, callback) { calls++; reply = callback; }
}

(:debug)
class Probe {
    var seen = [];
    function hear(what) as Void { seen.add(what); }
}

(:debug)
function connected(now) {
    Store.put(PersonalAppHost.KeyStorage.ACCEPTED, {"version" => 1, "revision" => 1, "key" => "invented-personal-key"});
    gateAt(now);
}

(:debug)
class PersonalTestReads {
    // The day Garmin dates its Fitness Age; null dates it on the day asked about.
    var ageStamp = null;
    var baseline = null;
    var wake = null;
    var changedDay = null;
    var emptyToday = false;
    var error = null;
    var stamps = null;
    // Garmin's sleep window, [start, end] in UTC seconds, for today's night.
    var window = null;
    // Garmin's all-day heart rate by date ("2026-12-10" => [[ms, bpm], ...]); a date without one has none.
    var heart = {};
    var heartAsked = [];
    var weightCode = null;
    // What the account screen said as each weight request went out.
    var shown = [] as Array;
    // Today's Recovery as each of them went out.
    var recovery = [] as Array;
    var heartFails = null;
    var heartCode = 500;
    var heartBad = null;
    // Whether running VO2 max has answers: none, as a month in which nothing was run.
    var vo2 = false;
    // Garmin answers every day of a sleep request with a night, but those in `noSleep` (ISO dates), which come back
    // as a row holding only the need, or no row at all when the date is the last of the two.
    var everyNight = false;
    var noSleep = [];
    // With `everyNight`: each night has a need and HRV, enough for a Recovery score.
    var scored = false;
    // A sleep row for today's night whose window is :missing or :reversed.
    var badWindow = null;
    // With a window: the night's sleep, in seconds, and its end as Garmin would send it.
    var slept = null;
    var end = null;
    var sleepNeed = null;
    var confirmed = null;
    var nap = null;
    // The code Garmin answers for today's and yesterday's HRV, with no body: 204 for a date with none.
    var hrvCode = null;
    var hrvBefore = null;

    private function nightsIn(url) {
        var a = url.find("startDate=");
        var b = url.find("&endDate=");
        var first = Calendar.parse(url.substring(a + 10, a + 20));
        var last = Calendar.parse(url.substring(b + 9, b + 19));
        var rows = [];
        for (var d = first; d <= last; d++) {
            var date = Clock.iso(d);
            var none = noSleep.indexOf(date);
            if (none == 0) {
                rows.add({"sleepNeed" => {"calendarDate" => date, "baseline" => 440}});
            } else if (none < 0) {
                rows.add({"calendarDate" => date, "sleepTimeSeconds" => 25200, "sleepEndTimestampLocal" => (d.toLong() * 86400 + 24447) * 1000l});
                if (scored) { rows[rows.size() - 1]["sleepNeed"] = {"actual" => 480}; }
            }
        }
        return rows;
    }

    private function hrvIn(url) {
        var a = url.find("/daily/") + 7;
        var rows = [];
        for (var d = Calendar.parse(url.substring(a, a + 10)); d <= Calendar.parse(url.substring(url.length() - 10, null)); d++) {
            rows.add({"calendarDate" => Clock.iso(d), "lastNightAvg" => 40 + d % 9});
        }
        return rows;
    }

    function answer(url, params, options) {
        if (stamps != null) {
            stamps.add(Store.get("gr"));
            gateAt(Nav.now() + 1);
        }
        if (error != null) { return error; }
        if (url.find(PersonalReads.TOKEN) != null) { return [200, "synthetic.watch.token"]; }
        var day = PersonalReads.today(Nav.now());
        var date = url.substring(url.length() - 10, null);
        if (url.find("dailyHeartRate") != null) {
            heartAsked.add(date);
            if (heartFails != null && heartFails.equals(date)) { return [heartCode, null]; }
            if (heartBad != null && heartBad.equals(date)) { return [200, "not heart rate"]; }
            return [200, {"restingHeartRate" => 99, "heartRateValues" => heart[date]}];
        }
        if (url.find("dailySleepSummariesByDate") != null) {
            if (everyNight) { return [200, nightsIn(url)]; }
            if (!Clock.iso(changedDay == null ? day : changedDay).equals(date)) { return [200, []]; }
            if (badWindow != null) {
                var bad = {"calendarDate" => date, "sleepEndTimestampLocal" => (Calendar.parse(date).toLong() * 86400 + 24447) * 1000l};
                if (badWindow == :reversed) {
                    bad["sleepStartTimestampGMT"] = NIGHT * 1000l + 36000000;
                    bad["sleepEndTimestampGMT"] = NIGHT * 1000l;
                }
                return [200, [bad]];
            }
            if (window != null) {
                var row = {"calendarDate" => date, "sleepEndTimestampLocal" => (Calendar.parse(date).toLong() * 86400 + 24447) * 1000l,
                    "sleepStartTimestampGMT" => window[0] * 1000l, "sleepEndTimestampGMT" => window[1] * 1000l};
                if (slept != null) { row["sleepTimeSeconds"] = slept; }
                if (sleepNeed != null) { row["sleepNeed"] = {"actual" => sleepNeed}; }
                if (confirmed != null) { row["sleepWindowConfirmed"] = confirmed; }
                if (nap != null) { row["napTimeSeconds"] = nap; }
                if (end != null) { row["sleepEndTimestampLocal"] = end; }
                return [200, [row]];
            }
            if (baseline != null) { return [200, [{"sleepNeed" => {"calendarDate" => date, "baseline" => baseline}}]]; }
            if (wake != null) { return [200, [{"calendarDate" => date, "sleepEndTimestampLocal" => wake}]]; }
            return [200, []];
        }
        if (url.find("fitnessage") != null) { return [200, [{"lastUpdated" => ageStamp == null ? date : Clock.iso(ageStamp), "fitnessAge" => 41.4}]]; }
        if (url.find("maxmet") != null) { return vo2 ? [200, []] : [404, null]; }
        if (url.find(Weight.PATH) != null) {
            if (PersonalAppHost.actions != null) { shown.add(PersonalAppHost.actions.historyStatus()); }
            var held = Store.day(day);
            recovery.add(held == null ? null : held["rc"]);
            return weightCode == null ? [200, {"dailyWeightSummaries" => []}] : [weightCode, null];
        }
        if (url.find("hrv-service") != null) {
            if (scored) { return [200, {"hrvSummaries" => hrvIn(url)}]; }
            if (hrvCode != null && Clock.iso(day).equals(date)) { return [hrvCode, null]; }
            if (hrvBefore != null && Clock.iso(day - 1).equals(date)) { return [hrvBefore, null]; }
            var rows = emptyToday && Clock.iso(day).equals(date) ? [] : [{"calendarDate" => date, "lastNightAvg" => 46}];
            return [200, {"hrvSummaries" => rows}];
        }
        return [404, null];
    }
}

(:debug)
function personalTransport(server) {
    var net = new FakeNet(new Lang.Method(server, :answer));
    Connect.transport = net;
    return net;
}

(:debug)
function syncDay(ready) {
    fresh();
    connected(local(PersonalReads.today(T0), 7, 0));
    var server = new PersonalTestReads();
    server.emptyToday = !ready;
    personalTransport(server);
    PersonalAppHost.enter();
    Source.feed = new Lang.Method(Feed, :steady);
    return server;
}

(:debug)
function catchUpTicks() {
    var ticks = 0;
    while (Nav.boot != null && ticks < 50) {
        Nav.step();
        ticks++;
    }
    return ticks;
}

(:debug)
module CatchUpFeed {
    const PULSE_SPAN = 10800;
    const WORKOUTS = 6;

    function start(now, i) { return now - 18000 - i * 3600; }

    function pulse(from, now) {
        if (from >= now - PULSE_SPAN - Zones.HOLD) { return samples(from, now, 10, 55); }
        return samples(from, from + 1800, 10, 145);
    }

    function prepare(now) {
        fresh();
        Nav.clock = now;
        Store.put("cs", {"at" => now - PULSE_SPAN});
        Store.putDay(PersonalReads.today(now), {"s" => 4500});
        Source.feed = new Lang.Method(CatchUpFeed, :pulse);
        Source.stepsFeed = 5000;
        Source.activityFeed = new Lang.Method(Feed, :activityHistory);
        Feed.history = oldHistory(now, 37);
        for (var i = 0; i < WORKOUTS; i++) {
            Feed.history.add(new FakeActivity(Activity.SPORT_RUNNING, start(now, i), 1800));
        }
        PersonalAppHost.enter();
    }

    function service(now) {
        // Run the service collector with its own non-caching view of shared storage.
        var cache = Store._days;
        var version = Store.version;
        Store.keep = false;
        Store.flush();
        try { Collect.run(now); } finally {
            Store.keep = true;
            Store._days = cache;
            Store.version = version;
        }
    }

    function check(now, expected) {
        var dd = Store.day(PersonalReads.today(now));
        var rows = dd["as"];
        Test.assertEqual(WORKOUTS, rows.size());
        for (var i = 0; i < WORKOUTS; i++) {
            Test.assertEqual(start(now, i), rows[i][0]);
            Test.assertEqual(30, rows[i][1]);
            Test.assertEqual(Act.CARDIO, rows[i][2]);
            Test.assertEqual(100, rows[i][5]);
            for (var j = 0; j < rows[i].size(); j++) {
                Test.assertEqual(expected["as"][i][j], rows[i][j]);
            }
        }
        Test.assertEqual(WORKOUTS * 30, dd["am"]);
        Test.assertEqual(PULSE_SPAN, dd["c"]);
        Test.assertEqual(5000, dd["s"]);
        var totals = ["t", "aw", "am", "hm"];
        for (var i = 0; i < totals.size(); i++) { Test.assertEqual(expected[totals[i]], dd[totals[i]]); }
        Test.assertEqual(now, Store.get("cs")["at"]);
        Test.assertEqual(now, SnapText.saved()["t"]);
    }

    function clear() {
        Source.feed = null;
        Feed.history = [];
        fresh();
    }
}

(:test)
function appReopenFinishesCatchUpAfterMeasureScanOrIngest(logger as Test.Logger) as Boolean {
    var now = local(PersonalReads.today(T0), 12, 0);
    var day = PersonalReads.today(now);
    try {
        CatchUpFeed.prepare(now);
        Nav.catchUp();
        catchUpTicks();
        var expected = Store.day(day);
        CatchUpFeed.check(now, expected);
        // One pulse slice, a partial history scan, or the first saved workout.
        var cuts = [1, 5, 7];
        for (var c = 0; c < cuts.size(); c++) {
            for (var deliveries = 0; deliveries <= 1; deliveries++) {
                CatchUpFeed.prepare(now);
                Nav.catchUp();
                for (var i = 0; i < cuts[c]; i++) { Nav.step(); }
                var partial = Store.day(day)["as"];
                Test.assert(SnapText.saved() == null && Nav.boot != null);
                Test.assertEqual(c == 0 ? now - 7200 : now, Store.get("cs")["at"]);
                Test.assertEqual(c == 2 ? 1 : 0, partial == null ? 0 : partial.size());
                PersonalAppHost.exit();
                Nav.stop();
                Store.flush();
                if (deliveries == 1) { CatchUpFeed.service(now); }
                PersonalAppHost.enter();
                Nav.catchUp();
                catchUpTicks();
                Test.assert(Nav.boot == null);
                CatchUpFeed.check(now, expected);
                Nav.catchUp();
                catchUpTicks();
                CatchUpFeed.check(now, expected);
            }
        }
        return true;
    } finally { CatchUpFeed.clear(); }
}

(:test)
function appCatchUpPreservesExternalDayAndWorkoutWrites(logger as Test.Logger) as Boolean {
    var now = local(PersonalReads.today(T0), 12, 0);
    var d = PersonalReads.today(now);
    try {
        CatchUpFeed.prepare(now);
        Nav.catchUp();
        catchUpTicks();
        var expected = Store.day(d);
        CatchUpFeed.prepare(now);
        Nav.catchUp();
        for (var i = 0; i < 6; i++) { Nav.step(); }
        var shown = Nav.context()[:dd];
        Test.assert(shown["hv"] == null && shown["as"] == null);
        // First a separate VM's night update with no notification before ingest.
        Store.save(Store.dayKey(d), {"c" => shown["c"], "t" => shown["t"], "s" => 5000,
            "hv" => 45, "sl" => 420, "nd" => 462, "nb" => 450, "rh" => 52});
        Nav.step();
        var saved = Store.get(Store.dayKey(d));
        Test.assert(saved["hv"] == 45 && saved["sl"] == 420 && saved["as"].size() == 1);
        shown = Nav.context()[:dd];
        // Then the service ingests two more workouts across the timer gap.
        var external = {};
        var keys = shown.keys();
        for (var i = 0; i < keys.size(); i++) { external[keys[i]] = shown[keys[i]]; }
        external["as"] = shown["as"].slice(0, null);
        Store.save(Store.dayKey(d), external);
        CatchUpFeed.service(now);
        Test.assertEqual(1, shown["as"].size());
        Test.assertEqual(3, Store.get(Store.dayKey(d))["as"].size());
        Nav.step(); // skips two, tallies one
        Test.assertEqual(4, Store.get(Store.dayKey(d))["as"].size());
        var version = Store.version;
        var app = new RaringApp();
        app.onStorageChanged();
        Test.assert(Store.version > version && Store._days == null);
        Test.assertEqual(4, Nav.context()[:dd]["as"].size());
        catchUpTicks();
        CatchUpFeed.check(now, expected);
        saved = Store.day(d);
        Test.assert(saved["hv"] == 45 && saved["sl"] == 420 && saved["rh"] == 52 && saved["sdb"] != null);
        return true;
    } finally { CatchUpFeed.clear(); }
}

(:debug)
module RolloverFeed {
    var midnight;
    var day;

    function prepare(span, workouts) {
        fresh();
        day = PersonalReads.today(T0);
        midnight = local(day + 1, 0, 0);
        var before = midnight - 1;
        Nav.clock = before;
        Store.put("cs", {"at" => before - span});
        Store.putDay(day, {"hv" => 44, "sl" => 330, "nb" => 450, "s" => 5500});
        Store.putDay(day + 1, {"hv" => 46, "sl" => 420, "nb" => 450});
        Source.feed = new Lang.Method(RolloverFeed, :pulse);
        Source.stepsFeed = 5600;
        Source.activityFeed = new Lang.Method(Feed, workouts ? :activityHistory : :noHistory);
        Feed.history = [new FakeActivity(Activity.SPORT_RUNNING, before - 1801, 1800)];
        PersonalAppHost.enter();
        Nav.catchUp();
    }

    function nextDay() {
        Nav.clock = midnight + 120;
        Source.stepsFeed = 600;
    }

    function close() {
        PersonalAppHost.exit();
        Nav.stop();
        Store.flush();
    }

    function pulse(from, now) {
        if (now >= midnight) {
            // This is the next horizon's first input, not just a check after publication.
            Test.assertEqual(60.0, Store.get(Store.dayKey(day))["sdb"]);
        }
        return samples(from, now, 10, 120);
    }

    function check(span, oldSteps, workouts) {
        var old = Store.get(Store.dayKey(day));
        var today = Store.get(Store.dayKey(day + 1));
        Test.assert(old["ns"] != null && today["ns"] != null);
        Test.assertEqual(60.0, old["sdb"]);
        Test.assertEqual(51.0, today["sdb"]);
        Test.assertEqual(span + 1, old["c"]);
        Test.assertEqual(oldSteps, old["s"]);
        Test.assertEqual(120, today["c"]);
        Test.assertEqual(600, today["s"]);
        if (workouts) {
            Test.assertEqual(1, old["as"].size());
            Test.assertEqual(midnight - 1802, old["as"][0][0]);
            Test.assertEqual(30, old["am"]);
        }
        Test.assertEqual(midnight + 120, Store.get("cs")["at"]);
        Test.assert(Store.get(Collect.OWED_NIGHT) == null);
        Test.assertEqual(day + 1, SnapText.saved()["d"]);
        Test.assertEqual(midnight + 120, SnapText.saved()["t"]);
    }
}

(:test)
function appCatchUpSettlesYesterdayWhenMidnightPrecedesRecords(logger as Test.Logger) as Boolean {
    try {
        RolloverFeed.prepare(60, false);
        Nav.step(); // yesterday's pulse reaches the horizon
        Nav.step(); // the activity source is unavailable
        Test.assert(Store.day(RolloverFeed.day)["sdb"] == null);
        RolloverFeed.nextDay();
        Nav.step(); // yesterday's records, not today's measurement or publication
        Test.assertEqual(60.0, Store.day(RolloverFeed.day)["sdb"]);
        Test.assertEqual(RolloverFeed.midnight - 1, Store.get("cs")["at"]);
        Test.assert(SnapText.saved() == null && Nav.boot != null);
        catchUpTicks();
        RolloverFeed.check(60, 5600, false);
        return true;
    } finally { CatchUpFeed.clear(); }
}

(:test)
function appCatchUpCarriesSettlementAcrossRolloverAndServiceDelivery(logger as Test.Logger) as Boolean {
    try {
        // Pulse complete, iterator opened, scan finished, ingest finished,
        // records saved, and publication finished but opening was not run yet.
        for (var cut = 1; cut <= 6; cut++) {
            for (var mode = 0; mode < 6; mode++) {
                RolloverFeed.prepare(60, true);
                for (var i = 0; i < cut; i++) { Nav.step(); }
                var day = RolloverFeed.day;
                var shown = Store.day(day);
                Test.assert(shown["sdb"] == (cut < 5 ? null : 60.0));
                Test.assert(Store.get(Collect.OWED_NIGHT) == (cut < 5 ? day : null));
                var snap = SnapText.saved();
                Test.assert(cut < 6 ? snap == null : snap["d"] == day);
                var reopen = (mode & 1) != 0;
                var service = (mode & 2) != 0;
                if (service || mode >= 4) {
                    // Storage returns separate dictionaries in the two VMs.
                    var external = {};
                    var keys = shown.keys();
                    for (var i = 0; i < keys.size(); i++) { external[keys[i]] = shown[keys[i]]; }
                    Store.save(Store.dayKey(day), external);
                }
                if (mode >= 4) {
                    CatchUpFeed.service(Nav.clock);
                    Test.assertEqual(60.0, Store.get(Store.dayKey(day))["sdb"]);
                    Test.assert(Store.get(Collect.OWED_NIGHT) == null);
                }
                if (reopen) { RolloverFeed.close(); }
                RolloverFeed.nextDay();
                if (service) {
                    CatchUpFeed.service(Nav.clock);
                    RolloverFeed.check(60, 5600, true);
                    if (!reopen && cut == 4) {
                        // The service consumed the old horizon. The stale records
                        // callback must not settle (or otherwise write) it again.
                        var version = Store.version;
                        Nav.step();
                        Test.assertEqual(version, Store.version);
                    }
                }
                if (reopen) {
                    PersonalAppHost.enter();
                    Nav.catchUp();
                }
                catchUpTicks();
                Test.assert(Nav.boot == null);
                RolloverFeed.check(60, 5600, true);
            }
        }
        // Even the first partial pulse slice leaves a recoverable night.
        RolloverFeed.prepare(7200, true);
        Nav.step();
        Test.assertEqual(RolloverFeed.midnight - 3601, Store.get("cs")["at"]);
        RolloverFeed.close();
        RolloverFeed.nextDay();
        PersonalAppHost.enter();
        Nav.catchUp();
        catchUpTicks();
        RolloverFeed.check(7200, 5500, true);

        // Model storage after the day write but before its journal was cleared.
        RolloverFeed.prepare(60, true);
        for (var i = 0; i < 5; i++) { Nav.step(); }
        Store.save(Collect.OWED_NIGHT, RolloverFeed.day);
        RolloverFeed.close();
        RolloverFeed.nextDay();
        PersonalAppHost.enter();
        Nav.catchUp();
        catchUpTicks();
        RolloverFeed.check(60, 5600, true);
        return true;
    } finally { CatchUpFeed.clear(); }
}

(:test)
function appCatchUpMeasuresAndSettlesTheNewDayBeforePublishing(logger as Test.Logger) as Boolean {
    fresh();
    var day = PersonalReads.today(T0);
    var midnight = local(day + 1, 0, 0);
    Nav.clock = midnight - 1;
    Store.put("cs", {"at" => Nav.clock});
    Source.feed = new Lang.Method(Feed, :steady);
    Source.stepsFeed = 600;
    Source.activityFeed = new Lang.Method(Feed, :noHistory);
    Store.putDay(day + 1, {"hv" => 46, "sl" => 420, "nb" => 450});
    try {
        Nav.catchUp();
        Nav.step(); // measure the old day
        Nav.step(); // no workouts
        Nav.step(); // settle the old day
        Test.assert(Store.day(day)["ns"] != null);
        Nav.clock = midnight + 120;
        Nav.step(); // publication would have crossed midnight
        Test.assert(SnapText.saved() == null && Nav.boot != null);
        Test.assertEqual(midnight - 1, Store.get("cs")["at"]);
        catchUpTicks();
        var now = Nav.clock;
        var dd = Store.day(day + 1);
        Test.assertEqual(120, dd["c"]);
        Test.assertEqual(600, dd["s"]);
        Test.assert(dd["ns"] != null && dd["sdb"] != null);
        Test.assertEqual(now, Store.get("cs")["at"]);
        Test.assertEqual(now, SnapText.saved()["t"]);
        Test.assertEqual(day + 1, SnapText.saved()["d"]);
        return true;
    } finally { CatchUpFeed.clear(); }
}

(:test)
function appCatchUpDoesNotRewindANewerServicePublication(logger as Test.Logger) as Boolean {
    var now = local(PersonalReads.today(T0), 12, 0);
    try {
        CatchUpFeed.prepare(now);
        Source.activityFeed = new Lang.Method(Feed, :noHistory);
        Nav.catchUp();
        for (var i = 0; i < 5; i++) { Nav.step(); }
        Test.assert(SnapText.saved() == null);
        Nav.clock += 300;
        Source.stepsFeed = 5500;
        CatchUpFeed.service(Nav.clock);
        Nav.step();
        Test.assertEqual(Nav.clock, SnapText.saved()["t"]);
        catchUpTicks();
        Test.assert(Nav.boot == null);
        Test.assertEqual(Nav.clock, SnapText.saved()["t"]);
        Test.assertEqual(Nav.clock, Store.get("cs")["at"]);
        var d = Store.day(PersonalReads.today(now));
        Test.assertEqual(11100, d["c"]);
        Test.assertEqual(5500, d["s"]);
        return true;
    } finally { CatchUpFeed.clear(); }
}

(:test)
function appFailedCatchUpDoesNotPublishOrStartGarminReads(logger as Test.Logger) as Boolean {
    var now = local(PersonalReads.today(T0), 12, 0);
    try {
        CatchUpFeed.prepare(now);
        connected(now);
        var net = new Stalled();
        Connect.transport = net;
        Source.activityFeed = new Lang.Method(Feed, :brokenHistory);
        Test.assertEqual(:syncing, Menu.sync(now, null));
        catchUpTicks();
        Test.assert(Nav.boot == null && Nav.after == null && !Menu.syncing);
        Test.assert(Store.get("gh") == null && SnapText.saved() == null && net.calls == 0);
        Test.assertEqual("Couldn't sync", Menu.line(now));
        Source.activityFeed = new Lang.Method(Feed, :activityHistory);
        Nav.catchUp();
        catchUpTicks();
        CatchUpFeed.check(now, Store.day(PersonalReads.today(now)));
        return true;
    } finally { CatchUpFeed.clear(); }
}

(:test)
function menuHasSyncSickAndGarminInThatOrder(logger as Test.Logger) as Boolean {
    fresh();
    var m = Menu.build(T0);
    var account = m.findItemById(:garmin);
    Test.assert(m.findItemById(:remind) == 3 && m.findItemById(:wind) < 0 && account == 4);
    Test.assert(m.getItem(0).getId() == :sync && m.getItem(1).getId() == :morning && m.getItem(2).getId() == :sick);
    Test.assertEqual("Sync now", m.getItem(0).getLabel());
    Test.assertEqual("This morning", m.getItem(1).getLabel());
    Test.assertEqual("I'm sick", m.getItem(2).getLabel());
    Test.assertEqual("Garmin account", m.getItem(account).getLabel());
    Test.assert(m.getItem(0).getSubLabel().equals("Connect Garmin") && m.getItem(account).getSubLabel().equals("Not connected"));
    connected(T0);
    m = Menu.build(T0);
    Test.assert(m.getItem(0).getSubLabel().equals("Ask Garmin now") && m.getItem(account).getSubLabel().equals("Connected"));
    Test.assert(!m.getItem(2).isEnabled());
    Store.put("sk", 1);
    Test.assert(Menu.build(T0).getItem(2).isEnabled());
    Store.put(PersonalReads.STOPPED, 1);
    m = Menu.build(T0);
    Test.assert(m.getItem(0).getSubLabel().equals("Sync stopped") && m.getItem(account).getSubLabel().equals("Sync stopped"));
    return true;
}

(:test)
function stressComplicationOpensDuringCatchUpWithoutAKey(logger as Test.Logger) as Boolean {
    fresh();
    try {
        var app = new RaringApp();
        var launch = {:launchedFromComplication => 3};
        var d = Calendar.civil(2027, 1, 18);
        gateAt(local(d, 19, 0));
        app.onStart(launch);
        Test.assert(app.getInitialView()[0] instanceof Pages.ReviewView);
        Goals.confirm(d, Goals.settings());
        Store.putDay(d - 1, {"rc" => 70});
        Store.putDay(d, {"hv" => 45, "c" => 30000, "t" => 20.0});

        app.onStart(launch);
        var page = app.getInitialView()[0] as PageView;
        page.onShow();
        Test.assertEqual(:stress, page.id);
        Test.assert(Nav.boot != null && Store.get(PersonalAppHost.KeyStorage.ACCEPTED) == null);
        var session = new StressScreenSession();
        session.reading = 47;
        page.stressSession = session;
        Test.assert(wrote(page, "47") && wrote(page, "Low range now"));
        Test.assert(page.side == 0 && page.selectSide(1));
        Test.assert(page.back() && page.id == :stress && page.side == 0);

        app.onStart({:resume => true, :launchedFromComplication => 3});
        page.onShow();
        Test.assertEqual(:stress, page.id);
        Test.assertEqual(0, page.side);
        Test.assert(page.back() && page.id == :dashboard && !page.back());

        // Face holds: Recovery, Exertion (what added up) and Sleep (Tonight).
        var want = [[:sleep, 0], [:dashboard, 1], [:sleep, 4]];
        for (var i = 0; i < 3; i++) {
            app.onStart({:launchedFromComplication => i});
            var held = app.getInitialView()[0] as PageView;
            Test.assertEqual(want[i][0], held.id);
            Test.assertEqual(want[i][1], held.side);
        }
        Test.assertEqual(:dashboard, (app.getInitialView()[0] as PageView).id);
    } finally { fresh(); }
    return true;
}

(:test)
function appFreshInstallShowsConnectGarminAndAsksNothing(logger as Test.Logger) as Boolean {
    fresh();
    gateAt(T0);
    var net = new Stalled();
    Connect.transport = net;
    Test.assertEqual("Open for today", SnapText.glance(SnapText.get(), T0)[:words][1]);
    var snap = Snap.refresh(T0, false);
    var glance = SnapText.glance(SnapText.get(), T0);
    Test.assert(glance[:words] instanceof Array && glance[:rec] == null && glance[:e] == null);
    Test.assert(Snap.recoveryValue(snap).find("1|" + T0 + "|—|—|") == 0);
    Test.assert(Snap.exertionValue(snap).find("|R:—|") != null);
    PersonalAppHost.enter();
    // An empty store opens the initial goals, not the dashboard; keeping them leads to the dashboard.
    Test.assert(Store.get("rv") == null && Store.get(PersonalAppHost.KeyStorage.ACCEPTED) == null);
    Test.assert(Nav.first()[0] instanceof Pages.ReviewView);
    Goals.confirm(Nav.context()[:d], Goals.settings());
    Snap.refresh(Nav.now(), false);
    var page = Nav.first()[0];
    Test.assert(page instanceof PageView && page.id == :dashboard);
    Source.feed = new Lang.Method(Feed, :steady);
    Nav.catchUp();
    catchUpTicks();
    Source.feed = null;
    Test.assert(SnapText.glance(SnapText.get(), T0)[:rec] == null);
    Test.assertEqual("Connect Garmin", Plan.dashboard(Nav.context())[:status]);
    Test.assertEqual("Not connected", Menu.account(T0));
    Test.assert(PersonalReads.record() == null && net.calls == 0 && Store.get("gr") == null && Store.get("gh") == null);
    return true;
}

(:test)
function menuGarminAccountOpensTheKeyFlow(logger as Test.Logger) as Boolean {
    fresh();
    PersonalAppHost.enter();
    var menu = Menu.build(T0);
    var account = Menu.choose(menu.getItem(menu.findItemById(:garmin)));
    WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
    Test.assert(account instanceof PersonalAppHost.KeyView);
    return true;
}

(:test)
function syncNowWithoutAKeyAsksForOne(logger as Test.Logger) as Boolean {
    fresh();
    var net = new Stalled();
    Connect.transport = net;
    Test.assertEqual(:signin, Menu.sync(T0, null));
    Test.assert(net.calls == 0 && Nav.boot == null && !Menu.syncing && Store.get("gh") == null);
    return true;
}

(:test)
function savedBedtimeLeadsFromEarlierBuildsAreKept(logger as Test.Logger) as Boolean {
    var d = Calendar.civil(2026, 12, 16);
    var bed = local(d, 22, 10);
    for (var lead = 30; lead <= 90; lead += 30) {
        fresh();
        var prefs = [lead, 21 * 60];
        Store.put("sleepCue", prefs);
        Store.put("br", 1);
        Goals.confirm(d, Goals.settings());
        seedWind(d, bed);
        Nav.clock = bed - lead * 60;
        var app = new RaringApp();
        var start = app.getInitialView()[0] as PageView;
        Test.assertEqual(:dashboard, start.id);
        var menu = Menu.build(Nav.clock);
        var reminder = menu.getItem(menu.findItemById(:remind));
        Test.assert(reminder.getSubLabel().equals(lead + " min before bed") && menu.findItemById(:wind) >= 0);
        Test.assertEqual(lead, Store.get("sleepCue")[0]);
        Test.assertEqual(21 * 60, Store.get("sleepCue")[1]);
        Test.assertEqual(1, Store.get("br"));
        Test.assert(Store.get("bm") == null);
    }
    return true;
}

(:debug)
function reminderSnap(d, bed) {
    Source.scheduleFeed = [null, local(d + 1, 6, 45)];
    return {"bv" => d, "bt" => bed, "bn" => 500, "bd" => 35, "bw" => local(d + 1, 6, 45),
        "bz" => Clock.offset(bed), "bf" => "schedule", "bc" => "room"};
}

(:debug)
function seedWind(d, bed) {
    var wake = local(d + 1, 6, 45);
    Source.scheduleFeed = [bed + 45 * 60, wake];
    var row = Store.dayOrNew(d);
    var night = sleepNight(d, 420, (wake - bed) / 60, 35);
    PersonalReads.merge(row, night);
    Store.putDay(d, row);
}

(:test)
function manualWindDownRechecksAtTheBoundaryAndStopsWhenHidden(logger as Test.Logger) as Boolean {
    fresh();
    var d = Calendar.civil(2026, 12, 16);
    var bed = local(d, 22, 10);
    Goals.confirm(d, Goals.settings());
    seedWind(d, bed);
    var page = new PageView(:sleep);
    page.pushed = true;
    page.show(:sleep, :tonight);
    try {
        var times = [5401, 5400, 3600, 1, 0];
        for (var i = 0; i < times.size(); i++) {
            var left = times[i];
            Nav.clock = bed - left;
            var p = Pages.WindDown.plan(d, Nav.context());
            if (left > 0 && left <= 5400) { Test.assertEqual(left, p[:tick]); }
            else { Test.assert(p == null); }
        }
        Nav.clock = bed - 3300;
        Test.assert(page.openWind(Nav.context()));
        var dc = new PageDc();
        drawn(page, dc);
        Test.assert(dc.colours.hasKey("Put the phone down") && dc.colours.hasKey("Wake " + Pages.SleepStory.time(local(d + 1, 6, 45))));
        Test.assertEqual(0, dc.bars.size());
        var timer = page.windTimer;
        Test.assert(timer != null && wrote(page, "Put the phone down") && page.windTimer == timer);
        page.onHide();
        Test.assert(page.windTimer == null);
        Nav.clock = bed - 59;
        page.onShow();
        Test.assert(wrote(page, "Put the phone down") && page.windTimer != null && page.windTimer != timer);
        page.windTimer.stop();
        Nav.clock = bed;
        page.windBoundary();
        Test.assert(!wrote(page, "Put the phone down") && page.id == :sleep && page.windTimer == null);
        Test.assert(wrote(page, "Bedtime has passed"));
    } finally {
        page.onHide();
        fresh();
    }
    return true;
}

(:test)
function manualWindDownReturnsToSleepWhenThePlanChanges(logger as Test.Logger) as Boolean {
    fresh();
    var d = Calendar.civil(2026, 12, 16);
    var bed = local(d, 22, 10);
    Goals.confirm(d, Goals.settings());
    seedWind(d, bed);
    Nav.clock = bed - 3300;
    var page = new PageView(:sleep);
    page.pushed = true;
    page.show(:sleep, :tonight);
    try {
        Test.assert(page.openWind(Nav.context()) && wrote(page, "Put the phone down"));
        seedWind(d, bed - 300);
        Test.assert(wrote(page, "Tonight") && !wrote(page, "Put the phone down") && page.windTimer == null);
        Store.putDay(d, {});
        Test.assert(!page.openWind(Nav.context()));
    } finally {
        page.onHide();
        fresh();
    }
    return true;
}

(:test)
function manualWindDownFollowsTheEveningThroughMidnightButNotPastFour(logger as Test.Logger) as Boolean {
    fresh();
    var d = Calendar.civil(2026, 12, 16);
    var midnight = local(d + 1, 0, 0);
    var bed = midnight + 1800;
    seedWind(d, bed);
    Nav.clock = midnight;
    Test.assertEqual(bed, Pages.WindDown.plan(d, Nav.context())[:bed]);
    Nav.clock = local(d + 1, 4, 0);
    Test.assert(Pages.WindDown.plan(d, Nav.context()) == null);
    return true;
}

(:test)
function manualWindDownStaysWhenTheWeekCloses(logger as Test.Logger) as Boolean {
    fresh();
    var d = Calendar.civil(2027, 1, 17);
    var bed = local(d + 1, 0, 30);
    Goals.confirm(d, Goals.settings());
    seedWind(d, bed);
    Nav.clock = local(d, 23, 59);
    var page = new PageView(:sleep);
    try {
        Test.assert(page.openWind(Nav.context()) && wrote(page, "Put the phone down") && page.windTimer != null);
        Nav.clock = local(d + 1, 0, 0);
        Test.assert(Snap.reviewOwed(d + 1) != null && wrote(page, "Put the phone down"));
        Test.assert(new RaringApp().getInitialView()[0] instanceof PageView);
    } finally {
        page.onHide();
        fresh();
    }
    return true;
}

(:test)
function bedtimeReminderDefaultsToSixtyAndKeepsSavedChoices(logger as Test.Logger) as Boolean {
    fresh();
    var menu = Menu.build(T0);
    Test.assert(menu.findItemById(:remind) >= 0);
    Source.scheduleFeed = [T0 + 3600, T0 + Clock.DAY];
    // Saved [bedtimeReminder, sleepCue, br], then the lead and Garmin cue minute in force.
    var cases = [
        [null, null, null, 60, -1], [null, null, 1, 60, -1], [null, null, 0, 0, -1],
        [null, [0, -1], null, 0, -1], [null, [0, 1275], 1, 0, 1275], [null, [30, -1], 0, 30, -1],
        [null, [60, 1275], 1, 60, 1275], [null, [90, -1], null, 90, -1],
        [[0, 1275], [90, -1], 1, 0, 1275], [[30, -1], null, 0, 30, -1], [[60, -1], [0, -1], 0, 60, -1],
        [[90, 1275], null, null, 90, 1275]];
    for (var i = 0; i < cases.size(); i++) {
        var row = cases[i];
        var keys = [Remind.SETTINGS, "sleepCue", "br"];
        for (var k = 0; k < 3; k++) {
            if (row[k] == null) { Store.drop(keys[k]); }
            else { Store.put(keys[k], row[k]); }
        }
        var prefs = Remind.settings();
        Test.assert(prefs[0] == row[3] && prefs[1] == row[4] && (Remind.settings()[0] != 0) == (row[3] != 0));
        Test.assertEqual(row[3] == 0 ? "Off" : row[3] + " min before bed", Menu.cueLabel());
    }
    Source.scheduleFeed = [null, null];
    Test.assertEqual("No sleep schedule", Menu.cueLabel());
    Source.scheduleFeed = [null, T0 + Clock.DAY];
    Test.assertEqual("No sleep schedule", Menu.cueLabel());
    return true;
}

(:debug)
class NotificationError extends Lang.Exception {
    function initialize() { Exception.initialize(); }
}

(:debug)
class ReminderSink {
    var calls = [];
    var sent = [];
    var broken = false;
    function showNotification(title, subtitle, options) as Void {
        calls.add([title, subtitle, options[:body], options]);
        if (broken) { throw new NotificationError(); }
    }
    function heard(now, bed, title, options, used) as Void { sent.add([now, bed, title, options[:body], used]); }
}

(:debug)
function reminderSink() {
    var sink = new ReminderSink();
    Remind.notifier = sink;
    Remind.probe = new Lang.Method(sink, :heard);
    return sink;
}

(:debug)
function seedCue(d, bed) {
    var wake = local(d + 1, 6, 45);
    Source.scheduleFeed = [bed + 45 * 60, wake];
    var row = Store.dayOrNew(d);
    var night = sleepNight(d, 420, (wake - bed) / 60, 35);
    PersonalReads.merge(row, night);
    Store.putDay(d, row);
    return wake;
}

(:test)
function reminderSendsOnlyInTheFiveMinuteWindowIncludingBothEdges(logger as Test.Logger) as Boolean {
    var d = Calendar.parse("2026-12-13");
    var bed = local(d, 22, 10);
    var cases = [-1, 0, 240, 300, 301];
    var choices = [null, 30, 60, 90];
    for (var c = 0; c < choices.size(); c++) {
        var lead = choices[c] == null ? 60 : choices[c];
        for (var i = 0; i < cases.size(); i++) {
            fresh();
            var sink = reminderSink();
            if (choices[c] != null) { Store.put(Remind.SETTINGS, [lead, -1]); }
            var wake = seedCue(d, bed);
            var drift = cases[i];
            var now = bed - lead * 60 + drift;
            Remind.check(now);
            var want = drift >= 0 && drift <= 300 ? 1 : 0;
            Test.assertEqual(want, sink.calls.size());
            Test.assertEqual(want, sink.sent.size());
            if (sink.sent.size() == 1) {
                Test.assertEqual(now, sink.sent[0][0]);
                Test.assertEqual(bed, sink.sent[0][1]);
                var h24 = System.getDeviceSettings().is24Hour;
                Test.assertEqual("Bed by " + SnapText.clockTime(bed, h24) + "\nEarlier bedtime\nWake at " + SnapText.clockTime(wake, h24), sink.calls[0][0]);
                Test.assertEqual("Raring", sink.calls[0][1]);
                Test.assertEqual("Make room tonight.\nScheduled wake.", sink.calls[0][2]);
                var options = sink.calls[0][3];
                Test.assertEqual(4, options[:data].size());
                Test.assertEqual("bedtime", options[:data][0]);
                Test.assertEqual(d, options[:data][1]);
                Test.assertEqual(bed, options[:data][2]);
                Test.assertEqual(wake, options[:data][3]);
                Test.assert(sink.sent[0][4] > 0);
            }
        }
    }
    return true;
}

(:debug)
function sentReminder(d, bed) {
    var sink = reminderSink();
    Store.put(Remind.SETTINGS, [60, -1]);
    seedCue(d, bed);
    var now = bed - 3600;
    Remind.check(now);
    Nav.clock = bed - 3300;
    return {:launchedFromNotification => sink.calls[0][3][:data]};
}

(:test)
function serviceDoesNotRetainLaunchState(logger as Test.Logger) as Boolean {
    fresh();
    var app = new RaringApp();
    var notice = [Remind.MARKER, 1, T0 + 3600, T0 + 8 * 3600];
    app.onStart({:resume => true, :launchedFromNotification => notice, :unrelated => [1, 2, 3]});
    app.getServiceDelegate();
    Test.assert(RaringApp.launchState == null);

    app.onStart({:launchedFromComplication => 1, :unrelated => [1, 2, 3]});
    Test.assert(Nav.takeRoute()[0] == :dashboard && RaringApp.launchState == null);
    app.onStart({:launchedFromComplication => 3, :unrelated => [1, 2, 3]});
    Test.assert(Nav.takeRoute()[0] == :stress && Nav.takeRoute() == null);
    app.onStart({:launchedFromNotification => notice, :unrelated => [1, 2, 3]});
    Nav.readReminder();
    Test.assert(RaringApp.launchState == null && Nav._pendingReminder == notice);
    fresh();
    return true;
}

(:test)
function reminderChoiceAndAttemptSurviveNativeStorage(logger as Test.Logger) as Boolean {
    fresh();
    var fake = Store.fake;
    var d = Calendar.parse("2026-12-16");
    var keys = [Remind.SETTINGS, "sleepPlan", "bm", "br", "sc", "sk", Store.dayKey(d), "idx", Store.USUAL];
    var previous = new [keys.size()];
    Store.fake = null;
    for (var i = 0; i < keys.size(); i++) { previous[i] = Store.get(keys[i]); }
    try {
        for (var i = 0; i < keys.size(); i++) { Store.drop(keys[i]); }
        var bed = local(d, 22, 10);
        var now = bed - 3600;
        var sink = reminderSink();
        Store.put("br", 0);
        seedCue(d, bed);
        Remind.check(now);
        Test.assertEqual(0, sink.calls.size());
        Store.put(Remind.SETTINGS, [60, 21 * 60]);
        Remind.check(now);
        Test.assertEqual(0, sink.calls.size());
        Store.put(Remind.SETTINGS, [60, 20 * 60]);
        Remind.check(now);
        Test.assertEqual(1, sink.calls.size());
        Test.assertEqual(d, Storage.getValue("bm")[0]);
        Store.flush();
        now += 120;
        Remind.notifier = sink;
        Remind.check(now);
        Test.assertEqual(1, sink.calls.size());
        Test.assertEqual(60, Remind.settings()[0]);
    } finally {
        for (var i = 0; i < keys.size(); i++) {
            if (previous[i] == null) { Store.drop(keys[i]); }
            else { Store.put(keys[i], previous[i]); }
        }
        Store.fake = fake;
        fresh();
    }
    return true;
}

(:test)
function openingTheSentReminderStartsAtSleepInsteadOfEvening(logger as Test.Logger) as Boolean {
    fresh();
    var d = Calendar.parse("2026-12-16");
    var bed = local(d, 22, 10);
    Goals.confirm(d, Goals.settings());
    Store.putDay(d, {"c" => 30000, "t" => 150.0, "as" => []});
    var launch = sentReminder(d, bed);
    var app = new RaringApp();
    app.onStart(launch);
    var opened = app.getInitialView() as Array;
    var page = opened[0] as PageView;
    var input = opened[1] as Pages.PageDelegate;
    try {
        Test.assertEqual(:sleep, page.id);
        page.onShow();
        var dc = new PageDc();
        drawn(page, dc);
        Test.assert(dc.colours.hasKey("Put the phone down") && dc.colours.hasKey("Wake " + Pages.SleepStory.time(local(d + 1, 6, 45))));
        Test.assertEqual(0, dc.bars.size());
        Test.assertEqual(2 + Pages.Topics.ORDER.size(), dc.circles.size());
        Test.assertEqual(Draw.ink, dc.circles[2 + Pages.Topics.ORDER.indexOf(:sleep)][2]);
        Test.assert(Store.day(d)["eu"] == null && Nav.boot != null);
        Test.assertEqual(:dashboard, (app.getInitialView()[0] as PageView).id);
        input.onNextPage();
        Test.assertEqual(:week, page.id);
        Test.assert(page.windTimer == null);
        app.onStart(launch);
        page.onShow();
        Test.assertEqual(:week, page.id);
        input.onPreviousPage();
        Test.assertEqual(:sleep, page.id);
        Test.assert(wrote(page, "Recovery") && !wrote(page, "Put the phone down"));
        app.onStart(null); // Garmin Dismiss does not launch; a later launcher open has no notification data.
        var normal = app.getInitialView()[0] as PageView;
        normal.onShow();
        Test.assertEqual(:dashboard, normal.id);
    } finally {
        page.onHide();
        fresh();
    }
    return true;
}

(:test)
function aReminderCanResumeAnExistingPageButCannotReopenOnReshow(logger as Test.Logger) as Boolean {
    fresh();
    var d = Calendar.parse("2026-12-16");
    var bed = local(d, 22, 10);
    Goals.confirm(d, Goals.settings());
    var launch = sentReminder(d, bed);
    var app = new RaringApp();
    var page = app.getInitialView()[0] as PageView;
    try {
        page.onShow();
        page.turn(-1);
        Test.assertEqual(:bigger, page.id);
        page.onHide();
        app.onStart(launch);
        page.onShow();
        Test.assertEqual(:sleep, page.id);
        Test.assert(wrote(page, "Put the phone down") && page.windTimer != null);
        Test.assert(page.back() && page.id == :dashboard && page.windTimer == null);
        page.onHide();
        page.onShow();
        Test.assertEqual(:dashboard, page.id);
    } finally {
        page.onHide();
        fresh();
    }
    return true;
}

(:test)
function notificationOpenRejectsUnrelatedMalformedOldOrInvalidPlans(logger as Test.Logger) as Boolean {
    fresh();
    var d = Calendar.parse("2026-12-16");
    var bed = local(d, 22, 10);
    Goals.confirm(d, Goals.settings());
    var launch = sentReminder(d, bed);
    var app = new RaringApp();
    var invalid = [null, {:data => launch[:launchedFromNotification]}, {:launchedFromNotification => "bedtime"},
        {:launchedFromNotification => ["bedtime"]}, {:launchedFromNotification => ["bedtime", d.toString()]},
        {:launchedFromNotification => ["bedtime", d, bed]}, {:launchedFromNotification => ["other", d]},
        {:launchedFromNotification => ["bedtime", d - 1]}];
    for (var i = 0; i < invalid.size(); i++) {
        app.onStart(invalid[i]);
        Test.assertEqual(:dashboard, (app.getInitialView()[0] as PageView).id);
    }
    Source.scheduleFeed = [null, null];
    app.onStart(launch);
    var page = app.getInitialView()[0] as PageView;
    Test.assert(page.id == :sleep && !wrote(page, "Put the phone down"));
    return true;
}

(:test)
function keepingTheFirstWeekRevalidatesTheReminderAgainstTheRefreshedPlan(logger as Test.Logger) as Boolean {
    var d = Calendar.civil(2027, 1, 18);
    var bed = local(d, 22, 10);
    for (var i = 0; i < 4; i++) {
        fresh();
        var app = new RaringApp();
        app.onStart(sentReminder(d, bed));
        var initial = app.getInitialView()[0];
        Test.assert(initial instanceof Pages.ReviewView && !initial.results);
        if (i == 1) { Nav.clock = bed + 1; }
        if (i == 2) { Store.putDay(d, {}); }
        if (i == 3) { seedCue(d, bed + 300); }
        Goals.confirm(d, Goals.settings());
        var page = Nav.entry(Nav.context())[0] as PageView;
        Test.assertEqual(:sleep, page.id);
        Test.assert(wrote(page, "Put the phone down") == (i == 0));
        Test.assert(Snap.reviewOwed(d) == null);
    }
    return true;
}

(:test)
function reminderSendsOnceForTheEveningEvenWhenBedtimeChangesAcrossMidnight(logger as Test.Logger) as Boolean {
    fresh();
    var d = Calendar.parse("2026-12-13");
    var bed = local(d + 1, 0, 30);
    var sink = reminderSink();
    Store.put(Remind.SETTINGS, [60, -1]);
    seedCue(d, bed);
    var now = bed - 3600;
    Remind.check(now);
    Test.assertEqual(d, Store.get("bm")[0]);
    Remind.check(bed - 3300);
    Remind.check(bed - 1800);
    // A later bedtime gives the same evening a second window on the next calendar day.
    var later = local(d + 1, 1, 5);
    seedCue(d, later);
    Remind.check(later - 3600);
    Test.assertEqual(1, sink.calls.size());
    bed = local(d + 1, 22, 10);
    seedCue(d + 1, bed);
    Remind.check(bed - 3600);
    Test.assertEqual(2, sink.calls.size());
    Test.assertEqual(d + 1, Store.get("bm")[0]);
    return true;
}

(:test)
function reminderNeedsBothAnEnabledSwitchAndABedtime(logger as Test.Logger) as Boolean {
    fresh();
    var d = Calendar.parse("2026-12-13");
    var bed = local(d, 22, 10);
    var sink = reminderSink();
    var now = bed - 3600;
    Store.put(Remind.SETTINGS, [60, -1]);
    Remind.check(now);
    seedCue(d, bed);
    Store.put(Remind.SETTINGS, [0, -1]);
    Remind.check(now);
    Store.put(Remind.SETTINGS, [60, 21 * 60]);
    Remind.check(now);
    Store.put(Remind.SETTINGS, [60, -1]);
    var night = Store.dayOrNew(d);
    night["we"] += 3600;
    Store.putDay(d, night);
    Remind.check(now);
    Test.assertEqual(0, sink.calls.size());
    Test.assert(Store.get("bm") == null);
    seedCue(d, bed);
    Remind.check(now);
    Test.assertEqual(1, sink.calls.size());
    Test.assert(Remind.overlaps(23 * 3600 + 52 * 60, 10, 0));
    Test.assert(!Remind.overlaps(23 * 3600 + 40 * 60, 11, 0));
    return true;
}

(:test)
function reminderWordsKeepTheBedtimeReasonAndWakeInBothClockFormats(logger as Test.Logger) as Boolean {
    var d = Calendar.parse("2026-12-13");
    var bed = local(d, 23, 10);
    var wake = local(d + 1, 7, 30);
    var tz = Clock.offset(bed);
    Test.assertEqual("Bed by 23:10\nIn your window\nWake at 7:30", Remind.words(bed, wake, true, tz, true));
    Test.assertEqual("Bed by 11:10 PM\nIn your window\nWake at 7:30 AM", Remind.words(bed, wake, true, tz, false));
    Test.assertEqual("Bed by 11:10 PM\nEarlier bedtime\nWake at 7:30 AM", Remind.words(bed, wake, false, tz, false));
    return true;
}

(:test)
function throwingNotifierConsumesTheOpportunityWithoutClaimingDelivery(logger as Test.Logger) as Boolean {
    fresh();
    var d = Calendar.parse("2026-12-13");
    var bed = local(d, 22, 10);
    var sink = reminderSink();
    sink.broken = true;
    seedCue(d, bed);
    Store.put(Remind.SETTINGS, [60, -1]);
    Remind.check(bed - 3360);
    Test.assertEqual(1, sink.calls.size());
    Test.assertEqual(0, sink.sent.size());
    Test.assertEqual(d, Store.get("bm")[0]);
    sink.broken = false;
    var now = bed - 3300;
    Remind.check(now);
    Test.assertEqual(1, sink.calls.size());
    return true;
}

(:test)
function menuSickSwitchSetsSkMarksTodayAndRefreshesTheSummary(logger as Test.Logger) as Boolean {
    fresh();
    Nav.clock = T0;
    var d = Clock.day(T0, Clock.offset(T0));
    var probe = new Probe();
    Menu.probe = new Lang.Method(probe, :hear);
    var menu = Menu.build(T0);
    var item = menu.getItem(menu.findItemById(:sick));
    item.setEnabled(true);
    Menu.choose(item);
    Test.assert(Store.get("sk") == 1 && Store.day(d)["sk"] == 1 && SnapText.get()["sk"] == true);
    // Off: the switch is gone but today was a sick day, and the summary follows.
    item.setEnabled(false);
    Menu.choose(item);
    Test.assert(Store.get("sk") == null && Store.day(d)["sk"] == 1 && SnapText.get()["sk"] == false);
    Test.assert(probe.seen.size() == 2 && probe.seen[0] == :sick && probe.seen[1] == :sick);
    return true;
}

(:test)
function syncNowCatchesUpOnePassATickThenAsksForTheLastTwoNights(logger as Test.Logger) as Boolean {
    var server = syncDay(true);
    var net = Connect.transport;
    var now = Nav.clock;
    var d = Clock.day(now, Clock.offset(now));
    var told = new Told();
    Test.assert(Menu.sync(now, new Lang.Method(told, :note)) == :syncing);
    Test.assert(Menu.syncing && Store.get("gh") == now && Nav.boot != null && net.calls.size() == 0);
    Test.assert(Menu.line(now).equals("Syncing…"));
    // Nothing is asked until the pass that reaches now; each tick is one pass.
    var ticks = 0;
    while (Nav.boot != null && ticks < 50) {
        Test.assert(net.calls.size() == 0);
        Nav.step();
        ticks++;
    }
    Test.assert(ticks > 1 && ticks < 50);
    Test.assert(net.calls.size() == 6 && net.count(PersonalReads.TOKEN) == 1);
    Test.assert(net.count(Weight.PATH + Clock.iso(d - 14) + "/" + Clock.iso(d) + "?includeAll=false") == 1);
    Test.assert(net.count("startDate=" + Clock.iso(d - 1) + "&endDate=" + Clock.iso(d - 1)) == 1);
    Test.assert(net.count("startDate=" + Clock.iso(d) + "&endDate=" + Clock.iso(d)) == 1);
    Test.assert(told.code == 200 && !Menu.syncing && Store.get("gh") == null);
    Test.assert(Store.day(d)["hv"] != null && Store.get("gz")[0] == d && Store.get("gz")[1] == 7 * 3600);
    Test.assert(Menu.line(now).equals("Not in 07:00"));
    Source.feed = null;
    return true;
}

(:test)
function syncNowWaitsForTheOpeningCatchUpAndCountsAsAnAttempt(logger as Test.Logger) as Boolean {
    var server = syncDay(false);
    var now = Nav.clock;
    var d = Clock.day(now, Clock.offset(now));
    Store.put("ga", now - 7200);
    // The opening catch-up is running when Sync now is pressed.
    Nav.catchUp();
    var timer = Nav.boot;
    Test.assert(timer != null && Nav.after == null);
    Test.assert(Menu.sync(now, null) == :syncing && Nav.boot == timer && Nav.after != null);
    catchUpTicks();
    Test.assert(Connect.transport.calls.size() == 6);
    Test.assert(Store.get("ga") == now && !PersonalForegroundReads.due(now, true));
    Test.assert(!Connect.hasNight(Store.day(d)) && Store.day(d - 1)["hv"] != null);
    Test.assert(Store.get("gz")[0] == d);
    Source.feed = null;
    return true;
}

(:test)
function syncNowAsksEvenWhenTheNightIsAlreadyInAndKeepsRecovery(logger as Test.Logger) as Boolean {
    syncDay(true);
    var now = Nav.now();
    var d = PersonalReads.today(now);
    Store.putDay(d, {"hv" => 46, "rc" => 72});
    Test.assertEqual(:syncing, Menu.sync(now, null));
    catchUpTicks();
    Test.assertEqual(6, Connect.transport.calls.size());
    Test.assertEqual(72, Store.day(d)["rc"]);
    Source.feed = null;
    return true;
}

(:test)
function syncNowAsksAtMostOnceAMinute(logger as Test.Logger) as Boolean {
    var server = syncDay(true);
    var now = Nav.clock;
    server.stamps = [];
    Test.assert(Menu.sync(now, null) == :syncing);
    // Still running: a second press changes nothing, and the line says it is running.
    Test.assert(Menu.sync(now + 5, null) == :syncing);
    Test.assert(Menu.line(now + 5).equals("Syncing…"));
    catchUpTicks();
    Test.assert(Connect.transport.calls.size() == 6);
    now += 5;
    Test.assertEqual(now, Store.get("gr"));
    for (var i = 0; i < 6; i++) { Test.assertEqual(now - 5 + i, server.stamps[i]); }
    server.stamps = null;
    // Within a minute of the last request it queues, says so, and runs when the gate opens.
    gateAt(now + 59);
    Test.assert(Menu.line(now + 59).equals("Not in 07:00"));
    Test.assert(Menu.sync(now + 59, null) == :syncing && Menu.line(now + 59).equals("Sync queued"));
    Test.assert(Connect.transport.calls.size() == 6);
    gateAt(now + 60);
    PersonalForegroundReads.expire();
    catchUpTicks();
    // On the token kept from the first: four night reads and the weight, no second token.
    Test.assert(Connect.transport.calls.size() == 11 && Connect.transport.count(PersonalReads.TOKEN) == 1);
    Source.feed = null;
    return true;
}

(:test)
function syncNowKeepsAFailureForTheDayAndAnySuccessClearsIt(logger as Test.Logger) as Boolean {
    var server = syncDay(true);
    var now = Nav.clock;
    var d = Clock.day(now, Clock.offset(now));
    var cases = [[Communications.BLE_CONNECTION_UNAVAILABLE, "Waiting for phone"], [500, "Couldn't sync"],
        [Communications.BLE_REQUEST_TOO_LARGE, "Couldn't sync"],
        [Communications.NETWORK_RESPONSE_TOO_LARGE, "Couldn't sync"], [Communications.INVALID_HTTP_BODY_IN_NETWORK_RESPONSE, "Couldn't sync"],
        [Communications.UNSUPPORTED_CONTENT_TYPE_IN_RESPONSE, "Couldn't sync"], [Communications.NETWORK_REQUEST_TIMED_OUT, "Couldn't sync"]];
    for (var i = 0; i < cases.size(); i++) {
        var t = now + 100 * (i + 1);
        gateAt(t);
        server.error = [cases[i][0], null];
        var told = new Told();
        Test.assert(Menu.sync(t, new Lang.Method(told, :note)) == :syncing);
        catchUpTicks();
        Test.assert(told.code == cases[i][0] && Store.get("gh") == null);
        // The line survives closing the app: it is stored, for the day.
        Test.assert(Store.get("gw")[1] == d && Menu.line(t + 61).equals(cases[i][1]));
        Test.assert(Menu.line(t + 61 + 86400).equals("Ask Garmin now"));
    }
    // A reply that works says so and the failure is gone.
    server.error = null;
    gateAt(now + 1000);
    Test.assert(Menu.sync(now + 1000, null) == :syncing);
    catchUpTicks();
    Test.assert(Store.get("gw") == null && Menu.line(now + 1061).equals("Not in 07:16"));
    Source.feed = null;
    return true;
}

(:test)
function syncNowSaysAskGarminNowUntilAnAnswerFromToday(logger as Test.Logger) as Boolean {
    fresh();
    connected(T0);
    var d = Clock.day(T0, Clock.offset(T0));
    Test.assert(Menu.line(T0).equals("Ask Garmin now"));
    Store.put("gz", [d - 1, 7 * 3600]);
    Test.assert(Menu.line(T0).equals("Ask Garmin now"));
    Store.put("gz", [d, 7 * 3600 + 12 * 60]);
    Test.assert(Menu.line(T0).equals("Not in 07:12"));
    return true;
}

(:test)
function stillInBedSleepArrivesBeforeHrvAndRecoveryWaits(logger as Test.Logger) as Boolean {
    var server = syncDay(true);
    var net = Connect.transport;
    var now = Nav.clock;
    var d = PersonalReads.today(now);
    for (var i = 1; i <= 14; i++) { Store.putDay(d - i, {"be" => 7 * 3600, "hv" => 46, "sl" => 420, "nd" => 480}); }
    Store.put("ga", now - PersonalReads.MORNING_GAP);
    server.window = [now - 28860, now - 60];
    server.slept = 25290;
    server.sleepNeed = 480;
    server.hrvCode = 204;
    Source.stepsFeed = 0;
    Test.assert(PersonalForegroundReads.due(now, false));
    Test.assert(PersonalReads.morning(now, null, false, true));
    Test.assert(net.count("SleepSummariesByDate") == 2 && net.count("hrv-service") == 1);
    var dd = Store.day(d);
    Test.assert(dd["sl"] == 422 && dd["hv"] == null && dd["rc"] == null && Store.get("personalMorning") == null);
    var ctx = Plan.ctx(now, Clock.offset(now));
    var plan = Plan.dashboard(ctx);
    Test.assert(plan[:head].equals("HRV due") && plan[:note].equals("7 h 02 asleep"));
    Test.assert(Plan.nightChecked(Plan.ctx(now, Clock.offset(now))).equals("Not in at 7:00"));
    Test.assert(!PersonalForegroundReads.due(now + PersonalReads.MORNING_GAP - 1, false));
    gateAt(now + 900);
    server.hrvCode = null;
    Test.assert(PersonalReads.morning(now + 900, null, false, true));
    dd = Store.day(d);
    Test.assert(dd["hv"] == 46 && dd["rc"] instanceof Number && Store.get("personalMorning") == d);
    Test.assert(!PersonalForegroundReads.due(now + 1200, false) && !PersonalForegroundReads.due(now + 1200, true));
    Source.stepsFeed = null;
    Source.feed = null;
    return true;
}

(:test)
function anEarlyOpenCanReadHrvWithoutSleepOrAWalk(logger as Test.Logger) as Boolean {
    var server = syncDay(true);
    var d = PersonalReads.today(Nav.now());
    var now = local(d, 2, 30);
    gateAt(now);
    Source.stepsFeed = 0;
    server.window = [NIGHT, NIGHT + 28800];
    server.slept = 25290;
    server.confirmed = false;
    Test.assert(PersonalForegroundReads.due(now, true));
    Test.assert(openedRead(now));
    var dd = Store.day(d);
    Test.assert(dd["hv"] == 46 && dd["sl"] == null && dd["rc"] == null);
    Test.assert(SnapText.get()["w"] == true && SnapText.get()["r"] == null);
    Test.assert(!PersonalForegroundReads.due(now + PersonalReads.OPEN_GAP - 1, true) && PersonalForegroundReads.due(now + PersonalReads.OPEN_GAP, true));
    Source.stepsFeed = null;
    Source.feed = null;
    return true;
}

(:test)
function napDoesNotReplaceTheMainSleepAndReturnToSleepReconciles(logger as Test.Logger) as Boolean {
    var server = syncDay(true);
    var t = Nav.now();
    var d = PersonalReads.today(t);
    for (var i = 1; i <= 14; i++) { Store.putDay(d - i, {"hv" => 46, "sl" => 450, "nd" => 480}); }
    var start = t - 28860;
    var firstEnd = t - 60;
    server.window = [start, firstEnd];
    server.slept = 21600;
    server.sleepNeed = 480;
    server.confirmed = true;
    Test.assert(openedRead(t));
    var dd = Store.day(d);
    var firstScore = dd["rc"];
    Test.assert(firstScore instanceof Number && dd["sl"] == 360 && dd["we"] == firstEnd);
    dd["rh"] = 51;
    Store.putDay(d, dd);

    // A nap-only reply has none of the main night's measurements.
    gateAt(t + 3600);
    server.window = [t + 1800, t + 3600];
    server.slept = 0;
    server.nap = 3600;
    Test.assert(PersonalForegroundReads.sync(t + 3600, null, false, true));
    dd = Store.day(d);
    Test.assert(dd["sl"] == 360 && dd["we"] == firstEnd && dd["rh"] == 51 && dd["rc"] == firstScore);

    // Garmin later extends the confirmed main sleep; the old window's RHR is retired.
    gateAt(t + 10800);
    server.window = [start, firstEnd + 3600];
    server.slept = 27000;
    Test.assert(PersonalForegroundReads.due(t + 10800, false));
    Test.assert(PersonalReads.morning(t + 10800, null, false, true));
    dd = Store.day(d);
    Test.assert(dd["sl"] == 450 && dd["we"] == firstEnd + 3600 && dd["rh"] == null && dd["rc"] > firstScore);
    Test.assert(!PersonalForegroundReads.due(t + 21600, false) && PersonalForegroundReads.due(t + 21600, true));
    Source.feed = null;
    return true;
}

(:test)
function aYesterdayWithoutHrvIsNoDataAndTodaysNightStillCompletesTheMorning(logger as Test.Logger) as Boolean {
    var server = syncDay(true);
    var net = Connect.transport;
    var now = Nav.clock;
    var d = PersonalReads.today(now);
    Store.putDay(d - 1, {"sl" => 400});
    server.window = [NIGHT, NIGHT + 28800];
    server.slept = 25290;
    server.hrvBefore = 204;
    server.sleepNeed = 480;
    Test.assert(PersonalForegroundReads.sync(now, null, false, true));
    Test.assert(net.count("hrv-service") == 2 && Store.get("gz")[0] == d && Store.get("personalMorning") == d);
    Test.assert(Store.day(d)["hv"] == 46 && Store.day(d)["sl"] == 422);
    Test.assert(Store.day(d - 1)["hv"] == null && Store.day(d - 1)["sl"] == 400);
    Source.feed = null;
    return true;
}

(:test)
function aNightWhoseEndCantBeReadIsLoggedAndLeavesTheMorningOpen(logger as Test.Logger) as Boolean {
    var server = syncDay(true);
    var now = Nav.clock;
    var d = PersonalReads.today(now);
    server.window = [NIGHT, NIGHT + 28800];
    server.slept = 25290;
    server.end = Clock.iso(d) + "T06:47:27.000";
    Log.off = false;
    Log.capture = [];
    // Sync now reads both nights' HRV too; today's night is still not done.
    Test.assert(PersonalForegroundReads.sync(now, null, false, true));
    var lines = Log.capture;
    Log.capture = null;
    Log.off = true;
    Test.assert(lines.indexOf("SLEEP end unreadable " + Clock.iso(d)) >= 0);
    var row = Store.day(d);
    Test.assert(row["hv"] == 46 && row["sl"] == null && row["be"] == null && row["ws"] == null && row["nb"] == null);
    Test.assert(Store.get("personalMorning") == null);
    Source.feed = null;
    return true;
}

// The members and types of Garmin's live replies for a night, with invented values.
(:debug)
function liveSleepRow(date, d) {
    var need = {"userProfilePk" => 1234567, "calendarDate" => date, "deviceId" => 1234567890,
        "timestampGmt" => date + "T11:09:00", "baseline" => 480, "actual" => 500, "feedback" => "NO_CHANGE_NO_ADJUSTMENTS",
        "trainingFeedback" => "NO_CHANGE", "sleepHistoryAdjustment" => "NO_CHANGE", "hrvAdjustment" => "NO_CHANGE",
        "napAdjustment" => "NO_CHANGE", "displayedForTheDay" => true, "recommendedBedtimeStartMins" => 1320,
        "recommendedBedtimeEndMins" => 1380, "preferredActivityTracker" => true};
    var next = {};
    var keys = need.keys();
    for (var i = 0; i < keys.size(); i++) { next[keys[i]] = need[keys[i]]; }
    next["calendarDate"] = Clock.iso(d + 1);
    next["actual"] = 510;
    var start = (d.toLong() * 86400 - 5 * 3600) * 1000l;
    var end = (d.toLong() * 86400 + 6 * 3600) * 1000l;
    var score = {"qualifierKey" => "FAIR", "optimalStart" => 10.0, "optimalEnd" => 20.0};
    return {"id" => 1766000000000l, "userProfilePK" => 1234567, "calendarDate" => date, "sleepTimeSeconds" => 25200,
        "napTimeSeconds" => 0, "sleepWindowConfirmed" => true, "sleepWindowConfirmationType" => "UNCONFIRMED_AUTO_SLEEP",
        "sleepStartTimestampGMT" => start + 18000000l, "sleepEndTimestampGMT" => end + 18000000l,
        "sleepStartTimestampLocal" => start, "sleepEndTimestampLocal" => end,
        "autoSleepStartTimestampGMT" => null, "autoSleepEndTimestampGMT" => null, "sleepQualityTypePK" => null,
        "sleepResultTypePK" => null, "unmeasurableSleepSeconds" => 0, "deepSleepSeconds" => 5400,
        "lightSleepSeconds" => 13800, "remSleepSeconds" => 6000, "awakeSleepSeconds" => 600, "deviceRemCapable" => true,
        "retro" => false, "sleepFromDevice" => true, "averageRespirationValue" => 14.5, "lowestRespirationValue" => 9.0,
        "highestRespirationValue" => 19.5, "awakeCount" => 2, "avgSleepStress" => 21.5, "ageGroup" => "ADULT",
        "avgHeartRate" => 55.5, "sleepScoreFeedback" => "NEGATIVE_LONG_BUT_NOT_RESTORATIVE",
        "sleepScoreInsight" => "NEGATIVE_HIGHLY_STRESSFUL_DAY", "sleepScorePersonalizedInsight" => "STRESS_NEG_POOR_SLEEP_VERY_STRESSFUL_DAY",
        "sleepScores" => {"totalDuration" => score, "stress" => score, "awakeCount" => score,
            "overall" => {"value" => 64, "qualifierKey" => "FAIR"},
            "remPercentage" => {"value" => 24, "qualifierKey" => "GOOD", "optimalStart" => 21.0, "optimalEnd" => 31.0,
                "idealStartInSeconds" => 5300.0, "idealEndInSeconds" => 7800.0},
            "restlessness" => score, "lightPercentage" => score, "deepPercentage" => score},
        "sleepVersion" => 2, "sleepNeed" => need, "nextSleepNeed" => next,
        "sleepAlignment" => {"userId" => 1234567, "calendarDate" => date, "deviceId" => 1234567890,
            "isPreferredActivityTracker" => true, "sleepNeedBaselineMins" => 480, "optimalSleepWindowStartMins" => -60,
            "optimalSleepWindowEndMins" => 420, "status" => "ALIGNED", "optimalSleepWindowMidpointMins" => 180,
            "lastSleepMidpointMins" => 190}};
}

(:test)
function personalReadsTheLiveShapesOfAMorningBeforeAndAfterTheNight(logger as Test.Logger) as Boolean {
    fresh();
    var d = Calendar.parse("2026-12-22");
    var date = Clock.iso(d);
    var key = Store.dayKey(d);
    var night = PersonalForegroundReads.PersonalRanges.sleepRows([liveSleepRow(date, d)], d, d)[key];
    Test.assert(night["sl"] == 420 && night["ss"] == 64 && night["nd"] == 500 && night["nb"] == 480 && night["nx"] == 510);
    Test.assert(night["be"] == 21600 && night["ab"] == 10 && night["we"] - night["ws"] == 39600);
    Test.assert(night["lt"] == 3 * 3600 + 1 && night["pn"] == 510 && night["pr"] == Bed.packRange(1320, 1380));
    var original = liveSleepRow(date, d);
    var duplicate = {};
    var fields = original.keys();
    for (var i = 0; i < fields.size(); i++) { duplicate[fields[i]] = original[fields[i]]; }
    duplicate["nextSleepNeed"] = {"calendarDate" => original["nextSleepNeed"]["calendarDate"], "actual" => 510,
        "recommendedBedtimeStartMins" => 1320, "recommendedBedtimeEndMins" => 0};
    var paired = PersonalForegroundReads.PersonalRanges.sleepRows([original, duplicate], d, d);
    Test.assert(paired != null);
    paired = paired[key];
    Test.assert(paired["sl"] == 420 && paired["nd"] == 500 && paired["nx"] == 510);
    Test.assert(paired["lt"] == 0 && paired["pn"] == 0 && paired["pr"] == 0);
    var hrv = PersonalForegroundReads.PersonalRanges.hrv({"hrvSummaries" => [{"calendarDate" => date, "weeklyAvg" => 45, "lastNightAvg" => 44,
        "lastNight5MinHigh" => 60, "baseline" => {"lowUpper" => 35, "balancedLow" => 39, "balancedUpper" => 52, "markerValue" => 0.55},
        "status" => "BALANCED", "feedbackPhrase" => "HRV_BALANCED_1", "createTimeStamp" => date + "T11:10:00.000"}],
        "userProfilePk" => 1234567}, d, d);
    Test.assertEqual(44, hrv[key]["hv"]);
    // Before the night: one row of nulls but for the sleep need, which carries the date.
    var empty = liveSleepRow(date, d);
    var keys = empty.keys();
    for (var i = 0; i < keys.size(); i++) {
        if (!keys[i].equals("deviceRemCapable") && !keys[i].equals("retro") && !keys[i].equals("sleepNeed")) { empty[keys[i]] = null; }
    }
    var before = PersonalForegroundReads.PersonalRanges.sleepRows([empty], d, d);
    Test.assert(before[key].size() == 1 && before[key]["nb"] == 480);
    Test.assert(!Connect.hasNight(before[key]) && !Plan.hasHrv(before[key]));
    return true;
}

(:test)
function aMorningReadsAnswerSetsTheLastLineAndClearsAFailure(logger as Test.Logger) as Boolean {
    var server = syncDay(true);
    var now = Nav.clock;
    var d = Clock.day(now, Clock.offset(now));
    Store.put("gw", [1, d]);
    Test.assert(Menu.line(now).equals("Waiting for phone"));
    Test.assert(PersonalReads.morning(now, null, false, true));
    Test.assert(Store.get("gw") == null && Store.get("gz")[0] == d && Menu.line(now + 120).equals("Not in 07:00"));
    Source.feed = null;
    return true;
}

(:test)
function syncNowLineFollowsAnOpenMenu(logger as Test.Logger) as Boolean {
    var server = syncDay(true);
    var now = Nav.clock;
    var probe = new Probe();
    Menu.probe = new Lang.Method(probe, :hear);
    Menu._menu = Menu.build(now);
    var item = Menu._menu.getItem(0);
    Menu.choose(item);
    Test.assert(probe.seen[0] == :sync && item.getSubLabel().equals("Syncing…"));
    catchUpTicks();
    Test.assert(item.getSubLabel().equals("Not in 07:00"));
    // A press inside a minute of that shows as queued.
    gateAt(now + 10);
    Menu.choose(item);
    Test.assert(item.getSubLabel().equals("Sync queued"));
    Source.feed = null;
    return true;
}

(:test)
function rejectedKeyDuringSyncUpdatesBothMenuRows(logger as Test.Logger) as Boolean {
    var server = syncDay(true);
    var now = Nav.clock;
    server.error = [401, null];
    Menu._menu = Menu.build(now);
    var sync = Menu._menu.getItem(Menu._menu.findItemById(:sync));
    var garmin = Menu._menu.getItem(Menu._menu.findItemById(:garmin));
    Menu.choose(sync);
    Test.assert(sync.getSubLabel().equals("Syncing…") && garmin.getSubLabel().equals("Connected"));
    catchUpTicks();
    Test.assert(PersonalReads.stopped());
    Test.assertEqual("Sync stopped", sync.getSubLabel());
    Test.assertEqual("Sync stopped", garmin.getSubLabel());
    Menu.shut();
    Source.feed = null;
    return true;
}

(:test)
function getUnauthorizedDuringSyncDoesNotStopTheKey(logger as Test.Logger) as Boolean {
    syncDay(true);
    var now = Nav.now();
    var net = new Stalled();
    Connect.transport = net;
    Test.assertEqual(:syncing, Menu.sync(now, null));
    catchUpTicks();
    net.reply.invoke(200, "synthetic.watch.token");
    Test.assertEqual(2, net.calls);
    net.reply.invoke(401, null);
    Test.assertEqual("Connected", Menu.account(now));
    Test.assertEqual("Couldn't sync", Menu.line(now));
    Source.feed = null;
    return true;
}

(:test)
function expiredHistoryShowsRetryAndLeavesTheNewHoldAlone(logger as Test.Logger) as Boolean {
    syncDay(true);
    var now = Nav.now();
    var net = new Stalled();
    Connect.transport = net;
    var actions = PersonalAppHost.actions;
    Test.assert(actions.history(now, false));
    Test.assertEqual("Reading your nights", actions.historyStatus()[0]);
    gateAt(now + Connect.HOLD + 1);
    Test.assert(Connect.admit(Nav.now()));
    net.reply.invoke(401, null);
    Test.assertEqual(Nav.now(), Store.get("gh"));
    Test.assert(!PersonalReads.stopped() && actions.historyRetry());
    Test.assertEqual("Couldn't read your nights", actions.historyStatus()[0]);
    Connect.free();
    actions.retryHistory();
    Test.assertEqual(2, net.calls);
    Test.assertEqual("Reading your nights", actions.historyStatus()[0]);
    net.reply.invoke(500, null);
    Test.assert(actions.historyRetry() && Store.get("gh") == null);
    Source.feed = null;
    return true;
}

(:test)
function expiredSyncNowClearsItsLineButNotANewerSync(logger as Test.Logger) as Boolean {
    syncDay(true);
    var now = Nav.now();
    var net = new Stalled();
    Connect.transport = net;
    Menu._menu = Menu.build(now);
    var item = Menu._menu.getItem(0);
    Menu.choose(item);
    catchUpTicks();
    Test.assertEqual("Syncing…", item.getSubLabel());
    gateAt(now + Connect.HOLD + 1);
    net.reply.invoke(200, "synthetic.watch.token");
    Test.assertEqual("Ask Garmin now", item.getSubLabel());
    Test.assertEqual(now, Store.get("gh"));
    Menu.choose(item);
    catchUpTicks();
    Test.assertEqual(2, net.calls);
    var old = net.reply;
    gateAt(Nav.now() + Connect.HOLD + 1);
    Menu.choose(item);
    catchUpTicks();
    Test.assertEqual(3, net.calls);
    old.invoke(401, null);
    Test.assertEqual("Syncing…", item.getSubLabel());
    Test.assertEqual(Nav.now(), Store.get("gh"));
    Test.assert(!PersonalReads.stopped() && Store.get("gw") == null);
    net.reply.invoke(500, null);
    Test.assertEqual("Couldn't sync", item.getSubLabel());
    Test.assert(Store.get("gh") == null);
    Source.feed = null;
    return true;
}

(:test)
function historyCanRetryAfterLeaseExpiresWithoutAReply(logger as Test.Logger) as Boolean {
    syncDay(true);
    var now = Nav.now();
    var net = new Stalled();
    Connect.transport = net;
    var actions = PersonalAppHost.actions;
    Test.assert(actions.history(now, false));
    gateAt(now + Connect.HOLD);
    PersonalForegroundReads.expire();
    Test.assertEqual("Reading your nights", actions.historyStatus()[0]);
    gateAt(Nav.now() + 1);
    Test.assert(Connect.admit(Nav.now()));
    PersonalForegroundReads.expire();
    Test.assert(actions.historyRetry());
    Test.assertEqual(Nav.now(), Store.get("gh"));
    Connect.free();
    actions.retryHistory();
    Test.assertEqual(2, net.calls);
    Test.assertEqual("Reading your nights", actions.historyStatus()[0]);
    net.reply.invoke(500, null);
    Source.feed = null;
    return true;
}

(:test)
function syncNowExpiresWithoutAReplyFromItsLatestRequest(logger as Test.Logger) as Boolean {
    syncDay(true);
    var now = Nav.now();
    var net = new Stalled();
    Connect.transport = net;
    Menu._menu = Menu.build(now);
    var item = Menu._menu.getItem(0);
    Menu.choose(item);
    catchUpTicks();
    gateAt(now + 30);
    net.reply.invoke(200, "synthetic.watch.token");
    Test.assertEqual(2, net.calls);
    gateAt(now + Connect.HOLD + 1);
    PersonalForegroundReads.expire();
    Test.assertEqual("Syncing…", item.getSubLabel());
    gateAt(Nav.now() + 30);
    PersonalForegroundReads.expire();
    Test.assertEqual("Ask Garmin now", item.getSubLabel());
    Test.assertEqual(now, Store.get("gh"));
    Menu.choose(item);
    catchUpTicks();
    Test.assertEqual(3, net.calls);
    net.reply.invoke(500, null);
    Test.assertEqual("Couldn't sync", item.getSubLabel());
    Source.feed = null;
    return true;
}

(:test)
function gateRefusesWhileAJobHoldsItOrWithinAMinuteOfARequest(logger as Test.Logger) as Boolean {
    fresh();
    var t = T0;
    Test.assert(Connect.admit(t));
    // A held gate turns the next job away, until it is dropped.
    Test.assert(!Connect.admit(t + 1));
    Connect.free();
    Test.assert(Connect.admit(t + 1));
    Connect.free();
    // A request begun at t: 59 s later still no, 60 s later yes.
    Store.put("gr", t);
    Test.assert(!Connect.admit(t + 59));
    Test.assert(Connect.admit(t + 60));
    return true;
}

(:test)
function gateTreatsAStaleHoldAsGoneButNotAFreshOne(logger as Test.Logger) as Boolean {
    fresh();
    var t = T0;
    // A job took the gate at t and made its one request at t + 5, then died.
    Test.assert(Connect.admit(t));
    Store.put("gr", t + 5);
    Test.assert(!Connect.admit(t + 5 + 120));
    Test.assert(Connect.admit(t + 5 + 121));
    Connect.free();
    // A hold taken long after the last request is not stale for being long after it.
    Store.put("gr", t);
    Test.assert(Connect.admit(t + 1000));
    Test.assert(!Connect.admit(t + 1030) && !Connect.admit(t + 1000 + 120));
    Test.assert(Connect.admit(t + 1000 + 121));
    return true;
}

(:test)
function gateWaitsThirtyMinutesAfterA429(logger as Test.Logger) as Boolean {
    var server = syncDay(true);
    var now = Nav.clock;
    server.error = [429, null];
    Test.assert(PersonalReads.morning(now, null, false, true));
    Test.assert(Store.get("gb") == now && Store.get("gh") == null);
    Test.assert(Connect.transport.calls.size() == 1);
    Test.assert(!Connect.admit(now + 1799) && !Connect.admit(now + 100));
    Test.assert(Menu.line(now + 100).equals("Garmin asked to wait"));
    gateAt(now + 100);
    Test.assert(Menu.sync(now + 100, null) == :wait);
    Test.assert(Connect.admit(now + 1800));
    Test.assert(Menu.line(now + 1800 + 86400).equals("Ask Garmin now"));
    Source.feed = null;
    return true;
}

(:test)
function gateWaitsThirtyMinutesFromALate429(logger as Test.Logger) as Boolean {
    syncDay(true);
    var now = Nav.now();
    var net = new Stalled();
    Connect.transport = net;
    Test.assert(PersonalReads.morning(now, null, false, true));
    var late = now + Connect.HOLD + 1;
    gateAt(late);
    net.reply.invoke(429, null);
    Test.assertEqual(late, Store.get("gb"));
    Test.assertEqual(now, Store.get("gh"));
    Test.assert(!Connect.admit(late + Connect.BACKOFF - 1));
    Test.assertEqual(1, net.calls);
    Test.assert(Connect.admit(late + Connect.BACKOFF));
    Source.feed = null;
    return true;
}

// ------------------------------------------------------------------ I'm sick

// Days `from` to `to` before `d`, each a full read day of `t` weighted minutes.
(:debug)
function teachDays(d, from, to, t) {
    for (var k = from; k <= to; k++) { Store.putDay(d - k, {"c" => 80000, "t" => t}); }
}

(:test)
function sickBandIsFourEitherSideOfFourUnderTheRestRung(logger as Test.Logger) as Boolean {
    fresh();
    var d = Clock.day(T0, TZ);
    var load = new Lang.Method(Store, :day);
    // Rest days of Exertion 15.86: centre 11.86, band 8-16. No band before three days taught it.
    teachDays(d, 1, 2, 2.0);
    Test.assert(Score.aim(d, null, load, true) == null);
    teachDays(d, 3, 3, 2.0);
    var a = Score.aim(d, null, load, true);
    Test.assert(a[0] == 8 && a[1] == 16 && a[2] == true && a[3] == true);
    // Recovery has no say in it, and the normal aim keeps its width and says it isn't sick.
    Test.assert(Score.aim(d, 5, load, true)[0] == 8 && Score.aim(d, 90, load, true)[1] == 16);
    var normal = Score.aim(d, null, load, false);
    Test.assert(normal[1] - normal[0] == 14 && normal[3] == false);
    return true;
}

(:test)
function sickBandIsBoundedAtZeroWhenTheRestRungIsUnderFour(logger as Test.Logger) as Boolean {
    fresh();
    var d = Clock.day(T0, TZ);
    // Rest days of Exertion 2.63: centre -1.37, so the band is 0-3.
    teachDays(d, 1, 3, 0.2);
    var a = Score.aim(d, null, new Lang.Method(Store, :day), true);
    Test.assert(a[0] == 0 && a[1] == 3 && a[3] == true);
    return true;
}

(:test)
function sickDaysAndTheTwoAfterDontTeachTheLadder(logger as Test.Logger) as Boolean {
    fresh();
    var d = Clock.day(T0, TZ);
    var load = new Lang.Method(Store, :day);
    teachDays(d, 1, 10, 60.0);
    Test.assert(Score.ladder(d, load)[2] == 10);
    // A sick day and the two after it leave out three days, not the day before or the third after.
    var dd = Store.day(d - 5);
    dd["sk"] = 1;
    Store.putDay(d - 5, dd);
    Test.assert(Score.ladder(d, load)[2] == 7);
    // With six days only d-1, d-2 and d-6 teach: exactly enough for an aim.
    fresh();
    teachDays(d, 1, 6, 60.0);
    Store.putDay(d - 5, {"c" => 80000, "t" => 60.0, "sk" => 1});
    Test.assert(Score.ladder(d, load)[2] == 3 && Score.aim(d, null, load, false) != null);
    // The mark counts from outside the sixty days too: a sick day 61 back leaves out the first two.
    fresh();
    Store.putDay(d - 61, {"sk" => 1});
    teachDays(d, 58, 60, 60.0);
    Test.assert(Score.ladder(d, load)[2] == 1);
    return true;
}

(:test)
function sickDaysDontTeachAsFirstWeekEstimatesEither(logger as Test.Logger) as Boolean {
    fresh();
    var d = Clock.day(T0, TZ);
    var load = new Lang.Method(Store, :day);
    for (var k = 1; k <= 7; k++) { Store.putDay(d - k, {"est" => 24.0}); }
    Test.assert(Score.ladder(d, load)[2] == 7);
    Store.putDay(d - 6, {"est" => 24.0, "sk" => 1});
    Test.assert(Score.ladder(d, load)[2] == 4);
    return true;
}

(:test)
function sickToggleReplacesTheKeptAimAtOnceEvenAfterExertionPassedIt(logger as Test.Logger) as Boolean {
    fresh();
    Nav.clock = T0;
    var tz = Clock.offset(T0);
    var d = Clock.day(T0, tz);
    teachDays(d, 1, 5, 60.0);
    // Exertion 99 is past the normal aim, which was kept.
    Store.putDay(d, {"c" => 80000, "t" => 1000.0});
    var normal = Snap.refresh(T0, false);
    Test.assert(normal["e"] == 99 && normal["lo"] < 99 && Store.day(d)["tg"].size() == 4 && Store.day(d)["tg"][3] == false);
    Menu.setSick(true);
    var sick = SnapText.get();
    var band = Score.aim(d, null, new Lang.Method(Store, :day), true);
    Test.assert(sick["lo"] == band[0] && sick["hi"] == band[1] && sick["lo"] != normal["lo"] && sick["sk"] == true);
    Test.assert(Store.day(d)["tg"][3] == true);
    // Both complications carry the usual band, not the Sick flag. The legacy
    // fields keep their positions and Recovery is explicitly absent.
    var value = Snap.exertionValue(sick);
    Test.assert(value.equals("1|" + T0 + "|99|" + band[0] + "|" + band[1] + "|R:—|—|—|—|—|—|—|" + sick["pv"]));
    Test.assertEqual("1|" + T0 + "|—|—|X:99," + band[0] + "," + band[1] + "," +
        (sick["pv"] ? "1" : "0") + "|—", Snap.recoveryValue(sick));
    // Off puts the normal aim back at once.
    Menu.setSick(false);
    Test.assert(SnapText.get()["lo"] == normal["lo"] && SnapText.get()["hi"] == normal["hi"] && SnapText.get()["sk"] == false);
    Nav.clock = null;
    return true;
}

(:test)
function companionExertionValueKeepsZeroAndAbsentAimDistinct(logger as Test.Logger) as Boolean {
    var value = Snap.exertionValue({"t" => T0, "e" => 0, "r" => 0});
    Test.assertEqual("1|1800000000|0|—|—|R:0|—|—|—|—|—|—|—", value);
    return true;
}

(:test)
function aKeptAimStoredBeforeSickExistedIsReadAsNotSick(logger as Test.Logger) as Boolean {
    fresh();
    Nav.clock = T0;
    var d = Clock.day(T0, Clock.offset(T0));
    teachDays(d, 1, 5, 60.0);
    Store.putDay(d, {"c" => 80000, "t" => 150.0, "tg" => [10, 20, false]});
    // Not sick and past its low edge: kept as stored, three elements and all.
    var s = Snap.refresh(T0, false);
    Test.assert(s["lo"] == 10 && s["hi"] == 20 && s["sk"] == false && Store.day(d)["tg"].size() == 3);
    Menu.setSick(true);
    Test.assert(SnapText.get()["lo"] != 10 && Store.day(d)["tg"].size() == 4 && Store.day(d)["tg"][3] == true);
    Nav.clock = null;
    return true;
}

(:test)
function sickDaysAreMarkedAcrossMidnightAndWhenSwitchedOffJustAfterIt(logger as Test.Logger) as Boolean {
    fresh();
    var tz = Clock.offset(T0);
    var d = Clock.day(T0, tz);
    Source.feed = new Lang.Method(Feed, :steady);
    // Switched on in the evening: that day is marked, the next day not yet.
    Nav.clock = Clock.start(d, tz) + 72000;
    Menu.setSick(true);
    Test.assert(Store.day(d)["sk"] == 1 && Store.day(d + 1) == null);
    // The collector marks each day it runs on while the switch is on.
    Collect.run(Clock.start(d + 1, tz) + 600);
    Test.assert(Store.day(d + 1)["sk"] == 1 && Store.day(d)["sk"] == 1);
    // Switched off five minutes into the day after: that day was sick for a while.
    Nav.clock = Clock.start(d + 2, tz) + 300;
    Menu.setSick(false);
    Test.assert(Store.get("sk") == null && Store.day(d + 2)["sk"] == 1);
    // Off, later passes leave days alone.
    Collect.run(Clock.start(d + 3, tz) + 600);
    Test.assert(Store.day(d + 3)["sk"] == null);
    Source.feed = null;
    Nav.clock = null;
    return true;
}

(:test)
function sickTodaySaysTakeItEasyAndTheUsualBandAndPausesTheGoals(logger as Test.Logger) as Boolean {
    fresh();
    var d = Calendar.parse("2027-01-15"); // Friday: the Monday workout fixture is outside the taught days.
    var now = local(d, 8, 0);
    var tz = Clock.offset(now);
    var ws = Clock.weekStart(d);
    teachDays(d, 1, 3, 2.0);
    Goals.save([[1, 2], [1, 150], [1, 20]]);
    Store.putDay(ws, {"as" => [[now, 75, Act.CARDIO, 150, 14, 90]]});
    Store.putDay(d, {"c" => 30000, "t" => 2.5, "rc" => 40});
    Snap.refresh(now, false);
    var t = Plan.dashboard(Plan.ctx(now, tz));
    Test.assert(!t[:sick]);
    Store.put("sk", 1);
    Snap.refresh(now, false);
    t = Plan.dashboard(Plan.ctx(now, tz));
    Test.assert(t[:sick] && t[:state] == null && t[:head].equals("Take it easy") && t[:aim].equals("Usual 8–16"));
    // The Week page says so for every row.
    var w = Plan.week(Plan.ctx(now, tz));
    Test.assert(w[0][:sick] && w[0][:paused] && !w[1][:paused] && w[1][:sick]);
    // No band yet: no range, and exertion not read changes nothing.
    fresh();
    Store.put("sk", 1);
    Store.putDay(d, {"rc" => 40});
    Snap.refresh(now, false);
    t = Plan.dashboard(Plan.ctx(now, tz));
    Test.assert(t[:sick] && t[:aim] == null && t[:head].equals("Take it easy"));
    return true;
}

(:test)
function sickPagesPaintSickPausedGoalsAndGreyBars(logger as Test.Logger) as Boolean {
    fresh();
    var d = Calendar.parse("2027-01-15"); // Friday: the Monday workout fixture is outside the taught days.
    var now = local(d, 8, 0);
    Nav.clock = now;
    teachDays(d, 1, 3, 2.0);
    Store.putDay(d, {"c" => 30000, "t" => 2.5});
    Store.putDay(Clock.weekStart(d), {"as" => [[now, 45, Act.STRENGTH, -1, -1, 80], [now, 75, Act.CARDIO, 75, 10, 90]]});
    Goals.confirm(d, Goals.settings());
    Store.put("sk", 1);
    Snap.refresh(now, false);
    var dash = new PageView(:dashboard);
    Test.assert(wrote(dash, "Usual 8–16") && wrote(dash, "Week ›"));
    var week = new PageView(:week);
    var dc = new PageDc();
    drawn(week, dc);
    Test.assert(wrote(week, "Goals paused"));
    var grey = 0;
    for (var i = 0; i < dc.bars.size(); i++) { if (dc.bars[i][3] == Draw.ink) { grey++; } }
    // Strength's one box, Zone 2's and Zone 4-5's fills are grey, not Exertion's blue.
    Test.assert(grey == 3);
    Store.drop("sk");
    Test.assert(!wrote(new PageView(:week), "Goals paused") && !wrote(new PageView(:dashboard), "Week ›"));
    Nav.clock = null;
    return true;
}

(:test)
function sickGlanceSaysSickWhereTheDistanceWas(logger as Test.Logger) as Boolean {
    var d = Clock.day(T0, Clock.offset(T0));
    var s = {"d" => d, "e" => 18, "lo" => 14, "hi" => 22, "pv" => false, "rv" => false, "r" => 41, "sk" => true};
    var g = SnapText.glance(s, T0);
    Test.assert(g[:words] == null && g[:rec] == 41 && g[:e] == 18 && g[:left].equals("Sick") && g[:lo] == 14 && g[:hi] == 22 && !g[:prov]);
    // The same while the aim is still being learned, box and all.
    s["pv"] = true;
    g = SnapText.glance(s, T0);
    Test.assert(g[:left].equals("Sick") && g[:lo] == 14 && g[:prov]);
    // No band: "Sick" with no box.
    s["lo"] = null;
    s["hi"] = null;
    g = SnapText.glance(s, T0);
    Test.assert(g[:left].equals("Sick") && g[:lo] == null);
    // Not sick says what is left to the aim again.
    s["lo"] = 50;
    s["hi"] = 64;
    s["pv"] = false;
    s["sk"] = false;
    Test.assert(SnapText.glance(s, T0)[:left].equals("32 to aim"));
    return true;
}

(:test)
function sickGlanceBeforeAnyExertionSaysSickOverTheBand(logger as Test.Logger) as Boolean {
    var d = Clock.day(T0, Clock.offset(T0));
    var s = {"d" => d, "e" => null, "lo" => 14, "hi" => 22, "pv" => false, "rv" => false, "sk" => true};
    var g = SnapText.glance(s, T0);
    Test.assert(g[:words][0].equals("Sick") && g[:words][1].equals("Usual 14–22"));
    // Without a band, and when the summary is from another day, "Open for today".
    s["lo"] = null;
    s["hi"] = null;
    Test.assert(SnapText.glance(s, T0)[:words][1].equals("Open for today"));
    s["lo"] = 14;
    s["hi"] = 22;
    s["e"] = 18;
    var other = SnapText.glance(s, T0 + 3 * 86400);
    Test.assert(other[:words][0].equals("Sick") && other[:words][1].equals("Open for today"));
    // Not sick it asks to open the app.
    s["sk"] = false;
    s["e"] = null;
    Test.assert(SnapText.glance(s, T0)[:words][0].equals("Raring"));
    return true;
}

(:test)
function aWeekWithASickDayPausesGoalsBelowTargetAndPausedBeatsUnscored(logger as Test.Logger) as Boolean {
    fresh();
    var d = Clock.day(T0, TZ);
    var ws = Clock.weekStart(d);
    var set = Goals.settings();
    // Strength short and fully read, Zone 2 short with a workout not read, Zone 4-5 untouched.
    Store.putDay(ws, {"as" => [[1, 45, Act.STRENGTH, -1, -1, 80], [2, 40, Act.CARDIO, -1, -1, 10]]});
    var res = Goals.result(ws, set);
    Test.assert(res[0][0][3] == Goals.MISSED && res[0][1][3] == Goals.UNSCORED);
    Store.putDay(ws + 3, {"sk" => 1});
    res = Goals.result(ws, set);
    Test.assert(res[0][0][3] == Goals.PAUSED && res[0][1][3] == Goals.PAUSED && res[0][2][3] == Goals.PAUSED);
    Test.assert(res[1] == 0 && res[2] == 0);
    // A goal met is still met, and counts.
    Store.putDay(ws + 4, {"sk" => 1, "as" => [[5, 45, Act.STRENGTH, -1, -1, 80]]});
    res = Goals.result(ws, set);
    Test.assert(res[0][0][3] == Goals.MET && res[0][1][3] == Goals.PAUSED && res[1] == 1 && res[2] == 1);
    // A week without a sick day is untouched.
    Test.assert(Goals.result(ws - 7, set)[0][0][3] == Goals.MISSED);
    return true;
}

(:test)
function theReviewListsPausedGoalsInGreyAfterTheCountedOnes(logger as Test.Logger) as Boolean {
    fresh();
    Nav.clock = T0;
    var d = Nav.context()[:d];
    var ws = Clock.weekStart(d) - 7;
    Store.put("rv", {"wk" => ws, "set" => Goals.settings()});
    Store.putDay(ws, {"sk" => 1, "as" => [[1, 45, Act.STRENGTH, -1, -1, 80], [2, 45, Act.STRENGTH, -1, -1, 80]]});
    var r = Plan.review(Nav.context());
    Test.assert(r[:rows].size() == 1 && r[:rows][0][:status] == Goals.MET && r[:met] == 1 && r[:scored] == 1);
    Test.assert(r[:paused].size() == 2 && r[:paused][0][:name].equals("Zone 2") && r[:unscored].size() == 0);
    var view = new Pages.ReviewView();
    Test.assert(wrote(view, "1 of 1 met") && wrote(view, "2 paused · sick") && !wrote(view, "Week paused"));
    // With none counted the head says the week was paused.
    Store.putDay(ws, {"sk" => 1});
    Test.assert(wrote(new Pages.ReviewView(), "Week paused") && wrote(new Pages.ReviewView(), "3 paused · sick"));
    Test.assert(wrote(new Pages.ReviewView(), "Not recorded") && !wrote(new Pages.ReviewView(), "0 of 150"));
    // Without a sick day it reads as before.
    weekRead(ws);
    Test.assert(wrote(new Pages.ReviewView(), "0 of 3 met") && !wrote(new Pages.ReviewView(), "3 paused · sick"));
    Nav.clock = null;
    return true;
}

// The first pass before 06:00 on Monday reaches back into Sunday and leaves a
// day with no covered time, which is not a measured week.
(:test)
function theReviewShowsNoZerosForAWeekNothingWasMeasured(logger as Test.Logger) as Boolean {
    fresh();
    Nav.clock = T0;
    var ws = Clock.weekStart(Nav.context()[:d]);
    var now = Clock.start(ws, Clock.offset(T0)) + 3 * 3600;
    Nav.clock = now;
    Store.put("rv", {"wk" => ws - 7, "set" => Goals.settings()});
    Source.feed = new Lang.Method(Feed, :silent);
    Source.activityFeed = new Lang.Method(Feed, :noHistory);
    Source.scheduleFeed = [null, null];
    try {
        Test.assert(Collect.run(now));
    } finally {
        Source.feed = null;
        Source.activityFeed = null;
        Source.scheduleFeed = null;
    }
    Test.assert(Store.day(ws - 1)["c"] == 0 && Store.day(ws - 1)["as"] == null);
    var view = new Pages.ReviewView();
    Test.assert(wrote(view, "Not recorded") && wrote(view, "Set this week ›"));
    Test.assert(!wrote(view, "0 of 3 met") && !wrote(view, "0 of 150") && !wrote(view, "7 days not recorded"));
    // Start, a tap and Down each reach the goals, and Back returns.
    var delegate = new Pages.ReviewDelegate(view);
    Test.assert(delegate.onKey(new StartKey()) && !view.results);
    Test.assert(view.back() && view.results && wrote(view, "Not recorded"));
    Test.assert(view.tap(130, 130) && !view.results);
    Test.assert(view.back() && view.results);
    Test.assert(delegate.onNextPage() && !view.results);
    // A day with heart rate and no workout is a real zero; the rest is missing.
    Store.putDay(ws - 1, {"c" => 600});
    view = new Pages.ReviewView();
    Test.assert(wrote(view, "0+ of 3 met") && wrote(view, "0+ of 150") && wrote(view, "6 days not recorded"));
    for (var d = ws - 6; d < ws - 1; d++) { Store.putDay(d, {"c" => 600}); }
    Test.assert(wrote(view, "1 day not recorded"));
    Store.putDay(ws - 7, {"c" => 600});
    Test.assert(wrote(view, "0 of 3 met") && !wrote(view, "1 day not recorded") && !wrote(view, "0 days not recorded"));
    Nav.clock = null;
    return true;
}

// A saved workout is evidence without covered time, and a part-read week says
// how much is missing ahead of its unread goals.
(:test)
function theReviewKeepsKnownTotalsOfAPartReadWeek(logger as Test.Logger) as Boolean {
    fresh();
    Nav.clock = T0;
    var ws = Clock.weekStart(Nav.context()[:d]) - 7;
    Store.put("rv", {"wk" => ws, "set" => Goals.settings()});
    Store.putDay(ws, {"as" => [[1, 45, Act.STRENGTH, -1, -1, 80]]});
    Store.putDay(ws + 6, {"c" => 0});
    var view = new Pages.ReviewView();
    Test.assert(wrote(view, "0+ of 3 met") && wrote(view, "1+ of 2") && wrote(view, "6 days not recorded"));
    Store.putDay(ws, {"as" => [[3, 30, Act.CARDIO, -1, -1, 10]]});
    Test.assert(wrote(view, "0+ of 150") && wrote(view, "6 days not recorded") && !wrote(view, "2 not fully read"));
    for (var d = ws + 1; d < ws + 7; d++) { Store.putDay(d, {"c" => 600}); }
    Test.assert(wrote(view, "2 not fully read"));
    Nav.clock = null;
    return true;
}

// Fourteen nights of HRV 50 and resting heart rate 50 before today: a baseline
// whose spreads are the floors, 0.03 in ln HRV and 1 bpm.
(:debug)
function usualFourteen(d) {
    for (var k = 1; k <= 14; k++) { Store.putDay(d - k, {"hv" => 50, "rh" => 50}); }
}

(:debug)
function suggested(d, hv, rh) {
    var rows = Plan.morning({:now => T0, :tz => TZ, :d => d, :dd => {"hv" => hv, "rh" => rh, "sl" => 441}});
    return rows[rows.size() - 1][3] == :suggest;
}

(:test)
function lastNightSuggestsSickWhenBothReadingsAreWellOut(logger as Test.Logger) as Boolean {
    fresh();
    var d = Clock.day(T0, TZ);
    usualFourteen(d);
    // 1.5 spreads is 1.5 bpm and 4.5% of ln HRV (47.8): both past it.
    Test.assert(suggested(d, 47, 52));
    var rows = Plan.morning({:now => T0, :tz => TZ, :d => d, :dd => {"hv" => 47, "rh" => 52}});
    Test.assert(rows[rows.size() - 1][0].equals("Unwell? Menu › I'm sick"));
    // Each alone, or either just short of it, is not enough.
    Test.assert(!suggested(d, 47, 51) && !suggested(d, 48, 52) && !suggested(d, 50, 50));
    // Well out the other way (a better night) is nothing to suggest.
    Test.assert(!suggested(d, 56, 46));
    // Exactly 1.5 spreads counts: the resting heart rate at 51.5 against a spread of 1.
    var nights = Score.nights(d, new Lang.Method(Store, :day));
    Test.assert(Plan.unwell(47, 51.5, nights) && !Plan.unwell(47, 51.4, nights));
    return true;
}

(:test)
function lastNightStaysSilentWhileSickOrWithTooFewNights(logger as Test.Logger) as Boolean {
    fresh();
    var d = Clock.day(T0, TZ);
    usualFourteen(d);
    Test.assert(suggested(d, 47, 52));
    // I'm sick on already: nothing to suggest.
    Store.put("sk", 1);
    Test.assert(!suggested(d, 47, 52));
    Store.drop("sk");
    // Thirteen nights of HRV, or of resting heart rate, are not a baseline for the suggestion.
    Store.putDay(d - 14, {"rh" => 50});
    Test.assert(!suggested(d, 47, 52));
    Store.putDay(d - 14, {"hv" => 50});
    Test.assert(!suggested(d, 47, 52));
    Store.putDay(d - 14, {"hv" => 50, "rh" => 50});
    Test.assert(suggested(d, 47, 52));
    // Nothing turned the switch on.
    Test.assert(Store.get("sk") == null);
    return true;
}

(:test)
function theSuggestionIsDrawnInAmberOnReadiness(logger as Test.Logger) as Boolean {
    fresh();
    Nav.clock = T0;
    var d = Nav.context()[:d];
    usualFourteen(d);
    Store.putDay(d, {"hv" => 47, "rh" => 52, "sl" => 441});
    var dc = new PageDc();
    var v = new PageView(:sleep);
    drawn(v, dc);
    Test.assert(dc.colours["Unwell? Menu › I'm sick"] == Draw.caution);
    Store.put("sk", 1);
    Test.assert(!wrote(v, "Unwell? Menu › I'm sick"));
    Nav.clock = null;
    return true;
}

// ---------------------------------------------------------------- sleep summaries

(:test)
function summariesKeepDebtMeasuredAgainstTheBaselineAndSettleItAgainFromTheChangedDay(logger as Test.Logger) as Boolean {
    fresh();
    var d = Calendar.parse("2026-12-10");
    for (var k = 3; k >= 0; k--) {
        var dd = {"sl" => 420, "nd" => 540, "nb" => 480};
        Collect.settle(d - k, dd, true);
        Store.putDay(d - k, dd);
    }
    Test.assert(Store.day(d - 3)["sdb"] == 30.0);
    Test.assert((Store.day(d)["sdb"] - 65.28).abs() < 0.01);
    // A new baseline for day d-2 voids its debt and works it out again, and every day after it.
    var now = local(d - 1, 7, 0);
    connected(now);
    var server = new PersonalTestReads();
    server.baseline = 500;
    server.changedDay = d - 2;
    personalTransport(server);
    Test.assert(PersonalForegroundReads.sync(now, null, false, true));
    Test.assert(Store.day(d - 3)["sdb"] == 30.0);
    Test.assert((Store.day(d - 2)["sdb"] - 58.0).abs() < 0.01);
    Test.assert((Store.day(d - 1)["sdb"] - 64.8).abs() < 0.01);

    // Garmin's need for the night (nd) is left to Recovery.
    Test.assert(Store.day(d - 2)["nd"] == 540 && Store.get("sc") == 1);
    return true;
}

(:test)
function bedtimeUsesOneNeedEstimateAndIntersectsGarminsWindow(logger as Test.Logger) as Boolean {
    fresh();
    var d = Calendar.parse("2026-12-13");
    var now = local(d, 20, 0);
    Source.scheduleFeed = [local(d, 23, 20), local(d + 1, 7, 20)];
    var dd = sleepNight(d, 440, 505, 55);
    dd["pr"] = Bed.packRange(1355, 1395);
    Store.putDay(d, dd);
    Store.putDay(d - 1, sleepNight(d - 1, 440, 505, 62));
    var s = Pages.SleepStory.refresh(now, Clock.offset(now));
    Test.assertEqual(505, s["bn"]);
    Test.assertEqual(local(d, 22, 55), s["bt"]);
    Test.assertEqual(local(d, 22, 35), s["bs"]);
    Test.assertEqual("room", s["bc"]);
    dd["pn"] = 0;
    dd["pr"] = 0;
    Store.putDay(d, dd);
    s = Pages.SleepStory.refresh(now, Clock.offset(now));
    Test.assertEqual(510, s["bn"]);
    Test.assert(s["bs"] == null);
    Store.putDay(d, {});
    s = Pages.SleepStory.refresh(now, Clock.offset(now));
    Test.assertEqual(480, s["bn"]);
    Test.assert(s["bc"] == null);
    Store.putDay(d - 1, {});
    Test.assert(Pages.SleepStory.refresh(now, Clock.offset(now))["bt"] == null);
    return true;
}

(:debug)
function sleepNight(d, wakeMinutes, need, debt) {
    var wake = local(d, wakeMinutes / 60, wakeMinutes % 60);
    return {"sl" => 440, "nb" => 480, "pn" => need, "sdb" => debt, "be" => wakeMinutes * 60,
        "we" => wake, "lt" => 6 * 3600 + 1};
}

(:test)
function scheduledWakeBeatsHistoryAndUsualWakeRemainsPassive(logger as Test.Logger) as Boolean {
    fresh();
    var d = Calendar.parse("2026-12-13");
    var now = local(d, 21, 0);
    Store.putDay(d, sleepNight(d, 420, 480, 35));
    for (var k = 3; k <= 5; k++) { Store.putDay(d - k, sleepNight(d - k, 420, 480, 35)); }
    Source.scheduleFeed = [local(d, 23, 0), local(d + 1, 6, 15)];
    var s = Pages.SleepStory.refresh(now, Clock.offset(now));
    Test.assertEqual(local(d + 1, 6, 15), s["bw"]);
    Test.assertEqual("schedule", s["bf"]);
    Source.scheduleFeed = [null, local(d, 7, 30)];
    Test.assert(Pages.SleepStory.refresh(now + 60, Clock.offset(now))["bw"] == null);
    Source.scheduleFeed = null;
    // Test feed with neither upcoming schedule value supplied.
    Source.scheduleFeed = [null, null];
    s = Pages.SleepStory.refresh(now + 120, Clock.offset(now));
    Test.assert(s["bt"] != null && s["bc"] == null);
    var passive = Pages.BedPlan.tonight(now);
    Test.assert(passive != null && passive[:wake] == local(d + 1, 7, 0) && passive[:wakeFrom] == :usual && passive[:cue] == null);
    Store.putDay(d - 3, sleepNight(d - 3, 530, 480, 35));
    Test.assert(Pages.BedPlan.tonight(now) == null);
    return true;
}

(:test)
function tonightShowsSupportedChangeAtZeroDebt(logger as Test.Logger) as Boolean {
    fresh();
    var d = Calendar.parse("2026-12-13");
    Nav.clock = local(d, 20, 0);
    Source.scheduleFeed = [null, null];
    Store.putDay(d, sleepNight(d, 420, 480, 0));
    Store.putDay(d - 1, sleepNight(d - 1, 420, 480, 10));
    Goals.confirm(d, Goals.settings());
    var page = new PageView(:sleep);
    page.show(:sleep, :debt);
    Test.assert(wrote(page, "0 min") && wrote(page, "10 min since " + Calendar.weekdayName(d - 1)) && !wrote(page, "one night only"));
    Store.drop(Store.dayKey(d - 1));
    Test.assert(wrote(page, "one night only") && !wrote(page, "10 min since " + Calendar.weekdayName(d - 1)));
    fresh();
    return true;
}

(:test)
function tonightRechecksAReplacedOrStaleScheduleWhenShown(logger as Test.Logger) as Boolean {
    fresh();
    var d = Calendar.parse("2026-12-13");
    Nav.clock = local(d, 21, 0);
    Store.putDay(d, sleepNight(d, 420, 480, 35));
    var oldWake = local(d + 1, 6, 15);
    Source.scheduleFeed = [null, oldWake];
    Goals.confirm(d, Goals.settings());
    var page = new PageView(:sleep);
    page.show(:sleep, :tonight);
    Test.assert(wrote(page, Pages.SleepStory.shortTime(oldWake - 8 * 3600)));
    // Same minute, zone and Store.version; only the native schedule changes.
    var newWake = local(d + 1, 6, 45);
    Source.scheduleFeed = [null, newWake];
    Test.assert(wrote(page, Pages.SleepStory.shortTime(newWake - 8 * 3600)) && !wrote(page, Pages.SleepStory.shortTime(oldWake - 8 * 3600)));
    Source.scheduleFeed = [null, local(d, 7, 30)];
    Nav.clock += 60;
    Test.assert(!wrote(page, Pages.SleepStory.shortTime(newWake - 8 * 3600)) && wrote(page, "Garmin wake unavailable"));
    fresh();
    return true;
}

// Runs the alarm due within the minute, as the watch would.
(:debug)
function askedWithinAMinute() {
    var job = Pages.ForegroundTimers.next();
    Test.assert(job != null && job.due - System.getTimer() <= 60000);
    var callback = job.callback;
    job.stop();
    callback.invoke();
}

(:test)
function tonightKeepsAPlanThroughOneEmptyScheduleReply(logger as Test.Logger) as Boolean {
    fresh();
    var d = Calendar.parse("2026-12-13");
    Nav.clock = local(d, 21, 0);
    Store.putDay(d, sleepNight(d, 420, 480, 35));
    var wake = local(d + 1, 6, 15);
    var bed = Pages.SleepStory.shortTime(wake - 8 * 3600);
    Source.scheduleFeed = [null, wake];
    Goals.confirm(d, Goals.settings());
    var page = new PageView(:sleep);
    page.show(:sleep, :tonight);
    Test.assert(wrote(page, bed));
    // As after opening the app: only the stored plan remembers the schedule.
    Pages.SleepStory._minute = null;
    Source.scheduleFeed = [null, null];
    Test.assert(wrote(page, bed) && !wrote(page, "Garmin wake unavailable"));
    Source.scheduleFeed = [null, wake];
    Nav.clock += 10;
    askedWithinAMinute();
    Test.assert(wrote(page, bed));
    Source.scheduleFeed = [null, null];
    Test.assert(wrote(page, bed));
    Nav.clock += 10;
    askedWithinAMinute();
    Test.assert(SnapText.sleep()["bt"] == null);
    Test.assert(!wrote(page, bed) && wrote(page, "Garmin wake unavailable"));
    fresh();
    return true;
}

(:test)
function windDownKeepsItsPlanThroughOneEmptyScheduleReply(logger as Test.Logger) as Boolean {
    fresh();
    var d = Calendar.civil(2026, 12, 16);
    var bed = local(d, 22, 10);
    Goals.confirm(d, Goals.settings());
    seedWind(d, bed);
    var good = Source.scheduleFeed;
    Nav.clock = bed - 1800;
    var page = new PageView(:sleep);
    Test.assert(page.openWind(Nav.context()) && wrote(page, "Put the phone down"));
    Source.scheduleFeed = [null, null];
    Test.assert(wrote(page, "Put the phone down"));
    Source.scheduleFeed = good;
    Nav.clock += 2;
    Test.assert(wrote(page, "Put the phone down"));
    Source.scheduleFeed = [null, null];
    Nav.clock += 2;
    Test.assert(wrote(page, "Put the phone down"));
    Nav.clock += 10;
    askedWithinAMinute();
    Test.assert(!wrote(page, "Put the phone down"));
    page.onHide();
    fresh();
    return true;
}

(:test)
function reminderOpenedWindDownAsksAgainAfterOneEmptyScheduleReply(logger as Test.Logger) as Boolean {
    var d = Calendar.civil(2026, 12, 16);
    var bed = local(d, 22, 10);
    for (var returns = 0; returns < 2; returns++) {
        fresh();
        Goals.confirm(d, Goals.settings());
        var app = new RaringApp();
        app.onStart(sentReminder(d, bed));
        var good = Source.scheduleFeed;
        Source.scheduleFeed = [null, null];
        var page = app.getInitialView()[0] as PageView;
        Test.assert(!wrote(page, "Put the phone down"));
        if (returns == 1) { Source.scheduleFeed = good; }
        Nav.clock += 10;
        askedWithinAMinute();
        Test.assert(wrote(page, "Put the phone down") == (returns == 1));
        page.onHide();
    }
    fresh();
    return true;
}

(:test)
function reminderWindDownOutlastsAScheduleOutageAtLaunch(logger as Test.Logger) as Boolean {
    var d = Calendar.civil(2026, 12, 16);
    var bed = local(d, 22, 10);
    // Outage length, and where in a second the app was opened, both in ms.
    var outages = [2000, 8000];
    var opened = [0, 500, 900];
    for (var i = 0; i < outages.size(); i++) {
        for (var j = 0; j < opened.size(); j++) {
            fresh();
            Goals.confirm(d, Goals.settings());
            var app = new RaringApp();
            app.onStart(sentReminder(d, bed));
            var good = Source.scheduleFeed;
            var at = Nav.clock;
            Source.scheduleFeed = [null, null];
            var page = app.getInitialView()[0] as PageView;
            page.onShow();
            if (Nav.boot != null) { Nav.boot.stop(); }
            Test.assert(!wrote(page, "Put the phone down"));
            // The opening catch-up ends about a second in and reads the schedule again.
            Nav.clock = at + (opened[j] + 1000) / 1000;
            catchUpTicks();
            Test.assert(Nav.boot == null && !wrote(page, "Put the phone down"));
            Nav.clock = at + (opened[j] + outages[i] - 100) / 1000;
            Test.assert(!wrote(page, "Put the phone down"));
            Source.scheduleFeed = good;
            Nav.clock = at + (opened[j] + 10000) / 1000;
            askedWithinAMinute();
            Test.assert(wrote(page, "Put the phone down"));
            page.onHide();
        }
    }
    fresh();
    Goals.confirm(d, Goals.settings());
    var app = new RaringApp();
    app.onStart(sentReminder(d, bed));
    var good = Source.scheduleFeed;
    var at = Nav.clock;
    Source.scheduleFeed = [null, null];
    var page = app.getInitialView()[0] as PageView;
    Test.assert(!wrote(page, "Put the phone down"));
    Nav.clock = at + 10;
    Test.assert(!wrote(page, "Put the phone down"));
    Source.scheduleFeed = good;
    Test.assert(!wrote(page, "Put the phone down"));
    page.onHide();
    fresh();
    return true;
}

(:test)
function tonightDoesNotTellTheWearerToSetAnUnavailableSchedule(logger as Test.Logger) as Boolean {
    fresh();
    var d = Calendar.parse("2026-12-13");
    Nav.clock = local(d, 21, 0);
    Store.putDay(d, sleepNight(d, 420, 480, 35));
    // Neither upcoming schedule value is available to the app.
    Source.scheduleFeed = [null, null];
    Goals.confirm(d, Goals.settings());
    var page = new PageView(:sleep);
    page.show(:sleep, :tonight);
    Test.assert(wrote(page, "Garmin wake unavailable") && !wrote(page, "Set your Garmin sleep schedule"));
    for (var k = 3; k <= 5; k++) { Store.putDay(d - k, sleepNight(d - k, 420, 480, 35)); }
    var bed = Pages.plan(:sleep, Nav.context())[:bed];
    Test.assert(bed != null && wrote(page, Pages.SleepStory.shortTime(bed)));
    Nav.clock = bed + 60;
    Test.assert(wrote(page, "Bedtime has passed") && !wrote(page, "Set your Garmin sleep schedule"));
    fresh();
    return true;
}

(:test)
function passiveUsualWakeRequiresEnoughComparableWeekendNights(logger as Test.Logger) as Boolean {
    fresh();
    var d = Calendar.parse("2026-12-11");
    var now = local(d, 20, 0);
    Source.scheduleFeed = [null, null];
    Store.putDay(d, sleepNight(d, 420, 480, 32));
    for (var i = 5; i <= 6; i++) { Store.putDay(d - i, sleepNight(d - i, 540, 480, 32)); }
    Test.assert(Pages.BedPlan.tonight(now) == null);
    Store.putDay(d - 12, sleepNight(d - 12, 510, 480, 32));
    Test.assertEqual(local(d + 1, 9, 0), Pages.BedPlan.tonight(now)[:wake]);
    return true;
}

(:test)
function bedtimeBelongsToTheEveningUntilFourEvenIfItFallsAfterMidnight(logger as Test.Logger) as Boolean {
    fresh();
    var d = Calendar.parse("2026-12-13");
    Source.scheduleFeed = [local(d, 23, 20), local(d + 1, 8, 30)];
    var dd = sleepNight(d, 440, 480, 35);
    dd["pr"] = Bed.packRange(1420, 0);
    Store.putDay(d, dd);
    var late = local(d, 23, 59);
    var s = Pages.SleepStory.refresh(late, Clock.offset(late));
    Test.assert(s["bt"] == local(d + 1, 0, 0) && s["bs"] == local(d, 23, 40) && s["bv"] == d);
    Test.assertEqual(d, Bed.evening(local(d + 1, 3, 59), Clock.offset(local(d + 1, 3, 59))));
    var four = local(d + 1, 4, 0);
    s = Pages.SleepStory.refresh(four, Clock.offset(four));
    Test.assert(s["bv"] == d + 1 && s["bt"] == null);
    return true;
}

(:debug)
module SpringClock {
    function offset(t) { return t < 1772953200 ? -18000 : -14400; } // March 8, 2026 at 07:00 UTC.
}

(:test)
function springOffsetChangeUsesElapsedTimeAndOmitsTheWallClockRange(logger as Test.Logger) as Boolean {
    fresh();
    var d = Calendar.parse("2026-03-07");
    var input = {"evening" => d, "tz" => -18000, "schedule" => 1772966700, "fresh" => true,
        "next" => 480, "range" => Bed.packRange(1305, 1380)};
    var p = Pages.BedPlan.fromInputs(input, new Lang.Method(SpringClock, :offset));
    Test.assertEqual(1772966700, p[:wake]);
    Test.assertEqual(480 * 60, p[:wake] - p[:bed]);
    Test.assert(p[:start] == null && p[:wakeFrom] == :schedule);
    return true;
}

(:debug)
function sameBedFields(a, b) {
    var keys = ["bt", "bn", "bd", "bw", "bf", "bv", "bk"];
    for (var i = 0; i < keys.size(); i++) {
        var k = keys[i];
        if (a[k] != b[k]) { return false; }
    }
    return true;
}

(:test)
function sleepHistoryRequiresAdjacentDebtAndComparableDetectedStarts(logger as Test.Logger) as Boolean {
    fresh();
    var d = Calendar.parse("2026-12-16");
    var now = local(d, 20, 0);
    var c = Plan.ctx(now, Clock.offset(now));
    for (var i = 0; i < 7; i++) {
        if (i == 5) { continue; }
        var row = sleepNight(d - i, i == 4 ? 570 : 440, 500, 20 + 10 * i);
        row["lt"] += i * 300;
        Store.putDay(d - i, row);
    }
    var p = Pages.SleepStory.history(c);
    Test.assertEqual(-40, p[:change]);
    Test.assert(p[:debt][1] == null && p[:starts][1] == null && p[:starts][2] != null);
    Test.assert(p[:prior] == null);
    Store.drop(Store.dayKey(d - 1));
    Store.flush();
    p = Pages.SleepStory.history(c);
    Test.assert(p[:change] == null && Pages.SleepStory.change(d) == null);
    return true;
}

(:test)
function bedtimeSurvivesAnExertionRefreshAndWithholdsTravelInputs(logger as Test.Logger) as Boolean {
    fresh();
    var d = Calendar.parse("2026-12-13");
    var now = local(d, 20, 0);
    var night = sleepNight(d, 440, 500, 35.6);
    night["t"] = 10.0;
    night["c"] = 21600;
    Store.putDay(d, night);
    Source.scheduleFeed = [local(d, 23, 25), local(d + 1, 7, 20)];
    Snap.refresh(now, false);
    var before = Pages.SleepStory.refresh(now, Clock.offset(now));
    Test.assert(before["bt"] != null);
    night["t"] = 30.0;
    Store.putDay(d, night);
    Snap.refresh(now, false);
    Test.assert(sameBedFields(SnapText.sleep(), before));
    var after = Pages.SleepStory.refresh(now, Clock.offset(now));
    for (var k = 0; k < 4; k++) {
        var fields = ["bt", "bw", "bn", "bd"];
        Test.assertEqual(before[fields[k]], after[fields[k]]);
    }
    night["pn"] = 515;
    Store.putDay(d, night);
    Test.assertEqual(before["bt"] - 900, Pages.SleepStory.refresh(now, Clock.offset(now))["bt"]);
    night["we"] -= 3600;
    Store.putDay(d, night);
    Test.assert(Pages.SleepStory.refresh(now, Clock.offset(now))["bt"] == null);
    return true;
}

(:test)
function backgroundMorningLeavesBedtimeToTheCollector(logger as Test.Logger) as Boolean {
    var server = syncDay(true);
    var now = Nav.now();
    var d = PersonalReads.today(now);
    Source.scheduleFeed = [local(d - 1, 23, 0), local(d, 7, 30)];
    Store.putDay(d - 1, sleepNight(d - 1, 450, 440, 10));
    var early = local(d - 1, 20, 0);
    var old = Pages.SleepStory.refresh(early, Clock.offset(early));
    Test.assertEqual(440, old["bn"]);
    server.baseline = 500;
    Test.assert(PersonalReads.morning(now, null, false, true));
    var snap = SnapText.get();
    Test.assert(snap["t"] == now && sameBedFields(SnapText.sleep(), old));
    Test.assertEqual(500, Store.day(d)["nb"]);
    Source.scheduleFeed = [null, local(d + 1, 7, 30)];
    Collect.run(now);
    snap = Pages.SleepStory.refresh(now, Clock.offset(now));
    Test.assertEqual(d, snap["bv"]);
    Test.assert(snap["bc"] == null);
    Source.feed = null;
    return true;
}

(:test)
function morningShowsMeasuredZeroAndDirectionWithoutDuplicatingGarmin(logger as Test.Logger) as Boolean {
    fresh();
    var d = Clock.day(T0, TZ);
    Store.putDay(d, {"sl" => 480, "nb" => 480, "sdb" => 0.4});
    Store.putDay(d - 1, {"sl" => 450, "nb" => 480, "sdb" => 30});
    var c = Plan.ctx(T0, TZ);
    var r = Plan.morning(c);
    Test.assert(r.size() == 1 && r[0][0].equals("Est. sleep debt") && r[0][1].equals("0 min") && r[0][2].equals("30 min lower"));
    c[:dd]["sdb"] = 59.6;
    r = Plan.morning(c);
    Test.assert(r.size() == 1 && r[0][1].equals("1 h 00"));
    return true;
}

(:test)
function bedtimeWordsUseRoundedDebtBandsAndLocalClockTime(logger as Test.Logger) as Boolean {
    Test.assert(SnapText.debtLevel(29) == 0 && SnapText.debtLevel(30) == 1 && SnapText.debtLevel(59) == 1 && SnapText.debtLevel(60) == 2);
    Test.assert(SnapText.dur(20).equals("20 min") && SnapText.dur(60).equals("1 h 00"));
    Test.assert(SnapText.dur(75).equals("1 h 15") && SnapText.dur(500).equals("8 h 20"));
    var d = Calendar.parse("2026-12-13");
    Test.assert(SnapText.hm(local(d, 6, 45)).equals("6:45") && SnapText.hm(local(d, 22, 10)).equals("22:10"));
    return true;
}

// Raring's overnight estimate (personal-fixtures.overnight_estimate). The night
// is personal-fixtures.overnight_night: a sample a minute, 58-68 bpm, lowered
// inside each [first, last, depth] dip. `at` is the epoch second of a ring bin's start.
(:debug)
const NIGHT = 1800000000;
// UTC midnight, the start of ring slot 0.
(:debug)
const MIDNIGHT = 1799971200;

(:debug)
function addNight(first, last, dips) {
    for (var t = first; t < last; t += 60) {
        var hr = 58 + t / 60 * 7 % 11;
        for (var i = 0; i < dips.size(); i++) {
            if (t >= dips[i][0] && t < dips[i][1]) { hr -= dips[i][2]; }
        }
        Overnight.add(t, hr);
    }
}

// One collector pass over a night.
(:debug)
function passOver(first, last, dips) {
    Overnight.open();
    addNight(first, last, dips);
    Overnight.close();
}

(:debug)
function held(ring) {
    var n = 0;
    for (var i = 0; i < ring.size(); i++) { if (ring[i] != 0) { n++; } }
    return n;
}

(:test)
function overnightTakesTheLowestThirtyMinutesInsideTheSleepWindow(logger as Test.Logger) as Boolean {
    fresh();
    passOver(NIGHT, NIGHT + 28800, [[NIGHT + 10800, NIGHT + 12600, 8]]);
    Test.assertEqual(55, Overnight.fromRing(NIGHT, NIGHT + 28800));
    // Without the dip the lowest stretch is 63.
    fresh();
    passOver(NIGHT, NIGHT + 28800, []);
    Test.assertEqual(63, Overnight.fromRing(NIGHT, NIGHT + 28800));
    return true;
}

(:test)
function overnightNeedsTwelveOfFifteenBins(logger as Test.Logger) as Boolean {
    var ring = new [720]b;
    var first = NIGHT / 120;
    for (var i = 0; i < 11; i++) { ring[(first + i) % 720] = 60 + i % 3; }
    Test.assert(Overnight.low(ring, first + 14, NIGHT, NIGHT + 1800) == null);
    ring[(first + 11) % 720] = 61;
    Test.assertEqual(61, Overnight.low(ring, first + 14, NIGHT, NIGHT + 1800));
    // A twelfth bin anywhere in the 15 counts, so the gap may be at either end.
    ring = new [720]b;
    for (var i = 3; i < 15; i++) { ring[(first + i) % 720] = 60 + i % 3; }
    Test.assertEqual(61, Overnight.low(ring, first + 14, NIGHT, NIGHT + 1800));
    return true;
}

(:test)
function overnightIgnoresSamplesOutsideThirtyTo240(logger as Test.Logger) as Boolean {
    fresh();
    Overnight.open();
    // Twelve bins hold 60-62 and a glitch of 20 in the same bin; two hold only glitches; the last holds 60.
    for (var i = 0; i < 15; i++) {
        var at = NIGHT + i * 120;
        if (i < 12) { Overnight.add(at, 60 + i % 3); Overnight.add(at + 30, 20); }
        else { Overnight.add(at, i == 12 ? 29 : i == 13 ? 241 : 60); }
    }
    Overnight.close();
    Test.assertEqual(61, Overnight.fromRing(NIGHT, NIGHT + 1800));
    // 30 and 240 themselves are readings.
    fresh();
    Overnight.open();
    for (var i = 0; i < 15; i++) { Overnight.add(NIGHT + i * 120, i < 7 ? 30 : 240); }
    Overnight.close();
    Test.assertEqual(142, Overnight.fromRing(NIGHT, NIGHT + 1800));
    return true;
}

(:test)
function overnightWindowMustLieInsideTheSleepWindow(logger as Test.Logger) as Boolean {
    fresh();
    // The bins at either end are cut by the sleep window: they are lower, and not counted.
    passOver(NIGHT, NIGHT + 2040, [[NIGHT, NIGHT + 120, 20], [NIGHT + 1920, NIGHT + 2040, 20]]);
    Test.assertEqual(63, Overnight.fromRing(NIGHT + 60, NIGHT + 1920));
    // A window of 14 whole bins has no 30 minutes in it.
    Test.assert(Overnight.fromRing(NIGHT + 60, NIGHT + 1800) == null);
    return true;
}

(:test)
function overnightRingRollsOverAndClearsGaps(logger as Test.Logger) as Boolean {
    fresh();
    var first = NIGHT / 120;
    passOver(NIGHT, NIGHT + 60, []);
    Test.assertEqual(first, Store.get("hz"));
    // Three hours on: the old bin stays and the 89 bins between hold nothing.
    passOver(NIGHT + 10800, NIGHT + 10860, []);
    var ring = Store.get("hb");
    Test.assertEqual(first + 90, Store.get("hz"));
    Test.assert(ring.size() == 720 && held(ring) == 2 && ring[first % 720] != 0 && ring[(first + 90) % 720] != 0);
    // 25 hours after that, every older bin is gone.
    passOver(NIGHT + 100800, NIGHT + 100860, []);
    ring = Store.get("hb");
    Test.assertEqual(first + 840, Store.get("hz"));
    Test.assert(held(ring) == 1 && ring[(first + 840) % 720] != 0);
    // A bin older than the ring holds is dropped.
    passOver(NIGHT, NIGHT + 60, []);
    Test.assert(held(Store.get("hb")) == 1 && Store.get("hz") == first + 840);
    return true;
}

(:test)
function overnightUncoveredWindowGivesNoEstimate(logger as Test.Logger) as Boolean {
    fresh();
    passOver(NIGHT, NIGHT + 28800, []);
    // The ring stops before the window ends.
    Test.assert(Overnight.fromRing(NIGHT, NIGHT + 36000) == null);
    // The window starts before the ring's oldest bin.
    passOver(NIGHT + 86400, NIGHT + 86460, []);
    Test.assert(Overnight.fromRing(NIGHT, NIGHT + 28800) == null);
    // No window, a reversed one and a malformed ring.
    Test.assert(Overnight.fromRing(null, NIGHT + 28800) == null && Overnight.fromRing(NIGHT, null) == null);
    Test.assert(Overnight.fromRing(NIGHT + 28800, NIGHT) == null);
    Store.put("hb", new [100]b);
    Test.assert(Overnight.fromRing(NIGHT, NIGHT + 28800) == null);
    Overnight.open();
    Test.assert(Overnight._ring.size() == 720 && held(Overnight._ring) == 0);
    Overnight.close();
    Store.drop("hb");
    Test.assert(Overnight.fromRing(NIGHT, NIGHT + 28800) == null);
    return true;
}

(:test)
function overnightAcrossMidnight(logger as Test.Logger) as Boolean {
    fresh();
    // The dip crosses the ring's slot 719 to 0.
    passOver(MIDNIGHT - 14400, MIDNIGHT + 14400, [[MIDNIGHT - 900, MIDNIGHT + 900, 10]]);
    Test.assertEqual(MIDNIGHT / 120 % 720, 0);
    Test.assertEqual(53, Overnight.fromRing(MIDNIGHT - 14400, MIDNIGHT + 14400));
    return true;
}

(:test)
function overnightBinStraddlingTwoPasses(logger as Test.Logger) as Boolean {
    fresh();
    Overnight.open();
    Overnight.add(NIGHT + 10, 61);
    Overnight.close();
    // The next pass holds the same bin's other samples: mean 61.6.
    Overnight.open();
    var rest = [61, 61, 62, 62, 62];
    for (var i = 0; i < rest.size(); i++) { Overnight.add(NIGHT + i * 24, rest[i]); }
    Overnight.close();
    // round((61 + 61.6) / 2) is 61; the rounded 62 of the second pass would give 62.
    Test.assertEqual(61, Store.get("hb")[NIGHT / 120 % 720]);
    // Within one pass a bin's exact mean is rounded half up: 62.5 is 63.
    fresh();
    Overnight.open();
    Overnight.add(NIGHT, 62);
    Overnight.add(NIGHT + 60, 63);
    Overnight.close();
    Test.assertEqual(63, Store.get("hb")[NIGHT / 120 % 720]);
    return true;
}

(:test)
function overnightActivityWalkDoesNotBin(logger as Test.Logger) as Boolean {
    fresh();
    // The collector's pass bins its heart rate...
    var now = NIGHT + 3600;
    Source.feed = new Lang.Method(Feed, :minutely);
    Test.assert(Collect.run(now));
    var first = Store.get("hz");
    Test.assert(first != null && first >= (now - 1) / 120 - 1 && held(Store.get("hb")) > 0);
    var kept = Store.get("hb").slice(0, null);
    // ...an activity's walk, with its own samples, doesn't.
    Test.assert(Overnight._ring == null);
    var walk = new Tally(now, now + 3600, 50, 190, null);
    walk.consume(samples(now, now + 3600, 10, 150), 360);
    Test.assert(walk.samples > 0 && Overnight._ring == null);
    Test.assertEqual(first, Store.get("hz"));
    Test.assert(Store.get("hb").equals(kept));
    Source.feed = null;
    return true;
}

(:test)
function morningStoresTheEstimateAndKeepsAnExistingOne(logger as Test.Logger) as Boolean {
    var server = syncDay(true);
    var now = Nav.clock;
    var d = PersonalReads.today(now);
    passOver(NIGHT, NIGHT + 28800, [[NIGHT + 10800, NIGHT + 12600, 8]]);
    server.window = [NIGHT, NIGHT + 28800];
    Test.assert(PersonalForegroundReads.sync(now, null, false, true));
    var row = Store.day(d);
    Test.assert(row["rh"] == 55 && row["ws"] == NIGHT && row["we"] == NIGHT + 28800 && row["hv"] == 46);
    // A reply with no window is no reason to use the window kept from before, nor to drop the estimate.
    Store.drop("hb");
    passOver(NIGHT, NIGHT + 28800, []);
    Test.assertEqual(63, Overnight.fromRing(NIGHT, NIGHT + 28800));
    server.window = null;
    gateAt(now + 120);
    Test.assert(PersonalForegroundReads.sync(now + 120, null, false, true));
    row = Store.day(d);
    Test.assert(row["rh"] == 55 && row["ws"] == NIGHT);
    // A window the ring doesn't cover keeps it too.
    Store.drop("hb");
    server.window = [NIGHT, NIGHT + 28800];
    gateAt(now + 240);
    Test.assert(PersonalForegroundReads.sync(now + 240, null, false, true));
    Test.assertEqual(55, Store.day(d)["rh"]);
    Test.assert(Overnight._ring == null);
    Source.feed = null;
    return true;
}

(:test)
function overnightRefusesAStoredTopOfTheWrongTypeAndWindowsThatAreNotWholeSeconds(logger as Test.Logger) as Boolean {
    fresh();
    passOver(NIGHT, NIGHT + 28800, []);
    Test.assertEqual(63, Overnight.fromRing(NIGHT, NIGHT + 28800));
    // A top that isn't a Number leaves no estimate, and the collector starts the ring again.
    Store.put("hz", "newest");
    Test.assert(Overnight.fromRing(NIGHT, NIGHT + 28800) == null);
    Overnight.open();
    Test.assert(Overnight._top == 0 && held(Overnight._ring) == 0);
    Overnight.close();
    // A window of zero, negative or Long seconds has no estimate and reads nothing from the ring.
    fresh();
    passOver(NIGHT, NIGHT + 28800, []);
    Test.assert(Overnight.fromRing(0, 0) == null && Overnight.fromRing(-1800, 0) == null);
    Test.assert(Overnight.fromRing(-28800, -1) == null && Overnight.fromRing(0, NIGHT + 28800) == null);
    Test.assert(Overnight.fromRing(NIGHT.toLong(), (NIGHT + 28800).toLong()) == null);
    Test.assert(Overnight.fromRing(NIGHT.toFloat(), (NIGHT + 28800).toFloat()) == null);
    var ring = new [720]b;
    Test.assert(Overnight.low(ring, 10, 0, 0) == null && Overnight.low(ring, 10, -1800, 0) == null);
    return true;
}

// Runs the steps of an estimate when the test says so, not on a timer.
(:debug)
class QueuedPace {
    var queue = [];
    var steps = 0;
    function invoke(callback) { queue.add(callback); }
    function next() {
        var step = queue[0];
        queue = queue.slice(1, null);
        steps++;
        step.invoke();
    }
    function drain() {
        while (queue.size() > 0) { next(); }
    }
}

(:debug)
function pacing() {
    var pace = new QueuedPace();
    PersonalForegroundReads.pace = pace;
    return pace;
}

// The pairs every two minutes from epoch second `from` up to `to`: 60 bpm, and `dip` from `dipFrom` to `dipTo`.
(:debug)
function heartPairs(from, to, dipFrom, dipTo, dip) {
    var values = [];
    for (var t = (from + 119) / 120 * 120; t < to; t += 120) {
        values.add([t.toLong() * 1000, dip != null && t >= dipFrom && t < dipTo ? dip : 60]);
    }
    return values;
}

// Garmin's all-day heart rate of a local date on the two-minute grid: 60 bpm, `dip` for 02:00-02:30.
(:debug)
function dayHeart(d, tz, dip) {
    var start = Clock.start(d, tz);
    return heartPairs(start, start + 86400, start + 7200, start + 9000, dip);
}

// A night of day `d` with the window 23:00 the evening before to 07:00, as the sleep reply gives it.
(:debug)
function windowNight(d, tz) {
    Store.putDay(d, {"sl" => 420, "hv" => 50, "ws" => Clock.start(d, tz) - 3600, "we" => Clock.start(d, tz) + 25200});
}

// Fills with the steps of its estimates run as they are queued, and the gate let through.
(:debug)
function fillNow(now) {
    var pace = pacing();
    var started = PersonalForegroundReads.fill(now, null, false, true);
    pace.drain();
    return started;
}

(:test)
function fillReadsNightsOldestFirstAndRecordsANightWithNoEstimateAsTriedForItsWindow(logger as Test.Logger) as Boolean {
    fresh();
    var now = local(PersonalReads.today(T0), 8, 0);
    var d = PersonalReads.today(now);
    var tz = Clock.offset(now);
    connected(now);
    var server = new PersonalTestReads();
    personalTransport(server);
    // Night d - 3 crosses midnight and has heart rate; night d - 1 has none.
    windowNight(d - 3, tz);
    windowNight(d - 1, tz);
    server.heart[Clock.iso(d - 4)] = dayHeart(d - 4, tz, null);
    server.heart[Clock.iso(d - 3)] = dayHeart(d - 3, tz, 52);
    Test.assert(PersonalForegroundReads.fillDue(now));
    Test.assert(fillNow(now));
    // The date of a night's first half is read once, and a date no window touches is not read.
    var asked = [d - 4, d - 3, d - 2, d - 1];
    Test.assertEqual(asked.size(), server.heartAsked.size());
    for (var i = 0; i < asked.size(); i++) { Test.assertEqual(Clock.iso(asked[i]), server.heartAsked[i]); }
    Test.assertEqual(52, Store.day(d - 3)["rh"]);
    Test.assert(!Store.day(d - 1).hasKey("rh"));
    // The night that gave no estimate is tried for its window; the other has its estimate. Nothing is due or asked again.
    var tried = Store.get("pt");
    var window = Store.day(d - 1);
    Test.assert(tried.size() == 1 && tried[0][0] == d - 1 && tried[0][1] == window["ws"] && tried[0][2] == window["we"]);
    Test.assert(!PersonalForegroundReads.fillDue(now + 600));
    Test.assert(!fillNow(now + 600));
    Test.assertEqual(asked.size(), server.heartAsked.size());
    return true;
}

(:test)
function fillResumesWithTheDateBeforeTheOneThatFailedForANightSplitAcrossThem(logger as Test.Logger) as Boolean {
    fresh();
    var now = local(PersonalReads.today(T0), 8, 0);
    var d = PersonalReads.today(now);
    var tz = Clock.offset(now);
    connected(now);
    var server = new PersonalTestReads();
    personalTransport(server);
    windowNight(d - 3, tz);
    server.heart[Clock.iso(d - 4)] = dayHeart(d - 4, tz, null);
    server.heart[Clock.iso(d - 3)] = dayHeart(d - 3, tz, 52);
    server.heartFails = Clock.iso(d - 3);
    Test.assert(fillNow(now));
    // The first half was read, the second failed: the night has no estimate and isn't tried.
    Test.assertEqual(2, server.heartAsked.size());
    Test.assert(!Store.day(d - 3).hasKey("rh") && Store.get("pt") == null && Store.get("gh") == null);
    server.heartFails = null;
    gateAt(now + 120);
    Test.assert(fillNow(now + 120));
    // The job lost the first date with its memory, so it reads it again, and no other.
    Test.assertEqual(4, server.heartAsked.size());
    Test.assertEqual(Clock.iso(d - 4), server.heartAsked[2]);
    Test.assertEqual(Clock.iso(d - 3), server.heartAsked[3]);
    Test.assertEqual(52, Store.day(d - 3)["rh"]);
    Test.assert(!PersonalForegroundReads.fillDue(now + 2000));
    return true;
}

(:test)
function fillLooksOnlyAtTheLastFourteenNightsThatHaveAUsableWindowAndNoEstimate(logger as Test.Logger) as Boolean {
    fresh();
    var now = local(PersonalReads.today(T0), 8, 0);
    var d = PersonalReads.today(now);
    var tz = Clock.offset(now);
    // Nothing is read without a key.
    windowNight(d - 2, tz);
    Test.assert(!PersonalForegroundReads.fillDue(now));
    connected(now);
    var server = new PersonalTestReads();
    personalTransport(server);
    // An estimate, no window, a reversed window, a window of three dates, and a night 14 days back.
    var kept = Store.day(d - 2);
    kept["rh"] = 55;
    Store.putDay(d - 2, kept);
    Store.putDay(d - 3, {"sl" => 420, "ws" => Clock.start(d - 3, tz) - 3600});
    Store.putDay(d - 4, {"sl" => 420, "ws" => Clock.start(d - 4, tz) + 25200, "we" => Clock.start(d - 4, tz) - 3600});
    Store.putDay(d - 5, {"sl" => 420, "ws" => Clock.start(d - 5, tz) - 3600, "we" => Clock.start(d - 5, tz) + 2 * 86400});
    windowNight(d - PersonalForegroundReads.FILL_DAYS, tz);
    Test.assert(!PersonalForegroundReads.fillDue(now) && !fillNow(now));
    Test.assertEqual(0, server.heartAsked.size());
    // The oldest night of the 14 is due.
    windowNight(d - PersonalForegroundReads.FILL_DAYS + 1, tz);
    Test.assert(PersonalForegroundReads.fillDue(now));
    Test.assert(fillNow(now));
    Test.assertEqual(Clock.iso(d - PersonalForegroundReads.FILL_DAYS), server.heartAsked[0]);
    Test.assertEqual(2, server.heartAsked.size());
    return true;
}

// A fill of nights d - 3 (dates d - 4 and d - 3) and d - 1 (dates d - 2 and d - 1), the date d - 4 failing.
(:debug)
function fillWithADateThatFails(code, body) {
    fresh();
    var now = local(PersonalReads.today(T0), 8, 0);
    var d = PersonalReads.today(now);
    var tz = Clock.offset(now);
    connected(now);
    var server = new PersonalTestReads();
    personalTransport(server);
    windowNight(d - 3, tz);
    windowNight(d - 1, tz);
    for (var i = 1; i <= 4; i++) { server.heart[Clock.iso(d - i)] = dayHeart(d - i, tz, 52); }
    server.heartCode = code;
    if (body == null) { server.heartFails = Clock.iso(d - 4); } else { server.heartBad = Clock.iso(d - 4); }
    Test.assert(fillNow(now));
    return [server, d, now];
}

(:test)
function fillRecordsANightTriedWhenGarminWillNeverAnswerItAndGoesOn(logger as Test.Logger) as Boolean {
    var cases = [[Communications.NETWORK_RESPONSE_TOO_LARGE, null], [400, null], [404, null], [200, "text"]];
    for (var c = 0; c < cases.size(); c++) {
        var run = fillWithADateThatFails(cases[c][0], cases[c][1]);
        var server = run[0];
        var d = run[1];
        // Night d - 3 needed the date that failed, so it has no estimate and is tried; night d - 1 was read.
        Test.assertEqual(3, server.heartAsked.size());
        Test.assertEqual(Clock.iso(d - 4), server.heartAsked[0]);
        Test.assertEqual(Clock.iso(d - 2), server.heartAsked[1]);
        Test.assert(!Store.day(d - 3).hasKey("rh"));
        Test.assertEqual(52, Store.day(d - 1)["rh"]);
        var tried = Store.get("pt");
        Test.assert(tried.size() == 1 && tried[0][0] == d - 3);
        // Nothing is asked on the next open, nor the one after.
        Test.assert(!PersonalForegroundReads.fillDue(run[2] + 600));
        Test.assert(!fillNow(run[2] + 600));
        Test.assertEqual(3, server.heartAsked.size());
    }
    return true;
}

(:test)
function fillTriesAgainLaterWhenTheFailureMayPass(logger as Test.Logger) as Boolean {
    var codes = [500, 503, Communications.BLE_CONNECTION_UNAVAILABLE, 401, 403, 429];
    for (var c = 0; c < codes.size(); c++) {
        var run = fillWithADateThatFails(codes[c], null);
        var server = run[0];
        var d = run[1];
        // The job ends at the first failure; nothing is marked, so the date is asked again. A server error may be
        // the date's own, so the other night is then read ahead of it.
        Test.assertEqual(1, server.heartAsked.size());
        Test.assert(Store.get("pt") == null && !Store.day(d - 3).hasKey("rh") && Store.get("gh") == null);
        server.heartFails = null;
        gateAt(run[2] + 2000);
        Test.assert(PersonalForegroundReads.fillDue(run[2] + 2000));
        Test.assert(fillNow(run[2] + 2000));
        Test.assertEqual(Clock.iso(d - 4), server.heartAsked[codes[c] == 500 || codes[c] == 503 ? 3 : 1]);
        Test.assertEqual(52, Store.day(d - 3)["rh"]);
        Test.assert(Store.get("pt") == null);
    }
    return true;
}

// An import at its heart-rate phase for nights d - 3 and d - 1, the date d - 4 failing.
(:debug)
function importWithADateThatFails(code, body) {
    fresh();
    var now = local(PersonalReads.today(T0), 8, 0);
    var d = PersonalReads.today(now);
    var tz = Clock.offset(now);
    connected(now);
    var server = new PersonalTestReads();
    personalTransport(server);
    windowNight(d - 3, tz);
    windowNight(d - 1, tz);
    for (var i = 1; i <= 4; i++) { server.heart[Clock.iso(d - i)] = dayHeart(d - i, tz, 52); }
    server.heartCode = code;
    if (body == null) { server.heartFails = Clock.iso(d - 4); } else { server.heartBad = Clock.iso(d - 4); }
    Store.put(PersonalForegroundReads.CURSOR, {"end" => d, "first" => d - 4, "next" => d - 4, "phase" => 2, "width" => 5, "revision" => 1});
    var pace = pacing();
    Test.assert(PersonalForegroundReads.history(now, null, null, false, true, false));
    pace.drain();
    return [server, d, now];
}

(:test)
function importMarksADateGarminWillNeverAnswerReadAndGoesOn(logger as Test.Logger) as Boolean {
    var cases = [[Communications.NETWORK_RESPONSE_TOO_LARGE, null], [400, null], [404, null], [200, "text"]];
    for (var c = 0; c < cases.size(); c++) {
        var run = importWithADateThatFails(cases[c][0], cases[c][1]);
        var server = run[0];
        var d = run[1];
        Test.assertEqual(3, server.heartAsked.size());
        Test.assertEqual(Clock.iso(d - 4), server.heartAsked[0]);
        Test.assertEqual(Clock.iso(d - 2), server.heartAsked[1]);
        Test.assert(!Store.day(d - 3).hasKey("rh"));
        Test.assertEqual(52, Store.day(d - 1)["rh"]);
        // The import went past phase 2, to Fitness Age.
        var cursor = Store.get(PersonalForegroundReads.CURSOR);
        Test.assert(cursor == null || cursor["phase"] >= 3);
    }
    return true;
}

(:test)
function readAgainTriesEveryNightAgainIncludingOnesAlreadyTriedWithoutAnEstimate(logger as Test.Logger) as Boolean {
    // Garmin answers 404 for date d - 4, so the import marks night d - 3 as tried without an estimate.
    var run = importWithADateThatFails(404, null);
    var server = run[0];
    var d = run[1];
    var now = run[2];
    Test.assert(!Store.day(d - 3).hasKey("rh") && Store.get("pt")[0][0] == d - 3);
    // The date answers now, and Read again starts: the mark is gone, so the night is read.
    server.heartFails = null;
    gateAt(now + 2000);
    var pace = pacing();
    Test.assert(PersonalForegroundReads.history(now + 2000, null, null, false, true, true));
    Test.assert(Store.get("pt") == null);
    pace.drain();
    Test.assertEqual(52, Store.day(d - 3)["rh"]);
    return true;
}

(:test)
function importKeepsItsPlaceWhenTheFailureMayPass(logger as Test.Logger) as Boolean {
    var codes = [500, Communications.BLE_CONNECTION_UNAVAILABLE, 401, 403, 429];
    for (var c = 0; c < codes.size(); c++) {
        var run = importWithADateThatFails(codes[c], null);
        var server = run[0];
        var d = run[1];
        Test.assertEqual(1, server.heartAsked.size());
        var cursor = Store.get(PersonalForegroundReads.CURSOR);
        Test.assert(cursor["phase"] == 2 && cursor["next"] == d - 4);
        Test.assert(!Store.day(d - 3).hasKey("rh") && Store.get("pt") == null);
    }
    return true;
}

// A night of day `d` with a window and the heart rate for its two dates, 52 bpm for 30 minutes inside it.
(:debug)
function fillableNight(server, d, tz) {
    windowNight(d, tz);
    server.heart[Clock.iso(d - 1)] = dayHeart(d - 1, tz, null);
    server.heart[Clock.iso(d)] = dayHeart(d, tz, 52);
}

(:test)
function fillTakesALateWindowAfterAnImportThatCompletedWithoutOne(logger as Test.Logger) as Boolean {
    fresh();
    var now = local(PersonalReads.today(T0), 8, 0);
    var d = PersonalReads.today(now);
    var tz = Clock.offset(now);
    connected(now);
    var server = new PersonalTestReads();
    personalTransport(server);
    // Garmin gave night d - 2 no window when the import read it.
    Store.putDay(d - 2, {"sl" => 420, "hv" => 50});
    Store.put(PersonalForegroundReads.CURSOR, {"end" => d, "first" => d - 59, "next" => d - 59, "phase" => 2, "width" => 5, "revision" => 1});
    var pace = pacing();
    Test.assert(PersonalForegroundReads.history(now, null, null, false, true, false));
    pace.drain();
    Test.assert(Store.get(PersonalForegroundReads.CURSOR)["phase"] >= 3 && server.heartAsked.size() == 0 && !PersonalForegroundReads.fillDue(now + 2000));
    // The window arrives later, and the next open takes the night.
    fillableNight(server, d - 2, tz);
    gateAt(now + 2000);
    Test.assert(PersonalForegroundReads.fillDue(now + 2000));
    Test.assert(fillNow(now + 2000));
    Test.assertEqual(52, Store.day(d - 2)["rh"]);
    return true;
}

(:test)
function fillTakesALateWindowAfterANewerNightWasFilled(logger as Test.Logger) as Boolean {
    fresh();
    var now = local(PersonalReads.today(T0), 8, 0);
    var d = PersonalReads.today(now);
    var tz = Clock.offset(now);
    connected(now);
    var server = new PersonalTestReads();
    personalTransport(server);
    fillableNight(server, d - 1, tz);
    Test.assert(fillNow(now));
    Test.assertEqual(52, Store.day(d - 1)["rh"]);
    var asked = server.heartAsked.size();
    // The window of an older night arrives only now.
    fillableNight(server, d - 3, tz);
    gateAt(now + 2000);
    Test.assert(PersonalForegroundReads.fillDue(now + 2000));
    Test.assert(fillNow(now + 2000));
    Test.assertEqual(52, Store.day(d - 3)["rh"]);
    Test.assertEqual(asked + 2, server.heartAsked.size());
    Test.assertEqual(Clock.iso(d - 4), server.heartAsked[asked]);
    return true;
}

(:test)
function fillTriesACorrectedWindowAgainButNeverTheSameOneTwice(logger as Test.Logger) as Boolean {
    fresh();
    var now = local(PersonalReads.today(T0), 8, 0);
    var d = PersonalReads.today(now);
    var tz = Clock.offset(now);
    connected(now);
    var server = new PersonalTestReads();
    personalTransport(server);
    // Garmin has no heart rate for the night: it is read, gets no estimate, and is tried for this window.
    windowNight(d - 2, tz);
    Test.assert(fillNow(now));
    Test.assertEqual(2, server.heartAsked.size());
    Test.assert(!Store.day(d - 2).hasKey("rh") && !PersonalForegroundReads.fillDue(now + 2000));
    gateAt(now + 2000);
    Test.assert(!fillNow(now + 2000));
    Test.assertEqual(2, server.heartAsked.size());
    // Garmin corrects the start of the window, and the heart rate is there now.
    var night = Store.day(d - 2);
    night["ws"] = night["ws"] - 3600;
    Store.putDay(d - 2, night);
    server.heart[Clock.iso(d - 3)] = dayHeart(d - 3, tz, null);
    server.heart[Clock.iso(d - 2)] = dayHeart(d - 2, tz, 52);
    Test.assert(PersonalForegroundReads.fillDue(now + 4000));
    gateAt(now + 4000);
    Test.assert(fillNow(now + 4000));
    Test.assertEqual(4, server.heartAsked.size());
    Test.assertEqual(52, Store.day(d - 2)["rh"]);
    // A corrected end alone is a new window too.
    windowNight(d - 1, tz);
    server.heart.remove(Clock.iso(d - 2));
    gateAt(now + 6000);
    Test.assert(fillNow(now + 6000));
    Test.assert(!Store.day(d - 1).hasKey("rh") && !PersonalForegroundReads.fillDue(now + 7000));
    night = Store.day(d - 1);
    night["we"] = night["we"] - 1800;
    Store.putDay(d - 1, night);
    Test.assert(PersonalForegroundReads.fillDue(now + 8000));
    return true;
}

// A fill of the nights d - 2 to d with the process killed after `done` steps of the settlement it owes (-1: before any);
// a new process then holds what storage kept. Two of those days have no Recovery until they are settled.
(:debug)
function fillCutShort(done) {
    fresh();
    var now = local(PersonalReads.today(T0), 8, 0);
    var d = PersonalReads.today(now);
    var tz = Clock.offset(now);
    connected(now);
    var server = new PersonalTestReads();
    personalTransport(server);
    for (var i = 22; i > 2; i--) { Store.putDay(d - i, {"hv" => 40 + i % 5, "rh" => 55, "sl" => 420, "nd" => 450}); }
    for (var i = 2; i >= 0; i--) {
        var night = {"hv" => 50, "sl" => 420, "nd" => 450,
            "ws" => Clock.start(d - i, tz) - 3600, "we" => Clock.start(d - i, tz) + 25200};
        if (i == 1) { night["rc"] = 1; }
        Store.putDay(d - i, night);
    }
    for (var i = 3; i >= 0; i--) { server.heart[Clock.iso(d - i)] = dayHeart(d - i, tz, 52); }
    var pace = pacing();
    Test.assert(PersonalForegroundReads.fill(now, null, false, true));
    // The last estimate is saved, then settlement starts: one day to a step.
    while (pace.queue.size() > 0 && Store.day(d)["rh"] == null) { pace.next(); }
    for (var i = 0; i < done && pace.queue.size() > 0; i++) { pace.next(); }
    var kept = Store.fake;
    fresh();
    Store.fake = kept;
    Store.keep = true;
    Store.flush();
    return [d, now, server];
}

// The first open of a new process: nothing else is due, so no request is made.
(:debug)
function openQuietly(d, now) {
    var net = new Stalled();
    Connect.transport = net;
    WeightTestData.held(d, now + 600);
    Store.put(PersonalForegroundReads.IMPORTED, {"end" => d, "revision" => 1});
    Store.put("personalMorning", d);
    Store.put("fx", now + 600);
    gateAt(now + 600);
    PersonalAppHost.enter();
    var pace = pacing();
    PersonalAppHost.opening(now + 600);
    pace.drain();
    return net;
}

(:test)
function aFillCutOffBeforeItsSettlementIsSettledAtTheNextOpenWithoutARequest(logger as Test.Logger) as Boolean {
    var run = fillCutShort(-1);
    var d = run[0];
    Test.assertEqual(d - 2, Store.get("fillSettle"));
    // Its estimates are saved and its Recovery is not; the service has nothing to settle for it.
    Test.assert(Store.day(d - 2)["rh"] == 52 && Store.day(d)["rh"] == 52);
    Test.assert(Store.day(d - 2)["rc"] == null && Store.day(d)["rc"] == null && Store.get("personalSettle") == null);
    var net = openQuietly(d, run[1]);
    Test.assert(Store.get("fillSettle") == null && net.calls == 0);
    Test.assert(Store.day(d - 2)["rc"] != null && Store.day(d - 1)["rc"] == 1 && Store.day(d)["rc"] != null);
    Test.assertEqual(Store.day(d)["rc"], SnapText.get()["r"]);
    return true;
}

(:test)
function aFillCutOffPartwayThroughItsSettlementFinishesItAtTheNextOpen(logger as Test.Logger) as Boolean {
    var run = fillCutShort(1);
    var d = run[0];
    // The first day is settled, the rest are not, and the journal says where to start again.
    Test.assert(Store.get("fillSettle") == d - 2 && Store.day(d - 2)["rc"] != null && Store.day(d)["rc"] == null);
    var net = openQuietly(d, run[1]);
    Test.assert(Store.get("fillSettle") == null && net.calls == 0);
    Test.assert(Store.day(d - 1)["rc"] == 1 && Store.day(d)["rc"] != null);
    Test.assertEqual(Store.day(d)["rc"], SnapText.get()["r"]);
    return true;
}

(:test)
function aMorningReadSettlesItsOwnTwoDaysAndLeavesAFillsNightsToTheFill(logger as Test.Logger) as Boolean {
    var run = fillCutShort(-1);
    var d = run[0];
    var now = run[1];
    // A morning read with new HRV for last night and today, in a new process.
    var server = new PersonalTestReads();
    personalTransport(server);
    gateAt(now + 600);
    Test.assert(PersonalForegroundReads.sync(now + 600, null, false, true));
    // Its own two days are settled; the fill's earlier night keeps its journal and waits for Recovery.
    Test.assert(Store.day(d - 1)["rc"] != 1 && Store.day(d)["rc"] != null);
    Test.assert(Store.day(d - 2)["rc"] == null && Store.get("fillSettle") == d - 2 && Store.get("personalSettle") == null);
    return true;
}

(:test)
function anInvalidSleepWindowReplacesTheOldOneAndKeepsTheEstimate(logger as Test.Logger) as Boolean {
    var server = syncDay(true);
    var now = Nav.clock;
    var d = PersonalReads.today(now);
    passOver(NIGHT, NIGHT + 28800, [[NIGHT + 10800, NIGHT + 12600, 8]]);
    server.window = [NIGHT, NIGHT + 28800];
    Test.assert(PersonalForegroundReads.sync(now, null, false, true));
    var row = Store.day(d);
    Test.assert(row["rh"] == 55 && row["ws"] == NIGHT && row["we"] == NIGHT + 28800);
    // A reply with no sleep row, or one that only has a recommendation, leaves the window alone.
    server.window = null;
    gateAt(now + 120);
    Test.assert(PersonalForegroundReads.sync(now + 120, null, false, true));
    server.baseline = 480;
    gateAt(now + 240);
    Test.assert(PersonalForegroundReads.sync(now + 240, null, false, true));
    row = Store.day(d);
    Test.assert(row["ws"] == NIGHT && row["we"] == NIGHT + 28800 && row["rh"] == 55);
    server.baseline = null;
    // A sleep row whose window is reversed, or missing, retires it, and the estimate stays.
    var kinds = [:reversed, :missing];
    for (var k = 0; k < kinds.size(); k++) {
        server.badWindow = kinds[k];
        gateAt(now + 480 + k * 300);
        Test.assert(PersonalForegroundReads.sync(now + 480 + k * 300, null, false, true));
        row = Store.day(d);
        Test.assert(row["rh"] == 55 && row["ws"] == 0 && row["we"] == 0);
        // The next good reply brings the window back.
        server.window = [NIGHT, NIGHT + 28800];
        server.badWindow = null;
        gateAt(now + 600 + k * 300);
        Test.assert(PersonalForegroundReads.sync(now + 600 + k * 300, null, false, true));
        Test.assert(Store.day(d)["ws"] == NIGHT);
    }
    return true;
}

(:test)
function aNightWhoseWindowWasRetiredIsNotFilled(logger as Test.Logger) as Boolean {
    var server = syncDay(true);
    var now = Nav.clock;
    var d = PersonalReads.today(now);
    // A window the ring doesn't cover: no estimate, so the fill would take the night.
    server.window = [NIGHT, NIGHT + 28800];
    Test.assert(PersonalForegroundReads.sync(now, null, false, true));
    Test.assert(!Store.day(d).hasKey("rh") && Store.day(d)["ws"] == NIGHT);
    Test.assert(PersonalForegroundReads.fillDue(now + 600));
    // Garmin's corrected reply has no usable window.
    server.badWindow = :missing;
    gateAt(now + 120);
    Test.assert(PersonalForegroundReads.sync(now + 120, null, false, true));
    Test.assert(!PersonalForegroundReads.fillDue(now + 600));
    Test.assert(!fillNow(now + 600));
    Test.assertEqual(0, server.heartAsked.size());
    return true;
}

// The estimate for a night's pairs, from the steps `take` queues; also how many steps it took.
(:debug)
function takeNight(nights, date, pairs, next) {
    var pace = pacing();
    var holder = new Probe();
    nights.take(date, {"heartRateValues" => pairs}, next, new Lang.Method(holder, :hear));
    pace.drain();
    return [holder.seen, pace.steps];
}

(:test)
function allDayFollowsLocalDatesAtNonZeroOffsets(logger as Test.Logger) as Boolean {
    var offsets = [-18000, 19800, 45900, -34200];
    for (var i = 0; i < offsets.size(); i++) {
        fresh();
        var tz = offsets[i];
        var d = 20800;
        var start = Clock.start(d, tz);
        // 23:00 on the evening before to 07:00: two local dates, whatever the dates are in UTC.
        Store.putDay(d, {"ws" => start - 3600, "we" => start + 25200});
        var nights = new PersonalForegroundReads.PersonalAllDay(d, d, tz);
        Test.assertEqual(d - 1, nights.wanted(0));
        var evening = takeNight(nights, d - 1, heartPairs(start - 86400, start, start - 3600, start - 1800, 55), 0);
        Test.assertEqual(0, evening[0][0].size());
        Test.assertEqual(d, nights.wanted(0));
        var morning = takeNight(nights, d, heartPairs(start, start + 86400, start + 3600, start + 5400, 51), 0);
        // The window's lowest 30 minutes are the morning's.
        Test.assertEqual(1, morning[0][0].size());
        Test.assertEqual(d, morning[0][0][0][0]);
        Test.assertEqual(51, morning[0][0][0][1]);
        // 00:30 to 07:30 is one local date, though two in UTC when the offset is east of +07:30 or west of -00:30.
        Store.putDay(d, {"ws" => start + 1800, "we" => start + 27000});
        var single = new PersonalForegroundReads.PersonalAllDay(d, d, tz);
        Test.assertEqual(d, single.wanted(0));
        var only = takeNight(single, d, heartPairs(start, start + 86400, start + 7200, start + 9000, 49), 0);
        Test.assertEqual(49, only[0][0][0][1]);
        Test.assert(single.wanted(d + 1) == null);
    }
    return true;
}

(:test)
function allDayEstimatesTheLongestWindowsInStepsEachOfWhichIsSmall(logger as Test.Logger) as Boolean {
    var tz = Clock.offset(local(PersonalReads.today(T0), 8, 0));
    var cases = [[43200, 0, 51], [86400, 3600 * 3, 50]];
    for (var i = 0; i < cases.size(); i++) {
        fresh();
        var d = 20800;
        var start = Clock.start(d, tz);
        // The window ends at 07:00 on day d, 12 or 24 hours long (from a bin boundary, which a 24 h window needs).
        var we = (start + 25200) / 120 * 120;
        var ws = we - cases[i][0];
        Store.putDay(d, {"ws" => ws, "we" => we});
        var nights = new PersonalForegroundReads.PersonalAllDay(d, d, tz);
        // The dip is 30 minutes inside the window, on the first date for the 24 h window and the second for the 12 h.
        var dip = i == 0 ? start + 3600 : ws + cases[i][1];
        var first = takeNight(nights, d - 1, heartPairs(start - 86400, start, dip, dip + 1800, cases[i][2]), 0);
        Test.assertEqual(0, first[0][0].size());
        var second = takeNight(nights, d, heartPairs(start, start + 86400, dip, dip + 1800, cases[i][2]), 0);
        Test.assertEqual(1, second[0][0].size());
        Test.assertEqual(cases[i][2], second[0][0][0][1]);
        // 1,440 readings and up to 700 windows are never one step.
        Test.assert(second[1] >= (i == 0 ? 10 : 14));
    }
    return true;
}

(:test)
function allDayTrimsAWindowToItsWholeBinsWhateverItsOffset(logger as Test.Logger) as Boolean {
    var d = 20800;
    var start = Clock.start(d, 0);
    // The window ends at 07:00 on day d, a bin boundary plus the offset. It is 24 h long, or 24 h less two minutes,
    // from a second before the end of its first bin: 721 bins are touched, 719 or 720 are whole.
    var cases = [[1, 86400], [1, 86400 - 118], [0, 86400], [60, 86400 - 60]];
    for (var i = 0; i < cases.size(); i++) {
        fresh();
        var we = start + 25200 + cases[i][0];
        var ws = we - cases[i][1];
        Store.putDay(d, {"ws" => ws, "we" => we});
        var nights = new PersonalForegroundReads.PersonalAllDay(d, d, 0);
        var first = takeNight(nights, d - 1, heartPairs(start - 86400, start, start + 3600, start + 5400, 50), 0);
        Test.assertEqual(0, first[0][0].size());
        var second = takeNight(nights, d, heartPairs(start, start + 86400, start + 3600, start + 5400, 50), 0);
        Test.assertEqual(1, second[0][0].size());
        Test.assertEqual(50, second[0][0][0][1]);
        // The ring holds 720 bins, so the same window from the collector has no estimate when it touches more.
        passOver(ws, we, [[start + 3600, start + 5400, 9]]);
        var touched = (we + 119) / 120 - ws / 120;
        Test.assert(touched == 721 || touched == 720);
        Test.assert((Overnight.fromRing(ws, we) == null) == (touched == 721));
    }
    return true;
}

(:test)
function aReadingAtTheStartOfAWindowCountsAndOneAtItsEndDoesNotOnEitherPath(logger as Test.Logger) as Boolean {
    var d = 20800;
    var start = Clock.start(d, 0);
    var ws = start + 7200;
    var we = ws + 1800;
    // 40 bpm exactly at the start, 60 bpm in the 14 bins after it and 30 bpm exactly at the end (the next bin's).
    fresh();
    Overnight.open();
    Overnight.add(ws, 40);
    for (var i = 1; i < 15; i++) { Overnight.add(ws + i * 120, 60); }
    Overnight.add(we, 30);
    Overnight.close();
    Test.assertEqual(59, Overnight.fromRing(ws, we));
    // A window that starts one bin later has that reading inside it: 14 at 60 and one at 30.
    Test.assertEqual(58, Overnight.fromRing(ws + 120, we + 120));
    fresh();
    Store.putDay(d, {"ws" => ws, "we" => we});
    var pairs = [[ws.toLong() * 1000, 40]];
    for (var i = 1; i < 15; i++) { pairs.add([(ws + i * 120).toLong() * 1000, 60]); }
    pairs.add([we.toLong() * 1000, 30]);
    var night = takeNight(new PersonalForegroundReads.PersonalAllDay(d, d, 0), d, pairs, 0);
    Test.assertEqual(1, night[0][0].size());
    Test.assertEqual(59, night[0][0][0][1]);
    Store.putDay(d, {"ws" => ws + 120, "we" => we + 120});
    night = takeNight(new PersonalForegroundReads.PersonalAllDay(d, d, 0), d, pairs, 0);
    Test.assertEqual(58, night[0][0][0][1]);
    return true;
}

// An import of the last 60 days stopped after `steps` timer steps as if the app closed; a new process then holds what
// storage kept.
(:debug)
function importCutShort(steps) {
    fresh();
    var now = local(PersonalReads.today(T0), 8, 0);
    var d = PersonalReads.today(now);
    var tz = Clock.offset(now);
    connected(now);
    var server = new PersonalTestReads();
    personalTransport(server);
    var pace = pacing();
    Test.assert(PersonalForegroundReads.history(now, null, null, false, true, false));
    for (var i = 0; i < steps && pace.queue.size() > 0; i++) { pace.next(); }
    Test.assert(Store.get(PersonalForegroundReads.CURSOR) != null);
    var kept = Store.fake;
    fresh();
    Store.fake = kept;
    Store.keep = true;
    Store.flush();
    return [d, now, server];
}

(:test)
function anImportCutOffByTheAppClosingStartsAgainByItselfWhenTheGateOpens(logger as Test.Logger) as Boolean {
    var run = importCutShort(3);
    var now = run[1];
    run[2].vo2 = true;
    var net = personalTransport(run[2]);
    // Opened again half a minute later: the cut-off job still holds the gate, so nothing is asked yet.
    gateAt(now + 30);
    PersonalAppHost.enter();
    var retry = new QueuedPace();
    PersonalAppHost.retryPace = retry;
    var pace = pacing();
    PersonalAppHost.opening(now + 30);
    Test.assertEqual(0, net.calls.size());
    Test.assertEqual(1, retry.queue.size());
    // The account keeps its choices while it waits; the dashboard says the nights are being read.
    Test.assert(!PersonalAppHost.actions.historyVisible());
    Test.assertEqual("Reading your nights", PersonalAppHost.status(now + 30));
    // Still held a minute later: it waits again, without asking.
    gateAt(now + 60);
    retry.next();
    Test.assertEqual(0, net.calls.size());
    Test.assertEqual(1, retry.queue.size());
    // Once the hold has run out it takes up the import where it stopped, with no one pressing anything.
    gateAt(now + Connect.HOLD + 1);
    retry.next();
    pace.drain();
    Test.assert(net.calls.size() > 0);
    Test.assert(Store.get(PersonalForegroundReads.CURSOR) == null && Store.get(PersonalForegroundReads.IMPORTED) != null);
    Test.assert(!PersonalForegroundReads.historyDue(now + 300) && retry.queue.size() == 0);
    Test.assert(PersonalAppHost.status(now + 300) == null || !PersonalAppHost.status(now + 300).equals("Reading your nights"));
    return true;
}

(:test)
function aFirstImportDoesNotWaitForTheRoutineMorningRead(logger as Test.Logger) as Boolean {
    fresh();
    var now = local(PersonalReads.today(T0), 3, 0);
    connected(now);
    var net = new Stalled();
    Connect.transport = net;
    PersonalAppHost.enter();
    PersonalAppHost.retryPace = new QueuedPace();
    PersonalAppHost.opening(now);
    PersonalAppHost.resume();
    Test.assertEqual(1, net.calls);
    Test.assert(Store.get(PersonalForegroundReads.CURSOR) != null && Store.get("ga") == null && PersonalForegroundReads.due(now, true));
    Test.assert(!PersonalForegroundReads.opening(now, null) && net.calls == 1);
    net.reply.invoke(500, null);
    Test.assert(PersonalAppHost.actions.historyRetry() && PersonalAppHost.retryPace.queue.size() == 1);
    return true;
}

// An import at its heart-rate phase for the nights d - 3 and d - 1, the date d - 4 failing with `code` and the
// Garmin account screen's own actions driving it.
(:debug)
function importFailingForTheAccount(code) {
    fresh();
    var now = local(PersonalReads.today(T0), 8, 0);
    var d = PersonalReads.today(now);
    var tz = Clock.offset(now);
    connected(now);
    var server = new PersonalTestReads();
    personalTransport(server);
    windowNight(d - 3, tz);
    windowNight(d - 1, tz);
    for (var i = 1; i <= 4; i++) { server.heart[Clock.iso(d - i)] = dayHeart(d - i, tz, 52); }
    server.heartCode = code;
    server.heartFails = Clock.iso(d - 4);
    server.vo2 = true;
    Store.put(PersonalForegroundReads.CURSOR, {"end" => d, "first" => d - 4, "next" => d - 4, "phase" => 2, "width" => 5, "revision" => 1});
    PersonalAppHost.enter();
    PersonalAppHost.retryPace = new QueuedPace();
    return [server, d, now, pacing()];
}

(:test)
function anImportThatFailsMidwayStartsAgainByItself(logger as Test.Logger) as Boolean {
    var codes = [Communications.BLE_CONNECTION_UNAVAILABLE, 500, 503];
    for (var c = 0; c < codes.size(); c++) {
        var run = importFailingForTheAccount(codes[c]);
        var server = run[0];
        var d = run[1];
        var now = run[2];
        var actions = PersonalAppHost.actions;
        Test.assert(actions.history(now, false));
        run[3].drain();
        Test.assertEqual(1, server.heartAsked.size());
        Test.assertEqual("Couldn't read your nights", actions.historyStatus()[0]);
        Test.assertEqual("Trying again shortly.", actions.historyStatus()[1]);
        Test.assertEqual(1, PersonalAppHost.retryPace.queue.size());
        // The date answers on the second try, and the import goes on from there to its end.
        server.heartFails = null;
        gateAt(now + Connect.GAP + 1);
        PersonalAppHost.retryPace.next();
        run[3].drain();
        Test.assertEqual(52, Store.day(d - 3)["rh"]);
        Test.assertEqual(52, Store.day(d - 1)["rh"]);
        Test.assert(Store.get(PersonalForegroundReads.CURSOR) == null && actions.historyDone());
    }
    return true;
}

(:test)
function aRetryTheGateHoldsBackGivesTheAccountItsChoicesBack(logger as Test.Logger) as Boolean {
    var run = importFailingForTheAccount(500);
    var now = run[2];
    var actions = PersonalAppHost.actions;
    var retry = PersonalAppHost.retryPace;
    Test.assert(actions.history(now, false));
    run[3].drain();
    Test.assert(actions.historyRetry() && actions.historyVisible());
    // The try comes within a minute of the last request: it waits again, with the account's choices shown.
    gateAt(now + 1);
    retry.next();
    Test.assert(!actions.historyVisible() && !actions.historyRetry() && retry.queue.size() == 1);
    run[0].heartFails = null;
    gateAt(now + Connect.GAP + 1);
    retry.next();
    run[3].drain();
    Test.assert(Store.get(PersonalForegroundReads.CURSOR) == null && actions.historyDone());
    return true;
}

(:test)
function anImportThatKeepsFailingStopsStartingAgainAndLeavesItToThePerson(logger as Test.Logger) as Boolean {
    var run = importFailingForTheAccount(500);
    var now = run[2];
    var actions = PersonalAppHost.actions;
    var retry = PersonalAppHost.retryPace;
    Test.assert(actions.history(now, false));
    run[3].drain();
    // Three tries by itself, each after the gate allows one.
    for (var i = 1; i <= 3; i++) {
        Test.assertEqual(1, retry.queue.size());
        gateAt(now + i * 100);
        retry.next();
        run[3].drain();
        Test.assertEqual(i + 1, run[0].heartAsked.size());
    }
    Test.assertEqual(0, retry.queue.size());
    Test.assertEqual("Your saved data is safe.", actions.historyStatus()[1]);
    Test.assert(actions.historyRetry() && Store.get(PersonalForegroundReads.CURSOR) != null);
    // The next open takes it up again.
    run[0].heartFails = null;
    gateAt(now + 1000);
    PersonalAppHost._opened = false;
    PersonalAppHost.opening(now + 1000);
    run[3].drain();
    Test.assertEqual(52, Store.day(run[1] - 3)["rh"]);
    Test.assert(Store.get(PersonalForegroundReads.CURSOR) == null);
    return true;
}

(:test)
function aThrottledImportWaitsOutGarminsBackoffThenStartsAgain(logger as Test.Logger) as Boolean {
    var run = importFailingForTheAccount(429);
    var server = run[0];
    var now = run[2];
    var actions = PersonalAppHost.actions;
    var retry = PersonalAppHost.retryPace;
    Test.assert(actions.history(now, false));
    run[3].drain();
    Test.assertEqual("Garmin asked to wait", actions.historyStatus()[0]);
    Test.assertEqual(1, retry.queue.size());
    server.heartFails = null;
    // Each try during the backoff finds the gate closed, asks nothing and waits again.
    gateAt(now + Connect.BACKOFF / 2);
    retry.next();
    Test.assertEqual(1, server.heartAsked.size());
    Test.assertEqual(1, retry.queue.size());
    Test.assertEqual("Garmin asked to wait", actions.historyStatus()[0]);
    gateAt(now + Connect.BACKOFF + 1);
    retry.next();
    run[3].drain();
    Test.assertEqual(52, Store.day(run[1] - 3)["rh"]);
    Test.assert(Store.get(PersonalForegroundReads.CURSOR) == null);
    return true;
}

(:test)
function theAccountScreenSaysWhichPartOfTheImportIsRunning(logger as Test.Logger) as Boolean {
    var run = importFailingForTheAccount(500);
    var server = run[0];
    server.heartFails = null;
    var actions = PersonalAppHost.actions;
    Test.assert(actions.history(run[2], false));
    Test.assertEqual("Reading heart rate", actions.historyStatus()[0]);
    Test.assertEqual("Day 2 of 5.", actions.historyStatus()[1]);
    run[3].drain();
    Test.assert(PersonalForegroundReads.stage == null);
    Test.assert(actions.historyDone());
    return true;
}

// A first import of 60 days in which Garmin answers every day and two have no sleep (the watch was not worn).
(:debug)
function importOfSixtyDaysWithTwoEmpty() {
    fresh();
    var now = local(PersonalReads.today(T0), 8, 0);
    var d = PersonalReads.today(now);
    connected(now);
    var server = new PersonalTestReads();
    server.everyNight = true;
    server.vo2 = true;
    server.noSleep = [Clock.iso(d - 20), Clock.iso(d - 40)];
    personalTransport(server);
    PersonalAppHost.enter();
    PersonalAppHost.retryPace = new QueuedPace();
    return [d, now, pacing(), server];
}

(:test)
function anImportCountsTheDaysGarminAnsweredAndShowsItsProgress(logger as Test.Logger) as Boolean {
    var run = importOfSixtyDaysWithTwoEmpty();
    var actions = PersonalAppHost.actions;
    Test.assertEqual("Ask Garmin now", Menu.line(run[1]));
    Test.assert(actions.history(run[1], false));
    Test.assertEqual("Reading your nights", actions.historyStatus()[0]);
    Test.assertEqual("1 of 60 days", actions.historyStatus()[1]);
    run[2].next();
    run[2].next();
    Test.assertEqual("3 of 60 days", actions.historyStatus()[1]);
    return true;
}

(:test)
function anImportOfSixtyDaysWithTwoEmptyShowsAllSixtyAndTheTimeItEnded(logger as Test.Logger) as Boolean {
    var run = importOfSixtyDaysWithTwoEmpty();
    var d = run[0];
    var actions = PersonalAppHost.actions;
    Test.assert(actions.history(run[1], false));
    run[2].drain();
    var read = Store.get(PersonalForegroundReads.IMPORTED);
    Test.assertEqual(60, read["days"]);
    Test.assertEqual(58, read["nights"]);
    // The import reads the whole weight window too, past the 60 nights.
    var weights = Weight.load(Weight.revision());
    Test.assert(!Weight.unread(weights, d) && weights["days"].size() == Weight.DAYS);
    Test.assert(Store.get(PersonalForegroundReads.CURSOR) == null && PersonalForegroundReads.stage == null);
    // Complete, with the days that had no sleep named plainly, and the time it ended, with no second sync.
    Test.assert(actions.historyVisible() && actions.historyDone() && !actions.historyRetry());
    var status = actions.historyStatus();
    Test.assertEqual(3, status.size());
    Test.assertEqual("All 60 days read", status[0]);
    Test.assertEqual("2 without sleep", status[1]);
    Test.assertEqual("Last 08:00", status[2]);
    Test.assertEqual("Not in 08:00", Menu.line(run[1]));
    // A day without sleep stays without data: no night, and not zero.
    for (var i = 0; i < 2; i++) {
        var empty = Store.day(d - 20 - 20 * i);
        Test.assert(empty == null || (!empty.hasKey("sl") && !empty.hasKey("hv") && !empty.hasKey("rh")));
    }
    Test.assertEqual(420, Store.day(d - 21)["sl"]);
    // Back shows the account again.
    Test.assert(actions.dismissHistory() && !actions.historyVisible());
    return true;
}

(:test)
function upgradingAnOlderImportKeepsItsCursorWithoutInventingADayCount(logger as Test.Logger) as Boolean {
    var run = importCutShort(8);
    var now = run[1] + Connect.HOLD + 1;
    var cursor = Store.get(PersonalForegroundReads.CURSOR);
    Test.assert(cursor["phase"] == 0 && cursor["next"] > cursor["first"]);
    var nextRequest = cursor.hasKey("batch") ? cursor["last"] + 1 : cursor["next"];
    // This was written before the app tracked how many days Garmin answered.
    cursor.remove("days");
    Store.put(PersonalForegroundReads.CURSOR, cursor);
    run[2].vo2 = true;
    var net = personalTransport(run[2]);
    gateAt(now);
    PersonalAppHost.enter();
    var pace = pacing();
    PersonalAppHost.opening(now);
    pace.drain();
    Test.assertEqual(1, net.count("startDate=" + Clock.iso(nextRequest)));
    Test.assertEqual(0, net.count("startDate=" + Clock.iso(cursor["first"])));
    var read = Store.get(PersonalForegroundReads.IMPORTED);
    Test.assert(Store.get(PersonalForegroundReads.CURSOR) == null && PersonalReads.record()["revision"] == 1);
    Test.assert(read != null && read["end"] == run[0] && read["days"] == null);
    Test.assertEqual("Up to date", PersonalAppHost.actions.historyStatus()[0]);
    return true;
}

(:test)
function aResumedImportCountsTheDaysItAnsweredBeforeItWasCutOff(logger as Test.Logger) as Boolean {
    var run = importOfSixtyDaysWithTwoEmpty();
    var d = run[0];
    var now = run[1];
    Test.assert(PersonalForegroundReads.history(now, null, null, false, true, false));
    for (var i = 0; i < 20; i++) { run[2].next(); }
    var answered = Store.get(PersonalForegroundReads.CURSOR)["days"];
    Test.assert(answered >= 21 && answered < 60);
    var kept = Store.fake;
    var server = new PersonalTestReads();
    server.everyNight = true;
    server.vo2 = true;
    server.noSleep = [Clock.iso(d - 20), Clock.iso(d - 40)];
    fresh();
    Store.fake = kept;
    Store.keep = true;
    Store.flush();
    personalTransport(server);
    gateAt(now + Connect.HOLD + 1);
    PersonalAppHost.enter();
    PersonalAppHost.retryPace = new QueuedPace();
    var pace = pacing();
    PersonalAppHost.opening(now + Connect.HOLD + 1);
    pace.drain();
    var read = Store.get(PersonalForegroundReads.IMPORTED);
    Test.assertEqual(60, read["days"]);
    Test.assertEqual(58, read["nights"]);
    Test.assertEqual("All 60 days read", PersonalAppHost.actions.historyStatus()[0]);
    return true;
}

(:test)
function appThisMorningTakesButtonsAndTouchTogether(logger as Test.Logger) as Boolean {
    fresh();
    var d = PersonalReads.today(Nav.now());
    Store.put(Pages.MorningPage.KEY, [[d - 1, 14460, 1, 1, 0, null, 0, null, null, null, null, 200, 30000, null],
        [d, 14460, 2, 1, 0, null, 0, 27600, null, null, null, 200, 30000, null]]);
    var view = new Pages.MorningPage.MorningView();
    var input = new Pages.MorningPage.MorningDelegate(view);
    Test.assert(wrote(view, "Sleep data") && wrote(view, "07:40") && wrote(view, "not in") && !wrote(view, "1 unanswered"));
    // Details by touch, another morning by button, back to that morning's answer.
    Test.assert(!input.onSelect());
    view.tap(130, 100);
    Test.assert(!view.details);
    view.tap(130, 224);
    Test.assert(view.details && wrote(view, "1 unanswered"));
    input.onNextPage();
    Test.assert(view.page == 1 && view.details);
    input.onBack();
    Test.assert(!view.details && view.page == 1 && wrote(view, "No sleep or HRV"));
    // And by the button alone.
    input.onPreviousPage();
    Test.assert(pressStart(input) && view.details && view.page == 0);
    return true;
}

(:test)
function weightCheckInTapsTheActionItShows(logger as Test.Logger) as Boolean {
    fresh();
    for (var at = 0; at < 3; at++) {
        LayoutPages.setup(:usual, 7, 20, :empty, {"weightFixture" => :nudge});
        var view = new Weight.CheckIn();
        view.onShow();
        // The buttons' focus stays on the first; the tap answers what it lands on.
        Test.assert(wrote(view, "since weigh-in, 15 Oct") && wrote(view, "7 days"));
        view.tap(130, 140 + 37 * at);
        var mark = Store.get(Weight.NUDGE_KEY);
        Test.assert(at == 2 ? Weight.interval() == 0 : Weight.interval() == 7 && mark[0] == Weight.NUDGE_STEPS.indexOf(at == 0 ? :snooze : :dismiss));
    }
    fresh();
    return true;
}

// Buttons alone, then a button after a swipe's focus move: one focus for both.
(:test)
function weightCheckInAnswersTheFocusedActionFromStart(logger as Test.Logger) as Boolean {
    fresh();
    LayoutPages.setup(:usual, 7, 20, :empty, {"weightFixture" => :nudge});
    var view = new Weight.CheckIn();
    var input = new Weight.CheckInDelegate(view);
    view.onShow();
    input.onNextPage();
    input.onNextPage();
    input.onPreviousPage();
    pressStart(input);
    Test.assert(Weight.interval() == 7 && Store.get(Weight.NUDGE_KEY)[0] == Weight.NUDGE_STEPS.indexOf(:dismiss));
    fresh();
    return true;
}

// Missing history is never worded as a change; a measured zero is.
(:test)
function weightChangeTellsMissingHistoryFromNoChange(logger as Test.Logger) as Boolean {
    var units = ["kg", "lb"];
    for (var i = 0; i < units.size(); i++) {
        var d = LayoutPages.setup(:usual, 17, 40, :empty, {});
        var level = LayoutPages.weightChange(d, i == 1, true);
        Test.assert(wrote(level, "Level") && wrote(level, "in 30 days") && !wrote(level, "Not enough to compare"));
        Test.assert(wrote(level, i == 1 ? "172.0 lb" : "78.0 kg"));
        d = LayoutPages.setup(:usual, 17, 40, :empty, {});
        var thin = LayoutPages.weightChange(d, i == 1, false);
        Test.assert(wrote(thin, "Not enough to compare") && !wrote(thin, "Level"));
        Test.assert(wrote(thin, "Last reading " + Weight.date(d)) && !wrote(thin, "Trend through " + Weight.date(d)));
    }
    fresh();
    return true;
}

// Every goal short in a sick week says so on the row's mark and the note.
(:test)
function appReviewKeepsPausedRowsReadable(logger as Test.Logger) as Boolean {
    var view = LayoutPages.build(:reviewPart, :usual);
    Test.assert(wrote(view, "Week paused") && wrote(view, "3 paused · sick"));
    Test.assert(wrote(view, "110+ of 150") && wrote(view, "12+ of 20") && wrote(view, "1+ of 2"));
    fresh();
    return true;
}

(:test)
function aRefusedImportIsNotAskedAgainByItselfEvenAfterReopening(logger as Test.Logger) as Boolean {
    var run = importFailingForTheAccount(403);
    var server = run[0];
    var now = run[2];
    gateAt(now);
    Test.assert(PersonalAppHost.actions.history(now, false));
    run[3].drain();
    Test.assert(PersonalAppHost.actions.historyRetry() && PersonalAppHost.retryPace.queue.size() == 0);
    Test.assert(PersonalAppHost.nightFailure()[0] == 403);
    Test.assertEqual("Garmin read failed", PersonalAppHost.historyImport(now)[3]);
    // Opened again within the hour: the refusal is still shown and nothing is asked.
    var later = now + 10 * 60;
    gateAt(later);
    PersonalAppHost.enter();
    PersonalAppHost.retryPace = new QueuedPace();
    PersonalAppHost.opening(later);
    run[3].drain();
    Test.assertEqual(1, server.heartAsked.size());
    Test.assertEqual("Paused", PersonalAppHost.historyImport(later)[0]);
    Test.assert(PersonalAppHost.historyImport(later)[6]);
    // The wearer's own retry asks at once and finishes the import.
    server.heartFails = null;
    PersonalAppHost.actions.retryHistory();
    run[3].drain();
    Test.assert(Store.get(PersonalForegroundReads.CURSOR) == null && server.heartAsked.size() > 1);
    return true;
}

(:test)
function aFailedImportSaysSoAfterReopeningUntilGarminAnswers(logger as Test.Logger) as Boolean {
    var run = importFailingForTheAccount(500);
    var now = run[2];
    gateAt(now);
    Test.assert(PersonalAppHost.actions.history(now, false));
    run[3].drain();
    // Reopened while the last request still holds the gap: nothing is out, and the failure is still known.
    PersonalAppHost.enter();
    PersonalAppHost.retryPace = new QueuedPace();
    gateAt(now + 30);
    PersonalAppHost.opening(now + 30);
    var s = PersonalAppHost.historyImport(now + 30);
    Test.assert(s[0].equals("Paused") && s[3].equals("Garmin read failed") && s[4].equals("Progress saved"));
    Test.assertEqual("Import paused ›", PersonalAppHost.todayImport(now + 30)[0]);
    run[0].heartFails = null;
    gateAt(now + Connect.GAP + 1);
    PersonalAppHost.retryPace.next();
    run[3].drain();
    Test.assert(PersonalAppHost.nightFailure() == null && Store.get(PersonalForegroundReads.CURSOR) == null);
    return true;
}
