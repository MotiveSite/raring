import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

module Pages {
// Readiness, Last night, Sleep vs need, Sleep debt, Tonight and Bedtimes.
// Tonight's need and Bedtime cue are pushed over them; Start on Tonight lists
// them, so buttons reach every screen.
class RecoveryTopic extends Topic {
    function initialize() { Topic.initialize(); }
    function name() { return "Recovery"; }
    function pages(view) { return [:recovery, :night, :sleep, :debt, :tonight, :rhythm]; }

    function title(key) {
        return key == :recovery ? "Readiness" : key == :night ? "Last night" : key == :sleep ? "Sleep vs need" :
            key == :debt ? "Sleep debt" : key == :tonight ? "Tonight" : "Bedtimes";
    }

    function draw(dc, view, c, key) {
        if (key == :recovery) { RecoveryPages.drawReadiness(dc, c); }
        else if (key == :night) { RecoveryPages.drawNight(dc, c); }
        else if (key == :sleep) { RecoveryPages.drawSleepNeed(dc, c); }
        else if (key == :debt) { RecoveryPages.drawDebt(dc, c); }
        else if (key == :tonight) { RecoveryPages.drawTonight(dc, c); }
        else { RecoveryPages.drawBedtimes(dc, c); }
    }

    function tap(view, c, x, y, key) {
        // A tap on Wind down does what Start does: it leaves it.
        if (view.windShown()) { return false; }
        if (key == :recovery && y < 126 && RecoveryPages.blocked(c)) {
            view.push(:garmin);
            return true;
        }
        var to = RecoveryPages.target(c, key, x, y);
        if (to == :need || to == :cue) { RecoveryPushedView.open(to); }
        else if (to == :windDown) { RecoveryPushedView.windDown(c); }
        else if (to == key) { WatchUi.requestUpdate(); }
        else if (to != null) { view.go(:sleep, to); }
        return true;
    }

    function start(view, c, key) {
        // Wind down opened over a page goes back to it.
        if (view.windShown()) {
            view.leaveWind();
            if (view.pushed) { WatchUi.popView(WatchUi.SLIDE_RIGHT); }
            else { WatchUi.requestUpdate(); }
            return true;
        }
        if (key != :tonight) { return false; }
        var menu = new WatchUi.Menu2({:title => "Tonight"});
        menu.addItem(new WatchUi.MenuItem("Sleep need", null, :need, null));
        menu.addItem(new WatchUi.MenuItem("Bedtime cue", null, :cue, null));
        if (Pages.WindDown.plan(Bed.evening(c[:now], c[:tz]), c) != null) {
            menu.addItem(new WatchUi.MenuItem("Wind down", null, :windDown, null));
        }
        Nav.open(menu, new TonightPicker());
        return true;
    }
}

class TonightPicker extends WatchUi.Menu2InputDelegate {
    function initialize() { Menu2InputDelegate.initialize(); }
    function onSelect(item) as Void {
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
        var id = item.getId();
        if (id == :windDown) { RecoveryPushedView.windDown(Nav.context()); }
        else { RecoveryPushedView.open(id); }
    }
}

// Tonight's need (:need) or Bedtime cue (:cue), over the topic.
class RecoveryPushedView extends WatchUi.View {
    var page;

    static function open(page) {
        var v = new RecoveryPushedView(page);
        Nav.open(v, new RecoveryPushedDelegate(v));
    }

    // Wind down over Tonight, so leaving it shows tonight's page.
    static function windDown(c) {
        var v = new PageView(:sleep);
        v.pushed = true;
        v.show(:sleep, :tonight);
        if (v.openWind(c)) { Nav.open(v, new Pages.PageDelegate(v)); }
    }

    function initialize(page) {
        View.initialize();
        self.page = page;
    }

    function onUpdate(screen) {
        var c = Nav.pageContext();
        var dc = Draw.begin(screen);
        if (page == :cue) { RecoveryPages.drawCue(dc, c); }
        else { RecoveryPages.drawNeed(dc, c); }
        if (DEMO != null) {
            System.println("Raring demo draw page=" + (page == :cue ? "cue" : "need"));
        }
    }

    // Up and Down step through the reminder's lead times.
    function turn(by) {
        if (page != :cue) { return; }
        var next = Remind.settings()[0] / 30 + by;
        if (next >= 0 && next <= 3) { RecoveryPages.setLead(next * 30); }
    }

    function tap(x, y) {
        var lead = page == :cue ? RecoveryPages.leadAt(x, y) : null;
        if (lead != null) { RecoveryPages.setLead(lead); }
    }
}

class RecoveryPushedDelegate extends WatchUi.BehaviorDelegate {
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
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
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
