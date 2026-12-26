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
    Test.assert(Week.targets(ws, ws + 14) != null && Week.goals(ws, ws + 14)[1] == 53);
    Goals.confirm(ws + 15, later);
    Test.assert(Week.history().size() == 2);
    Test.assert(Week.targets(ws, ws + 14)[Goals.ZONE2][1] == 150 && Week.targets(ws + 7, ws + 14)[Goals.ZONE2][1] == 150);
    Test.assert(Week.goals(ws, ws + 14)[1] == 53);
    // An edit during the running week changes no closed week.
    Goals.confirm(ws + 17, weekGoals(3, 300, 60));
    Test.assert(Week.history().size() == 2 && Week.targets(ws, ws + 14)[Goals.ZONE2][1] == 150);
    // The running week has no saved targets of its own.
    Test.assert(Week.targets(ws + 14, ws + 14) == null);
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
    var score = Week.goals(ws - 7, ws);
    Test.assert(score[0] == :unsaved && score[1] == null && score[3].size() == 0);
    Goals.confirm(ws + 1, weekGoals(1, 30, 0));
    Test.assert(Week.history().size() == 0 && Week.goals(ws - 7, ws)[0] == :unsaved);
    return true;
}

(:test)
function weekTargetsOlderThanTheKeptDaysAreDropped(logger as Test.Logger) as Boolean {
    fresh();
    var ws = weekMonday();
    Goals.confirm(ws, weekGoals(2, 150, 20));
    Goals.confirm(ws + 7 * 40, weekGoals(1, 150, 20));
    Test.assert(Week.history().size() == Week.KEPT);
    Goals.confirm(ws + 7 * 41, weekGoals(1, 150, 20));
    var kept = Week.history();
    Test.assert(kept.size() == Week.KEPT && kept[0][0] == ws + 7 * 32 && kept[Week.KEPT - 1][0] == ws + 7 * 40);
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
    var closed = Week.sleep(ws, ws + 7);
    Test.assert(closed[0] == null && closed[1] == 4);
    // The running week shows what it has: 480 + 400 + 420 + 390 of 1920, rounded down.
    var running = Week.sleep(ws, ws);
    Test.assert(running[0] == 88 && running[2] == 1690 && running[3] == 1920);
    Store.putDay(ws + 6, {"sl" => 479, "nd" => 480});
    closed = Week.sleep(ws, ws + 7);
    Test.assert(closed[0] == 90 && closed[1] == 5);
    Test.assert(Week.sleep(ws + 7, ws + 7)[0] == null);
    return true;
}

(:test)
function weekGoalScoreCapsEachGoalAndRoundsDownOnce(logger as Test.Logger) as Boolean {
    fresh();
    var ws = weekMonday();
    Goals.confirm(ws, weekGoals(3, 150, 20));
    Store.putDay(ws, {"as" => [[1, 45, Act.STRENGTH, -1, -1, 80], [2, 90, Act.CARDIO, 100, 60, 90]]});
    // 1/3, 100/150 and a capped 1: exactly two thirds.
    var score = Week.goals(ws, ws + 7);
    Test.assert(score[0] == null && score[1] == 66 && !score[2]);
    Test.assert(Week.goals(ws, ws)[0] == :now && Week.goals(ws, ws)[1] == null);
    // A workout not read leaves a floor, unless the goals it affects are met.
    Store.putDay(ws + 1, {"as" => [[3, 30, Act.CARDIO, -1, -1, 10]]});
    score = Week.goals(ws, ws + 7);
    Test.assert(score[1] == 66 && score[2]);
    Store.putDay(ws + 2, {"as" => [[4, 90, Act.CARDIO, 60, 0, 90]]});
    Test.assert(!Week.goals(ws, ws + 7)[2]);
    // A goal that is off is left out of the average.
    Store.put(Week.KEY, [[ws, weekGoals(0, 300, 0)]]);
    score = Week.goals(ws, ws + 7);
    Test.assert(score[1] == 53 && score[2] && score[3].size() == 1);
    Store.put(Week.KEY, [[ws, weekGoals(0, 0, 0)]]);
    Test.assert(Week.goals(ws, ws + 7)[0] == :off);
    return true;
}

(:test)
function weekGoalScoreLeavesSickAndEmptyWeeksUnscored(logger as Test.Logger) as Boolean {
    fresh();
    var ws = weekMonday();
    Goals.confirm(ws, weekGoals(2, 150, 20));
    // No day of the week was kept: unknown, not zero.
    Test.assert(Week.goals(ws, ws + 7)[0] == :unread);
    Store.putDay(ws + 1, {});
    Test.assert(Week.goals(ws, ws + 7)[1] == 0);
    Store.putDay(ws + 3, {"sk" => 1, "sl" => 480, "nd" => 480});
    var score = Week.goals(ws, ws + 7);
    Test.assert(score[0] == :sick && score[1] == null && score[3].size() == 3);
    Test.assert(Week.sleep(ws, ws)[0] == 100);
    Store.put("sk", 1);
    Test.assert(Week.goals(ws + 7, ws + 7)[0] == :sick);
    return true;
}

(:test)
function weekUnreadCountsEachActivityOnce(logger as Test.Logger) as Boolean {
    fresh();
    var ws = weekMonday();
    Store.putDay(ws, {"as" => [[1, 30, Act.CARDIO, -1, -1, 10], [2, 45, Act.UNSURE, -1, -1, 80], [3, 20, Act.OTHER, -1, -1, 80]]});
    Test.assert(Week.unread(ws, null) == 2);
    Test.assert(Week.unread(ws, weekGoals(0, 150, 20)) == 1);
    Test.assert(Goals.credit([2, 45, Act.UNSURE, -1, -1, 80], Goals.STRENGTH) == -1);
    Test.assert(Goals.credit([2, 45, Act.OTHER, -1, -1, 80], Goals.ZONE2) == 0);
    return true;
}
