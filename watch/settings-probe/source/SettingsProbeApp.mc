import Toybox.Application;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

// Offline test app for scripts/watch-settings-probe.py; no UI, permission or
// account. Role, stop point and invented values come from the Config module
// the runner generates for each build. The numbered save is read in
// AppBase.onStart because this foreground-only app has no phone settings
// callback; that is a simulated cold delivery, not production routing.
class SettingsProbeApp extends Application.AppBase {
    function initialize() {
        AppBase.initialize();
    }

    function onStart(state as Dictionary?) as Void {
        Probe.run();
    }

    function getInitialView() as [Views] or [Views, InputDelegates] {
        return [new BlankView()];
    }
}

class BlankView extends WatchUi.View {
    function initialize() {
        View.initialize();
    }

    function onUpdate(dc as Dc) as Void {
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.clear();
    }
}
