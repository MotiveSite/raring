import Toybox.Lang;
import Toybox.Test;
import Toybox.WatchUi;

(:debug)
class TopicDc extends PageDc {
    function initialize() { PageDc.initialize(); }
    function drawRoundedRectangle(x, y, w, h, r) {}

    function says(t) { return stressWrote(self, t); }

    function starts(t) {
        for (var i = 0; i < text.size(); i++) {
            if (text[i][1].find(t) == 0) { return true; }
        }
        return false;
    }
}

(:debug)
function topicDc() {
    var dc = new TopicDc();
    Draw.begin(dc);
    return dc;
}

// Stress readings every three minutes between two times of day `d`.
(:debug)
function feedStress(read, from, to, v) {
    for (var t = from; t <= to; t += 180) { read.sample(t, v); }
}

(:debug)
function daySession(read) {
    var s = new Stress.Session();
    s.result = finishStress(read);
    s.pending = false;
    return s;
}

(:test)
function todaySoFarLeavesAGapEmptyAndAddsUpEachPart(logger as Test.Logger) as Boolean {
    fresh();
    var d = Calendar.civil(2027, 1, 19);
    var seven = local(d, 7, 0);
    var at = local(d, 17, 0);
    var r = new Stress.Read(at, Clock.offset(at), true);
    feedStress(r, seven, seven + 3600, 70);
    feedStress(r, seven + 2 * 3600, seven + 3 * 3600, 20);
    feedStress(r, local(d, 12, 0), local(d, 13, 0), 80);
    feedStress(r, local(d, 16, 0), at, 60);
    finishStress(r);
    Test.assertEqual(70, r.slots[0]);
    Test.assert(r.slots[(local(d, 8, 30) - seven) / Stress.SLOT] == null);
    Test.assertEqual(20, r.slots[(local(d, 9, 30) - seven) / Stress.SLOT]);
    Test.assert(r.partElevated[0] == 3600 && r.partElevated[1] == 3600 && r.partElevated[2] == 3600);
    Test.assertEqual(r.bands[2] + r.bands[3], r.partElevated[0] + r.partElevated[1] + r.partElevated[2]);
    Test.assertEqual(4 * 3600, Stress.measured(r));
    fresh();
    return true;
}

// A day read at 17:00 from [seconds since 7 am, value] readings, in time order.
(:debug)
function stressToday(rows) {
    var d = Calendar.civil(2027, 1, 19);
    var at = local(d, 17, 0);
    Nav.clock = at;
    var r = new Stress.Read(at, Clock.offset(at), true);
    for (var i = 0; i < rows.size(); i++) { r.sample(local(d, 7, 0) + rows[i][0], rows[i][1]); }
    return daySession(r);
}

(:debug)
function assertList(want, got) {
    Test.assertEqual(want.size(), got.size());
    for (var i = 0; i < want.size(); i++) { Test.assertEqual(want[i], got[i]); }
}

(:test)
function stressSplitsAStretchHalfToEachReadingsRange(logger as Test.Logger) as Boolean {
    fresh();
    try {
        // 40 to 60, 20 to 80, then the edges 25, 26, 75 and 76.
        var r = stressToday([[0, 40], [180, 60], [3600, 20], [3780, 80]]).result;
        assertList([90, 90, 90, 90], r.bands);
        assertList([2, 1, 2, 1], Stress.rangeMinutes(r));
        r = stressToday([[0, 25], [180, 26], [3600, 50], [3780, 51], [7200, 75], [7380, 76]]).result;
        assertList([90, 180, 180, 90], r.bands);
        // Hovering across 50 is half Low, half Medium, not nothing.
        r = stressToday([[0, 50], [180, 51], [360, 50], [540, 51], [720, 50]]).result;
        assertList([0, 360, 360, 0], r.bands);
        // Too short or too long apart is a gap.
        r = stressToday([[0, 60], [149, 60], [1000, 60], [1211, 60]]).result;
        Test.assertEqual(0, Stress.measured(r));
    } finally { fresh(); }
    return true;
}

(:test)
function stressCutsAStretchAtSevenAndBetweenPartsOfTheDay(logger as Test.Logger) as Boolean {
    fresh();
    try {
        var four = 4 * 3600;
        var r = stressToday([[-90, 70], [90, 70], [four - 90, 70], [four + 90, 70], [2 * four - 30, 70], [2 * four + 150, 20]]).result;
        assertList([180, 120, 150], r.partMeasured);
        // The last stretch's Medium half ends a minute after 3 pm.
        assertList([180, 120, 60], r.partElevated);
        Test.assertEqual(450, Stress.measured(r));
    } finally { fresh(); }
    return true;
}

(:test)
function stressTotalsReconcileToTheMinute(logger as Test.Logger) as Boolean {
    fresh();
    try {
        var rows = [];
        var values = [12, 31, 55, 78, 49, 52, 24, 27, 76, 74, 100, 0, 51];
        var t = 0;
        for (var i = 0; t < 10 * 3600; i++) {
            rows.add([t, values[i % values.size()]]);
            t += i % 23 == 22 ? 900 : 151 + i * 7 % 59;
        }
        var r = stressToday(rows).result;
        var total = Stress.measured(r) / 60;
        var above = (r.bands[2] + r.bands[3]) / 60;
        var m = Stress.rangeMinutes(r);
        Test.assertEqual(total, m[0] + m[1] + m[2] + m[3]);
        Test.assertEqual(above, m[2] + m[3]);
        for (var i = 0; i < 4; i++) { Test.assert(m[i] >= r.bands[i] / 60 && m[i] <= r.bands[i] / 60 + 1); }
        var parts = Stress.apportion(r.partElevated, above);
        Test.assertEqual(above, parts[0] + parts[1] + parts[2]);
        Test.assertEqual(Stress.measured(r), r.partMeasured[0] + r.partMeasured[1] + r.partMeasured[2]);
        assertList([1, 0, 0], Stress.apportion([40, 20, 0], 1));
        assertList([2, 2, 2], Stress.apportion([150, 119, 91], 6));
    } finally { fresh(); }
    return true;
}

(:debug)
function todayDc(s, ranges) {
    var dc = topicDc();
    if (ranges) { Stress.drawRanges(dc, s, Nav.context()); }
    else { Stress.drawToday(dc, s, Nav.context()); }
    return dc;
}

(:test)
function todaySoFarAnswersFromTheFirstMeasuredTime(logger as Test.Logger) as Boolean {
    fresh();
    try {
        var s = stressToday([[0, 60], [180, 62]]);
        var dc = todayDc(s, false);
        Test.assert(dc.says("3 min") && dc.says("medium or high stress") && dc.says("in 3 min measured"));
        dc = todayDc(s, true);
        Test.assert(dc.says("Resting") && dc.says("0 min") && dc.says("3 min measured"));
        s = stressToday([[0, 40], [180, 42]]);
        dc = todayDc(s, false);
        Test.assert(dc.says("No medium or high") && dc.says("stress") && !dc.says("0 min"));
        // A high reading with no time beside it is not zero.
        s = stressToday([[0, 40], [180, 42], [3600, 80]]);
        dc = todayDc(s, false);
        Test.assert(dc.says("Some medium or high") && !dc.says("No medium or high"));
        dc = todayDc(s, true);
        Test.assert(dc.says("–"));
        dc = todayDc(stressToday([[0, 60], [3600, 30]]), false);
        Test.assert(dc.says("Too few readings to time") && !dc.says("0 min"));
        dc = todayDc(stressToday([[-7200, 60], [-7020, 60]]), true);
        Test.assert(dc.says("No readings since " + Stress.sevenText()));
        Store.put("sk", 1);
        dc = todayDc(stressToday([[0, 60], [180, 62]]), false);
        Test.assert(dc.says("Keep it quiet") && dc.says("in 3 min measured"));
    } finally { fresh(); }
    return true;
}

(:test)
function todaySoFarWaitsForSeven(logger as Test.Logger) as Boolean {
    fresh();
    try {
        var d = Calendar.civil(2027, 1, 19);
        var at = local(d, 6, 30);
        Nav.clock = at;
        var c = Nav.context();
        Test.assertEqual("Today starts at " + Stress.sevenText(), Stress.todayWhy(new Stress.Session(), c));
        var read = new Stress.Read(at, c[:tz], true);
        var s = daySession(read);
        Nav.clock = local(d, 7, 0);
        Test.assertEqual("Today starts at " + Stress.sevenText(), Stress.todayWhy(s, Nav.context()));
        // What was read before seven says nothing about today.
        Nav.clock = local(d, 7, 0) + 10;
        Test.assertEqual("Reading today's stress", Stress.todayWhy(s, Nav.context()));
        s.failed = true;
        Test.assertEqual("Couldn't read today", Stress.todayWhy(s, Nav.context()));
    } finally { fresh(); }
    return true;
}

(:test)
function rangesTodayIsOneSwipePastTodaySoFar(logger as Test.Logger) as Boolean {
    fresh();
    var v = new PageInputView(:stress);
    try {
        var names = v.pageNames();
        assertList(["Last hour", "Today so far", "Ranges today"], names);
        var input = new Pages.PageDelegate(v);
        var left = new PageSwipe(WatchUi.SWIPE_LEFT) as WatchUi.SwipeEvent;
        var right = new PageSwipe(WatchUi.SWIPE_RIGHT) as WatchUi.SwipeEvent;
        Test.assert(input.onSwipe(left) && v.side == 1 && input.onSwipe(left) && v.side == 2 && v.key() == :stressranges);
        Test.assert(input.onSwipe(left) && v.side == 2);
        v.start();
        assertList(names, v.pushedTo);
        Test.assert(Stress.target(new Stress.Session(), Nav.context(), :stressranges, 130, 130) == null);
        Test.assert(input.onSwipe(right) && v.side == 1 && input.onSwipe(right) && v.side == 0);
    } finally { v.onHide(); fresh(); }
    return true;
}

(:test)
function sharedRecordingTimeCountsOnce(logger as Test.Logger) as Boolean {
    var list = [{:start => 0, :end => 3600}, {:start => 1800, :end => 4200}, {:start => 4500, :end => 5100}];
    Test.assertEqual(4800, Stress.covered(list));
    Test.assertEqual(6600, Stress.recorded(list));
    Test.assertEqual(2, Stress.stretches(list, 0).size());
    Test.assertEqual(1, Stress.stretches(list, 600).size());
    return true;
}

(:test)
function activityNamesSitOverTheirRecordings(logger as Test.Logger) as Boolean {
    var d = Calendar.civil(2027, 1, 19);
    var seven = local(d, 7, 0);
    var dc = topicDc();
    // Real epoch times: a midpoint taken by adding two of them overflows.
    Stress.names(dc, [{:start => local(d, 16, 0), :end => local(d, 18, 0), :name => "Run"}], seven, local(d, 19, 0));
    Test.assert(dc.text.size() == 1 && dc.text[0][0] == 46 + 176 * 10 / 12);
    return true;
}

(:test)
function activityPagesShowWhatWasCountedAndStepBetweenRecordings(logger as Test.Logger) as Boolean {
    fresh();
    try {
        var d = Calendar.civil(2027, 1, 19);
        var now = local(d, 18, 0);
        Nav.clock = now;
        var walk = local(d, 12, 0);
        var lift = local(d, 17, 0);
        Store.putDay(d, {"as" => [[walk, 30, Act.CARDIO, 25, 0, 100, 2.0, Act.K_WALK], [lift, 45, Act.STRENGTH, -1, -1, 100, 3.0, Act.K_LIFT]]});
        var c = Nav.context();
        Stress.picked = null;
        var dc = topicDc();
        Stress.drawActivity(dc, new Stress.Session(), c);
        Test.assert(dc.says("Strength") && dc.says("+1 strength session") && dc.says("‹ before") && !dc.says("after ›"));
        Test.assertEqual(:stressAct, Stress.target(new Stress.Session(), c, :stressAct, 90, 235));
        Test.assertEqual(walk, Stress.picked);
        dc = topicDc();
        Stress.drawActivity(dc, new Stress.Session(), c);
        Test.assert(dc.says("Walk") && dc.says("Zone 2 +25 min") && dc.says("after ›"));
        dc = topicDc();
        Stress.drawActivities(dc, new Stress.Session(), c);
        Test.assert(dc.says("Walk") && dc.says("Strength"));
        Test.assertEqual(:stressAct, Stress.target(new Stress.Session(), c, :stressActs, 130, 90));
        Test.assertEqual(lift, Stress.picked);
    } finally { Stress.picked = null; fresh(); }
    return true;
}

(:test)
function readinessNamesTheMissingReadingAndShowsNoScore(logger as Test.Logger) as Boolean {
    fresh();
    try {
        var d = Calendar.civil(2027, 1, 19);
        Nav.clock = local(d, 8, 0);
        Store.putDay(d - 1, {"rc" => 72, "hv" => 44, "sl" => 450, "nd" => 480});
        Store.putDay(d, {"sl" => 450, "nd" => 480});
        var p = Pages.RecoveryPages.readiness(Nav.context());
        Test.assert(p[:rec] == null && p[:hrv] == null && p[:hrvLevel] == null);
        var dc = topicDc();
        Pages.RecoveryPages.drawReadiness(dc, Nav.context());
        Test.assert(dc.says("No score") && !dc.says("72") && !dc.says("0") && dc.says("–"));
    } finally { fresh(); }
    return true;
}

(:test)
function readinessMarksAReadingWorseThanUsual(logger as Test.Logger) as Boolean {
    fresh();
    try {
        var d = Calendar.civil(2027, 1, 19);
        Nav.clock = local(d, 8, 0);
        for (var i = 1; i <= 20; i++) { Store.putDay(d - i, {"hv" => 44 + i % 3, "rh" => 54 + i % 3, "sl" => 460, "nd" => 480}); }
        Store.putDay(d, {"rc" => 25, "hv" => 30, "rh" => 55, "sl" => 360, "nd" => 480});
        var p = Pages.RecoveryPages.readiness(Nav.context());
        Test.assertEqual(0, p[:hrvLevel]);
        Test.assertEqual(2, p[:rhrLevel]);
        Test.assertEqual(0, p[:sleptLevel]);
        var dc = topicDc();
        Pages.RecoveryPages.drawReadiness(dc, Nav.context());
        Test.assert(dc.says("25") && dc.says("far below typical 65") && dc.says("6h 00"));
    } finally { fresh(); }
    return true;
}

(:debug)
class TriangleDc extends TopicDc {
    var triangles = [];
    private var _ink;

    function initialize() { TopicDc.initialize(); }
    function setColor(fg, bg) {
        _ink = fg;
        TopicDc.setColor(fg, bg);
    }
    function fillPolygon(points) { triangles.add([points[0][1], points[1][1], _ink]); }

    // [points up, colour] of the triangle on the row written at `y`, or null.
    function mark(y) {
        for (var i = 0; i < triangles.size(); i++) {
            var t = triangles[i];
            if (t[0] > y - 20 && t[0] <= y) { return [t[1] < t[0], t[2]]; }
        }
        return null;
    }
}

(:test)
function readinessTrianglesFollowTheNumberNotWhetherItIsGood(logger as Test.Logger) as Boolean {
    fresh();
    try {
        var d = Calendar.civil(2027, 1, 19);
        Nav.clock = local(d, 8, 0);
        // Each case: tonight's sleep, need, HRV and resting HR, then the
        // direction (null for no triangle) on the Slept, HRV and Rest HR rows.
        var cases = [
            [500, 480, 50, 52, true, true, false],
            [420, 480, 38, 60, false, false, true],
            [480, 480, 44, 55, null, null, null],
            [null, 480, null, null, null, null, null],
            [450, null, 45, 54, null, true, false]];
        for (var i = 1; i <= 20; i++) { Store.putDay(d - i, {"hv" => 44, "rh" => 55, "sl" => 460, "nd" => 480}); }
        for (var n = 0; n < cases.size(); n++) {
            var row = cases[n];
            var keys = ["sl", "nd", "hv", "rh"];
            var night = {"rc" => 60};
            for (var k = 0; k < keys.size(); k++) { if (row[k] != null) { night[keys[k]] = row[k]; } }
            Store.putDay(d, night);
            var dc = new TriangleDc();
            Draw.begin(dc);
            Pages.RecoveryPages.drawReadiness(dc, Nav.context());
            var p = Pages.RecoveryPages.readiness(Nav.context());
            var rows = [[148, p[:sleptLevel]], [175, p[:hrvLevel]], [202, p[:rhrLevel]]];
            var count = 0;
            for (var r = 0; r < rows.size(); r++) {
                var mark = dc.mark(rows[r][0]);
                var up = row[4 + r];
                logger.debug("case " + n + " row " + r + " " + mark);
                if (up == null) {
                    Test.assert(mark == null);
                    continue;
                }
                count++;
                Test.assert(mark != null && mark[0] == up && mark[1] == Pages.RecoveryPages.rowColour(rows[r][1]));
            }
            Test.assertEqual(count, dc.triangles.size());
            // A favourable fall stays green and an unfavourable rise does not.
            if (n == 0) { Test.assert(dc.mark(202)[1] == Draw.good); }
            if (n == 1) { Test.assert(dc.mark(202)[1] != Draw.good); }
        }
        // With no earlier nights there is no usual, so nothing to point from.
        for (var i = 1; i <= 20; i++) { Store.drop(Store.dayKey(d - i)); }
        Store.drop(Store.USUAL);
        Store.putDay(d, {"rc" => 60, "hv" => 50, "rh" => 52});
        var dc = new TriangleDc();
        Draw.begin(dc);
        Pages.RecoveryPages.drawReadiness(dc, Nav.context());
        Test.assert(dc.says("52") && dc.triangles.size() == 0);
    } finally { fresh(); }
    return true;
}

(:test)
function sleepVsNeedCountsOnlyNightsWithBoth(logger as Test.Logger) as Boolean {
    fresh();
    try {
        var d = Calendar.civil(2027, 1, 19);
        Nav.clock = local(d, 9, 0);
        Store.putDay(d, {"sl" => 420, "nd" => 480});
        Store.putDay(d - 1, {"sl" => 500, "nd" => 480});
        Store.putDay(d - 2, {"sl" => 400});
        var p = Pages.RecoveryPages.week(Nav.context());
        Test.assert(Pages.RecoveryPages.sleepSummary(p).equals("1 of 2 short"));
        Test.assert(p[:slept][6] == 420 && p[:slept][3] == null && p[:need][4] == null);
        var dc = topicDc();
        Pages.RecoveryPages.drawSleepNeed(dc, Nav.context());
        Test.assert(dc.says("Tue 7:00 of 8:00") && dc.says("–"));
        Store.drop(Store.dayKey(d));
        // By day a night not read is a gap; before 4 am the week still ends yesterday.
        Test.assertEqual(d, Pages.RecoveryPages.lastNight(Nav.context()));
        Nav.clock = local(d, 2, 0);
        Test.assertEqual(d - 1, Pages.RecoveryPages.lastNight(Nav.context()));
    } finally { fresh(); }
    return true;
}

(:test)
function sleepDebtSaysWhyItIsNotEstimated(logger as Test.Logger) as Boolean {
    fresh();
    try {
        var d = Calendar.civil(2027, 1, 19);
        Nav.clock = local(d, 9, 0);
        Store.putDay(d, {"sl" => 420});
        var p = Pages.RecoveryPages.debtData(Nav.context());
        Test.assert(p[:now] == null && p[:why].equals("no sleep need from Garmin"));
        var dc = topicDc();
        Pages.RecoveryPages.drawDebt(dc, Nav.context());
        Test.assert(dc.says("Not estimated") && !dc.says("0 min"));
    } finally { fresh(); }
    return true;
}

(:test)
function tonightsNeedSaysWhenGarminsNumberWasRead(logger as Test.Logger) as Boolean {
    fresh();
    try {
        var d = Calendar.civil(2027, 1, 19);
        Nav.clock = local(d, 12, 0);
        var night = sleepNight(d, 420, 480, 0);
        night["pn"] = 505;
        night["nb"] = 480;
        Store.putDay(d, night);
        Store.put("gz", [d, 7 * 3600 + 600]);
        var n = Pages.RecoveryPages.need(Nav.context());
        Test.assert(n[:from] == :garmin && n[:min] == 505);
        Test.assert(n[:asOf].equals("as of " + Snap.wallTime(7 * 3600 + 600, Pages.SleepStory.hour24())));
        var dc = topicDc();
        Pages.RecoveryPages.drawNeed(dc, Nav.context());
        Test.assert(dc.says("8h 25") && dc.says("+25 min") && dc.says(n[:asOf]));
        // A time from an earlier day does not vouch for tonight's number.
        Store.put("gz", [d - 1, 7 * 3600]);
        Test.assert(Pages.RecoveryPages.need(Nav.context())[:asOf].equals("read time unknown"));
        // The app's debt is a fraction of a minute; the need shown is whole.
        night["pn"] = 0;
        night["sdb"] = 5.4;
        Store.putDay(d, night);
        Store.putDay(d - 1, sleepNight(d - 1, 420, 480, 0));
        n = Pages.RecoveryPages.need(Nav.context());
        Test.assert(n[:from] == :estimate && n[:min] == 485 && n[:debt] == 5);
        dc = topicDc();
        Pages.RecoveryPages.drawNeed(dc, Nav.context());
        Test.assert(dc.says("8h 05") && dc.says("+5 min"));
        Store.drop(Store.dayKey(d));
        Store.drop(Store.dayKey(d - 1));
        dc = topicDc();
        Pages.RecoveryPages.drawNeed(dc, Nav.context());
        Test.assert(dc.says("None") && dc.says("no Garmin need") && !dc.starts("as of"));
    } finally { fresh(); }
    return true;
}

(:test)
function bedtimeCuePageSavesTheChosenLead(logger as Test.Logger) as Boolean {
    fresh();
    try {
        Store.put(Remind.SETTINGS, [60, 21 * 60]);
        Test.assertEqual(0, Pages.RecoveryPages.leadAt(60, 70));
        Test.assertEqual(30, Pages.RecoveryPages.leadAt(150, 70));
        Test.assertEqual(90, Pages.RecoveryPages.leadAt(150, 140));
        Test.assert(Pages.RecoveryPages.leadAt(130, 200) == null);
        Pages.RecoveryPages.setLead(90);
        Test.assert(Remind.settings()[0] == 90 && Remind.settings()[1] == 21 * 60);
        var dc = topicDc();
        Pages.RecoveryPages.drawCue(dc, Nav.context());
        Test.assert(dc.says("Off") && dc.says("90 min"));
    } finally { fresh(); }
    return true;
}

(:test)
function recoveryAndStressTopicsOfferTheirPagesInOrder(logger as Test.Logger) as Boolean {
    var keys = new Pages.RecoveryTopic().pages(null);
    var want = [:recovery, :night, :sleep, :debt, :tonight, :rhythm];
    Test.assertEqual(want.size(), keys.size());
    for (var i = 0; i < want.size(); i++) { Test.assert(keys[i] == want[i]); }
    var view = new PageView(:sleep);
    Test.assert(view.offers(:sleep, :tonight) && view.offers(:sleep, :recovery) && view.offers(:stress, :stress));
    return true;
}

(:test)
function everyRecoveryAndStressPageDrawsWithNothingStored(logger as Test.Logger) as Boolean {
    fresh();
    try {
        Nav.clock = local(Calendar.civil(2027, 1, 19), 9, 0);
        Source.scheduleFeed = [null, null];
        var c = Nav.context();
        var s = new Stress.Session();
        s.pending = false;
        var dc = topicDc();
        Pages.RecoveryPages.drawReadiness(dc, c);
        Pages.RecoveryPages.drawNight(dc, c);
        Pages.RecoveryPages.drawSleepNeed(dc, c);
        Pages.RecoveryPages.drawDebt(dc, c);
        Pages.RecoveryPages.drawTonight(dc, c);
        Pages.RecoveryPages.drawBedtimes(dc, c);
        Pages.RecoveryPages.drawNeed(dc, c);
        Pages.RecoveryPages.drawCue(dc, c);
        Stress.drawLastHour(dc, s, c);
        Stress.drawToday(dc, s, c);
        Stress.drawPart(dc, s, c);
        Stress.drawActivities(dc, s, c);
        Stress.drawActivity(dc, s, c);
        Test.assert(dc.says("No score") && dc.says("No bed-by") && dc.says("No recorded starts") && !dc.says("0h 00"));
    } finally { fresh(); }
    return true;
}

// Sleep starts for the seven nights to day `d`, oldest first, in minutes from
// the midnight each night ran over, kept under zone offset `tz`.
(:debug)
function putStarts(d, minutes, tz) {
    for (var i = 0; i < 7; i++) {
        var day = d - 6 + i;
        var row = Store.dayOrNew(day);
        row["be"] = 7 * 3600;
        row["we"] = Clock.start(day, tz) + 7 * 3600;
        row["lt"] = minutes[i] == null ? 0 : minutes[i] * 60 + 8 * 3600 + 1;
        Store.putDay(day, row);
    }
}

(:debug)
function fellAsleep(h24) {
    var c = Nav.context();
    DEMO = {"h24" => h24};
    var dc = topicDc();
    Pages.RecoveryPages.drawBedtimes(dc, c);
    DEMO = null;
    return dc;
}

// [weekday, time, ink] for each row, as drawn.
(:debug)
function sleepRows(dc) {
    var rows = [];
    for (var i = 0; i + 1 < dc.text.size(); i++) {
        var day = dc.text[i][1];
        if (["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"].indexOf(day) >= 0) {
            rows.add([day, dc.text[i + 1][1], dc.text[i + 1][2]]);
        }
    }
    return rows;
}

(:test)
function fellAsleepListsEachNightAndHowFarApartTheyAre(logger as Test.Logger) as Boolean {
    fresh();
    try {
        // A Tuesday, so the seven evenings cross a week boundary.
        var d = Calendar.civil(2027, 1, 19);
        Nav.clock = local(d, 21, 0);
        putStarts(d, [-50, -15, -75, 35, 20, null, -35], Clock.offset(Nav.now()));
        var dc = fellAsleep(false);
        Test.assert(dc.says("1h 50 apart") && dc.says("12 am") && dc.says("earlier") && dc.says("later"));
        Test.assert(!dc.starts("bed") && !dc.says("fell asleep"));
        var want = [["Tue", "11:10"], ["Wed", "11:45"], ["Thu", "10:45"], ["Fri", "12:35"], ["Sat", "12:20"],
            ["Sun", "–"], ["Mon", "11:25"]];
        var rows = sleepRows(dc);
        Test.assertEqual(7, rows.size());
        for (var i = 0; i < 7; i++) {
            Test.assert(rows[i][0].equals(want[i][0]) && rows[i][1].equals(want[i][1]));
            Test.assertEqual(i == 6 ? Draw.paper : Draw.ink, rows[i][2]);
        }
        // Further right is later, on both sides of midnight; the gap has no dot.
        Test.assertEqual(6, dc.circles.size());
        var x = new [6];
        for (var i = 0; i < 6; i++) { x[i] = dc.circles[i][0]; }
        Test.assert(x[2] < x[0] && x[0] < x[5] && x[5] < x[1] && x[1] < x[4] && x[4] < x[3]);
        dc = fellAsleep(true);
        Test.assert(dc.says("00:00") && dc.says("22:45") && dc.says("0:35") && dc.says("1h 50 apart"));
    } finally {
        DEMO = null;
        fresh();
    }
    return true;
}

(:test)
function fellAsleepSaysWhatOneOrEqualNightsCanSupport(logger as Test.Logger) as Boolean {
    fresh();
    try {
        var d = Calendar.civil(2027, 1, 19);
        Nav.clock = local(d, 21, 0);
        var tz = Clock.offset(Nav.now());
        putStarts(d, [null, null, null, null, null, null, null], tz);
        Test.assert(fellAsleep(false).says("No recorded starts"));
        putStarts(d, [null, null, null, 5, null, null, null], tz);
        var dc = fellAsleep(false);
        Test.assert(dc.says("1 night recorded") && !dc.says("Same start time") && dc.circles.size() == 1);
        putStarts(d, [null, -20, null, -20, null, null, null], tz);
        Test.assert(fellAsleep(false).says("Same start time"));
        putStarts(d, [null, -10, null, 15, null, null, null], tz);
        Test.assert(fellAsleep(false).says("25 min apart"));
        // The earliest and latest starts the app keeps: 16:00 and 03:59.
        putStarts(d, [-480, null, null, null, null, null, 239], tz);
        dc = fellAsleep(true);
        Test.assert(dc.says("11h 59 apart") && dc.says("16:00") && dc.says("3:59") && dc.says("00:00"));
    } finally {
        DEMO = null;
        fresh();
    }
    return true;
}

(:test)
function fellAsleepShowsADashForNightsItCannotPlace(logger as Test.Logger) as Boolean {
    fresh();
    try {
        var d = Calendar.civil(2027, 1, 19);
        // 1 am, before the night that just began has ended: last night is Sunday's.
        Nav.clock = local(d, 1, 0);
        var tz = Clock.offset(Nav.now());
        putStarts(d - 1, [-60, -50, -40, -30, -20, -10, 0], tz);
        // Three nights kept under another offset, as before travel or a clock change.
        for (var k = 5; k <= 7; k++) {
            var row = Store.day(d - k);
            row["we"] += 3600;
            Store.putDay(d - k, row);
        }
        var rows = sleepRows(fellAsleep(false));
        var want = [["Mon", "–"], ["Tue", "–"], ["Wed", "–"], ["Thu", "11:30"], ["Fri", "11:40"], ["Sat", "11:50"],
            ["Sun", "12:00"]];
        for (var i = 0; i < 7; i++) { Test.assert(rows[i][0].equals(want[i][0]) && rows[i][1].equals(want[i][1])); }
    } finally {
        DEMO = null;
        fresh();
    }
    return true;
}

(:test)
function fellAsleepAxisLabelsMidnightOrTheMiddleHour(logger as Test.Logger) as Boolean {
    var cases = [[-75, 35, [-120, 60, 0]], [-75, -50, [-120, 60, 0]], [5, 5, [-60, 120, 0]],
        [-200, -150, [-240, -120, -180]], [130, 200, [120, 240, 180]], [-480, 239, [-480, 240, 0]]];
    for (var i = 0; i < cases.size(); i++) {
        var axis = Pages.RecoveryPages.startAxis(cases[i][0], cases[i][1]);
        for (var k = 0; k < 3; k++) { Test.assertEqual(cases[i][2][k], axis[k]); }
    }
    return true;
}

(:test)
function anOvernightWorkoutUnsettlesTheLastHourAndIsListedToday(logger as Test.Logger) as Boolean {
    fresh();
    try {
        var d = Calendar.civil(2027, 1, 19);
        var midnight = local(d, 0, 0);
        var now = midnight + 600;
        Nav.clock = now;
        var start = midnight - 12 * 60;
        Store.putDay(d - 1, {"as" => [[start, 17, Act.CARDIO, -1, -1, 100, 20.0, Act.K_RUN]]});
        var c = Nav.context();
        var read = new Stress.Read(now, c[:tz], true);
        var rising = [15, 26, 31, 34, 36, 39, 41, 45, 49, 53, 55, 58];
        for (var i = 0; i < rising.size(); i++) { read.sample(now - (rising.size() - 1 - i) * 180, rising[i]); }
        read.current = 58;
        var s = daySession(read);
        Test.assertEqual(:rising, read.direction);
        var dc = topicDc();
        Stress.drawLastHour(dc, s, c);
        Test.assert(dc.says("Medium range now") && !dc.says("Rising") && !dc.says("Try a quiet pause"));
        dc = topicDc();
        Stress.drawActivities(dc, s, c);
        Test.assert(dc.says("Run"));
        Test.assertEqual(0, Stress.workouts(c, midnight + 300, now).size());
        Test.assertEqual(0, Stress.workouts(c, midnight, midnight).size());
        Store.putDay(d - 2, {"as" => [[midnight - 25 * 3600, 25 * 60 + 5]]});
        Test.assertEqual(2, Stress.workouts(c, midnight, now).size());
        Test.assert(Store.day(d - 1)["as"][0][0] == start);
    } finally { fresh(); }
    return true;
}

(:test)
function todaySoFarDropsItsTotalsWhenTheClockOrOffsetChanges(logger as Test.Logger) as Boolean {
    fresh();
    var view = new PageView(:stress);
    view.side = 1;
    try {
        var d = Calendar.civil(2027, 1, 19);
        var now = local(d, 12, 0);
        Nav.clock = now;
        Goals.confirm(d, Goals.settings());
        var c = Nav.context();
        var read = new Stress.Read(now, c[:tz], true);
        for (var i = 0; i <= 10; i++) { read.sample(now - i * 180, 58); }
        read.current = 58;
        var s = daySession(read);
        view.stressSession = s;
        var total = "in 30 min measured";
        Test.assert(wrote(view, total));
        var dc = topicDc();
        Stress.drawToday(dc, s, Plan.ctx(now, c[:tz] + 3600));
        Test.assert(!dc.says(total));
        Nav.clock = now - 30 * 60;
        Test.assert(!wrote(view, total) && wrote(view, "Reading today's stress") && s.result == null);
    } finally { view.onHide(); fresh(); }
    return true;
}

// One empty schedule reply keeps the last bed-by for ten seconds. A read of the
// same night in that time can take away the only need it was worked out from.
(:test)
function tonightDropsAKeptBedByWhoseNeedHasGone(logger as Test.Logger) as Boolean {
    fresh();
    var d = Calendar.civil(2026, 12, 16);
    seedWind(d, local(d, 22, 10));
    Nav.clock = local(d, 20, 0);
    Pages.SleepStory._emptyAt = null;
    var first = Pages.RecoveryPages.tonight(Nav.context());
    Test.assert(first[:bed] != null && first[:need][:min] != null);
    // As the sleep read stores a night whose window it can't use.
    var row = Store.day(d);
    PersonalReads.merge(row, {"ws" => 0, "we" => 0, "pn" => 0, "pr" => 0});
    Store.putDay(d, row);
    Source.scheduleFeed = [null, null];
    var p = Pages.RecoveryPages.tonight(Nav.context());
    Pages.RecoveryPages.drawTonight(new LayoutDc(), Nav.context());
    Test.assert(p[:bed] == null && p[:why] != null);
    Pages.SleepStory._again.stop();
    Pages.SleepStory._emptyAt = null;
    fresh();
    return true;
}
