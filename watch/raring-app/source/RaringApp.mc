import Toybox.Activity;
import Toybox.Application;
import Toybox.Background;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.Timer;
import Toybox.WatchUi;

// The standalone Raring watch app (RAR-93). It needs no phone, no face and
// no workout field: the temporal event and the completion of a saved
// activity wake a background service that keeps the day summaries, and
// opening the app catches up whatever the watch kept since. Everything
// (:background) here also runs in that service and in the glance; the
// views never do (WatchUi is not available there).
(:background :glance)
class RaringApp extends Application.AppBase {
    static var launchState = null;

    function initialize() { AppBase.initialize(); }

    function getServiceDelegate() { return [new RaringService()]; }

    // Demo shots of other screens build without it (WATCH_EXCLUDE), so the
    // simulator opens the app rather than the glance.
    (:glance :glanceView)
    function getGlanceView() { return [new RaringGlance()]; }

    function onStart(state as Dictionary or Null) as Void {
        // The service and glance also call onStart. Retain the launch payload,
        // not the SDK's dictionary and its unrelated fields.
        launchState = null;
        if (state == null) { return; }
        if (state[:launchedFromComplication] == 3) { launchState = 3; }
        else {
            var data = state[:launchedFromNotification];
            if (data instanceof Array) { launchState = data; }
        }
    }

    // Settings and key-flow shutdown are only installed in the foreground.
    private var _settings = null;
    private var _exit = null;

    function onSettingsChanged() as Void { if (_settings != null) { _settings.invoke(); } }

    function onStorageChanged() as Void {
        if (Store.keep) {
            Store.flush();
            WatchUi.requestUpdate();
        }
    }
    function onStop(state as Dictionary or Null) as Void { if (_exit != null) { _exit.invoke(); } }

    function getInitialView() { return Launch.open(self); }

    // Both run in the background, before the app is ever opened. Opening the
    // app or the glance registers the same wakes.
    function onAppInstall() as Void {
        Background.registerForTemporalEvent(new Time.Duration(5 * 60));
        Background.registerForActivityCompletedEvent();
        Background.exit(null);
    }

    function onAppUpdate() as Void { onAppInstall(); }

    function hook(settings, exit) {
        _settings = settings;
        _exit = exit;
    }
}

(:background)
class RaringService extends System.ServiceDelegate {
    function initialize() { ServiceDelegate.initialize(); }

    // The service ends only when this morning's request (if one is due) has
    // been answered; every other pass ends at once.
    function onTemporalEvent() as Void {
        var now = Time.now().value();
        collectTemporal(now);
        if (!PersonalReads.morning(now, method(:onMorning), false, true)) { finishTemporal(); }
    }

    function collectTemporal(now) {
        Collect.run(now);
    }

    function onMorning(code, nights) as Void { finishTemporal(); }

    function finishTemporal() {
        Remind.check(Time.now().value());
        Background.exit(null);
    }

    function onActivityCompleted(activity as { :sport as Activity.Sport, :subSport as Activity.SubSport }) as Void {
        var now = Time.now().value();
        Collect.receipt(activity[:sport], activity[:subSport], now);
        Collect.run(now);
        Background.exit(null);
    }
}
