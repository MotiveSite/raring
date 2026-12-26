import Toybox.Lang;
import Toybox.System;
import Toybox.UserProfile;
import Toybox.WatchUi;

module Pages {
class SleepCueMenu extends WatchUi.Menu2InputDelegate {
    private var _stage;
    private var _hour;

    function initialize(stage, hour) {
        Menu2InputDelegate.initialize();
        _stage = stage;
        _hour = hour;
    }

    // Some watches never give apps the dated schedule.
    static function offersSchedule() {
        if (Source.scheduleFeed != null) { return true; }
        try { return UserProfile.getProfile() has :upcomingSleepTime; } catch (e instanceof Lang.Exception) { return true; }
    }

    // Why no reminder can come, or null.
    static function missing() {
        if (!offersSchedule()) { return "Not on this watch"; }
        var schedule = Source.schedule();
        return schedule != null && schedule[0] != null && schedule[1] != null ? null : "No sleep schedule";
    }

    static function open(stage, hour) {
        var prefs = Remind.settings();
        var fixed = prefs[1];
        var h24 = System.getDeviceSettings().is24Hour;
        var title = stage == 0 ? "Bedtime reminder" : stage == 1 ? "Garmin cue hour" : "Garmin cue minutes";
        var menu = new WatchUi.Menu2({:title => title});
        var focus = 0;
        if (stage == 0) {
            var why = missing();
            for (var i = 0; i < 4; i++) {
                var lead = i * 30;
                var note = lead != 0 && why != null ? why : lead == prefs[0] ? "Selected" : null;
                menu.addItem(new WatchUi.MenuItem(lead == 0 ? "Off" : lead + " min before bed", note, lead, null));
                if (lead == prefs[0]) { focus = i; }
            }
            menu.addItem(new WatchUi.MenuItem("Avoid Garmin cue", fixed < 0 ? "Not set" : Snap.wallTime(fixed * 60, h24), -1, null));
        } else if (stage == 1) {
            menu.addItem(new WatchUi.MenuItem("No fixed cue", null, -1, null));
            for (var h = 0; h < 24; h++) {
                menu.addItem(new WatchUi.MenuItem(Snap.wallTime(h * 3600, h24), null, h, null));
            }
            if (fixed >= 0) { focus = fixed / 60 + 1; }
        } else {
            for (var m = 0; m < 60; m++) {
                menu.addItem(new WatchUi.MenuItem(Snap.wallTime(hour * 3600 + m * 60, h24), null, m, null));
            }
            if (fixed >= 0) { focus = fixed % 60; }
        }
        menu.setFocus(focus);
        Nav.open(menu, new SleepCueMenu(stage, hour));
    }

    function onSelect(item) as Void {
        var prefs = Remind.settings();
        var value = item.getId();
        if (!(value instanceof Number)) { return; }
        if (_stage == 0 && value < 0) { open(1, null); return; }
        if (_stage == 1 && value >= 0) {
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
            open(2, value);
            return;
        }
        if (_stage == 0) { prefs[0] = value; }
        else { prefs[1] = _stage == 1 ? -1 : _hour * 60 + value; }
        Store.put(Remind.SETTINGS, prefs);
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
        Menu.refresh();
    }

    function onBack() as Void { WatchUi.popView(WatchUi.SLIDE_RIGHT); }
}
}
