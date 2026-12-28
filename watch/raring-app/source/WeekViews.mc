import Toybox.Graphics;
import Toybox.Lang;
import Toybox.WatchUi;

// Nested in Pages: a module or class of its own would take room in the background.
module Pages {
    // The pages the Week topic opens over its own: one day, what counted, a
    // week's two sums and Set your week. Foreground only.
    class WeekViews {
        static function openDay(day) { open(new WeekDayView(day)); }
        static function openCounted(goal) { open(new WeekCountedView(goal)); }
        static function openSums(column, goals) { open(new WeekSumsView(column, goals)); }
        // A due review is offered here: last week's results, then the goals.
        static function openGoals() {
            if (Snap.reviewOwed(Nav.context()[:d]) == null) {
                open(new WeekGoalsView());
                return;
            }
            var v = new ReviewView();
            v.over = true;
            Nav.open(v, new ReviewDelegate(v));
        }

        static function open(view) { Nav.open(view, new WeekDelegate(view)); }

        static function duration(m) { return m < 60 ? m.toString() + " min" : (m / 60).toString() + "h " + (m % 60).format("%02d"); }

        // "8:15".
        static function hours(m) { return (m / 60).toString() + ":" + (m % 60).format("%02d"); }

        static function kindName(r) {
            var kind = r.size() > 7 ? r[7] : r[2] == Act.STRENGTH ? Act.K_LIFT : Act.K_GENERIC;
            return Plan.KIND_NAMES[kind];
        }

        // What one saved activity added to the goals, as [words, colour].
        static function added(r) {
            if (r[2] == Act.STRENGTH) { return ["+1 session", Draw.ink]; }
            if (r[2] == Act.UNSURE) { return ["? not confirmed", Draw.caution]; }
            if (r[2] != Act.CARDIO) { return ["no goal credit", Draw.ink]; }
            if (r[3] < 0 || r[4] < 0) { return ["? not read", Draw.caution]; }
            if (r[3] == 0 && r[4] == 0) { return ["no zone min", Draw.ink]; }
            var t = r[3] > 0 ? "Z2 " + r[3] : "";
            if (r[4] > 0) { t += (t.length() > 0 ? " · " : "") + "Z4–5 " + r[4]; }
            return [t, Draw.ink];
        }

        // What the whole day added to each goal.
        static function sum(rows) {
            var t = "";
            var names = ["Str ", " · Z2 ", " · Z4–5 "];
            for (var g = 0; g < Goals.COUNT; g++) {
                var a = WeekPages.added(rows, g);
                t += names[g] + a[0] + (a[1] > 0 ? "+" : "");
            }
            return t;
        }

        // The week's activities that added to goal `g`, or may have, oldest
        // first: [day, row, what it added or -1].
        static function counted(g, ws) {
            var out = [];
            for (var d = ws; d < ws + 7; d++) {
                var rows = Plan.savedWorkouts(Store.day(d));
                for (var i = 0; i < rows.size(); i++) {
                    var v = Goals.credit(rows[i], g);
                    if (v != 0) { out.add([d, rows[i], v]); }
                }
            }
            return out;
        }

        // ‹ and › at the foot of a page that steps through days or weeks.
        static function arrows(dc, before, after, word) {
            if (before) { WeekPages.middle(dc, 100, 237, "‹ " + word, 18, Draw.link); }
            if (after) { WeekPages.middle(dc, 160, 237, word + " ›", 18, Draw.link); }
        }

        // -1 or 1 for a tap on an arrow, else 0.
        static function arrowTap(x, y) { return y < 222 ? 0 : x < 130 ? -1 : 1; }
    }

    // One day of this week: each saved activity and what it added.
    class WeekDayView extends WatchUi.View {
        static const SHOWN = 3;
        var day;
        var top = 0;

        function initialize(day_) {
            View.initialize();
            day = day_;
        }

        private function rows() { return Plan.savedWorkouts(Store.day(day)); }

        // Scrolls a long day, then steps to the day before or after.
        function move(d) {
            var n = rows().size();
            if (n > SHOWN && top + d >= 0 && top + d <= n - SHOWN) { top += d; }
            else { step(d); }
            WatchUi.requestUpdate();
            return true;
        }

        function step(d) {
            var today = Nav.context()[:d];
            var next = day + d;
            if (next < Clock.weekStart(today) || next > today) { return; }
            day = next;
            top = 0;
        }

        function pick() { return true; }
        function back() { return false; }

        function tap(x, y) {
            var d = WeekViews.arrowTap(x, y);
            if (d != 0) {
                step(d);
                WatchUi.requestUpdate();
            }
            return true;
        }

        function onUpdate(screen) {
            var dc = Draw.begin(screen);
            var today = Nav.context()[:d];
            WeekPages.title(dc, WeekPages.dated(day));
            var list = rows();
            if (list.size() == 0) {
                Draw.centre(dc, 130, Plan.Week.recorded(Store.day(day)) ? "No saved activity" : day == today ? "Not read yet" : "Not recorded", 22, Draw.ink);
            }
            for (var i = 0; i < SHOWN && top + i < list.size(); i++) {
                var r = list[top + i];
                var y = 68 + 52 * i;
                var what = WeekViews.added(r);
                WeekPages.left(dc, 40, y, WeekViews.kindName(r), 22, Draw.ink);
                WeekPages.right(dc, 214, y, Plan.brief(r[1]), 20, Draw.ink);
                WeekPages.left(dc, 40, y + 22, what[0], 20, what[1]);
                dc.setColor(Draw.track, Graphics.COLOR_TRANSPARENT);
                dc.drawLine(40, y + 31, 220, y + 31);
            }
            if (list.size() > SHOWN) { Draw.scroll(dc, top, list.size() - SHOWN + 1); }
            WeekViews.arrows(dc, day > Clock.weekStart(today), day < today, "day");
        }
    }

    // Which of this week's activities counted for a goal. Up and Down move a
    // focus through them and Start opens the focused one's day, as a tap does.
    class WeekCountedView extends WatchUi.View {
        static const SHOWN = 4;
        var goal;
        var focus = -1;
        var top = 0;

        function initialize(goal_) {
            View.initialize();
            goal = goal_;
        }

        private function rows() { return WeekViews.counted(goal, Clock.weekStart(Nav.context()[:d])); }

        function move(d) {
            var n = rows().size();
            if (n == 0) { return true; }
            focus = focus < 0 ? (d > 0 ? 0 : n - 1) : (focus + d + n) % n;
            if (focus < top) { top = focus; }
            if (focus >= top + SHOWN) { top = focus - SHOWN + 1; }
            WatchUi.requestUpdate();
            return true;
        }

        function pick() {
            var list = rows();
            if (list.size() > 0) { WeekViews.openDay(list[focus < 0 ? top : focus][0]); }
            return true;
        }

        function back() { return false; }

        function tap(x, y) {
            var i = y - 114;
            var list = rows();
            if (i >= 0 && i / 26 < SHOWN && top + i / 26 < list.size()) { WeekViews.openDay(list[top + i / 26][0]); }
            return true;
        }

        function onUpdate(screen) {
            var dc = Draw.begin(screen);
            var ws = Clock.weekStart(Nav.context()[:d]);
            var set = Goals.settings();
            var p = Goals.progress(goal, ws);
            WeekPages.title(dc, Goals.name(goal));
            var read = Plan.Week.anyRecorded(ws);
            var missing = Plan.Week.missingDays(ws, Nav.context()[:d]);
            var more = missing > 0 && (set[goal][0] != 1 || p[0] < set[goal][1]);
            var total = !read ? "–" : goal == Goals.STRENGTH ? (more ? p[0] + "+ sessions" : WeekPages.amount(goal, p[0])) :
                p[0] + (more || p[2] > 0 ? "+" : "") + " min";
            Draw.centre(dc, 83, total, 40, Draw.ink);
            Draw.centre(dc, 107, set[goal][0] != 1 ? "goal off" : "of " + set[goal][1] + (goal == Goals.STRENGTH ? "" : " min"), 20, Draw.ink);
            var list = rows();
            if (list.size() == 0) {
                Draw.centre(dc, 160, !read ? "Not read yet" : missing > 0 ? WeekPages.missing(missing) : "Nothing yet this week", 20, Draw.ink);
            }
            for (var i = 0; i < SHOWN && top + i < list.size(); i++) {
                var at = top + i;
                var d = list[at][0];
                var v = list[at][2];
                var y = 132 + 26 * i;
                WeekPages.left(dc, 41, y, Calendar.weekdayName(d) + " " + WeekViews.kindName(list[at][1]), 20, Draw.ink);
                var t = v < 0 ? "? ›" : (goal == Goals.STRENGTH ? "+" + v : v + " min") + " ›";
                WeekPages.right(dc, 220, y, t, 20, v < 0 ? Draw.caution : Draw.link);
                if (at == focus) { Draw.ring(dc, 38, y - 19, 184, 27); }
            }
            if (list.size() > SHOWN) { Draw.scroll(dc, top, list.size() - SHOWN + 1); }
        }
    }

    // The sums behind one week's two scores: Start turns between them, Up and
    // Down step through the weeks.
    class WeekSumsView extends WatchUi.View {
        // 0 the oldest week, WeekPages.SHOWN the running one.
        var column;
        var goals;

        function initialize(column_, goals_) {
            View.initialize();
            column = column_;
            goals = goals_;
        }

        function monday() { return Clock.weekStart(Nav.context()[:d]) - 7 * (WeekPages.SHOWN - column); }

        function move(d) {
            var next = column + d;
            if (next >= 0 && next <= WeekPages.SHOWN) {
                column = next;
                WatchUi.requestUpdate();
            }
            return true;
        }

        function pick() {
            goals = !goals;
            WatchUi.requestUpdate();
            return true;
        }

        function back() { return false; }

        function tap(x, y) {
            var d = WeekViews.arrowTap(x, y);
            return d == 0 ? true : move(d);
        }

        function onUpdate(screen) {
            var dc = Draw.begin(screen);
            var ws = monday();
            var thisWeek = Clock.weekStart(Nav.context()[:d]);
            WeekPages.title(dc, (goals ? "Goals · " : "Sleep · ") + WeekPages.date(ws));
            if (goals) { drawGoals(dc, ws, thisWeek); } else { drawSleep(dc, ws, thisWeek); }
            WeekViews.arrows(dc, column > 0, column < WeekPages.SHOWN, "week");
        }

        private function drawSleep(dc, ws, thisWeek) {
            var s = Plan.Week.sleep(ws, thisWeek);
            var running = ws == thisWeek;
            var head = s[0] != null ? s[0] + "%" : running || s[1] == 0 ? "No nights" : "Too few";
            Draw.centre(dc, 79, head, s[0] != null ? 40 : 34, Draw.ink);
            var sub = s[0] == null ? (s[1] == 0 ? "none counted" : s[1] + " of 7 nights counted") :
                running ? "so far, " + s[1] + (s[1] == 1 ? " night" : " nights") :
                WeekViews.duration(s[2]) + " of " + WeekViews.duration(s[3]);
            Draw.centre(dc, 103, sub, 20, Draw.ink);
            for (var i = 0; i < 7; i++) {
                var x = 55 + 25 * i;
                var n = Plan.Week.night(Store.day(ws + i));
                var slept = n == null ? null : n[0];
                var need = n == null ? null : n[1];
                // Every other night's hours drop a line, so each stays readable.
                var at = i % 2 == 0 ? 203 : 220;
                if (slept == null) {
                    WeekPages.middle(dc, x, at, "–", 18, Draw.ink);
                } else {
                    var top = barTop(slept);
                    if (need == null) {
                        dc.setColor(Draw.ink, Graphics.COLOR_TRANSPARENT);
                        dc.drawRoundedRectangle(x - 8, top, 16, 170 - top, 2);
                    } else {
                        var full = barTop(slept < need ? slept : need);
                        dc.setColor(Draw.sleep, Graphics.COLOR_TRANSPARENT);
                        dc.fillRoundedRectangle(x - 8, full, 16, 170 - full, 2);
                        if (slept > need && top < full) {
                            dc.setColor(Draw.ink, Graphics.COLOR_TRANSPARENT);
                            dc.drawRoundedRectangle(x - 7, top, 14, full - top, 1);
                        }
                    }
                    WeekPages.middle(dc, x, at, WeekViews.hours(slept), 18, Draw.ink);
                }
                if (need != null) {
                    dc.setColor(Draw.ink, Graphics.COLOR_TRANSPARENT);
                    dc.fillRectangle(x - 10, barTop(need) - 1, 20, 3);
                }
                WeekPages.middle(dc, x, 186, ["M", "T", "W", "T", "F", "S", "S"][i], 18, Draw.ink);
            }
        }

        // A night's bar top, four to ten hours over the plot's height.
        private function barTop(min) {
            var m = min < 240 ? 240 : min > 600 ? 600 : min;
            return 169 - (m - 240) * 16 / 100;
        }

        private function drawGoals(dc, ws, thisWeek) {
            var score = Plan.Week.goals(ws, thisWeek);
            var why = score[0];
            var head = why == null ? score[1] + (score[2] ? "+" : "") + "%" : why == :sick ? "Paused" :
                why == :now ? "In progress" : why == :off ? "Off" : "Not scored";
            var set = ws == thisWeek ? Goals.settings() : Plan.Week.targets(ws, thisWeek);
            var days = Plan.Week.recordedDays(ws);
            var kept = days > 0;
            var missing = Plan.Week.missingDays(ws, Nav.context()[:d]);
            var gaps = missing > 0;
            var sub = why == :sick ? "sick week, not scored" :
                why == :now ? (gaps ? WeekPages.missing(missing) : "scored after Sunday") :
                why == :off ? "no goal was on" : why == :unsaved ? "goals not saved then" : "not recorded";
            if (why == null) {
                var unread = Plan.Week.unread(ws, set);
                sub = !score[2] ? "average of " + score[3].size() : !gaps ? "at least; one not read" :
                    unread == 0 ? "at least; " + WeekPages.missing(missing) : WeekPages.missing(missing) + ", " + unread + " unread";
            }
            Draw.centre(dc, 84, head, why == null ? 44 : 32, Draw.ink);
            Draw.centre(dc, why == :now ? 109 : 106, sub, 18, Draw.ink);
            for (var g = 0; g < Goals.COUNT; g++) {
                var y = 134 + 31 * g;
                var on = set != null && set[g][0] == 1;
                // Day by day's short names: "Zone 4–5" runs into "119+/120".
                WeekPages.left(dc, 34, y, ["Strength", "Z2", "Z4–5"][g], 20, Draw.ink);
                var p = Goals.progress(g, ws);
                if (!on) {
                    var t = set != null ? "off" : !kept ? "–" : WeekPages.amount(g, p[0]) + (p[2] > 0 || gaps ? "+" : "");
                    WeekPages.right(dc, 228, y, t, 20, Draw.ink);
                    continue;
                }
                var target = set[g][1];
                var more = p[0] < target && (p[2] > 0 || gaps) ? "+" : "";
                WeekPages.right(dc, 178, y, kept ? p[0] + more + "/" + target : "–", 20, Draw.ink);
                var share = p[0] >= target ? 100 : p[0] * 100 / target;
                if (why == null) { WeekPages.right(dc, 228, y, share + more + "%", 20, Draw.ink); }
                Draw.bar(dc, 38, y + 8, 184, 6, kept ? share / 100.0 : 0.0, Draw.ex);
                if (!kept) { WeekPages.hatch(dc, 38, y + 8, 222, 6); }
            }
        }
    }

    // The goals being set: all three in order, the selected one large between
    // its minus and plus. A tap on those changes it and a tap on another goal
    // selects it. With the buttons Up and Down move the focus, Start edits, Up
    // and Down then change, Start confirms and Back undoes that edit.
    class GoalEditor {
        static const TOP = 52;
        static const SMALL = 34;
        static const BIG = 76;
        static const PILL_Y = 198;
        static const MINUS_X = 54;
        var at = 0;
        var set;
        var editing = false;
        // Set once a button moved the focus: taps alone draw no ring.
        var keys = false;
        private var _original;
        private var _before = null;
        // The goal drawn large; the pill's focus leaves it there.
        private var _shown = 0;

        function initialize() {
            _original = Goals.settings();
            set = _original;
        }

        function move(d) {
            keys = true;
            if (editing) { set = Goals.step(at, set, -d); }
            else { select((at + d + Goals.COUNT + 1) % (Goals.COUNT + 1)); }
        }

        // :save when the pill has the focus.
        function pick() {
            keys = true;
            if (at == Goals.COUNT) { return :save; }
            _before = editing ? null : set;
            editing = !editing;
            return null;
        }

        function back() {
            if (!editing) { return false; }
            set = _before;
            editing = false;
            return true;
        }

        private function select(to) {
            at = to;
            if (to < Goals.COUNT) { _shown = to; }
        }

        // :save for the pill, except during an edit, which it finishes.
        function tap(x, y) {
            if (y >= PILL_Y - 2) {
                if (x < 60 || x > 200) { return null; }
                if (editing) { editing = false; return null; }
                return :save;
            }
            var top = TOP;
            for (var g = 0; g < Goals.COUNT; g++) {
                var h = g == _shown ? BIG : SMALL;
                if (y >= top && y < top + h && x >= 24 && x <= 236) {
                    keys = false;
                    if (g != _shown) {
                        // What is on screen stays: moving on keeps an edit.
                        editing = false;
                        select(g);
                    } else if (x < 96 || x > 164) {
                        at = g;
                        set = Goals.step(g, set, x < 130 ? -1 : 1);
                    }
                }
                top += h;
            }
            return null;
        }

        function changed() {
            for (var g = 0; g < Goals.COUNT; g++) {
                if (set[g][0] != _original[g][0] || (set[g][0] == 1 && set[g][1] != _original[g][1])) { return true; }
            }
            return false;
        }

        function draw(dc, save, keep) {
            var top = TOP;
            for (var g = 0; g < Goals.COUNT; g++) {
                var on = set[g][0] == 1;
                var unit = g == Goals.STRENGTH ? (on && set[g][1] == 1 ? "session" : "sessions") : "min";
                if (g != _shown) {
                    WeekPages.left(dc, 46, top + 23, Goals.name(g), 20, Draw.ink);
                    WeekPages.right(dc, 214, top + 23, on ? set[g][1] + " " + unit : "Off", 20, Draw.ink);
                    top += SMALL;
                    continue;
                }
                Draw.centre(dc, top + 20, Goals.name(g), 20, Draw.ink);
                if (on) { Draw.runs(dc, top + 60, [[set[g][1].toString(), 40, Draw.ink], 5, [unit, 18, Draw.ink]], 130); }
                else { Draw.centre(dc, top + 60, "Off", 40, Draw.ink); }
                adjust(dc, MINUS_X, top + 46, false);
                adjust(dc, 260 - MINUS_X, top + 46, true);
                if (keys && at == g && !editing) { Draw.ring(dc, 32, top, 196, BIG - 4); }
                top += BIG;
            }
            var label = editing ? "Done" : changed() ? save : keep;
            var focus = keys && at == Goals.COUNT;
            // Short and narrow enough for its lower corners to clear the rim.
            var w = Draw.width(dc, label, 22) + 20;
            dc.setColor(Draw.ink, Graphics.COLOR_TRANSPARENT);
            if (focus) {
                dc.fillRoundedRectangle(130 - w / 2, PILL_Y, w, 32, 16);
            } else {
                dc.setPenWidth(3);
                dc.drawRoundedRectangle(130 - w / 2, PILL_Y, w, 32, 16);
                dc.setPenWidth(1);
            }
            Draw.centre(dc, PILL_Y + 23, label, 22, focus ? Draw.paper : Draw.ink);
        }

        // The minus or plus: an outline, and filled while the buttons change the value.
        private function adjust(dc, x, y, plus) {
            dc.setColor(Draw.link, Graphics.COLOR_TRANSPARENT);
            if (editing) {
                dc.fillCircle(x, y, 19);
                dc.setColor(Draw.paper, Graphics.COLOR_TRANSPARENT);
            }
            dc.setPenWidth(3);
            if (!editing) { dc.drawCircle(x, y, 18); }
            dc.drawLine(x - 8, y, x + 8, y);
            if (plus) { dc.drawLine(x, y - 8, x, y + 8); }
            dc.setPenWidth(1);
        }
    }

    // Set your week, from the Week page. Back leaves the goals as they were.
    class WeekGoalsView extends WatchUi.View {
        var editor;
        private var _week;

        function initialize() {
            View.initialize();
            _week = Clock.weekStart(Nav.context()[:d]);
            editor = new GoalEditor();
        }

        function move(d) {
            editor.move(d);
            WatchUi.requestUpdate();
            return true;
        }

        function pick() {
            if (editor.pick() == :save) { return save(); }
            WatchUi.requestUpdate();
            return true;
        }

        function back() {
            if (!editor.back()) { return false; }
            WatchUi.requestUpdate();
            return true;
        }

        function tap(x, y) {
            if (editor.tap(x, y) == :save) { return save(); }
            WatchUi.requestUpdate();
            return true;
        }

        // A week that closed under this editor is reviewed first: leave unsaved.
        private function save() {
            var d = Nav.context()[:d];
            if (Clock.weekStart(d) == _week && Snap.reviewOwed(d) == null) {
                Goals.confirm(d, editor.set);
                Snap.refresh(Nav.now(), false);
            }
            WatchUi.popView(WatchUi.SLIDE_RIGHT);
            return true;
        }

        function onUpdate(screen) {
            var dc = Draw.begin(screen);
            WeekPages.title(dc, "Set your week");
            editor.draw(dc, "Save", "Keep");
        }
    }

    class WeekDelegate extends WatchUi.BehaviorDelegate {
        private var _view;
        function initialize(view) { BehaviorDelegate.initialize(); _view = view; }
        function onNextPage() { return _view.move(1); }
        function onPreviousPage() { return _view.move(-1); }
        // A tap reaches onSelect too; taps are handled where they land.
        function onSelect() { return false; }
        function onKey(evt) { return evt.getKey() == WatchUi.KEY_ENTER && _view.pick(); }
        function onTap(evt) {
            var c = evt.getCoordinates();
            return _view.tap(Draw.tap(c[0]), Draw.tap(c[1]));
        }
        function onBack() { return _view.back(); }
    }
}
