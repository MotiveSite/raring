import Toybox.Lang;
import Toybox.System;
import Toybox.Test;
import Toybox.Time;

(:debug)
function finishStress(r) {
    r.endInput();
    var done = r.step();
    while (done == false) { done = r.step(); }
    Test.assert(done == true);
    return r;
}

(:debug)
function stressHour(now, values, reverse) {
    var read = new Stress.Read(now, 0, false);
    for (var n = 0; n < values.size(); n++) {
        var i = reverse ? values.size() - 1 - n : n;
        read.sample(now - 180 * (values.size() - 1 - i), values[i]);
    }
    return finishStress(read);
}

(:test)
function stressUsesTheSameCurrentBandWithDifferentHistory(logger as Test.Logger) as Boolean {
    var now = 12 * 3600;
    var rising = stressHour(now, [15, null, 31, 34, 36, 39, 41, 45, 49, 53, 55, 58], true);
    var easing = stressHour(now, [86, null, 84, 83, 81, 78, 76, 73, 67, 62, 59, 58], false);
    var steady = stressHour(now, [56, 57, 57, 56, 58, 57, 57, 58, 57, 55, 57, 58], true);
    Test.assert(rising.lastValue == 58 && easing.lastValue == 58 && Stress.band(58).equals("Medium"));
    Test.assert(rising.direction == :rising && easing.direction == :easing && steady.direction == :steady);
    Test.assert(rising.hour.low[rising.hour.x(now - 10 * 180)] == null);
    return true;
}

(:test)
function stressRejectsAStaleSparseOrInterruptedDirection(logger as Test.Logger) as Boolean {
    var now = 12 * 3600;
    var values = [19, 22, 27, 29, 32, 34, 38, 45, 54, 58];
    var r = new Stress.Read(now, 0, false);
    for (var i = 0; i < values.size(); i++) { r.sample(now - 360 - (values.size() - 1 - i) * 180, values[i]); }
    Test.assert(finishStress(r).direction == null);
    r = stressHour(now, [40, 41, null, null, 50, null, null, 53, 55, 58], false);
    Test.assert(r.direction == null && r.lastValue == 58);
    r = new Stress.Read(now, 0, false);
    r.sample(now - 60, 48);
    r.sample(now, 58);
    finishStress(r);
    Test.assert(r.direction == null && r.hour.low[r.hour.x(now - 30)] == null);
    Test.assert(r.hour.connected[r.hour.x(now)] == null);
    return true;
}

(:test)
function stressDurationCountsOnlyDistinctAdjacentCoveredIntervals(logger as Test.Logger) as Boolean {
    var start = 7 * 3600;
    var now = start + 2000;
    var r = new Stress.Read(now, 0, true);
    r.sample(start - 60, 60);
    r.sample(start + 120, 61);
    r.sample(start + 120, 61);
    r.sample(start + 300, 75);
    r.sample(start + 480, 15);
    r.sample(start + 660, 0);
    r.sample(start + 840, -1);
    r.sample(start + 1020, 52);
    r.sample(start + 1020, 53);
    r.sample(start + 1200, 58);
    r.sample(start + 1740, 60);
    r.sample(now + 1, 80);
    finishStress(r);
    // 75 to 15 is half Medium, half Resting.
    Test.assert(r.bands[0] == 270 && r.bands[1] == 0 && r.bands[2] == 390 && r.bands[3] == 0 && r.lastAt == start + 1740);
    Test.assert(r.hour.samples == 7);
    Test.assert(Stress.value(0) == 0 && Stress.value(101) == null && Stress.value(-1) == null);
    var reordered = new Stress.Read(now, 0, true);
    reordered.sample(start + 360, 60);
    reordered.sample(start + 180, 61);
    reordered.sample(start + 540, 54);
    finishStress(reordered);
    Test.assert(Stress.measured(reordered) == 0 && reordered.hour.samples == 3 && reordered.lastValue == 54);
    return true;
}

(:test)
function stressHourCanCrossMidnightButDayAndWorkoutWindowsDoNot(logger as Test.Logger) as Boolean {
    var midnight = 4 * Clock.DAY;
    var now = midnight + 180;
    var r = new Stress.Read(now, 0, true);
    r.sample(midnight - 180, 76);
    r.sample(midnight, 68);
    r.sample(midnight + 180, 60);
    finishStress(r);
    Test.assert(r.day == 4 && r.dayFrom == midnight + Stress.DAY_START);
    Test.assert(r.hour.samples == 3);
    Test.assert(r.hour.low[r.hour.x(midnight - 180)] == 76);
    for (var i = 0; i < r.slots.size(); i++) { Test.assert(r.slots[i] == null); }
    Test.assertEqual(0, Stress.measured(r));
    return true;
}

(:test)
function stressFollowsTodayAndKeepsWorkoutAndAimSeparate(logger as Test.Logger) as Boolean {
    var now = 12 * 3600;
    var c = {:now => now, :d => 0, :tz => 0,
        :dd => {"as" => [[now - 300, 4], [now - 100, 1]], "tg" => [40, 54, false], "t" => 14.0, "c" => 1200}};
    Test.assert(Pages.Topics.ORDER[Pages.Topics.ORDER.indexOf(:dashboard) + 1] == :stress);
    var rows = Stress.workouts(c, now - 120, now - 10);
    Test.assert(rows.size() == 2 && rows[0][1] == now - 60 && rows[1][1] == now - 40);
    var plan = Plan.todayScores(c);
    Test.assert(plan[:lo] == 40 && plan[:hi] == 54 && plan[:e] == Score.exertion(c[:dd]).toNumber());
    return true;
}

(:debug)
function stressSeries(at, tz) {
    var read = new Stress.Read(at, tz, true);
    for (var t = at; t >= at - read.period(); t -= 180) { read.sample(t, 66); }
    return finishStress(read);
}

(:debug)
function assertStressPlot(a, b) {
    Test.assert(a.from == b.from && a.until == b.until && a.samples == b.samples);
    for (var i = 0; i <= Stress.PLOT_WIDTH; i++) {
        Test.assert(a.low[i] == b.low[i] && a.high[i] == b.high[i] && a.connected[i] == b.connected[i]);
    }
}

(:debug)
function assertStressResult(a, b) {
    Test.assert(a.at == b.at && a.lastAt == b.lastAt && a.lastValue == b.lastValue && a.direction == b.direction);
    Test.assert(a.dayFrom == b.dayFrom);
    assertStressPlot(a.hour, b.hour);
    for (var i = 0; i < a.slots.size(); i++) { Test.assertEqual(a.slots[i] == null ? -1 : a.slots[i], b.slots[i] == null ? -1 : b.slots[i]); }
    for (var i = 0; i < 3; i++) {
        Test.assertEqual(a.partElevated[i], b.partElevated[i]);
        Test.assertEqual(a.partMeasured[i], b.partMeasured[i]);
    }
    for (var i = 0; i < 4; i++) {
        Test.assertEqual(a.bands[i], b.bands[i]);
        Test.assertEqual(a.rangeRead[i], b.rangeRead[i]);
    }
}

(:test)
function stressCoverageStartsAtSeven(logger as Test.Logger) as Boolean {
    Test.assertEqual(0, Stress.measured(stressSeries(Stress.DAY_START - 60, 0)));
    Test.assertEqual(340, Stress.measured(stressSeries(Stress.DAY_START + 340, 0)));
    return true;
}

(:test)
function stressResultRejectsADifferentDayOffsetOrBackwardsClock(logger as Test.Logger) as Boolean {
    var midnight = Clock.DAY;
    var previous = stressSeries(midnight - 180, 0);
    Test.assert(previous.valid(midnight - 120, 0));
    Test.assert(!previous.valid(midnight + 180, 0));
    Test.assert(!previous.valid(midnight - 120, -3600));
    Test.assert(!previous.valid(midnight - 240, 0));
    return true;
}

(:debug)
class StressRevisionCursor {
    var when;
    var data;
    var at;
    var from;
    var amended;
    var value;

    function next() {
        if (at < from) { return null; }
        if (at == amended && value == :absent) { at -= 180; }
        if (at < from) { return null; }
        when = new Time.Moment(at);
        data = at == amended ? value : 66;
        at -= 180;
        return self;
    }
}

(:debug)
class StressRevisionSession extends Stress.Session {
    var amended;
    var value;

    function readHistory(period) {
        var cursor = new StressRevisionCursor();
        cursor.at = Nav.now();
        cursor.from = cursor.at - period;
        cursor.amended = amended;
        cursor.value = value;
        return cursor;
    }

    function refresh(at, tz, held) {
        Nav.clock = at;
        start(at, tz, :stressToday);
        for (var i = 0; pending && i < 24; i++) {
            if (held != null) { Test.assert(result == held); }
            step();
        }
        Test.assert(!pending && result.at == at);
        stop();
        return result;
    }
}

(:debug)
function stressRevision(kind) {
    var priorClock = Nav.clock;
    var session = new StressRevisionSession();
    try {
        var at = local(Calendar.civil(2027, 1, 19), 8, 30);
        var tz = Clock.offset(at);
        session.amended = at - (kind == :late ? 180 : kind == :insert ? 3600 : 4320);
        session.value = kind == :late ? null : kind == :insert ? :absent : 66;
        var previous = session.refresh(at, tz, null);
        session.value = kind == :correct ? 26 : 66;
        var next = session.refresh(at + 180, tz, previous);
        var fresh = new Stress.Read(at + 180, tz, true);
        fresh.attach(session.readHistory(fresh.period()), false);
        var state = fresh.step();
        while (state == false) { state = fresh.step(); }
        Test.assertEqual(true, state);
        assertStressResult(next, fresh);
        // A correction moves time between ranges; a late or inserted row adds to it.
        if (kind == :correct) { Test.assert(previous.bands[1] == 0 && next.bands[1] > 0); }
        else { Test.assert(Stress.measured(next) != Stress.measured(previous) + 180); }
        return true;
    } finally { session.stop(); Nav.clock = priorClock; }
}

(:test)
function stressRefreshIncludesALateValue(logger as Test.Logger) as Boolean { return stressRevision(:late); }

(:test)
function stressRefreshIncludesAnInsertedRow(logger as Test.Logger) as Boolean { return stressRevision(:insert); }

(:test)
function stressRefreshIncludesAnOlderCorrection(logger as Test.Logger) as Boolean { return stressRevision(:correct); }

(:debug)
class StressCursor {
    var when;
    var data;
    var samples = 0;
    var late;
    private var _at;
    private var _from;

    function initialize(at, period) { _at = at; _from = at - period; }

    function next() {
        if (_at < _from) {
            if (late == null) { return null; }
            when = new Time.Moment(late);
            data = 33;
            late = null;
            return self;
        }
        when = new Time.Moment(_at);
        data = samples % 13 < 7 ? 60 : 41;
        samples++;
        _at -= 180;
        return self;
    }
}

(:test)
function stressFinishesTheHourBeforeReadingTheDay(logger as Test.Logger) as Boolean {
    var at = 23 * 3600;
    var cold = new Stress.Read(at, 0, true);
    var cursor = new StressCursor(at, cold.period());
    cold.attach(cursor, true);
    Test.assert(cold.step() == false && cursor.samples == 23);
    Test.assert(cold.step() == :hour && cursor.samples == 23);
    var early = cold.preview;
    Test.assert(!early.wide && early.hour.samples == 21 && early.lastAt == at && early.lastValue == 60);
    var done = cold.step();
    while (done == false) { done = cold.step(); }
    Test.assert(done == true && cursor.samples > 300 && cold.hour == early.hour && cold.sameHour(early));
    var full = new Stress.Read(at, 0, true);
    full.attach(new StressCursor(at, full.period()), false);
    done = full.step();
    while (done == false) { done = full.step(); }
    Test.assert(done == true);
    assertStressResult(cold, full);
    return true;
}

(:test)
function stressCorrectsTheHourIfHistoryViolatesNewestFirst(logger as Test.Logger) as Boolean {
    var at = 23 * 3600;
    var cold = new Stress.Read(at, 0, true);
    var cursor = new StressCursor(at, cold.period());
    cursor.late = at - 10;
    cold.attach(cursor, true);
    Test.assert(cold.step() == false && cold.step() == :hour);
    var early = cold.preview;
    var done = cold.step();
    while (done == false) { done = cold.step(); }
    Test.assert(done == true && !cold.sameHour(early) && cold.hour.samples == early.hour.samples + 1);
    return true;
}

(:debug)
class StressFeedCursor {
    var when;
    var data;
    var at;
    var from;
    var breaks;
    var quietAfter;
    var recent;
    private var _rows = 0;

    function next() {
        if (at < from) { return null; }
        _rows++;
        if (breaks && _rows == 31) { throw new NotificationError(); }
        when = new Time.Moment(at);
        data = quietAfter != null && at > quietAfter ? null : recent != null && at > Nav.now() - 720 ? recent : 66;
        at -= 180;
        return self;
    }
}

(:debug)
class StressScreenSession extends Stress.Session {
    var reading = 25;
    // What each history call does in turn: :breaks, :none, then whole reads.
    var script = [];
    var calls = 0;
    var paints = 0;
    var quietAfter;
    var recent;

    function repaint() { paints++; }
    function readLive() { return reading; }

    function readHistory(period) {
        var kind = calls < script.size() ? script[calls] : null;
        calls++;
        if (kind == :none) { return null; }
        var cursor = new StressFeedCursor();
        cursor.at = Nav.now();
        cursor.from = cursor.at - period;
        cursor.breaks = kind == :breaks;
        cursor.quietAfter = quietAfter;
        cursor.recent = recent;
        return cursor;
    }
}

// The watch's screen keeps the last frame until something asks it to paint.
(:debug)
class StressScreen {
    var s = new StressScreenSession();
    var page = :stress;
    var shown;
    private var _seen = 0;

    function frame() {
        var now = Nav.now();
        var dc = new PageDc();
        Draw.begin(dc);
        Stress.drawLastHour(dc, s, Plan.ctx(now, Clock.offset(now)));
        return dc;
    }

    function paint() {
        var now = Nav.now();
        s.start(now, Clock.offset(now), page);
        shown = frame();
        _seen = s.paints;
    }

    // Whole seconds until the session's alarm, 0 while it is reading.
    function wait() {
        Test.assertEqual(1, Pages.ForegroundTimers._timers.size());
        var left = Pages.ForegroundTimers.next().due - System.getTimer();
        return left > 1000 ? (left + 999) / 1000 : 0;
    }

    function tick() {
        s.step();
        if (s.paints != _seen) { paint(); }
    }

    function settle() {
        for (var i = 0; i < 60 && wait() == 0; i++) { tick(); }
        Test.assert(wait() > 0);
    }

    function later() {
        Nav.clock += wait();
        tick();
        settle();
    }

    function says(text) { return stressWrote(shown, text); }

    function starts(text) {
        for (var i = 0; i < shown.text.size(); i++) {
            if (shown.text[i][1].find(text) == 0) { return true; }
        }
        return false;
    }

    function assertCurrent() {
        var now = frame();
        Test.assertEqual(now.text.toString(), shown.text.toString());
        Test.assertEqual(now.rects.toString(), shown.rects.toString());
        Test.assertEqual(now.segments.toString(), shown.segments.toString());
    }
}

// Leaves after each step of a cold read in turn, and comes back `gap` seconds
// later with a new live value.
(:debug)
function stressLeaveAndReturn(gap, quiet) {
    var finished = false;
    for (var stage = 0; !finished; stage++) {
        fresh();
        var at = local(Calendar.parse("2026-12-15"), 12, 0);
        Nav.clock = at;
        var screen = new StressScreen();
        if (quiet) { screen.s.quietAfter = at - 5400; }
        screen.paint();
        for (var i = 0; i < stage && screen.wait() == 0; i++) { screen.tick(); }
        finished = screen.wait() > 0;
        screen.s.stop();
        Nav.clock += gap;
        screen.s.reading = 88;
        screen.paint();
        screen.settle();
        screen.assertCurrent();
        // A read begun before leaving may finish with its own value, for a minute.
        if (gap > 60) { Test.assert(screen.says("88")); }
        screen.later();
        screen.assertCurrent();
        Test.assert(screen.says("88"));
        screen.s.stop();
    }
    fresh();
}

(:test)
function stressShowsTheNewValueAfterAnImmediateReturn(logger as Test.Logger) as Boolean {
    stressLeaveAndReturn(0, false);
    return true;
}

(:test)
function stressShowsTheNewValueAfterAMinuteAway(logger as Test.Logger) as Boolean {
    stressLeaveAndReturn(60, false);
    return true;
}

(:test)
function stressShowsTheNewValueAfterALongerAbsence(logger as Test.Logger) as Boolean {
    stressLeaveAndReturn(180, false);
    return true;
}

(:test)
function stressShowsTheNewValueWithNoRecentHistory(logger as Test.Logger) as Boolean {
    stressLeaveAndReturn(61, true);
    stressLeaveAndReturn(180, true);
    return true;
}

(:test)
function stressSkipsOnlyTheRepaintItsOwnPreviewCovers(logger as Test.Logger) as Boolean {
    fresh();
    Nav.clock = local(Calendar.parse("2026-12-15"), 12, 0);
    var screen = new StressScreen();
    screen.paint();
    screen.settle();
    Test.assertEqual(1, screen.s.paints);
    screen.assertCurrent();
    screen.s.stop();
    fresh();
    return true;
}

(:test)
function stressKeepsTheChartAndSaysItIsStaleWhenReadsEndEarly(logger as Test.Logger) as Boolean {
    fresh();
    Nav.clock = local(Calendar.parse("2026-12-15"), 12, 0);
    var screen = new StressScreen();
    screen.s.reading = 90;
    // The hour read as the page opens succeeds, then four paced reads fail.
    screen.s.script = [null, :breaks, :breaks, :none, :breaks];
    screen.paint();
    screen.settle();
    Test.assert(screen.says("90") && !screen.starts("High at ") && !screen.says("Couldn't read history"));
    for (var i = 1; i < 4; i++) {
        var paints = screen.s.paints;
        Test.assertEqual(60, screen.wait());
        screen.later();
        Test.assert(screen.s.paints > paints);
        screen.assertCurrent();
        Test.assert(screen.says("90") && screen.starts("High at ") && screen.says("Couldn't read") && screen.says("history"));
        Test.assert(screen.shown.segments.size() > 3);
    }
    screen.later();
    screen.assertCurrent();
    Test.assert(screen.says("90") && !screen.starts("High at ") && !screen.says("Couldn't read"));
    screen.s.stop();
    fresh();
    return true;
}

(:test)
function stressPreparesEveryFiveMinutesBehindOtherPages(logger as Test.Logger) as Boolean {
    fresh();
    Nav.clock = local(Calendar.parse("2026-12-15"), 12, 0);
    var screen = new StressScreen();
    screen.page = :today;
    screen.paint();
    screen.settle();
    for (var i = 0; i < 3; i++) {
        Test.assertEqual(300, screen.wait());
        screen.later();
    }
    Test.assertEqual(4, screen.s.calls);
    // Opening Stress shows the prepared hour and the watch's value now.
    Nav.clock += 100;
    screen.page = :stress;
    screen.s.reading = 31;
    screen.paint();
    Test.assert(screen.says("31") && !screen.says("25") && !screen.starts("As of ") && screen.wait() == 0);
    Test.assert(screen.shown.segments.size() > 3);
    screen.settle();
    screen.assertCurrent();
    for (var i = 0; i < 3; i++) {
        Test.assertEqual(60, screen.wait());
        screen.later();
    }
    Test.assertEqual(9, screen.s.calls);
    Nav.clock += 30;
    screen.page = :today;
    screen.paint();
    Test.assertEqual(270, screen.wait());
    screen.page = :stress;
    screen.paint();
    Test.assertEqual(30, screen.wait());
    Test.assertEqual(9, screen.s.calls);
    screen.s.stop();

    // A failed preparation waits too, but opening Stress asks again at once.
    screen = new StressScreen();
    screen.s.script = [:breaks];
    screen.page = :today;
    screen.paint();
    screen.settle();
    Test.assertEqual(300, screen.wait());
    screen.page = :stress;
    screen.paint();
    Test.assertEqual(0, screen.wait());
    screen.s.stop();
    fresh();
    return true;
}

// The first frame of Last hour at noon, while startup catch-up is still running.
(:debug)
function stressFirstFrame(reading) {
    fresh();
    Nav.clock = local(Calendar.parse("2026-12-15"), 12, 0);
    Nav.boot = true;
    var screen = new StressScreen();
    screen.s.reading = reading;
    return screen;
}

(:debug)
function stressDone(screen) {
    screen.s.stop();
    Nav.boot = null;
    fresh();
}

(:debug)
const STRESS_GUIDANCE = ["Try a quiet pause"];

(:debug)
function stressAdvises(screen) {
    for (var i = 0; i < STRESS_GUIDANCE.size(); i++) { if (screen.says(STRESS_GUIDANCE[i])) { return true; } }
    return false;
}

(:test)
function stressFirstFrameHasTheValueHourAndTrendWithoutWaitingForCatchUp(logger as Test.Logger) as Boolean {
    var screen = stressFirstFrame(47);
    try {
        screen.paint();
        Test.assertEqual(1, screen.s.calls);
        Test.assert(screen.says("47") && screen.says("Low range now") && screen.says("Steady") && !screen.says("Reading the last hour"));
        Test.assert(screen.shown.segments.size() > 3);
        Test.assert(!stressAdvises(screen) && !screen.says("No reading now"));
        screen.settle();
        Test.assert(screen.says("47") && screen.says("Steady") && !stressAdvises(screen));
        Nav.boot = null;
        screen.paint();
        // A steady trend adds no advice, so the range is said once.
        Test.assert(screen.says("Low range now") && screen.says("Steady") && !screen.says("Low"));
    } finally { stressDone(screen); }
    return true;
}

// The measured trend shows while catch-up runs; its advice comes with the finished context.
(:debug)
function stressTrendThenAdvice(value, trend, advice) {
    var screen = stressFirstFrame(value);
    try {
        screen.s.recent = value;
        screen.paint();
        screen.settle();
        Test.assert(screen.says(value.toString()) && screen.says(trend) && !stressAdvises(screen));
        Nav.boot = null;
        screen.paint();
        Test.assert(screen.says(trend) && screen.says(advice));
    } finally { stressDone(screen); }
}

// A workout saved just before opening, which catch-up has yet to collect.
(:debug)
function stressLateWorkout(value, trend, advice) {
    var screen = stressFirstFrame(value);
    try {
        screen.s.recent = value;
        screen.paint();
        screen.settle();
        Test.assert(screen.says(trend) && !screen.says(advice));
        Store.putDay(Calendar.parse("2026-12-15"), {"as" => [[Nav.clock - 900, 10, Act.CARDIO]]});
        Nav.boot = null;
        screen.paint();
        Test.assert(screen.says(value.toString()) && screen.says(Stress.band(value) + " range now"));
        Test.assert(!screen.says(trend) && !screen.says(advice));
    } finally { stressDone(screen); }
}

(:test)
function stressShowsARisingTrendBeforeItsAdvice(logger as Test.Logger) as Boolean {
    stressTrendThenAdvice(80, "Rising", "Try a quiet pause");
    return true;
}

(:test)
function stressShowsAnEasingTrendBeforeItsAdvice(logger as Test.Logger) as Boolean {
    stressTrendThenAdvice(30, "Easing", "Low range now");
    return true;
}

(:test)
function stressNeverAdvisesBeforeAWorkoutCatchUpFinds(logger as Test.Logger) as Boolean {
    stressLateWorkout(80, "Rising", "Try a quiet pause");
    stressLateWorkout(30, "Easing", "Try a quiet pause");
    return true;
}

(:debug)
class StressBrokenCollection {
    function step(now) { throw new NotificationError(); }
    function restartWalk() { return false; }
}

(:test)
function stressGivesNoAdviceAfterCatchUpFails(logger as Test.Logger) as Boolean {
    var screen = stressFirstFrame(80);
    try {
        screen.s.recent = 80;
        screen.paint();
        screen.settle();
        Nav.boot = new Pages.ForegroundTimers.Timer();
        Nav._collection = new StressBrokenCollection();
        Nav.step();
        screen.paint();
        Test.assert(Nav.boot == null && screen.says("80") && screen.says("Rising") && !stressAdvises(screen));
    } finally { stressDone(screen); }
    return true;
}

(:test)
function stressDropsTheTrendAfterASavedWorkout(logger as Test.Logger) as Boolean {
    var screen = stressFirstFrame(47);
    try {
        var d = Calendar.parse("2026-12-15");
        Store.putDay(d, {"as" => [[Nav.clock - 1800, 25, Act.CARDIO]]});
        screen.paint();
        Test.assert(screen.says("47") && !stressAdvises(screen));
        screen.settle();
        Test.assert(screen.says("47") && screen.says("Low range now") && !screen.says("Steady") && !stressAdvises(screen));
    } finally { stressDone(screen); }
    return true;
}

(:test)
function stressWaitsBeforeSayingThereIsNoReading(logger as Test.Logger) as Boolean {
    // With an earlier hour of history, and with none at all.
    for (var i = 0; i < 2; i++) {
        var screen = stressFirstFrame(null);
        try {
            if (i == 1) { screen.s.quietAfter = Nav.clock - 2 * 3600; }
            screen.s.script = [:none];
            screen.paint();
            Test.assert(screen.says("Reading stress") && screen.says("Reading the last hour"));
            Test.assert(!screen.says("No reading now") && !screen.says("0"));
            screen.settle();
            Test.assert(screen.says("No reading now"));
            Test.assert(i == 0 ? screen.starts("Last 66 at ") : screen.says("No readings this hour") && !screen.starts("Last "));
        } finally { stressDone(screen); }
    }
    return true;
}

// A read begun behind Today and left unfinished holds older readings than the hour read on opening.
(:test)
function stressOpensOnFreshReadingsOverAnUnfinishedRead(logger as Test.Logger) as Boolean {
    var screen = stressFirstFrame(47);
    try {
        screen.page = :today;
        screen.paint();
        screen.tick();
        screen.tick();
        Test.assert(screen.s.result == null && screen.s.hour == null);
        screen.s.stop();
        Nav.clock += 30;
        screen.page = :stress;
        screen.paint();
        var opened = Nav.clock;
        Test.assert(screen.s.hour.at == opened && screen.shown.segments.size() > 3 && !screen.says("Reading the last hour"));
        for (var i = 0; i < 60 && screen.wait() == 0; i++) {
            screen.tick();
            var held = screen.s.hour == null ? screen.s.result : screen.s.hour;
            Test.assert(held.at >= opened);
        }
        Test.assert(screen.s.result.at >= opened);
    } finally { stressDone(screen); }
    return true;
}

(:test)
function stressHasTheHourInTheFirstFrameAfterMidnight(logger as Test.Logger) as Boolean {
    var screen = stressFirstFrame(47);
    try {
        Nav.clock = local(Calendar.parse("2026-12-15"), 23, 59);
        screen.paint();
        screen.settle();
        Nav.clock += 120;
        screen.paint();
        Test.assert(screen.s.result == null && screen.s.hour.at == Nav.clock);
        Test.assert(screen.says("47") && screen.shown.segments.size() > 3 && !screen.says("Reading the last hour"));
    } finally { stressDone(screen); }
    return true;
}

// Stress reads only the watch's own history, whatever the Garmin import is doing.
(:test)
function stressOpensItsHourWhileTheHistoryImportIsUnfinished(logger as Test.Logger) as Boolean {
    var net = importWeightRead(500)[0];
    var requests = net.count;
    Nav.clock = T0 + 5;
    Nav.boot = true;
    var screen = new StressScreen();
    try {
        screen.paint();
        Test.assert(PersonalAppHost.historyPending(Nav.now()) && net.count == requests);
        Test.assert(screen.shown.segments.size() > 3 && !screen.says("Reading the last hour"));
    } finally { stressDone(screen); }
    return true;
}

// A history call that fails is not an hour without readings.
(:test)
function stressSaysAFailedHistoryReadFailed(logger as Test.Logger) as Boolean {
    var screen = stressFirstFrame(19);
    try {
        screen.s.script = [:none, :none, :none];
        screen.paint();
        screen.settle();
        Test.assert(screen.says("19") && screen.says("Resting range now"));
        Test.assert(screen.says("Couldn't read history") && !screen.says("No readings this hour"));
    } finally { stressDone(screen); }
    return true;
}

(:test)
function stressDatesAnOldGapAndSaysTheRereadFailed(logger as Test.Logger) as Boolean {
    var screen = stressFirstFrame(47);
    try {
        screen.s.quietAfter = Nav.clock - 900;
        screen.paint();
        screen.settle();
        Test.assert(screen.says("No readings") && screen.starts("since ") && !screen.says("Couldn't read"));
        screen.s.stop();
        Nav.clock += 2 * 3600;
        screen.s.script = [];
        for (var i = 0; i < screen.s.calls + 8; i++) { screen.s.script.add(:none); }
        screen.paint();
        // The held gap ended two hours ago, not now.
        Test.assert(screen.says("No readings") && !screen.starts("since "));
        screen.settle();
        Test.assert(screen.says("47") && screen.says("Couldn't read") && screen.says("history") && !screen.says("No readings"));
        screen.s.script = [];
        screen.later();
        Test.assert(!screen.says("Couldn't read"));
    } finally { stressDone(screen); }
    return true;
}

(:test)
function stressDoesNotDenyTheReadingItShows(logger as Test.Logger) as Boolean {
    var screen = stressFirstFrame(47);
    try {
        screen.s.quietAfter = Nav.clock - 2 * 3600;
        screen.paint();
        screen.settle();
        Test.assert(screen.says("47") && screen.says("No earlier readings") && !screen.says("No readings this hour"));
    } finally { stressDone(screen); }
    return true;
}

(:test)
function stressTodayRereadsAtOnceAfterSeven(logger as Test.Logger) as Boolean {
    var screen = stressFirstFrame(47);
    try {
        screen.page = :stressToday;
        var d = Calendar.parse("2026-12-15");
        Nav.clock = local(d, 6, 59) + 40;
        screen.paint();
        screen.settle();
        Nav.clock = local(d, 7, 0) + 10;
        screen.paint();
        Test.assertEqual("Reading today's stress", Stress.todayWhy(screen.s, Nav.context()));
        Test.assertEqual(0, screen.wait());
        screen.settle();
        Test.assert(screen.s.result.at == Nav.clock);
        Test.assert(!Stress.todayWhy(screen.s, Nav.context()).equals("Couldn't read today"));
    } finally { stressDone(screen); }
    return true;
}

// The range is said once: by the top line, or beside the value when that line advises.
(:test)
function stressSaysTheRangeOnce(logger as Test.Logger) as Boolean {
    var ranges = [19, "Resting", 47, "Low", 63, "Medium", 88, "High"];
    for (var i = 0; i < ranges.size(); i += 2) {
        var screen = stressFirstFrame(ranges[i]);
        try {
            screen.s.recent = ranges[i];
            screen.paint();
            Test.assert(screen.says(ranges[i + 1] + " range now") && !screen.says(ranges[i + 1]));
        } finally { stressDone(screen); }
    }
    return true;
}

(:test)
function stressSaysAnActivityIsInProgressAndNothingToWaitFor(logger as Test.Logger) as Boolean {
    var screen = stressFirstFrame(47);
    try {
        screen.paint();
        screen.s.glance = [Nav.clock, null, true];
        var dc = screen.frame();
        Test.assert(stressWrote(dc, "Activity in progress") && stressWrote(dc, "No reading now") && !stressWrote(dc, "47"));
    } finally { stressDone(screen); }
    return true;
}

(:test)
function stressDatesAValueThatIsNoLongerNow(logger as Test.Logger) as Boolean {
    var screen = stressFirstFrame(47);
    try {
        screen.paint();
        var opened = Stress.clock(Nav.clock);
        Nav.clock += 90;
        var dc = screen.frame();
        Test.assert(stressWrote(dc, "47") && stressWrote(dc, "Low at " + opened) && !stressWrote(dc, "Low range now") && !stressWrote(dc, "Steady"));
    } finally { stressDone(screen); }
    return true;
}

// Every Last hour state clears the page marks and the round edge, with a two-digit hour.
(:test)
function stressMessagesKeepTheirSpace(logger as Test.Logger) as Boolean {
    // [value, recording, value's age, history script, hour left empty]
    var states = [[19, false, 0, [], false], [88, false, 90, [], false], [61, false, 0, [], false],
        [null, false, 0, [], false], [null, true, 0, [], false], [null, false, 0, [], true],
        [19, false, 0, [], true], [19, false, 0, [:none], false]];
    for (var i = 0; i < states.size(); i++) {
        var st = states[i];
        var screen = stressFirstFrame(st[0]);
        try {
            Nav.clock = local(Calendar.parse("2026-12-15"), 12, 38);
            screen.s.script = st[3];
            if (st[4]) { screen.s.quietAfter = Nav.clock - 2 * 3600; }
            screen.paint();
            screen.s.glance = [Nav.clock - st[2], st[1] ? null : st[0], st[1]];
            var dc = new LayoutDc();
            Stress.drawLastHour(dc, screen.s, Nav.context());
            Draw.dots(dc, 5, 1, 118);
            Draw.pageDots(dc, 3, 0);
            Draw.startHint(dc);
            Test.assertEqual(0, dc.faults("lasthour/state" + i) + dc.rimFaults("lasthour/state" + i));
        } finally { stressDone(screen); }
    }
    return true;
}

(:test)
function stressGapAndFailureNoticesKeepTheirSpace(logger as Test.Logger) as Boolean {
    // [seconds since the last reading in history, whether the next reread fails]
    var states = [[900, false], [2700, false], [900, true]];
    for (var i = 0; i < states.size(); i++) {
        var screen = stressFirstFrame(47);
        try {
            Nav.clock = local(Calendar.parse("2026-12-15"), 12, 48);
            screen.s.quietAfter = Nav.clock - states[i][0];
            screen.paint();
            screen.settle();
            if (states[i][1]) {
                Nav.clock += 120;
                screen.s.script = [];
                for (var k = 0; k < screen.s.calls + 8; k++) { screen.s.script.add(:none); }
                screen.paint();
                screen.settle();
            }
            var dc = new LayoutDc();
            Stress.drawLastHour(dc, screen.s, Nav.context());
            Draw.dots(dc, 5, 1, 118);
            Draw.pageDots(dc, 3, 0);
            Draw.startHint(dc);
            Test.assert(dc.wrote(states[i][1] ? "history" : "No readings"));
            Test.assertEqual(0, dc.faults("lasthour/notice" + i) + dc.rimFaults("lasthour/notice" + i));
        } finally { stressDone(screen); }
    }
    return true;
}

(:test)
function stressShowsAValueTheWatchGivesAfterTheFirstFrame(logger as Test.Logger) as Boolean {
    var screen = stressFirstFrame(null);
    try {
        screen.paint();
        screen.s.reading = 47;
        screen.settle();
        screen.assertCurrent();
        Test.assert(screen.says("47") && !screen.says("No reading now"));
    } finally { stressDone(screen); }
    return true;
}

(:test)
function stressDropsAPreparedValueTheWatchNoLongerGives(logger as Test.Logger) as Boolean {
    var screen = stressFirstFrame(25);
    try {
        screen.page = :today;
        screen.paint();
        screen.settle();
        Nav.clock += 100;
        screen.s.reading = null;
        screen.page = :stress;
        screen.paint();
        Test.assert(!screen.says("25") && screen.says("No reading now") && screen.starts("Last 66 at "));
    } finally { stressDone(screen); }
    return true;
}

(:test)
function stressShowsTheValueNowAfterAQuickVisitToTodaySoFar(logger as Test.Logger) as Boolean {
    var screen = stressFirstFrame(47);
    try {
        screen.paint();
        screen.tick();
        screen.page = :stressToday;
        Nav.clock += 1;
        screen.paint();
        var dc = topicDc();
        Stress.drawToday(dc, screen.s, Nav.context());
        Test.assert(dc.says("Reading today's stress"));
        screen.page = :stress;
        screen.s.reading = 52;
        Nav.clock += 1;
        screen.paint();
        Test.assert(screen.says("52"));
        screen.settle();
        screen.assertCurrent();
    } finally { stressDone(screen); }
    return true;
}
