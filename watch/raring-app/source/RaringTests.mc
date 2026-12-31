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

(:debug)
function fitDay(e, lo, hi, met, est) {
    return {:day => Clock.day(T0, TZ), :e => e, :est => est, :lo => lo, :hi => hi, :prov => false, :met => met};
}

// Everything painted, in order, as [left, top, right, bottom, colour, radius]; a circle has a radius.
(:debug)
class PaintDc extends PageDc {
    var ops = [];
    function initialize() { PageDc.initialize(); }
    function fillRectangle(x, y, w, h) { ops.add([x, y, x + w - 1, y + h - 1, _colour, null]); }
    function fillRoundedRectangle(x, y, w, h, r) { ops.add([x, y, x + w - 1, y + h - 1, _colour, null]); }
    function fillCircle(x, y, r) { ops.add([x - r, y - r, x + r, y + r, _colour, r]); }
}

(:debug)
function painted(days, at) {
    var dc = new PaintDc();
    Pages.RaringPages.drawFit(dc, days, at);
    return dc;
}

// The index of the colour disc of radius 5 centred on (x, y), or null.
(:debug)
function dotAt(dc, x, y) {
    for (var i = 0; i < dc.ops.size(); i++) {
        var o = dc.ops[i];
        if (o[5] == 5 && o[0] == x - 5 && o[1] == y - 5 && o[4] != Draw.paper) { return i; }
    }
    return null;
}

// Whether anything painted after `from` reaches into the box.
(:debug)
function covered(dc, from, left, top, right, bottom) {
    for (var i = from + 1; i < dc.ops.size(); i++) {
        var o = dc.ops[i];
        if (o[0] <= right && o[2] >= left && o[1] <= bottom && o[3] >= top) { return true; }
    }
    return false;
}

(:debug)
function filled(dc, x, y, w, h, colour) {
    for (var i = 0; i < dc.ops.size(); i++) {
        var o = dc.ops[i];
        if (o[5] == null && o[0] == x && o[1] == y && o[2] == x + w - 1 && o[3] == y + h - 1 && o[4] == colour) { return true; }
    }
    return false;
}

// Every Effort near each limit of an aim and at both ends of the scale; a low of -1 is no aim.
(:debug)
function effortsNear(lo as Number, hi as Number) as Array<Number> {
    var out = [] as Array<Number>;
    for (var e = 0; e <= 100; e++) {
        if (e <= 3 || e >= 97 || lo >= 0 && ((e - lo).abs() <= 9 || (e - hi).abs() <= 9)) { out.add(e); }
    }
    return out;
}

// Whether column i's Effort is a whole dot of its colour at its own height.
(:debug)
function dotIsWhole(dc as PaintDc, i as Number, e as Number, lo as Number, hi as Number) as Boolean {
    var x = Pages.RaringPages.column(i);
    var mid = Pages.RaringPages.y(e);
    var state = lo < 0 ? 0 : Edge.aimState(e, lo, hi);
    var colour = state == 0 ? Draw.ex : Draw.aimColour(state, false);
    var dot = dotAt(dc, x, mid);
    return dot != null && dc.ops[dot][4] == colour && !covered(dc, dot, x - 5, mid - 5, x + 5, mid + 5);
}

// Whether column i's aim can be seen: each limit clear of its dot is drawn
// whole, and where the dot lies over both there are strokes beside it.
(:debug)
function aimShows(dc as PaintDc, i as Number, e as Number, lo as Number, hi as Number) as Boolean {
    var x = Pages.RaringPages.column(i);
    var mid = Pages.RaringPages.y(e);
    var top = Pages.RaringPages.y(hi) - 2;
    var bottom = Pages.RaringPages.y(lo) + 1;
    var overTop = top + 1 >= mid - 6 && top <= mid + 6;
    var overBottom = bottom + 1 >= mid - 6 && bottom <= mid + 6;
    // The picked column (1) turns the aim black, except where strokes stand in for it.
    var ink = i == 1 && !(overTop && overBottom) ? Draw.paper : Draw.ink;
    if (!overTop && !filled(dc, x - 5, top, 11, 2, ink)) { return false; }
    if (!overBottom && !filled(dc, x - 5, bottom, 11, 2, ink)) { return false; }
    if (!overTop || !overBottom) { return true; }
    return filled(dc, x - 7, top, 2, 4, ink) && filled(dc, x + 6, top, 2, 4, ink)
        && filled(dc, x - 7, bottom - 2, 2, 4, ink) && filled(dc, x + 6, bottom - 2, 2, 4, ink);
}

(:test)
function raringTwoWeeksKeepsEveryDotWholeAtItsOwnHeight(logger as Test.Logger) as Boolean {
    var lows = [-1, 0, 0, 0, 0, 7, 21, 43, 55, 60, 63, 84, 99, 100] as Array<Number>;
    var highs = [-1, 0, 1, 3, 14, 19, 35, 57, 69, 60, 77, 98, 100, 100] as Array<Number>;
    for (var a = 0; a < lows.size(); a++) {
        var lo = lows[a];
        var hi = highs[a];
        var efforts = effortsNear(lo, hi);
        for (var from = 0; from < efforts.size(); from += 7) {
            // Each Effort on two neighbouring days, the second day picked.
            var days = [] as Array<Dictionary>;
            var read = [] as Array<Number>;
            for (var i = 0; i < 14; i++) {
                var e = efforts[(from + i / 2) % efforts.size()];
                read.add(e);
                days.add(fitDay(e, lo < 0 ? null : lo, lo < 0 ? null : hi, i % 2 == 0, false));
            }
            var dc = painted(days, 1);
            for (var i = 0; i < 14; i++) {
                var e = read[i];
                var ok = dotIsWhole(dc, i, e, lo, hi);
                if (ok && lo >= 0) { ok = aimShows(dc, i, e, lo, hi); }
                if (!ok) {
                    logger.debug("Effort " + e + " aim " + lo + "-" + hi + " column " + i);
                    return false;
                }
            }
        }
    }
    return true;
}

(:test)
function raringTwoWeeksTellsItsMarksApartByShapeAndColour(logger as Test.Logger) as Boolean {
    // Missing, no aim, estimated, on the top, a point under, well past, unread with an aim, a point over,
    // on a narrow aim.
    var days = [fitDay(null, null, null, null, false), fitDay(30, null, null, false, false), fitDay(30, null, null, null, true),
        fitDay(69, 55, 69, true, false), fitDay(54, 55, 69, null, false), fitDay(92, 40, 52, null, false), fitDay(null, 40, 52, null, false),
        fitDay(70, 55, 69, null, false), fitDay(3, 0, 3, null, false)];
    var dc = painted(days, null);
    var x = [] as Array<Number>;
    for (var i = 0; i < days.size(); i++) { x.add(Pages.RaringPages.column(i)); }
    var low = Pages.RaringPages.y(30);
    var top = Pages.RaringPages.y(69);
    var bottom = Pages.RaringPages.y(55);
    Test.assert(dotAt(dc, x[0], low) == null);
    Test.assert(dc.ops[dotAt(dc, x[1], low)][4] == Draw.ex);
    Test.assert(dc.ops[dotAt(dc, x[3], top)][4] == Draw.good);
    Test.assert(dc.ops[dotAt(dc, x[4], Pages.RaringPages.y(54))][4] == Draw.ex);
    Test.assert(dc.ops[dotAt(dc, x[5], Pages.RaringPages.y(92))][4] == Draw.caution);
    Test.assert(dc.ops[dotAt(dc, x[7], Pages.RaringPages.y(70))][4] == Draw.good);
    // Only the estimate has a hole in it.
    Test.assert(filledDisc(dc, x[2], low, 2, Draw.paper) && !filledDisc(dc, x[1], low, 2, Draw.paper));
    // Each limit lies just outside its range; a day without an aim has none.
    Test.assert(filled(dc, x[3] - 5, top - 2, 11, 2, Draw.ink) && filled(dc, x[3] - 5, bottom + 1, 11, 2, Draw.ink));
    Test.assert(!filled(dc, x[1] - 5, top - 2, 11, 2, Draw.ink) && !filled(dc, x[2] - 5, top - 2, 11, 2, Draw.ink));
    Test.assert(filled(dc, x[6] - 5, Pages.RaringPages.y(52) - 2, 11, 2, Draw.ink));
    // Strokes beside a dot only where it hides the whole aim.
    Test.assert(!filled(dc, x[3] - 7, top - 2, 2, 4, Draw.ink) && !filled(dc, x[3] + 6, top - 2, 2, 4, Draw.ink));
    Test.assert(filled(dc, x[8] - 7, Pages.RaringPages.y(3) - 2, 2, 4, Draw.ink) && filled(dc, x[8] + 6, Pages.RaringPages.y(0) - 1, 2, 4, Draw.ink));
    // Slept enough is solid; short of it has a black middle.
    Test.assert(filled(dc, x[3] - 5, 179, 11, 10, Draw.sleep) && !filled(dc, x[3] - 2, 182, 5, 4, Draw.paper));
    Test.assert(filled(dc, x[1] - 5, 179, 11, 10, Draw.sleep) && filled(dc, x[1] - 2, 182, 5, 4, Draw.paper));
    // A picked day stands on white, its aim in black and its Effort as before.
    dc = painted(days, 3);
    Test.assert(filled(dc, x[3] - 7, 90, 15, 99, Draw.ink));
    Test.assert(filled(dc, x[3] - 5, top - 2, 11, 2, Draw.paper) && filled(dc, x[3] - 5, bottom + 1, 11, 2, Draw.paper));
    Test.assert(!filled(dc, x[3] - 5, top - 2, 11, 2, Draw.ink));
    Test.assert(dc.ops[dotAt(dc, x[3], top)][4] == Draw.good);
    // Picked, a buried aim keeps white strokes on black within the column.
    dc = painted(days, 8);
    Test.assert(filled(dc, x[8] - 7, Pages.RaringPages.y(3) - 8, 15, 17, Draw.paper));
    Test.assert(filled(dc, x[8] - 7, Pages.RaringPages.y(3) - 2, 2, 4, Draw.ink) && filled(dc, x[8] + 6, Pages.RaringPages.y(0) - 1, 2, 4, Draw.ink));
    return true;
}

(:debug)
function filledDisc(dc, x, y, r, colour) {
    for (var i = 0; i < dc.ops.size(); i++) {
        var o = dc.ops[i];
        if (o[5] == r && o[0] == x - r && o[1] == y - r && o[4] == colour) { return true; }
    }
    return false;
}
