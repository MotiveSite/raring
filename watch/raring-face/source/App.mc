import Toybox.Application;
import Toybox.Complications;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.WatchUi;

class RaringFaceApp extends Application.AppBase {
    function initialize() { AppBase.initialize(); }

    function getInitialView() {
        Data.load();
        var v = new RaringFaceView();
        return [v, new RaringFaceDelegate(v)];
    }

    // Sideloaded faces can't use phone-side settings, so the face has its own menu.
    function getSettingsView() {
        Data.load();
        return Settings.rootView();
    }
}

// Every full update repaints the whole face: the watch can discard the
// display on sleep entry. Only fast-changing regions use partial updates.
class RaringFaceView extends WatchUi.WatchFace {
    var exitZone = null;
    var exitAt = 0;
    private var _logHour = -1;
    private var _zonesLogged = false;
    private var _partialAllowed = true;
    private var _model = null;
    private var _amoled = Screen.amoled();
    private var _logMinute = -1;
    private var _fullCount = 0;
    private var _partialCount = 0;
    private var _partialMs = 0;
    private var _previous = {};
    private var _changes = {};
    private var _callbacks = 0;
    private var _powerFailure = null;
    private var _drawMax = 0;
    private var _freeMin = null;

    function initialize() { WatchFace.initialize(); }

    function onLayout(dc) {
        Complications.registerComplicationChangeCallback(method(:changed));
        System.println("RaringFace " + BUILD_ID + " start free=" + System.getSystemStats().freeMemory);
    }

    function onShow() {
        Data.load();
        Style.use();
        if (Data._discoverAt == 0) { Data.discover(); }
        Config._subscriptionsReady = true;
        Data.subscribeNative();
        _model = null;
        // The next draw re-reads both publications and logs their status.
        _logHour = -1;
    }

    function onHide() {
        _model = null;
        if (Style.r != null) { Style.r.unload(); }
        if (exitZone != null) {
            System.println("exitTo " + exitZone + ": left the face");
            exitZone = null;
        }
    }

    function changed(id as Complications.Id) as Void {
        _callbacks++;
        for (var i = 0; i < Data._ids.size(); i++) {
            if (id.equals(Data._ids[i])) {
                // Raring publications are infrequent data events, not a
                // second timer. Parse them and redraw their duration/scores
                // outside the partial budget, including while asleep.
                WatchUi.requestUpdate();
                return;
            }
        }
        // Native callbacks need no extra full draw. The fast readings poll
        // in partial updates, and all fields get the minute draw.
    }

    // On an AMOLED screen the low-power face is a different, sparse picture.
    function onEnterSleep() { WatchUi.requestUpdate(); }
    function onExitSleep() { if (_amoled) { WatchUi.requestUpdate(); } }

    function powerExceeded(info) {
        _partialAllowed = false;
        _powerFailure = "partial budget exceeded average=" + info.executionTimeAverage +
            "ms limit=" + info.executionTimeLimit + "ms; minute updates until restart";
        System.println(_powerFailure);
    }

    function observe(key, value) {
        if (!_changes.hasKey(key)) { _changes[key] = 0; }
        if (_previous.hasKey(key) && _previous[key] != value &&
            !(_previous[key] instanceof Lang.String && _previous[key].equals(value))) { _changes[key]++; }
        _previous[key] = value;
    }

    function cadence() {
        var minute = Time.now().value() / 60;
        if (minute == _logMinute) { return; }
        if (_logMinute >= 0) {
            System.println("live minute=" + _logMinute + " full=" + _fullCount +
                " partial=" + _partialCount + " partialAvg=" +
                (_partialCount == 0 ? 0 : _partialMs / _partialCount.toFloat()) +
                "ms callbacks=" + _callbacks + " enabled=" + _partialAllowed + " changed=" + _changes +
                " fullMax=" + _drawMax + "ms freeMin=" + _freeMin);
            if (_powerFailure != null) { System.println(_powerFailure); _powerFailure = null; }
            if (Data.readErrors.size() > 0) { System.println("complication errors=" + Data.readErrors); Data.readErrors = {}; }
        }
        _logMinute = minute;
        _fullCount = 0; _partialCount = 0; _partialMs = 0; _callbacks = 0;
        _changes = {};
        _drawMax = 0;
        _freeMin = null;
    }

    function onPartialUpdate(dc) {
        if (_amoled) { return; }
        var started = System.getTimer();
        _partialCount++;
        if (_partialAllowed && _model != null) {
            var changed = Face.partial(Screen.canvas(dc), _model);
            if (changed == Live.HR) { observe("hr", _model[:r][:hr]); }
            else if (changed == Live.STRESS) { observe("stressNow", _model[:level]); }
        }
        _partialMs += System.getTimer() - started;
    }

    function onUpdate(dc) {
        if (exitZone != null && Time.now().value() - exitAt >= 3) {
            System.println("exitTo " + exitZone + ": face still showing (no launch observed)");
            exitZone = null;
        }
        cadence();
        _fullCount++;
        var started = System.getTimer();
        _model = null;
        dc.clearClip();
        if (_amoled && System has :getDisplayMode) {
            var mode = System.getDisplayMode();
            if (mode == System.DISPLAY_MODE_OFF || mode == System.DISPLAY_MODE_LOW_POWER) {
                // Cache publications and track outages even when only the clock is visible.
                Data.displaySnapshot(Face.nowMoment().value());
                if (mode == System.DISPLAY_MODE_LOW_POWER) { Face.drawAmbient(Screen.canvas(dc)); }
                return;
            }
        }
        var canvas = Screen.canvas(dc);
        var m = Face.model(canvas);
        Face.draw(canvas, m, null);
        if (!_amoled) { Face.preparePartial(canvas, m); }
        _model = m;
        var elapsed = System.getTimer() - started;
        var free = System.getSystemStats().freeMemory;
        if (elapsed > _drawMax) { _drawMax = elapsed; }
        if (_freeMin == null || free < _freeMin) { _freeMin = free; }
        var keys = [:hr, :battD, :battP, :solar, :rise, :set, :bb, :steps, :sleep, :alt, :event, :temp, :cond, :hi, :lo];
        var names = ["hr", "batteryDays", "batteryPct", "solar", "sunrise", "sunset", "bodyBattery", "steps", "sleep", "altitude", "event", "temp", "weather", "high", "low"];
        for (var i = 0; i < keys.size(); i++) { observe(names[i], m[:r][keys[i]]); }
        observe("stressNow", m[:level]);
        observe("stressTime", m[:stress]);
        // Simulator check of the hold map: DEMO "zones" lists points to resolve.
        if (DEMO != null && DEMO["zones"] instanceof Array && !_zonesLogged) {
            _zonesLogged = true;
            var pts = DEMO["zones"];
            for (var i = 0; i < pts.size(); i++) {
                var z = Face.zoneAt(pts[i][0], pts[i][1]);
                System.println("zone " + pts[i][0] + "," + pts[i][1] + " " + z[0] + " (" + z[2] + ")");
            }
        }
        var t = System.getClockTime();
        if (t.hour != _logHour) {
            _logHour = t.hour;
            var stats = System.getSystemStats();
            System.println("RaringFace " + BUILD_ID + " " + t.hour + ":" + t.min.format("%02d") +
                " light=" + m[:light] + " snap=" + (m[:s] == null ? "none" : m[:s]["t"]) +
                " recSource=" + Data.sourceStates[0] + " exeSource=" + Data.sourceStates[1] +
                " cal=" + Data.garmin(Complications.COMPLICATION_TYPE_CALENDAR_EVENTS) + " sn=" + m[:level] +
                " wx=" + m[:r][:cond] + "/" + m[:r][:temp] + "/" + m[:r][:hi] + "/" + m[:r][:lo] +
                " draw=" + (System.getTimer() - started) + "ms used=" + stats.usedMemory + " free=" + stats.freeMemory);
        }
    }
}

// A face receives only touch-and-hold. Every zone opens the complication
// behind it; which ones launch on the watch is logged.
class RaringFaceDelegate extends WatchUi.WatchFaceDelegate {
    private var _view;

    function initialize(view) {
        WatchFaceDelegate.initialize();
        _view = view;
    }

    function onPowerBudgetExceeded(info) { _view.powerExceeded(info); }

    function onPress(evt) {
        var xy = evt.getCoordinates();
        // A hold must never change a setting: a sleeve or palm press is enough
        // to fire it. The top number and middle row change only in Settings.
        var zone = Face.zoneAt(Ui.tap(xy[0]), Ui.tap(xy[1]));
        System.println("hold " + zone[0] + " at " + xy[0] + "," + xy[1] + " (" + zone[2] + ")");
        if (zone[1] == null) {
            if (zone[0].equals("recovery") || zone[0].equals("exertion")) {
                System.println("exitTo " + zone[0] + ": no published Raring complication");
            }
            return !zone[0].equals("time") && !zone[0].equals("none");
        }
        try {
            // CIQ 6.0.3 exposes neither a launchable flag nor a success
            // result. Try the matching ID, never a different app or a picker.
            Complications.exitTo(zone[1]);
            _view.exitZone = zone[0];
            _view.exitAt = Time.now().value();
            System.println("exitTo " + zone[0] + ": called");
        } catch (e instanceof Lang.InvalidValueException) {
            System.println("exitTo " + zone[0] + ": no launch target (" + e.getErrorMessage() + ")");
        } catch (e instanceof Lang.Exception) {
            System.println("exitTo " + zone[0] + ": " + e.getErrorMessage());
        }
        return true;
    }
}
