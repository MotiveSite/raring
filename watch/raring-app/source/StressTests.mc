import Toybox.Lang;
import Toybox.Test;

(:debug)
function finishStress(r) {
    r.endInput();
    while (!r.step()) {}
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
    Test.assert(r.elevated == 300 && r.covered == 480 && r.lastAt == start + 1740);
    Test.assert(r.hour.samples == 7);
    Test.assert(Stress.value(0) == 0 && Stress.value(101) == null && Stress.value(-1) == null);
    var reordered = new Stress.Read(now, 0, true);
    reordered.sample(start + 360, 60);
    reordered.sample(start + 180, 61);
    reordered.sample(start + 540, 54);
    finishStress(reordered);
    Test.assert(reordered.covered == 0 && reordered.hour.samples == 3 && reordered.lastValue == 54);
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
    Test.assert(r.hour.samples == 3 && r.movement.samples == 2);
    Test.assert(r.hour.low[r.hour.x(midnight - 180)] == 76);
    Test.assert(r.movement.low[0] == 68 && r.movement.low[Stress.PLOT_WIDTH] == 60);
    Test.assert(r.movement.low[Stress.PLOT_WIDTH / 2] == 64 && r.movement.connected[Stress.PLOT_WIDTH / 2] == true);
    Test.assert(r.elevated == 0 && r.covered == 0);
    return true;
}

(:test)
function stressShowsOnlyTodaysPortionOfAnOvernightWorkout(logger as Test.Logger) as Boolean {
    fresh();
    try {
        var d = Clock.civil(2027, 1, 19);
        var midnight = local(d, 0, 0);
        var now = midnight + 600;
        Nav.clock = now;
        var start = midnight - 12 * 60;
        Store.putDay(d - 1, {"as" => [[start, 17, Act.CARDIO, -1, -1, 100, 20.0, Act.K_RUN]], "aw" => 20.0});
        Store.putDay(d, {"c" => 600, "t" => 12.0});
        var c = Nav.context();
        var read = new Stress.Read(now, c[:tz], true);
        var rising = [15, 26, 31, 34, 36, 39, 41, 45, 49, 53, 55, 58];
        for (var i = 0; i < rising.size(); i++) { read.sample(now - (rising.size() - 1 - i) * 180, rising[i]); }
        var s = new Stress.Session();
        s.result = finishStress(read);
        s.pending = false;
        s.current = 58;
        s.currentAt = now;
        Test.assertEqual(:rising, read.direction);
        var dc = new PageDc();
        Draw.begin(dc);
        Stress.now(dc, s, c);
        Test.assert(stressWrote(dc, "Trend unclear") && !stressWrote(dc, "Rising") && !stressWrote(dc, "Try a quiet pause?"));
        dc = new PageDc();
        Draw.begin(dc);
        Stress.movement(dc, s, c);
        Test.assert(stressWrote(dc, "Run · 23:48") && !stressWrote(dc, "No saved workouts"));
        Test.assert(stressWrote(dc, "Exertion " + Score.exertion(c[:dd]).toNumber()));
        var lane = 0;
        for (var i = 0; i < dc.rects.size(); i++) {
            var bar = dc.rects[i];
            if (bar[1] == 169 && bar[4] == Draw.ex) {
                Test.assert(bar[0] == Stress.X && bar[2] == Stress.PLOT_WIDTH / 2 && bar[3] == 4);
                lane++;
            }
        }
        Test.assertEqual(1, lane);
        Test.assertEqual(0, Stress.workouts(c, midnight + 300, now).size());
        Test.assertEqual(0, Stress.workouts(c, midnight, midnight).size());
        Test.assertEqual(midnight, new Stress.Read(midnight, c[:tz], true).movement.from);
        Store.putDay(d - 2, {"as" => [[midnight - 25 * 3600, 25 * 60 + 5]]});
        Test.assertEqual(2, Stress.workouts(c, midnight, now).size());
        Test.assert(Store.day(d)["as"] == null && Store.day(d - 1)["as"][0][0] == start);
        return true;
    } finally { fresh(); }
}

(:test)
function stressTodayDiscardsCoverageOnClockOrOffsetChange(logger as Test.Logger) as Boolean {
    fresh();
    var view = new PageView(:stressToday);
    try {
        var d = Clock.civil(2027, 1, 19);
        var now = local(d, 12, 0);
        Nav.clock = now;
        Goals.confirm(d, Goals.settings());
        var c = Nav.context();
        var read = new Stress.Read(now, c[:tz], true);
        for (var i = 0; i <= 10; i++) { read.sample(now - i * 180, 58); }
        var s = new Stress.Session();
        view.stressSession = s;
        s.result = finishStress(read);
        s.current = 58;
        s.currentAt = now;
        Test.assert(wrote(view, "30 min covered"));
        var dc = new PageDc();
        Draw.begin(dc);
        var shifted = Plan.ctx(now, c[:tz] + 3600);
        Test.assertEqual(c[:d], shifted[:d]);
        Stress.today(dc, s, shifted);
        Test.assert(!stressWrote(dc, "30 min covered"));
        Nav.clock = now - 30 * 60;
        dc = new PageDc();
        Draw.begin(dc);
        Stress.today(dc, s, Nav.context());
        Test.assert(!stressWrote(dc, "07:00–12:00") && !stressWrote(dc, "30 min covered"));
        Test.assert(wrote(view, "Reading history") && s.result == null && s.currentAt == null);
        return true;
    } finally { view.onHide(); fresh(); }
}

(:test)
function stressDiscardsAnInFlightReadWhenTheClockRewinds(logger as Test.Logger) as Boolean {
    fresh();
    var s = new Stress.Session();
    try {
        var now = local(Clock.civil(2027, 1, 19), 12, 0);
        Nav.clock = now;
        s.start(true, now, Clock.offset(now));
        s.step();
        Test.assertEqual(now, s.currentAt);
        Nav.clock = now + 20;
        s.step();
        // Still after the read's start, but before the last observed time.
        var rewound = now + 10;
        Nav.clock = rewound;
        s.step();
        Test.assert(s.pending && s.result == null && s.currentAt == rewound);
        for (var i = 0; s.pending && i < 60; i++) { s.step(); }
        Test.assert(!s.pending && s.result != null && s.result.at == rewound);
        s.start(true, rewound, Clock.offset(rewound) + 3600);
        Test.assert(s.pending && s.result == null && s.currentAt == null);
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
function stressFollowsTodayAndKeepsWorkoutAndAimSeparate(logger as Test.Logger) as Boolean {
    var now = 12 * 3600;
    var c = {:now => now, :d => 0, :tz => 0,
        :dd => {"as" => [[now - 300, 4], [now - 100, 1]], "tg" => [40, 54, false], "t" => 14.0, "c" => 1200}};
    var loop = Pages.loop(c);
    Test.assert(loop[loop.indexOf(:today) + 1] == :stress);
    var rows = Stress.workouts(c, now - 120, now - 10);
    Test.assert(rows.size() == 2 && rows[0][1] == now - 60 && rows[1][1] == now - 40);
    var plan = Plan.todayScores(c);
    Test.assert(plan[:lo] == 40 && plan[:hi] == 54 && plan[:e] == Score.exertion(c[:dd]).toNumber());
    return true;
}
