import Toybox.System;
import Toybox.WatchUi;

module Weight {
    class CheckIn extends WatchUi.View {
        private var _reminder;
        private var _focus = 0;
        private var _live = false;
        private var _status = :start;
        private var _revision;
        private var _checked;

        function initialize() { View.initialize(); }

        function onShow() as Void {
            _live = true;
            if (_status != :start) { return; }
            var now = Nav.now();
            _revision = Weight.revision();
            if (_revision != null && !PersonalReads.stopped()) {
                _reminder = Weight.show(Weight.load(_revision), now);
            }
            if (_reminder != null) { _status = :confirmed; }
            else { check(now); }
        }

        function onHide() as Void { _live = false; }

        function check(now) {
            _status = :loading;
            if (Weight.reading()) { Weight.follow = method(:done); }
            else if (!Weight.start(now, Weight.tail(PersonalReads.today(now)), method(:done))) { _status = :waiting; }
        }

        function done(code) as Void {
            if (!_live) { return; }
            var now = Nav.now();
            _status = :waiting;
            if (code == 200 && _revision == Weight.revision() && !PersonalReads.stopped()) {
                var saved = Weight.load(_revision);
                var first = Weight.checked(saved, now, Weight.interval());
                if (first != null) {
                    var today = PersonalReads.today(now);
                    _checked = [first, today, Weight.latest(saved, today)];
                    _reminder = Weight.show(saved, now);
                    if (_reminder != null) { _status = :confirmed; }
                    else if (Weight.latest(saved, today) == null) {
                        _status = :empty;
                        Weight.mark(:dismiss, now);
                    } else { _status = :checked; }
                }
            }
            WatchUi.requestUpdate();
        }

        function actions() { return _reminder[1] ? [:snooze, :dismiss, :off] : [:dismiss, :off]; }

        function move(delta) {
            if (_status != :confirmed) { return false; }
            var n = actions().size();
            _focus = (_focus + delta + n) % n;
            WatchUi.requestUpdate();
            return true;
        }

        function answer(at) {
            var act = actions()[at];
            if (act == :off) { Weight.settings(0); }
            else { Weight.finish(act, Nav.now()); }
            return close();
        }

        function start() {
            if (_status == :confirmed) { return answer(_focus); }
            if (_status == :checked || _status == :empty) { return close(); }
            if (_status == :waiting) { check(Nav.now()); WatchUi.requestUpdate(); }
            return true;
        }

        const ACTION_STEP = 37;

        // The first action's top: two actions sit lower than three.
        private function actionTop() { return 124 + (3 - actions().size()) * ACTION_STEP / 2; }

        function tap(x, y) {
            if (x < 49 || x > 211) { return false; }
            if (_status != :confirmed) { return y >= 170 && y <= 220 && start(); }
            var at = (y - actionTop()).toNumber();
            return at >= 0 && at / ACTION_STEP < actions().size() && answer(at / ACTION_STEP);
        }

        function close() {
            Menu.refresh();
            WatchUi.popView(WatchUi.SLIDE_RIGHT);
            return true;
        }

        function back() {
            if (_status == :confirmed) { Weight.finish(:dismiss, Nav.now()); }
            return close();
        }

        // The time since the last weigh-in Garmin has, or how far back it looked.
        private function since(dc, last, first, today) {
            if (last == null) {
                Draw.centre(dc, 82, "No weigh-in", 30, Draw.ink);
                Draw.centre(dc, 108, "in Garmin for " + (today - first + 1) + " days", 20, Draw.ink);
                return;
            }
            var days = today - last;
            Draw.centre(dc, 85, days == 0 ? "Today" : days == 1 ? "1 day" : days + " days", 44, Draw.ink);
            Draw.centre(dc, 115, (days == 0 ? "weighed in, " : "since weigh-in, ") + Weight.date(last), 18, Draw.ink);
        }

        function onUpdate(screenDc) as Void {
            var dc = Draw.begin(screenDc);
            Pages.WeekPages.title(dc, "Weight check-in");
            if (_status == :confirmed) {
                since(dc, _reminder[0], _reminder[3], _reminder[4]);
                var rows = actions();
                for (var i = 0; i < rows.size(); i++) {
                    var y = actionTop() + i * ACTION_STEP;
                    var label = rows[i] == :snooze ? "Snooze 7 days" : rows[i] == :dismiss ? "Dismiss" : "Stop reminders";
                    var on = i == _focus;
                    if (on) {
                        var w = Draw.width(dc, label, 20) + 36;
                        dc.setColor(Draw.ink, Graphics.COLOR_TRANSPARENT);
                        dc.fillRoundedRectangle(130 - w / 2, y + 1, w, 32, 16);
                    }
                    Draw.centre(dc, y + 24, label, 20, on ? Draw.paper : Draw.ink);
                }
            } else {
                var complete = _status == :checked || _status == :empty;
                if (complete) {
                    since(dc, _checked[2], _checked[0], _checked[1]);
                    if (_status == :checked) { Draw.centre(dc, 152, "No reminder due", 20, Draw.ink); }
                } else {
                    Draw.centre(dc, 121, _status == :loading ? "Checking Garmin" : "Waiting for Garmin", 24, Draw.ink);
                }
                if (_status != :loading) { Draw.pill(dc, 175, 120, complete ? "Done" : "Try again"); }
            }
            if (DEMO != null) {
                var status = _status == :confirmed ? "confirmed" : _status == :checked ? "checked" : _status == :empty ? "empty" : _status == :loading ? "loading" : "waiting";
                System.println("Raring demo weight check-in " + status);
            }
        }
    }

    class CheckInDelegate extends WatchUi.BehaviorDelegate {
        private var _view;
        function initialize(view) { BehaviorDelegate.initialize(); _view = view; }
        function onNextPage() { return _view.move(1); }
        function onPreviousPage() { return _view.move(-1); }
        function onBack() { return _view.back(); }
        function onKey(evt) { return evt.getKey() == WatchUi.KEY_ENTER && _view.start(); }
        function onTap(evt) {
            var c = evt.getCoordinates();
            return _view.tap(Draw.tap(c[0]), Draw.tap(c[1]));
        }
    }
}
