import Toybox.Background;
import Toybox.Lang;
import Toybox.Time;

// What opening the app does. Foreground only, so the service and the glance
// don't carry it.
module Launch {
    function open(app) {
        Store.keep = true;
        // Every 5 minutes, the shortest interval allowed; it stays registered
        // while the app is closed.
        Background.registerForTemporalEvent(new Time.Duration(5 * 60));
        if (Background has :registerForActivityCompletedEvent) { Background.registerForActivityCompletedEvent(); }
        if (DEMO != null && DEMO["windDown"] == true) { app.onStart(Demo.reminderLaunch()); }
        PersonalAppHost.enter();
        app.hook(new Lang.Method(PersonalAppHost, :settingsChanged), new Lang.Method(PersonalAppHost, :exit));
        return Nav.first();
    }
}
