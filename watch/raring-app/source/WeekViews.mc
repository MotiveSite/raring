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
        static function openGoals() { open(new WeekGoalsView()); }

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
            if (r[2] == Act.STRENGTH) { return ["+1 session", Draw.ex]; }
            if (r[2] == Act.UNSURE) { return ["? not confirmed", Draw.caution]; }
            if (r[2] != Act.CARDIO) { return ["no goal credit", Draw.grey]; }
            if (r[3] < 0 || r[4] < 0) { return ["? not read", Draw.caution]; }
            if (r[3] == 0 && r[4] == 0) { return ["no zone min", Draw.grey]; }
            var t = r[3] > 0 ? "Z2 " + r[3] : "";
            if (r[4] > 0) { t += (t.length() > 0 ? " · " : "") + "Z4–5 " + r[4]; }
            return [t, Draw.ex];
        }

        // The footer of One day: what the whole day added to each goal.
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
            if (before) { WeekPages.middle(dc, 100, 239, "‹ " + word, 16, WeekPages.pink()); }
            if (after) { WeekPages.middle(dc, 160, 239, word + " ›", 16, WeekPages.pink()); }
        }

        // -1 or 1 for a tap on an arrow, else 0.
        static function arrowTap(x, y) { return y < 222 ? 0 : x < 130 ? -1 : 1; }
    }

    // One day of this week: each saved activity and what it added.
    class WeekDayView extends WatchUi.View {
        static const SHOWN = 5;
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
                Draw.centre(dc, 130, Plan.Week.recorded(Store.day(day)) ? "No saved activity" : day == today ? "Not read yet" : "Not recorded", 21, Draw.grey);
            }
            for (var i = 0; i < SHOWN && top + i < list.size(); i++) {
                var r = list[top + i];
                var y = 66 + 30 * i;
                var what = WeekViews.added(r);
                WeekPages.left(dc, 34, y, WeekViews.kindName(r), 18, Draw.ink);
                WeekPages.left(dc, 106, y, Plan.brief(r[1]), 14, Draw.grey);
                WeekPages.right(dc, 228, y, what[0], 16, what[1]);
                dc.setColor(Draw.track, Graphics.COLOR_TRANSPARENT);
                dc.drawLine(34, y + 9, 228, y + 9);
            }
            if (list.size() > SHOWN) { Draw.scroll(dc, top, list.size() - SHOWN + 1); }
            if (list.size() > 0) { Draw.centre(dc, 219, WeekViews.sum(list), 16, Draw.ink); }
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
            var i = y - 113;
            var list = rows();
            if (i >= 0 && i / 28 < SHOWN && top + i / 28 < list.size()) { WeekViews.openDay(list[top + i / 28][0]); }
            return true;
        }

        function onUpdate(screen) {
            var dc = Draw.begin(screen);
            var ws = Clock.weekStart(Nav.context()[:d]);
            var set = Goals.settings();
            var p = Goals.progress(goal, ws);
            WeekPages.title(dc, Goals.name(goal));
            var read = Plan.Week.anyRecorded(ws);
            var total = !read ? "–" : goal == Goals.STRENGTH ? WeekPages.amount(goal, p[0]) : p[0] + (p[2] > 0 ? "+" : "") + " min";
            Draw.centre(dc, 85, total, 40, read ? Draw.ex : Draw.grey);
            Draw.centre(dc, 107, set[goal][0] != 1 ? "goal off" : "of " + set[goal][1] + (goal == Goals.STRENGTH ? "" : " min"), 18, Draw.grey);
            var list = rows();
            if (list.size() == 0) { Draw.centre(dc, 160, read ? "Nothing yet this week" : "Not read yet", 20, Draw.grey); }
            for (var i = 0; i < SHOWN && top + i < list.size(); i++) {
                var at = top + i;
                var d = list[at][0];
                var v = list[at][2];
                var y = 132 + 28 * i;
                WeekPages.left(dc, 42, y, Calendar.weekdayName(d) + " " + WeekViews.kindName(list[at][1]), 17, Draw.ink);
                var t = v < 0 ? "? not read ›" : (goal == Goals.STRENGTH ? "+" + v : v + " min") + " ›";
                WeekPages.right(dc, 218, y, t, 17, v < 0 ? Draw.caution : Draw.ex);
                if (at == focus) { Draw.ring(dc, 34, y - 20, 192, 27); }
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
            Draw.centre(dc, 100, sub, 17, Draw.grey);
            for (var i = 0; i < 7; i++) {
                var x = 49 + 27 * i;
                var n = Plan.Week.night(Store.day(ws + i));
                var slept = n == null ? null : n[0];
                var need = n == null ? null : n[1];
                if (slept == null) {
                    WeekPages.middle(dc, x, 188, "–", 14, Draw.grey);
                } else {
                    var top = barTop(slept);
                    if (need == null) {
                        dc.setColor(Draw.grey, Graphics.COLOR_TRANSPARENT);
                        dc.drawRoundedRectangle(x - 8, top, 16, 173 - top, 2);
                    } else {
                        var full = barTop(slept < need ? slept : need);
                        dc.setColor(Draw.ex, Graphics.COLOR_TRANSPARENT);
                        dc.fillRoundedRectangle(x - 8, full, 16, 173 - full, 2);
                        if (slept > need && top < full) {
                            dc.setColor(Draw.grey, Graphics.COLOR_TRANSPARENT);
                            dc.drawRoundedRectangle(x - 7, top, 14, full - top, 1);
                        }
                    }
                    WeekPages.middle(dc, x, 188, WeekViews.hours(slept), 14, Draw.ink);
                }
                if (need != null) {
                    dc.setColor(Draw.ink, Graphics.COLOR_TRANSPARENT);
                    dc.fillRectangle(x - 10, barTop(need) - 1, 20, 3);
                }
                WeekPages.middle(dc, x, 203, ["M", "T", "W", "T", "F", "S", "S"][i], 14, Draw.grey);
            }
            Draw.centre(dc, 219, "line: need · outline: not used", 14, Draw.grey);
        }

        // A night's bar top, four to ten hours over the plot's height.
        private function barTop(min) {
            var m = min < 240 ? 240 : min > 600 ? 600 : min;
            return 172 - (m - 240) * 18 / 100;
        }

        private function drawGoals(dc, ws, thisWeek) {
            var score = Plan.Week.goals(ws, thisWeek);
            var why = score[0];
            var head = why == null ? score[1] + (score[2] ? "+" : "") + "%" : why == :sick ? "Paused" :
                why == :now ? "In progress" : why == :off ? "Off" : "Not scored";
            var sub = why == null ? (score[2] ? "at least; one not read" : "average of " + score[3].size()) :
                why == :sick ? "sick week, not scored" : why == :now ? "scored after Sunday" :
                why == :off ? "no goal was on" : why == :unsaved ? "goals not saved then" : "not recorded";
            Draw.centre(dc, 84, head, why == null ? 44 : 32, Draw.ink);
            Draw.centre(dc, 106, sub, 16, Draw.grey);
            var set = ws == thisWeek ? Goals.settings() : Plan.Week.targets(ws, thisWeek);
            var kept = Plan.Week.anyRecorded(ws);
            for (var g = 0; g < Goals.COUNT; g++) {
                var y = 134 + 31 * g;
                var on = set != null && set[g][0] == 1;
                WeekPages.left(dc, 34, y, Goals.name(g), 17, set == null || on ? Draw.ink : Draw.grey);
                var p = Goals.progress(g, ws);
                if (!on) {
                    var t = set != null ? "off" : !kept ? "–" : WeekPages.amount(g, p[0]) + (p[2] > 0 ? "+" : "");
                    WeekPages.right(dc, 228, y, t, 17, Draw.grey);
                    continue;
                }
                var target = set[g][1];
                WeekPages.right(dc, 180, y, kept ? WeekPages.of(p[0], target, p[2]) : "–", 17, Draw.ink);
                var share = p[0] >= target ? 100 : p[0] * 100 / target;
                if (why == null) { WeekPages.right(dc, 228, y, share + "%", 17, Draw.ex); }
                Draw.bar(dc, 34, y + 6, 194, 6, kept ? share / 100.0 : 0.0, Draw.ex);
                if (!kept) { WeekPages.hatch(dc, 34, y + 6, 228, 6); }
            }
        }
    }

    // Set your week: the goal editor as the design draws it. A tap on − or +
    // changes that goal; with the buttons, Up and Down move between the goals and
    // Start edits the one in focus, as the weekly review does. Back leaves the
    // goals as they were.
    class WeekGoalsView extends WatchUi.View {
        static const ROW_Y = 66;
        static const ROW_STEP = 48;
        var at = 0;
        private var _original;
        private var _set;
        private var _editing = false;
        private var _before = null;
        // Set once a button moved the focus: taps alone draw no ring.
        private var _keys = false;
        private var _week;

        function initialize() {
            View.initialize();
            _week = Clock.weekStart(Nav.context()[:d]);
            _original = Goals.settings();
            _set = _original;
        }

        function move(d) {
            _keys = true;
            if (_editing) { _set = Goals.step(at, _set, -d); }
            else { at = (at + d + Goals.COUNT + 1) % (Goals.COUNT + 1); }
            WatchUi.requestUpdate();
            return true;
        }

        function pick() {
            _keys = true;
            if (at == Goals.COUNT) { return save(); }
            _before = _editing ? null : _set;
            _editing = !_editing;
            WatchUi.requestUpdate();
            return true;
        }

        function back() {
            if (!_editing) { return false; }
            _set = _before;
            _editing = false;
            WatchUi.requestUpdate();
            return true;
        }

        function tap(x, y) {
            if (y >= 208 && x >= 60 && x <= 200) { return save(); }
            var row = (y - (ROW_Y - 14)) / ROW_STEP;
            if (y < ROW_Y - 14 || row >= Goals.COUNT) { return true; }
            var direction = x < 90 ? -1 : x > 170 ? 1 : 0;
            if (direction == 0) { return true; }
            _editing = false;
            _keys = false;
            at = row;
            _set = Goals.step(row, _set, direction);
            WatchUi.requestUpdate();
            return true;
        }

        private function changed() {
            for (var g = 0; g < Goals.COUNT; g++) {
                if (_set[g][0] != _original[g][0] || (_set[g][0] == 1 && _set[g][1] != _original[g][1])) { return true; }
            }
            return false;
        }

        // A week that closed under this editor is reviewed first: leave unsaved.
        private function save() {
            var d = Nav.context()[:d];
            if (Clock.weekStart(d) == _week && Snap.reviewOwed(d) == null) {
                Goals.confirm(d, _set);
                Snap.refresh(Nav.now(), false);
            }
            WatchUi.popView(WatchUi.SLIDE_RIGHT);
            return true;
        }

        function onUpdate(screen) {
            var dc = Draw.begin(screen);
            var pink = WeekPages.pink();
            WeekPages.title(dc, "Set your week");
            for (var g = 0; g < Goals.COUNT; g++) {
                var y = ROW_Y + ROW_STEP * g;
                var on = _set[g][0] == 1;
                var focus = _keys && g == at;
                Draw.centre(dc, y, Goals.name(g), 18, Draw.grey);
                var v = !on ? "Off" : _set[g][1].toString() + (g == Goals.STRENGTH ? "" : " min");
                Draw.centre(dc, y + 26, v, 27, focus && _editing ? pink : on ? Draw.ink : Draw.grey);
                if (focus && !_editing) { Draw.ring(dc, 86, y - 17, 88, 49); }
                for (var side = -1; side <= 1; side += 2) {
                    var x = 130 + 72 * side;
                    dc.setColor(pink, Graphics.COLOR_TRANSPARENT);
                    dc.setPenWidth(3);
                    dc.drawCircle(x, y + 12, 18);
                    dc.drawLine(x - 7, y + 12, x + 7, y + 12);
                    if (side > 0) { dc.drawLine(x, y + 5, x, y + 19); }
                    dc.setPenWidth(1);
                }
            }
            dc.setColor(pink, Graphics.COLOR_TRANSPARENT);
            dc.fillRoundedRectangle(67, 210, 126, 34, 17);
            Draw.centre(dc, 235, changed() ? "Save" : "Keep", 22, Draw.paper);
            if (_keys && at == Goals.COUNT) { Draw.ring(dc, 63, 206, 134, 42); }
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
