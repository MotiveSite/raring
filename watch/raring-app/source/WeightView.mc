import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.System;
import Toybox.Time;
import Toybox.Time.Gregorian;
import Toybox.WatchUi;

module Weight {
    function open() {
        var view = new Weight.Chart();
        Nav.open(view, new Weight.ChartDelegate(view));
    }

    function dashboardLabel(action) { return action == :checkIn ? "Weigh in" : "Check scale"; }

    function openCheck() {
        if (Weight.dashboard(Nav.now()) == null) { return false; }
        var view = new Weight.CheckIn();
        Nav.open(view, new Weight.CheckInDelegate(view));
        return true;
    }

    function date(day) {
        var info = Gregorian.utcInfo(new Time.Moment(day * Clock.DAY + Clock.DAY / 2), Time.FORMAT_SHORT);
        return info.day + " " + Calendar.monthName(info.year * 12 + info.month - 1);
    }

    function options(view, page) {
        var m = new WatchUi.Menu2({:title => page == :units ? "Weight units" : page == :interval ? "Weight reminders" : "Weight"});
        if (page == :units) {
            var unit = Weight.unitSetting();
            m.addItem(new WatchUi.MenuItem("Watch setting", unit == null ? "Selected" : null, :device, null));
            m.addItem(new WatchUi.MenuItem("Kilograms", "kg".equals(unit) ? "Selected" : null, "kg", null));
            m.addItem(new WatchUi.MenuItem("Pounds", "lb".equals(unit) ? "Selected" : null, "lb", null));
        } else if (page == :interval) {
            var days = Weight.interval();
            m.addItem(new WatchUi.MenuItem("Off", days == 0 ? "Selected" : null, 0, null));
            m.addItem(new WatchUi.MenuItem("4 days", days == 4 ? "Selected" : null, 4, null));
            m.addItem(new WatchUi.MenuItem("7 days", days == 7 ? "Selected" : "Suggested", 7, null));
            m.addItem(new WatchUi.MenuItem("14 days", days == 14 ? "Selected" : null, 14, null));
        } else {
            m.addItem(new WatchUi.MenuItem(view.metric == Weight.WEIGHT ? "Body fat trend" : "Weight trend", null, :metric, null));
            m.addItem(new WatchUi.MenuItem("Garmin scale entry", null, :reading, null));
            m.addItem(new WatchUi.MenuItem("Weight units", null, :units, null));
            m.addItem(new WatchUi.MenuItem("Weight reminders", null, :interval, null));
            m.addItem(new WatchUi.MenuItem("Check Garmin", null, :check, null));
        }
        Nav.open(m, new Weight.OptionsDelegate(view, page));
        if (DEMO != null) { System.println("Raring demo weight options " + (page == :interval ? "interval" : page == :units ? "units" : "options")); }
    }

    class OptionsDelegate extends WatchUi.Menu2InputDelegate {
        private var _view;
        private var _page;

        function initialize(view, page) { Menu2InputDelegate.initialize(); _view = view; _page = page; }

        function onSelect(item) as Void {
            var id = item.getId();
            if (_page == :interval) {
                Weight.settings(id);
                Menu.refresh();
            } else if (_page == :units) {
                Weight.setUnit(id);
            } else if (id == :interval || id == :units) {
                Weight.options(_view, id);
                return;
            } else if (id == :metric) {
                _view.selectMetric();
            } else if (id == :reading) {
                _view.screen = :reading;
            } else if (id == :check) {
                _view.check();
            }
            WatchUi.popView(WatchUi.SLIDE_RIGHT);
        }

        function onBack() as Void { WatchUi.popView(WatchUi.SLIDE_RIGHT); }
    }

    class Chart extends WatchUi.View {
        const SPANS = [14, 30, 90];
        var metric = Weight.WEIGHT;
        var screen = :trend;
        private var _now;
        private var _today;
        private var _saved;
        private var _points;
        private var _revision;
        private var _stopped;
        private var _pounds;
        private var _older;
        private var _range = 1;
        private var _live = false;
        private var _loading = false;
        private var _requested = false;
        private var _openedAt = null;
        private var _version;

        function initialize() {
            View.initialize();
            if (DEMO != null) { _openedAt = System.getTimer(); }
        }

        function reload() {
            _now = Nav.now();
            _today = PersonalReads.today(_now);
            _revision = Weight.revision();
            _stopped = _revision != null && Store.get(PersonalReads.STOPPED) == _revision;
            _saved = Weight.load(_revision);
            _points = Weight.series(_saved, _today, metric);
            _older = Weight.next(_saved, _today, SPANS[_range]) != null;
            _pounds = Weight.pounds();
            _version = Store.version;
        }

        function onShow() as Void {
            _live = true;
            reload();
            ask();
        }

        // A refused check stays asked for until the gate lets it through.
        private function ask() {
            if (!_requested) { return; }
            if (_loading) { _requested = false; return; }
            var now = Nav.now();
            _loading = true;
            if (Weight.start(now, Weight.tail(_today), method(:done))) { _requested = false; }
            else {
                _loading = false;
                Weight.later(now);
            }
        }

        function onHide() as Void { _live = false; }

        function done(code) as Void {
            _loading = false;
            if (_live) { reload(); WatchUi.requestUpdate(); }
        }

        function check() {
            screen = :trend;
            _requested = true;
        }

        function selectMetric() {
            metric = metric == Weight.WEIGHT ? Weight.FAT : Weight.WEIGHT;
            screen = :trend;
            reload();
        }

        function range(at) {
            _range = at;
            _older = Weight.next(_saved, _today, SPANS[_range]) != null;
            WatchUi.requestUpdate();
            return true;
        }

        function move(delta) {
            if (screen == :trend) { return range((_range + delta + SPANS.size()) % SPANS.size()); }
            return false;
        }

        function options() {
            Weight.options(self, :options);
            return true;
        }

        function start() {
            if (screen == :changes || screen == :reading) { return options(); }
            screen = :changes;
            WatchUi.requestUpdate();
            return true;
        }

        function back() {
            if (screen == :changes || screen == :reading) {
                screen = :trend;
                WatchUi.requestUpdate();
            } else {
                WatchUi.popView(WatchUi.SLIDE_RIGHT);
            }
            return true;
        }

        function tap(x, y) {
            if (screen == :changes) { return y >= 205 && y <= 252 && options(); }
            if (screen == :reading) { return y >= 186 && y <= 244 && options(); }
            if (y >= 211 && y <= 247 && x >= 53 && x < 207) { return range(x < 105 ? 0 : x < 155 ? 1 : 2); }
            return y >= 48 && y <= 123 && start();
        }

        function onUpdate(screenDc) as Void {
            ask();
            Weight.visit(Nav.now());
            if (_version != Store.version) { reload(); }
            var dc = Draw.begin(screenDc);
            if (screen == :changes) { changes(dc); }
            else if (screen == :reading) { reading(dc); }
            else { trend(dc); }
            if (DEMO != null) {
                if (_openedAt != null) {
                    System.println("Raring demo weight first draw ms=" + (System.getTimer() - _openedAt));
                    _openedAt = null;
                }
                var stats = System.getSystemStats();
                var name = screen == :changes ? "changes" : screen == :reading ? "reading" : "trend";
                System.println("Raring demo draw weight " + name + " metric=" + metric + " span=" + SPANS[_range] + " memory=" + stats.usedMemory);
            }
        }

        function unit(change) { return Weight.units(metric, _pounds, change); }
        function value(n, signed) { return Weight.fmt(n, metric, _pounds, signed); }
        function fresh() { return _revision != null && !_stopped && Weight.fresh(_saved, Nav.now()); }

        function staleText() {
            if (_loading || Weight.reading()) { return "Checking Garmin"; }
            if (_revision == null) { return "Connect Garmin"; }
            if (_stopped) { return "Garmin sync stopped"; }
            return Weight.staleText(_saved);
        }

        function historyText() {
            var n = PersonalAppHost.weightChecked(_saved, _today);
            return PersonalAppHost.historyPending(Nav.now()) ? n + " of " + Weight.DAYS + " days checked" :
                Weight.reading() ? "Reading older weights" : "Older weights not loaded";
        }

        function trend(dc) {
            var newest = _points.size() == 0 ? null : _points[_points.size() - 1];
            var limited = newest != null && newest[2] != null && !newest[3];
            Draw.crumb(dc, metric == Weight.WEIGHT ? (limited ? "Limited trend" : "Weight trend") :
                limited ? "Limited fat trend" : "Body fat trend");
            if (_points.size() == 0) {
                var verified = fresh();
                var empty = metric == Weight.WEIGHT ? (_older ? "No recent weight" : "No Garmin weight yet") :
                    _older ? "No recent body fat" : "No body fat readings";
                // A visit's read may still fill a page that was checked empty.
                Draw.centre(dc, 127, verified && (_loading || !Weight.reading()) ? empty : staleText(), 24, Draw.ink);
                Draw.centre(dc, 159, verified && _older ? historyText() : "Read from Garmin Connect", 18, Draw.ink);
            } else {
                var p = _points[_points.size() - 1];
                Draw.runs(dc, 92, [[p[2] == null ? "--" : value(p[2], false), 49, Draw.ink], 5, [unit(false), 20, Draw.ink]], 130);
                Draw.centre(dc, 113, "Scale " + value(p[1], false) + " " + unit(false) + " · " + Weight.date(p[0]), 18, Draw.ink);
                graph(dc);
                var status = !fresh() ? staleText() :
                    _older ? historyText() :
                    p[2] == null ? "Not enough readings" : _today - p[0] > 3 ? "Last trend · " + Weight.date(p[0]) :
                    !p[3] ? "Limited data" : null;
                if (status == null) { legend(dc); }
                else { Draw.centre(dc, 207, status, 18, Draw.ink); }
            }
            for (var i = 0; i < SPANS.size(); i++) {
                var x = 83 + i * 47;
                if (i == _range) {
                    dc.setColor(Draw.link, Graphics.COLOR_TRANSPARENT);
                    dc.fillRoundedRectangle(x - 21, 212, 42, 24, 12);
                } else {
                    dc.setColor(Draw.ink, Graphics.COLOR_TRANSPARENT);
                    dc.drawRoundedRectangle(x - 21, 212, 42, 24, 12);
                }
                Draw.text(dc, x, 230, SPANS[i] + "d", 18, i == _range ? Draw.paper : Draw.ink, Graphics.TEXT_JUSTIFY_CENTER);
            }
            Draw.startHint(dc);
        }

        function scaleColour() { return 0xFFAA00; }
        function trendColour() { return 0x00AAFF; }

        function legend(dc) {
            dc.setColor(scaleColour(), Graphics.COLOR_TRANSPARENT);
            dc.drawCircle(67, 200, 3);
            Draw.text(dc, 78, 207, "Scale", 18, Draw.ink, Graphics.TEXT_JUSTIFY_LEFT);
            dc.setColor(trendColour(), Graphics.COLOR_TRANSPARENT);
            dc.setPenWidth(2);
            dc.drawLine(137, 200, 152, 200);
            dc.setPenWidth(1);
            Draw.text(dc, 160, 207, "Trend", 18, Draw.ink, Graphics.TEXT_JUSTIFY_LEFT);
        }

        function graph(dc) {
            var span = SPANS[_range];
            var first = _today - span;
            var bottom = 169;
            var top = 127;
            var left = 58;
            var right = 219;
            var lo = null;
            var hi = null;
            var i = 0;
            while (i < _points.size() && _points[i][0] < first) { i++; }
            var start = i;
            for (; i < _points.size(); i++) {
                var p = _points[i];
                var l = p[2] != null && p[2] < p[1] ? p[2] : p[1];
                var h = p[2] != null && p[2] > p[1] ? p[2] : p[1];
                if (lo == null || l < lo) { lo = l; }
                if (hi == null || h > hi) { hi = h; }
            }
            if (lo != null) {
                var step = metric == Weight.FAT ? 10.0 : _pounds ? 453.59237 : 1000.0;
                lo = Math.floor(lo / step) * step;
                hi = Math.ceil(hi / step) * step;
                if (hi - lo < 2 * step) { lo -= step; hi += step; }
                if (lo < 0) { lo = 0; }
                dc.setColor(Draw.track, Graphics.COLOR_TRANSPARENT);
                dc.drawLine(left, top, right, top);
                dc.drawLine(left, bottom, right, bottom);
                Draw.text(dc, left - 8, top + 7, Math.round(Weight.display(hi, metric, _pounds)).toNumber().toString(), 18, Draw.ink, Graphics.TEXT_JUSTIFY_RIGHT);
                Draw.text(dc, left - 8, bottom + 6, Math.round(Weight.display(lo, metric, _pounds)).toNumber().toString(), 18, Draw.ink, Graphics.TEXT_JUSTIFY_RIGHT);
                var prevDay = null;
                var prevX = 0.0;
                var prevY = 0.0;
                var ratio = (right - left) / span.toFloat();
                var vertical = (bottom - top) / (hi - lo);
                dc.setColor(scaleColour(), Graphics.COLOR_TRANSPARENT);
                for (i = start; i < _points.size(); i++) {
                    var p = _points[i];
                    var x = left + (p[0] - first) * ratio;
                    dc.drawCircle(x, bottom - (p[1] - lo) * vertical, 3);
                }
                // Keep the trend trace continuous through crowded readings.
                dc.setColor(trendColour(), Graphics.COLOR_TRANSPARENT);
                dc.setPenWidth(2);
                for (i = start; i < _points.size(); i++) {
                    var p = _points[i];
                    if (p[2] == null) { prevDay = null; continue; }
                    var x = left + (p[0] - first) * ratio;
                    var y = bottom - (p[2] - lo) * vertical;
                    if (prevDay != null && p[0] - prevDay <= 7) { dc.drawLine(prevX, prevY, x, y); }
                    else { dc.fillCircle(x, y, 1.5); }
                    prevDay = p[0];
                    prevX = x;
                    prevY = y;
                }
                dc.setPenWidth(1);
            }
            Draw.text(dc, left, 188, Weight.date(first), 18, Draw.ink, Graphics.TEXT_JUSTIFY_LEFT);
            Draw.text(dc, right, 188, Weight.date(_today), 18, Draw.ink, Graphics.TEXT_JUSTIFY_RIGHT);
        }

        function changes(dc) {
            Pages.WeekPages.title(dc, metric == Weight.WEIGHT ? "Weight change" : "Body fat change");
            var verified = fresh();
            var n = _points.size();
            var last = n == 0 ? null : _points[n - 1];
            var weekly = verified ? Weight.change(_saved, _points, _today, 7) : null;
            var monthly = verified ? Weight.change(_saved, _points, _today, 30) : null;
            var main = monthly != null ? monthly : weekly;
            if (main != null) {
                var delta = value(main[0], true);
                if (delta.equals("0.0")) { Draw.centre(dc, 82, "Level", 40, Draw.ink); }
                else { Draw.runs(dc, 82, [[delta, 44, Draw.ink], 5, [unit(true), 22, Draw.ink]], 130); }
                Draw.centre(dc, 105, "in " + main[1] + " days", 20, Draw.ink);
                var first = last[0] - main[1];
                period(dc, first, last[0]);
                var ends = [[value(last[2] - main[0], false), Weight.date(first)], [value(last[2], false) + (metric == Weight.FAT ? "" : " ") + unit(false), Weight.date(last[0])]];
                for (var i = 0; i < ends.size(); i++) {
                    var just = i == 0 ? Graphics.TEXT_JUSTIFY_LEFT : Graphics.TEXT_JUSTIFY_RIGHT;
                    Draw.text(dc, i == 0 ? 42 : 218, 172, ends[i][0], 20, Draw.ink, just);
                    Draw.text(dc, i == 0 ? 42 : 218, 196, ends[i][1], 18, Draw.ink, just);
                }
                if (monthly != null && weekly != null) {
                    Draw.centre(dc, 217, value(weekly[0] * 7 / weekly[1], true) + " " + unit(true) + " a week", 18, Draw.ink);
                }
            } else {
                // Low enough to pass under the Start mark.
                Draw.centre(dc, 104, !verified ? staleText() : "Not enough to compare", 24, Draw.ink);
                var checked = _saved["checked"];
                var why = !verified ? (checked == null ? null : "Checked " + Weight.date(PersonalReads.today(checked))) :
                    last == null ? "No Garmin reading yet" : _today - last[0] > 3 ? "No recent readings" :
                    Weight.next(_saved, _today, 30) == null ? "Not enough readings" : historyText();
                Draw.centre(dc, 130, why, 20, Draw.ink);
                if (verified && last != null) {
                    Draw.centre(dc, 156, (last[2] == null ? "Last reading " : !last[3] ? "Limited trend to " : "Trend through ") + Weight.date(last[0]), 18, Draw.ink);
                }
            }
            Draw.centre(dc, 237, "Options ›", 20, Draw.link);
            Draw.startHint(dc);
        }

        // The trend between the two days the change compares, broken where more
        // than a week has no point, on at least two whole units.
        private function period(dc, first, end) {
            var lo = null;
            var hi = null;
            for (var i = 0; i < _points.size(); i++) {
                var p = _points[i];
                if (p[0] < first || p[2] == null) { continue; }
                if (lo == null || p[2] < lo) { lo = p[2]; }
                if (hi == null || p[2] > hi) { hi = p[2]; }
            }
            var step = metric == Weight.FAT ? 10.0 : _pounds ? 453.59237 : 1000.0;
            var span = hi - lo < 2 * step ? 2 * step : hi - lo;
            var base = (lo + hi - span) / 2.0;
            var ratio = 168 / (end - first).toFloat();
            var before = null as Array?;
            dc.setColor(trendColour(), Graphics.COLOR_TRANSPARENT);
            dc.setPenWidth(3);
            for (var i = 0; i < _points.size(); i++) {
                var p = _points[i];
                if (p[0] < first || p[2] == null) { continue; }
                var x = 46 + (p[0] - first) * ratio;
                var y = 148 - 30 * (p[2] - base) / span;
                if (before != null && p[0] - before[0] <= 7) { dc.drawLine(before[1], before[2], x, y); }
                if (p[0] == first || p[0] == end) { dc.fillCircle(x, y, 4); }
                else if (before == null) { dc.fillCircle(x, y, 2); }
                before = [p[0], x, y];
            }
            dc.setPenWidth(1);
        }

        function reading(dc) {
            Draw.crumb(dc, "Scale entry");
            var d = Weight.latest(_saved, _today);
            if (d == null) { Draw.centre(dc, 127, "No Garmin reading yet", 22, Draw.ink); }
            else {
                var row = Weight.row(_saved, d);
                Draw.centre(dc, 74, Weight.date(d), 18, Draw.ink);
                Draw.runs(dc, 127, [[Weight.fmt(row[0], Weight.WEIGHT, _pounds, false), 45, Draw.ink], 5,
                    [Weight.units(Weight.WEIGHT, _pounds, false), 20, Draw.ink]], 130);
                Draw.pair(dc, 46, 169, "Body fat", row[1] == null ? "--" : Weight.fmt(row[1], Weight.FAT, false, false) + "%", 21, Draw.ink);
            }
            Draw.pill(dc, 194, 120, "Options");
            Draw.startHint(dc);
        }

    }

    class ChartDelegate extends WatchUi.BehaviorDelegate {
        private var _view;

        function initialize(view) { BehaviorDelegate.initialize(); _view = view; }
        function onNextPage() { return _view.move(1); }
        function onPreviousPage() { return _view.move(-1); }
        function onBack() { return _view.back(); }
        function onMenu() { return _view.options(); }
        function onSelect() { return false; }
        function onKey(evt) { return evt.getKey() == WatchUi.KEY_ENTER && _view.start(); }
        function onTap(evt) {
            var c = evt.getCoordinates();
            return _view.tap(Draw.tap(c[0]), Draw.tap(c[1]));
        }
    }
}
