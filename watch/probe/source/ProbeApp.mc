import Toybox.Application;
import Toybox.Background;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.WatchUi;

// Loaded by the background service too, so it creates the probe only when
// the app itself starts.
(:background)
class ProbeApp extends Application.AppBase {
    private var _probe as Probe? = null;

    function initialize() {
        AppBase.initialize();
    }

    function onStop(state as Dictionary?) as Void {
        if (_probe != null) {
            _probe.stop();
        }
    }

    function getInitialView() as [Views] or [Views, InputDelegates] {
        // Every 5 minutes, the shortest interval allowed; stays registered
        // after the app closes.
        Background.registerForTemporalEvent(new Time.Duration(5 * 60));
        if (Background has :registerForActivityCompletedEvent) {
            Background.registerForActivityCompletedEvent();
        }
        var probe = new Probe();
        _probe = probe;
        probe.start();
        var view = new ProbeView(probe);
        return [view, new ProbeDelegate(view, probe)];
    }

    function getServiceDelegate() as [System.ServiceDelegate] {
        return [new ChargeService()];
    }
}
