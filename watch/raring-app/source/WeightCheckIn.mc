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
            if (!Weight.start(now, Weight.tail(PersonalReads.today(now)), method(:done))) { _status = :waiting; }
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
                    _checked = [first, today, saved["checked"]];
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

        function tap(x, y) {
            if (x < 49 || x > 211) { return false; }
            if (_status != :confirmed) { return y >= 170 && y <= 220 && start(); }
            var at = (y - 116).toNumber();
            return at >= 0 && at / 35 < actions().size() && answer(at / 35);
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

        function window(first, today) { return Weight.date(first) + " – " + Weight.date(today); }

        function checkedAt(at) {
            return "Checked " + Weight.date(PersonalReads.today(at)) + " · " + Calendar.hhmm(Clock.secondOf(at, Clock.offset(at)));
        }

        function onUpdate(screenDc) as Void {
            var dc = Draw.begin(screenDc);
            Draw.crumb(dc, "Weight check-in");
            if (_status == :confirmed) {
                if (_reminder[0] == null) {
                    Draw.centre(dc, 68, "No Garmin weight", 23, Draw.ink);
                    Draw.centre(dc, 90, window(_reminder[3], _reminder[4]), 18, Draw.ink);
                    Draw.centre(dc, 111, checkedAt(_reminder[2]), 16, Draw.grey);
                } else {
                    Draw.centre(dc, 68, "Last saved " + Weight.date(_reminder[0]), 23, Draw.ink);
                    Draw.centre(dc, 90, checkedAt(_reminder[2]), 17, Draw.grey);
                    Draw.centre(dc, 111, "Record weight in Garmin Connect", 16, Draw.grey);
                }
                var rows = actions();
                for (var i = 0; i < rows.size(); i++) {
                    var y = 116 + i * 35;
                    if (i == _focus) { Draw.ring(dc, 55, y + 1, 150, 32); }
                    var act = rows[i];
                    Draw.centre(dc, y + 24, act == :snooze ? "Snooze 7 days" : act == :dismiss ? "Dismiss" : "Turn off", 20, Draw.ink);
                }
            } else {
                var complete = _status == :checked || _status == :empty;
                if (complete) {
                    Draw.centre(dc, 100, _status == :empty ? "No Garmin weight" : "Garmin checked", 24, Draw.ink);
                    Draw.centre(dc, 126, _status == :empty ? window(_checked[0], _checked[1]) : "No reminder due", 18, Draw.ink);
                    Draw.centre(dc, 153, checkedAt(_checked[2]), 17, Draw.grey);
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
