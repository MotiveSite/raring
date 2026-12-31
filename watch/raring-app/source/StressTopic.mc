import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

module Pages {
// Last hour, Today so far and Ranges today. Part of the day, Activities today and Activity
// are pushed over them; Start opens them, so buttons reach every screen.
class StressTopic extends Topic {
    function initialize() { Topic.initialize(); }
    function name() { return "Stress"; }

    function pages(view) {
        return view.side != 0 || Stress.hasPages() ? [:stress, :stressday, :stressranges] : [:stress];
    }

    function title(key) { return key == :stress ? "Last hour" : key == :stressday ? "Today so far" : "Ranges today"; }

    function draw(dc, view, c, key) {
        var s = view.stress(c);
        if (key == :stressday) { Stress.drawToday(dc, s, c); }
        else if (key == :stressranges) { Stress.drawRanges(dc, s, c); }
        else { Stress.drawLastHour(dc, s, c); }
    }

    function tap(view, c, x, y, key) {
        var to = Stress.target(view.stress(c), c, key, x, y);
        if (to == :tonight) { view.go(:sleep, :tonight); }
        else if (to == :stressday) { view.go(:stress, :stressday); }
        else if (to != null) { StressDetailView.open(view, to); }
        return true;
    }

    function start(view, c, key) {
        if (key != :stressday) { return false; }
        var s = view.stress(c);
        var r = Stress.day(s, c);
        if (r != null && Stress.window(r, c) != null && Stress.todayWhy(s, c) == null) {
            Stress.part = Stress.parts(c) - 1;
            StressDetailView.open(view, :stressWindow);
        } else if (Stress.today(c).size() > 0) {
            StressDetailView.open(view, :stressActs);
        } else {
            return false;
        }
        return true;
    }
}

// A Stress screen pushed over the topic; it reads through the topic's session.
class StressDetailView extends WatchUi.View {
    var page;
    private var _view;

    static function open(view, page) {
        if (page == :stressAct && Stress.today(Nav.context()).size() == 0) { return; }
        var v = new StressDetailView(view, page);
        Nav.open(v, new StressDetailDelegate(v));
    }

    function initialize(view, page) {
        View.initialize();
        _view = view;
        self.page = page;
    }

    function session(c) { return _view.stress(c); }

    function onUpdate(screen) {
        var c = Nav.pageContext();
        var dc = Draw.begin(screen);
        var s = session(c);
        if (page == :stressWindow) { Stress.drawPart(dc, s, c); }
        else if (page == :stressActs) { Stress.drawActivities(dc, s, c); }
        else { Stress.drawActivity(dc, s, c); }
        if (DEMO != null) {
            var label = page == :stressWindow ? "stress-window" : page == :stressActs ? "stress-acts" : "stress-act";
            System.println("Raring demo draw page=" + label);
        }
    }

    function onHide() { _view.stopStress(); }

    // Up and Down move between the parts of the day, or between activities.
    function turn(by) {
        var c = Nav.pageContext();
        if (page == :stressWindow) {
            var n = Stress.parts(c);
            var next = (Stress.part < n ? Stress.part : n - 1) + by;
            if (next >= 0 && next < n) { Stress.part = next; }
        } else if (page == :stressAct) {
            var list = Stress.today(c);
            var i = Stress.pickedAt(list) + by;
            if (i >= 0 && i < list.size()) { Stress.picked = list[i][:start]; }
        }
        WatchUi.requestUpdate();
    }

    // Start opens what the screen lists, and leaves the last one.
    function start() {
        var c = Nav.pageContext();
        var list = Stress.today(c);
        if (page == :stressWindow && list.size() > 0) {
            StressDetailView.open(_view, :stressActs);
        } else if (page == :stressActs && list.size() > 0) {
            Stress.picked = null;
            StressDetailView.open(_view, :stressAct);
        } else {
            WatchUi.popView(WatchUi.SLIDE_RIGHT);
        }
    }

    function tap(x, y) {
        var c = Nav.pageContext();
        var to = Stress.target(session(c), c, page, x, y);
        if (to == page) { WatchUi.requestUpdate(); }
        else if (to != null) { StressDetailView.open(_view, to); }
    }
}

class StressDetailDelegate extends WatchUi.BehaviorDelegate {
    private var _view;

    function initialize(view) {
        BehaviorDelegate.initialize();
        _view = view;
    }

    function onNextPage() as Boolean { _view.turn(1); return true; }
    function onPreviousPage() as Boolean { _view.turn(-1); return true; }
    function onSelect() as Boolean { return false; }

    function onKey(evt) as Boolean {
        if (evt.getKey() != WatchUi.KEY_ENTER) { return false; }
        _view.start();
        return true;
    }

    function onTap(evt) as Boolean {
        var at = evt.getCoordinates();
        _view.tap(Draw.tap(at[0]), Draw.tap(at[1]));
        return true;
    }

    function onBack() as Boolean {
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
        return true;
    }
}
}
