import Toybox.Lang;
import Toybox.Math;
import Toybox.Test;

// What added up and Two weeks.
(:test)
function raringEffortSplitsSavedWorkoutsFromEverydayMoving(logger as Test.Logger) as Boolean {
    fresh();
    Nav.clock = T0;
    var rows = [savedRow(6, 30, 20, Act.CARDIO, 14.0, Act.K_ROW), savedRow(12, 10, 32, Act.CARDIO, 24.0, Act.K_RUN)];
    var c = workoutDay(100.0, 38.0, 0.0, rows);
    var t = Pages.RaringPages.effort(Nav.context());
    Test.assert(t[:e] == 66 && t[:workouts].size() == 2 && t[:saved] > 0 && t[:every] > 0 && t[:saved] + t[:every] == 66);
    Test.assert(c[:dd]["tg"] == null);
    var dc = new WeekDc();
    drawn(new PageInputView(:today), dc);
    var said = [];
    for (var i = 0; i < dc.text.size(); i++) { said.add(dc.text[i][1]); }
    Test.assert(said.indexOf("Effort today") >= 0 && said.indexOf("No aim yet") >= 0 && said.indexOf("Everyday") >= 0);
    Nav.clock = null;
    return true;
}

(:test)
function raringEffortSaysTheUsualBandWhileSickAndWhenUnread(logger as Test.Logger) as Boolean {
    fresh();
    var tz = Clock.offset(T0);
    var d = Clock.day(T0, tz);
    Nav.clock = T0;
    teachDays(d, 1, 3, 2.0);
    Store.put("sk", 1);
    Store.putDay(d, {"c" => 30000, "t" => 2.5});
    Snap.refresh(T0, false);
    var t = Pages.RaringPages.effort(Plan.ctx(T0, tz));
    Test.assert(t[:sick] && t[:lo] == 8 && t[:hi] == 16);
    Store.drop("sk");
    Store.putDay(d, {});
    t = Pages.RaringPages.effort(Plan.ctx(T0, tz));
    Test.assert(t[:e] == null && t[:saved] == 0 && t[:every] == 0);
    Nav.clock = null;
    return true;
}

(:test)
function raringStartAndTapOnWhatAddedUpOpenItsPartsOrWeek(logger as Test.Logger) as Boolean {
    fresh();
    Nav.clock = T0;
    Goals.confirm(Nav.context()[:d], Goals.settings());
    workoutDay(100.0, 14.0, 0.0, [savedRow(6, 30, 20, Act.CARDIO, 14.0, Act.K_ROW)]);
    var v = new PageInputView(:today);
    Test.assert(v.start() && v.pushedTo == :made);
    v = new PageInputView(:today);
    Test.assert(v.tap(130, 190) && v.pushedTo == :made);
    Test.assert(v.tap(130, 240) && v.id == :week && v.back() && v.id == :dashboard && v.side == 1);
    // A day with nothing read has nothing to explain: Start picks a page.
    Store.putDay(Nav.context()[:d], {});
    v = new PageInputView(:today);
    Test.assert(v.start() && v.pushedTo != :made && v.id == :dashboard && v.side == 1);
    Nav.clock = null;
    return true;
}

(:test)
function raringTwoWeeksCountsReadDaysWithTheAimSavedThen(logger as Test.Logger) as Boolean {
    fresh();
    var d = Clock.day(T0, TZ);
    // In the aim, a bit extra, well past, under; then an early aim, unread and estimated.
    var efforts = [[60, [55, 69, false]], [75, [55, 69, false]], [95, [55, 69, false]], [20, [55, 69, false]]];
    for (var i = 0; i < efforts.size(); i++) {
        var weighted = Math.pow(Math.E, efforts[i][0] * Math.ln(1.0 + Score.TMAX) / 100.0) - 1.0;
        Store.putDay(d - 1 - i, {"c" => 80000, "t" => weighted + 0.05, "tg" => efforts[i][1], "sl" => 480, "nd" => i < 2 ? 480 : 490});
    }
    var sixty = Math.pow(Math.E, 60 * Math.ln(1.0 + Score.TMAX) / 100.0) - 1.0;
    Store.putDay(d - 5, {"c" => 80000, "t" => sixty + 0.05, "tg" => [55, 69, true]});
    Store.putDay(d - 6, {"c" => 100, "t" => 1.0, "tg" => [55, 69, false], "sl" => 400});
    Store.putDay(d - 7, {"est" => 24.0});
    var days = Pages.RaringPages.fit(Plan.ctx(T0, TZ));
    var n = Pages.RaringPages.counts(days);
    Test.assert(n[0] == 3 && n[1] == 5 && n[2] == 2 && n[3] == 4);
    // Today's aim is never lent to a day that saved none.
    Store.putDay(d, {"tg" => [40, 50, false]});
    Store.putDay(d - 8, {"c" => 80000, "t" => sixty + 0.05});
    days = Pages.RaringPages.fit(Plan.ctx(T0, TZ));
    Test.assert(days[6][:e] == 60 && days[6][:lo] == null && Pages.RaringPages.counts(days)[1] == 5);
    Test.assert(days[8][:e] == null && days[7][:est] && days[7][:lo] == null);
    return true;
}

(:test)
function raringTwoWeeksSelectsADayByTapOrStart(logger as Test.Logger) as Boolean {
    fresh();
    Nav.clock = T0;
    Goals.confirm(Nav.context()[:d], Goals.settings());
    var v = new PageInputView(:trends);
    var t = v.topic() as Pages.RaringTopic;
    paint(v);
    Test.assert(v.tap(Pages.RaringPages.column(13), 130) && t.day == 13);
    paint(v);
    Test.assert(v.tap(Pages.RaringPages.column(13), 130) && t.day == null);
    Test.assert(v.tap(130, 240) && t.day == null);
    Test.assert(v.start() && t.day == 13 && v.start() && t.day == 12);
    t.day = 0;
    Test.assert(v.start() && t.day == null);
    Nav.clock = null;
    return true;
}
