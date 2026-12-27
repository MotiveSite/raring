import Toybox.Lang;
import Toybox.Test;

// The Monday of a week well after T0's, so earlier weeks have days to keep.
(:debug)
function weekMonday() { return Clock.weekStart(Clock.day(T0, TZ)); }

(:debug)
function weekGoals(strength, zone2, zone45) {
    return [[strength > 0 ? 1 : 0, strength > 0 ? strength : 2], [zone2 > 0 ? 1 : 0, zone2 > 0 ? zone2 : 150],
        [zone45 > 0 ? 1 : 0, zone45 > 0 ? zone45 : 20]];
}

(:test)
function weekTargetsAreSavedBeforeTheyChange(logger as Test.Logger) as Boolean {
    fresh();
    var ws = weekMonday();
    var first = weekGoals(2, 150, 20);
    var later = weekGoals(1, 60, 0);
    Goals.confirm(ws + 2, first);
    Store.putDay(ws, {"as" => [[1, 45, Act.STRENGTH, -1, -1, 80], [2, 60, Act.CARDIO, 90, 10, 90]]});
    // Two weeks on, both closed weeks ran under the first targets.
    Test.assert(Plan.Week.targets(ws, ws + 14) != null && Plan.Week.goals(ws, ws + 14)[1] == 53);
    Goals.confirm(ws + 15, later);
    Test.assert(Plan.Week.history().size() == 2);
    Test.assert(Plan.Week.targets(ws, ws + 14)[Goals.ZONE2][1] == 150 && Plan.Week.targets(ws + 7, ws + 14)[Goals.ZONE2][1] == 150);
    Test.assert(Plan.Week.goals(ws, ws + 14)[1] == 53);
    // An edit during the running week changes no closed week.
    Goals.confirm(ws + 17, weekGoals(3, 300, 60));
    Test.assert(Plan.Week.history().size() == 2 && Plan.Week.targets(ws, ws + 14)[Goals.ZONE2][1] == 150);
    // The running week has no saved targets of its own.
    Test.assert(Plan.Week.targets(ws + 14, ws + 14) == null);
    return true;
}

(:test)
function weekBeforeTheFirstSavedTargetsIsNotScored(logger as Test.Logger) as Boolean {
    fresh();
    var ws = weekMonday();
    // As an earlier build leaves it: this week confirmed, nothing before it.
    Store.put("gl", weekGoals(2, 150, 20));
    Store.put("rv", {"wk" => ws, "set" => weekGoals(2, 150, 20)});
    Store.putDay(ws - 7, {"as" => [[1, 45, Act.STRENGTH, -1, -1, 80]]});
    var score = Plan.Week.goals(ws - 7, ws);
    Test.assert(score[0] == :unsaved && score[1] == null && score[3].size() == 0);
    Goals.confirm(ws + 1, weekGoals(1, 30, 0));
    Test.assert(Plan.Week.history().size() == 0 && Plan.Week.goals(ws - 7, ws)[0] == :unsaved);
    return true;
}

(:test)
function weekTargetsOlderThanTheKeptDaysAreDropped(logger as Test.Logger) as Boolean {
    fresh();
    var ws = weekMonday();
    Goals.confirm(ws, weekGoals(2, 150, 20));
    Goals.confirm(ws + 7 * 40, weekGoals(1, 150, 20));
    Test.assert(Plan.Week.history().size() == Plan.Week.KEPT);
    Goals.confirm(ws + 7 * 41, weekGoals(1, 150, 20));
    var kept = Plan.Week.history();
    Test.assert(kept.size() == Plan.Week.KEPT && kept[0][0] == ws + 7 * 32 && kept[Plan.Week.KEPT - 1][0] == ws + 7 * 40);
    return true;
}

(:test)
function weekSleepShareCapsEachNightAndNeedsFive(logger as Test.Logger) as Boolean {
    fresh();
    var ws = weekMonday();
    var slept = [600, 400, 420, 390];
    for (var i = 0; i < slept.size(); i++) { Store.putDay(ws + i, {"sl" => slept[i], "nd" => 480}); }
    // A night without a need, and a need without a night, are not counted.
    Store.putDay(ws + 4, {"sl" => 500});
    Store.putDay(ws + 5, {"nd" => 480});
    var closed = Plan.Week.sleep(ws, ws + 7);
    Test.assert(closed[0] == null && closed[1] == 4);
    // The running week shows what it has: 480 + 400 + 420 + 390 of 1920, rounded down.
    var running = Plan.Week.sleep(ws, ws);
    Test.assert(running[0] == 88 && running[2] == 1690 && running[3] == 1920);
    Store.putDay(ws + 6, {"sl" => 479, "nd" => 480});
    closed = Plan.Week.sleep(ws, ws + 7);
    Test.assert(closed[0] == 90 && closed[1] == 5);
    Test.assert(Plan.Week.sleep(ws + 7, ws + 7)[0] == null);
    return true;
}

(:test)
function weekGoalScoreCapsEachGoalAndRoundsDownOnce(logger as Test.Logger) as Boolean {
    fresh();
    var ws = weekMonday();
    Goals.confirm(ws, weekGoals(3, 150, 20));
    weekRead(ws);
    Store.putDay(ws, {"as" => [[1, 45, Act.STRENGTH, -1, -1, 80], [2, 90, Act.CARDIO, 100, 60, 90]]});
    // 1/3, 100/150 and a capped 1: exactly two thirds.
    var score = Plan.Week.goals(ws, ws + 7);
    Test.assert(score[0] == null && score[1] == 66 && !score[2]);
    Test.assert(Plan.Week.goals(ws, ws)[0] == :now && Plan.Week.goals(ws, ws)[1] == null);
    // A workout not read leaves a floor, unless the goals it affects are met.
    Store.putDay(ws + 1, {"as" => [[3, 30, Act.CARDIO, -1, -1, 10]]});
    score = Plan.Week.goals(ws, ws + 7);
    Test.assert(score[1] == 66 && score[2]);
    Store.putDay(ws + 2, {"as" => [[4, 90, Act.CARDIO, 60, 0, 90]]});
    Test.assert(!Plan.Week.goals(ws, ws + 7)[2]);
    // A goal that is off is left out of the average.
    Store.put(Plan.Week.KEY, [[ws, weekGoals(0, 300, 0)]]);
    score = Plan.Week.goals(ws, ws + 7);
    Test.assert(score[1] == 53 && score[2] && score[3].size() == 1);
    Store.put(Plan.Week.KEY, [[ws, weekGoals(0, 0, 0)]]);
    Test.assert(Plan.Week.goals(ws, ws + 7)[0] == :off);
    return true;
}

(:test)
function weekGoalScoreLeavesSickAndEmptyWeeksUnscored(logger as Test.Logger) as Boolean {
    fresh();
    var ws = weekMonday();
    Goals.confirm(ws, weekGoals(2, 150, 20));
    // No day of the week was read: unknown, not zero. A night from Garmin
    // alone reads no workouts.
    Test.assert(Plan.Week.goals(ws, ws + 7)[0] == :unread);
    Store.putDay(ws + 1, {"sl" => 480, "nd" => 480});
    Test.assert(Plan.Week.goals(ws, ws + 7)[0] == :unread);
    // Nor does a day the collector opened with no covered time.
    Store.putDay(ws + 1, {"c" => 0});
    Test.assert(Plan.Week.goals(ws, ws + 7)[0] == :unread);
    // One day read is a floor of 0; all seven make it a measured 0.
    Store.putDay(ws + 1, {"c" => 600});
    Test.assert(Plan.Week.goals(ws, ws + 7)[1] == 0 && Plan.Week.goals(ws, ws + 7)[2]);
    weekRead(ws);
    Test.assert(Plan.Week.goals(ws, ws + 7)[1] == 0 && !Plan.Week.goals(ws, ws + 7)[2]);
    Store.putDay(ws + 3, {"sk" => 1, "sl" => 480, "nd" => 480});
    var score = Plan.Week.goals(ws, ws + 7);
    Test.assert(score[0] == :sick && score[1] == null && score[3].size() == 3);
    Test.assert(Plan.Week.sleep(ws, ws)[0] == 100);
    Store.put("sk", 1);
    Test.assert(Plan.Week.goals(ws + 7, ws + 7)[0] == :sick);
    return true;
}

(:test)
function weekUnreadCountsEachActivityOnce(logger as Test.Logger) as Boolean {
    fresh();
    var ws = weekMonday();
    Store.putDay(ws, {"as" => [[1, 30, Act.CARDIO, -1, -1, 10], [2, 45, Act.UNSURE, -1, -1, 80], [3, 20, Act.OTHER, -1, -1, 80]]});
    Test.assert(Plan.Week.unread(ws, null) == 2);
    Test.assert(Plan.Week.unread(ws, weekGoals(0, 150, 20)) == 1);
    Test.assert(Goals.credit([2, 45, Act.UNSURE, -1, -1, 80], Goals.STRENGTH) == -1);
    Test.assert(Goals.credit([2, 45, Act.OTHER, -1, -1, 80], Goals.ZONE2) == 0);
    return true;
}

// Every day of the week from `ws` with covered time and nothing saved.
(:debug)
function weekRead(ws) {
    for (var d = ws; d < ws + 7; d++) { Store.putDay(d, {"c" => 600}); }
}

// A context at day `d`, for the pages' numbers.
(:debug)
function weekContext(d) { return {:now => T0, :tz => TZ, :d => d, :dd => Store.day(d)}; }

(:test)
function weekPagesSayWhatIsLeftAndWhichDayAddedIt(logger as Test.Logger) as Boolean {
    fresh();
    var ws = weekMonday();
    Goals.confirm(ws, weekGoals(2, 150, 20));
    Store.putDay(ws, {"as" => [[1, 45, Act.STRENGTH, -1, -1, 80], [2, 40, Act.CARDIO, 25, 0, 90]]});
    Store.putDay(ws + 2, {"as" => [[3, 30, Act.CARDIO, -1, -1, 10]]});
    Store.putDay(ws + 3, {"as" => [[4, 28, Act.CARDIO, 18, 8, 90]]});
    var p = Pages.WeekPages.thisWeek(weekContext(ws + 3));
    Test.assertEqual("3 days left", p[:head]);
    Test.assertEqual("1 left", Pages.WeekPages.word(p[:rows][Goals.STRENGTH], p[:read]));
    Test.assertEqual("43+ of 150", Pages.WeekPages.word(p[:rows][Goals.ZONE2], p[:read]));
    Test.assertEqual("Last day", Pages.WeekPages.thisWeek(weekContext(ws + 6))[:head]);
    var days = Pages.WeekPages.days(weekContext(ws + 3));
    var cells = days[:rows][Goals.ZONE2][:cells];
    Test.assert(cells[0][0] == 25 && cells[2][0] == 0 && cells[2][1] == 1 && cells[3][0] == 18);
    // A day nothing was kept for, and days to come, have no cell.
    Test.assert(cells[1] == null && cells[4] == null);
    Test.assertEqual("? = no heart rate", days[:note]);
    var list = Pages.WeekViews.counted(Goals.ZONE45, ws);
    Test.assert(list.size() == 2 && list[0][2] == -1 && list[1][2] == 8);
    Test.assertEqual("Str 1 · Z2 25 · Z4–5 0", Pages.WeekViews.sum(Plan.savedWorkouts(Store.day(ws))));
    return true;
}

(:test)
function weekLastShowsWhatItAllowedAgainstItsOwnTargets(logger as Test.Logger) as Boolean {
    fresh();
    var ws = weekMonday();
    Test.assertEqual("Not recorded", Pages.WeekPages.last(weekContext(ws + 7))[:note]);
    Goals.confirm(ws, weekGoals(2, 150, 20));
    weekRead(ws);
    Store.putDay(ws, {"as" => [[1, 45, Act.STRENGTH, -1, -1, 80], [2, 45, Act.STRENGTH, -1, -1, 80],
        [3, 90, Act.CARDIO, 90, 12, 90], [4, 30, Act.CARDIO, -1, -1, 10]]});
    // This week's new targets leave last week's alone.
    Goals.confirm(ws + 7, weekGoals(1, 60, 5));
    var p = Pages.WeekPages.last(weekContext(ws + 8));
    Test.assert(p[:rows][0][:met] && p[:rows][0][:text].equals("2 of 2"));
    Test.assertEqual("90+ of 150", p[:rows][1][:text]);
    Test.assertEqual("1 workout not read", p[:note]);
    // Without saved targets the amounts stand alone.
    Store.drop(Plan.Week.KEY);
    p = Pages.WeekPages.last(weekContext(ws + 8));
    Test.assert(p[:rows][0][:target] == null && p[:rows][0][:text].equals("2 sessions"));
    Test.assertEqual("90+ min", p[:rows][1][:text]);
    Test.assertEqual("Goals not saved then", p[:note]);
    return true;
}

// Paints every supporting page, and drives the editor by button and by tap.
(:test)
function weekViewsPaintAndTheEditorKeepsOnlyWhatIsSaved(logger as Test.Logger) as Boolean {
    fresh();
    var d = Nav.context()[:d];
    var ws = Clock.weekStart(d);
    Goals.confirm(d, weekGoals(2, 150, 20));
    Store.putDay(d, {"sl" => 420, "nd" => 480, "as" => [[1, 45, Act.STRENGTH, -1, -1, 80], [2, 30, Act.CARDIO, -1, -1, 10]]});
    paint(new Pages.WeekDayView(d));
    paint(new Pages.WeekCountedView(Goals.STRENGTH));
    paint(new Pages.WeekSumsView(Pages.WeekPages.SHOWN, false));
    paint(new Pages.WeekSumsView(Pages.WeekPages.SHOWN, true));
    paint(new Pages.WeekSumsView(0, false));
    paint(new Pages.WeekSumsView(0, true));
    var view = new Pages.WeekGoalsView();
    paint(view);
    view.tap(130, 145);
    view.tap(206, 132);
    Test.assert(view.editor.set[Goals.ZONE2][1] == 165 && Goals.settings()[Goals.ZONE2][1] == 150);
    // Back during a button edit drops only that edit.
    view.move(-1);
    view.pick();
    view.move(-1);
    view.back();
    Test.assert(!view.back());
    var again = new Pages.WeekGoalsView();
    again.tap(130, 145);
    again.tap(206, 132);
    again.tap(130, 222);
    Test.assert(Goals.settings()[Goals.ZONE2][1] == 165);
    return true;
}

(:debug)
class WeekDc extends PageDc {
    function initialize() { PageDc.initialize(); }
    function drawRoundedRectangle(x, y, w, h, r) {}
}

(:debug)
function paintsWeek(view, t) {
    var dc = new WeekDc();
    drawn(view, dc);
    for (var i = 0; i < dc.text.size(); i++) { if (dc.text[i][1].equals(t)) { return true; } }
    return false;
}

(:debug)
function greyBars(view) {
    var dc = new WeekDc();
    drawn(view, dc);
    var grey = 0;
    for (var i = 0; i < dc.bars.size(); i++) { if (dc.bars[i][3] == Draw.ink) { grey++; } }
    return grey;
}

(:test)
function weekTopicPaintsFourPagesAndOpensOnlyWhatItNames(logger as Test.Logger) as Boolean {
    fresh();
    var d = Nav.context()[:d];
    var ws = Clock.weekStart(d);
    Goals.confirm(d, weekGoals(2, 150, 20));
    Store.putDay(ws, {"as" => [[1, 45, Act.STRENGTH, -1, -1, 80], [2, 75, Act.CARDIO, 75, 10, 90]]});
    var view = new PageInputView(:week);
    var titles = ["This week", "Day by day", "Weekly scores", "Last week"];
    Test.assertEqual(4, view.pageNames().size());
    for (var i = 0; i < titles.size(); i++) {
        Test.assert(view.selectSide(i) && paintsWeek(view, titles[i]));
    }
    view.selectSide(0);
    Test.assert(greyBars(view) == 0);
    // Sick pauses what is still short, in grey.
    Store.put("sk", 1);
    Test.assert(paintsWeek(view, "Goals paused") && paintsWeek(view, "Paused") && greyBars(view) == 3);
    Store.drop("sk");
    // A tap on nothing stays, and By day moves across with Back returning.
    Test.assert(view.tap(130, 66) && view.side == 0);
    Test.assert(view.tap(96, 232) && view.side == 1);
    Test.assert(view.back() && view.side == 0);
    Test.assert(Pages.WeekPages.tapThisWeek(166, 232)[0] == :goals);
    Test.assert(Pages.WeekPages.tapThisWeek(130, 111)[1] == Goals.STRENGTH && Pages.WeekPages.tapThisWeek(130, 187)[1] == Goals.ZONE45);
    Test.assert(Pages.WeekPages.tapDays(130, 87, 3) == 0 && Pages.WeekPages.tapDays(130, 150, 3) == 3 && Pages.WeekPages.tapDays(130, 171, 3) == null);
    Test.assert(Pages.WeekPages.tapScores(37, 90)[0] == :sleepSums && Pages.WeekPages.tapScores(37, 90)[1] == 0);
    Test.assert(Pages.WeekPages.tapScores(182, 160)[0] == :goalSums && Pages.WeekPages.tapScores(182, 160)[1] == 5);
    return true;
}

// Every string a page writes.
(:debug)
function weekWords(view) {
    var dc = new WeekDc();
    drawn(view, dc);
    var out = [];
    for (var i = 0; i < dc.text.size(); i++) { out.add(dc.text[i][1]); }
    return out;
}

(:test)
function weekWithNothingReadShowsNoZero(logger as Test.Logger) as Boolean {
    fresh();
    var d = Nav.context()[:d];
    var ws = Clock.weekStart(d);
    Goals.confirm(d, weekGoals(2, 150, 20));
    // Nights imported from Garmin, this week and last, read no workouts.
    Store.putDay(ws, {"sl" => 400, "nd" => 480});
    Store.putDay(ws - 7, {"sl" => 400});
    var p = Pages.WeekPages.thisWeek(weekContext(d));
    Test.assert(!p[:read]);
    for (var g = 0; g < Goals.COUNT; g++) { Test.assertEqual("not read", Pages.WeekPages.word(p[:rows][g], p[:read])); }
    var days = Pages.WeekPages.days(weekContext(d));
    Test.assertEqual("Not read yet", days[:note]);
    for (var g = 0; g < Goals.COUNT; g++) {
        for (var i = 0; i < 7; i++) { Test.assert(days[:rows][g][:cells][i] == null); }
    }
    Test.assertEqual("Not recorded", Pages.WeekPages.last(weekContext(d))[:note]);
    var counted = weekWords(new Pages.WeekCountedView(Goals.ZONE2));
    Test.assert(counted.indexOf("–") >= 0 && counted.indexOf("Not read yet") >= 0 && counted.indexOf("0 min") < 0);
    Test.assert(weekWords(new Pages.WeekDayView(d)).indexOf("Not read yet") >= 0);
    Test.assert(weekWords(new Pages.WeekSumsView(Pages.WeekPages.SHOWN, true)).indexOf("0 of 150") < 0);
    // Read, with nothing done, is zero.
    Store.putDay(d, {"c" => 600});
    p = Pages.WeekPages.thisWeek(weekContext(d));
    Test.assertEqual("150 min left", Pages.WeekPages.word(p[:rows][Goals.ZONE2], p[:read]));
    days = Pages.WeekPages.days(weekContext(d));
    Test.assert(days[:rows][Goals.ZONE2][:cells][d - ws][0] == 0 && days[:note] == null);
    return true;
}

(:test)
function weekScoresDashAWeekWithNoNights(logger as Test.Logger) as Boolean {
    fresh();
    // Goals set, so no review stands in front of the page.
    Goals.confirm(Nav.context()[:d], weekGoals(2, 150, 20));
    var view = new PageInputView(:week);
    view.selectSide(2);
    var words = weekWords(view);
    Test.assert(words.indexOf("few") < 0 && words.indexOf("0") < 0 && words.indexOf("–") >= 0);
    var head = weekWords(new Pages.WeekSumsView(0, false));
    Test.assert(head.indexOf("No nights") >= 0 && head.indexOf("Too few") < 0);
    // Too few nights to score still says so.
    Store.putDay(Clock.weekStart(Nav.context()[:d]) - 7, {"sl" => 400, "nd" => 480});
    Test.assert(weekWords(view).indexOf("few") >= 0);
    return true;
}

// The first pass before 06:00 on Monday leaves Sunday and Monday with no
// covered time, which no Week screen reads as a day.
(:test)
function weekScreensClaimNoZeroFromAnEarlyMondayPass(logger as Test.Logger) as Boolean {
    fresh();
    Nav.clock = T0;
    var ws = Clock.weekStart(Nav.context()[:d]);
    var now = Clock.start(ws, Clock.offset(T0)) + 3 * 3600;
    Nav.clock = now;
    Store.put("gl", weekGoals(2, 150, 20));
    Store.put("rv", {"wk" => ws - 7, "set" => weekGoals(2, 150, 20)});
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
    Test.assert(Store.day(ws - 1)["c"] == 0 && Store.day(ws)["c"] == 0);
    var c = Nav.context();

    var p = Pages.WeekPages.thisWeek(c);
    for (var g = 0; g < Goals.COUNT; g++) { Test.assertEqual("not read", Pages.WeekPages.word(p[:rows][g], p[:read])); }
    var days = Pages.WeekPages.days(c);
    Test.assert(days[:rows][Goals.ZONE2][:cells][0] == null && days[:note].equals("Not read yet"));
    Test.assert(weekWords(new Pages.WeekDayView(ws)).indexOf("Not read yet") >= 0);
    var words = weekWords(new Pages.WeekCountedView(Goals.ZONE2));
    Test.assert(words.indexOf("–") >= 0 && words.indexOf("Not read yet") >= 0 && words.indexOf("0 min") < 0);
    var scores = Pages.WeekPages.scores(c);
    Test.assert(scores[5][2][0] == :unread && Pages.WeekPages.goalLabel(scores[5][2]).equals("–"));
    words = weekWords(new Pages.WeekSumsView(5, true));
    Test.assert(words.indexOf("Not scored") >= 0 && words.indexOf("not recorded") >= 0 && words.indexOf("–") >= 0);
    Test.assert(words.indexOf("0/150") < 0 && words.indexOf("0+/150") < 0);
    var last = Pages.WeekPages.last(c);
    Test.assert(last[:note].equals("Not recorded") && last[:rows].size() == 0 && last[:foot] == null);
    Test.assert(wrote(new Pages.ReviewView(), "Not recorded"));

    // A sick week with nothing read keeps saying so.
    Store.putDay(ws - 7, {"sk" => 1, "c" => 0});
    last = Pages.WeekPages.last(c);
    Test.assert(last[:note].equals("Not recorded") && last[:foot].equals("Sick · nothing missed"));
    words = weekWords(new Pages.WeekSumsView(5, true));
    Test.assert(words.indexOf("Paused") >= 0 && words.indexOf("0/150") < 0);
    Nav.clock = null;
    return true;
}

(:test)
function weekScreensMarkAPartReadWeekAsAtLeast(logger as Test.Logger) as Boolean {
    fresh();
    Nav.clock = T0;
    var c = Nav.context();
    var from = Clock.weekStart(c[:d]) - 7;
    Store.put("gl", weekGoals(2, 150, 20));
    Store.put("rv", {"wk" => from, "set" => weekGoals(2, 150, 20)});

    // Seven days read and nothing saved is a measured zero.
    weekRead(from);
    var last = Pages.WeekPages.last(c);
    Test.assert(last[:rows][Goals.ZONE2][:text].equals("0 of 150") && !last[:rows][Goals.ZONE2][:unread] && last[:note] == null);
    var score = Pages.WeekPages.scores(c)[5][2];
    Test.assert(score[1] == 0 && Pages.WeekPages.goalLabel(score).equals("0"));
    var words = weekWords(new Pages.WeekSumsView(5, true));
    Test.assert(words.indexOf("0%") >= 0 && words.indexOf("average of 3") >= 0 && words.indexOf("0/150") >= 0);

    // One day read, by a saved workout with no heart rate or covered time.
    for (var d = from; d < from + 7; d++) { Store.putDay(d, {"c" => 0}); }
    Store.putDay(from, {"as" => [[1, 45, Act.STRENGTH, -1, -1, 80]]});
    // Nights count on their own, read day or not.
    for (var d = from + 1; d < from + 6; d++) { Store.putDay(d, {"sl" => 480, "nd" => 480}); }
    Test.assert(Plan.Week.sleep(from, from + 7)[0] == 100);
    last = Pages.WeekPages.last(c);
    Test.assert(last[:rows][Goals.STRENGTH][:text].equals("1+ of 2") && last[:rows][Goals.ZONE2][:text].equals("0+ of 150"));
    Test.assert(last[:rows][Goals.ZONE2][:unread] && last[:note].equals("6 days not recorded"));
    score = Pages.WeekPages.scores(c)[5][2];
    Test.assert(score[1] == 16 && Pages.WeekPages.goalLabel(score).equals("16+"));
    words = weekWords(new Pages.WeekSumsView(5, true));
    Test.assert(words.indexOf("16+%") >= 0 && words.indexOf("at least; 6 days not recorded") >= 0);
    Test.assert(words.indexOf("1+/2") >= 0 && words.indexOf("0+/150") >= 0 && words.indexOf("0+%") >= 0);
    var view = new Pages.ReviewView();
    Test.assert(wrote(view, "0+ of 3 met") && wrote(view, "1+ of 2") && wrote(view, "6 days not recorded"));

    // A workout not read is still said beside the missing days.
    Store.putDay(from + 1, {"as" => [[2, 30, Act.CARDIO, -1, -1, 10]]});
    words = weekWords(new Pages.WeekSumsView(5, true));
    Test.assert(words.indexOf("5 days not recorded, 1 unread") >= 0);
    Test.assert(Pages.WeekPages.last(c)[:note].equals("5 days not recorded"));

    // Without saved targets the amounts are floors too.
    Store.put("rv", {"wk" => from + 7, "set" => weekGoals(2, 150, 20)});
    last = Pages.WeekPages.last(c);
    Test.assert(last[:rows][Goals.STRENGTH][:text].equals("1+ sessions") && last[:rows][Goals.ZONE2][:text].equals("0+ min"));
    Test.assertEqual("Goals not saved then", last[:note]);

    // A sick part week keeps its pause and the floors.
    Store.put("rv", {"wk" => from, "set" => weekGoals(2, 150, 20)});
    Store.putDay(from, {"sk" => 1, "as" => [[1, 45, Act.STRENGTH, -1, -1, 80]]});
    last = Pages.WeekPages.last(c);
    Test.assert(last[:note].equals("Sick · nothing missed") && last[:rows][Goals.ZONE2][:text].equals("0+ of 150"));
    words = weekWords(new Pages.WeekSumsView(5, true));
    Test.assert(words.indexOf("Paused") >= 0 && words.indexOf("0+/150") >= 0);

    // The running week's days to come are not missing.
    for (var d = from + 7; d <= c[:d]; d++) { Store.putDay(d, {"c" => 600}); }
    words = weekWords(new Pages.WeekSumsView(Pages.WeekPages.SHOWN, true));
    Test.assert(words.indexOf("In progress") >= 0 && words.indexOf("0/150") >= 0);
    Nav.clock = null;
    return true;
}

// Earlier days of the running week that were not read are said, and counts
// short of a goal are floors.
(:test)
function weekRunningSaysWhichCountsAreMissingDays(logger as Test.Logger) as Boolean {
    fresh();
    Nav.clock = T0;
    var ws = Clock.weekStart(Nav.context()[:d]);
    Nav.clock = Clock.start(ws + 3, Clock.offset(T0)) + 43200;
    Goals.confirm(ws, weekGoals(2, 150, 20));
    Store.putDay(ws + 3, {"c" => 600});
    var c = Nav.context();

    var p = Pages.WeekPages.thisWeek(c);
    Test.assertEqual("3 days not recorded", p[:sub]);
    Test.assertEqual("150 min left", Pages.WeekPages.word(p[:rows][Goals.ZONE2], p[:read]));
    var words = weekWords(new Pages.WeekCountedView(Goals.ZONE2));
    Test.assert(words.indexOf("0+ min") >= 0 && words.indexOf("3 days not recorded") >= 0 && words.indexOf("Nothing yet this week") < 0);
    Test.assert(weekWords(new Pages.WeekCountedView(Goals.STRENGTH)).indexOf("0+ sessions") >= 0);
    words = weekWords(new Pages.WeekSumsView(Pages.WeekPages.SHOWN, true));
    Test.assert(words.indexOf("3 days not recorded") >= 0 && words.indexOf("0+/150") >= 0 && words.indexOf("0/150") < 0);

    // With the earlier days read, a zero and what is left are known. Today
    // still to be read is not a missing day.
    for (var d = ws; d < ws + 3; d++) { Store.putDay(d, {"c" => 600}); }
    Store.putDay(ws + 3, {"c" => 0});
    p = Pages.WeekPages.thisWeek(c);
    Test.assert(p[:sub].find("not recorded") == null);
    words = weekWords(new Pages.WeekCountedView(Goals.ZONE2));
    Test.assert(words.indexOf("0 min") >= 0 && words.indexOf("Nothing yet this week") >= 0);
    words = weekWords(new Pages.WeekSumsView(Pages.WeekPages.SHOWN, true));
    Test.assert(words.indexOf("scored after Sunday") >= 0 && words.indexOf("0/150") >= 0);
    Nav.clock = null;
    return true;
}
