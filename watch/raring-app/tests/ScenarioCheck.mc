import Toybox.Application;
import Toybox.Communications;
import Toybox.Lang;
import Toybox.PersistedContent;
import Toybox.System;
import Toybox.Timer;
import Toybox.UserProfile;
import Toybox.WatchUi;

// Replays weeks through the app's own entry points at the five-minute cadence of the temporal event,
// with invented readings (ScenarioData, TrialInputs). scripts/watch-scenario.py builds, runs and judges it.
class ScenarioCheck extends Application.AppBase {
    function initialize() { AppBase.initialize(); }

    function getInitialView() {
        var run = new ScenarioRun();
        run.begin();
        return [new WatchUi.View()];
    }
}

class ScenarioReply {
    private var _transport;
    private var _callback;
    function initialize(transport, callback) {
        _transport = transport;
        _callback = callback;
    }
    function received(code as Number, body as Null or ByteArray or Dictionary or String or PersistedContent.Iterator) as Void {
        _transport.pending--;
        _callback.invoke(code, body);
    }
}

class ScenarioRefusal {
    private var _callback;
    function initialize(callback) { _callback = callback; }
    function run() as Void { _callback.invoke(Communications.BLE_CONNECTION_UNAVAILABLE, null); }
}

// The app's own request, told the scenario's time; no request leaves while the phone is away.
class ScenarioTransport {
    var pending = 0;
    var away = false;
    private var _queue;
    function initialize(queue) { _queue = queue; }
    function invoke(url, params, options, callback) {
        if (away) {
            _queue.invoke(new Lang.Method(new ScenarioRefusal(callback), :run));
            return;
        }
        options[:headers]["X-Sim-Time"] = Connect.stamp().toString();
        pending++;
        Communications.makeWebRequest(url, params, options, new Lang.Method(new ScenarioReply(self, callback), :received));
    }
}

class ScenarioQueue {
    private var _rows = [];
    function invoke(callback) { _rows.add(callback); }
    function size() { return _rows.size(); }
    function next() {
        var callback = _rows[0];
        _rows = _rows.slice(1, null);
        callback.invoke();
    }
}

class ScenarioRun {
    private var _timer;
    private var _queue;
    private var _transport;
    private var _t;
    private var _event;
    // The rest of an event that waits for replies: [kind, step, time].
    private var _doing = null;
    private var _stuck = 0;

    function begin() {
        _queue = new ScenarioQueue();
        _transport = new ScenarioTransport(_queue);
        Connect.transport = _transport;
        PersonalForegroundReads.pace = _queue;
        TrialInputs.install();
        Source.dailyFeed = new Lang.Method(self, :noDays);
        Source.stepsFeed = 0;
        Source.scheduleFeed = [null, null];
        Log.capture = [];
        var state = Store.get("scen");
        if (state instanceof Array) {
            _t = state[0];
            _event = state[1];
            _doing = state[2];
            System.println("SCEN resumed " + _t);
        } else {
            _t = ScenarioData.FIRST;
            _event = 0;
            var zones = UserProfile.getHeartRateZones(UserProfile.HR_ZONE_SPORT_GENERIC);
            System.println("SCEN profile rest=" + Source.usualRestingHr() + " max=" + Source.maxHr() + " zones=" + zones);
            var sports = [Toybox.Activity.SPORT_RUNNING, Toybox.Activity.SPORT_CYCLING];
            for (var i = 0; i < sports.size(); i++) {
                System.println("SCEN sportzones " + sports[i] + " " + UserProfile.getHeartRateZones2(sports[i]));
            }
        }
        _timer = new Timer.Timer();
        _timer.start(method(:step), 50, true);
    }

    function noDays() { return []; }

    function filled(code) as Void {}

    function step() as Void {
        if (_queue.size() > 0) { _queue.next(); drain(); return; }
        if (_transport.pending > 0) {
            _stuck++;
            if (_stuck > 600) {
                System.println("SCEN FAIL a request never returned at " + Connect.clock);
                _timer.stop();
            }
            return;
        }
        _stuck = 0;
        if (_doing != null) { resume(); drain(); return; }
        // One event or pass a callback, as each temporal event is on the watch, within its own watchdog.
        advance();
        drain();
    }

    function drain() {
        for (var i = 0; i < Log.capture.size(); i++) { System.println("LOG " + Connect.clock + " " + Log.capture[i]); }
        if (Log.capture.size() > 0) {
            Log.capture = [];
            Store.drop("lg");
        }
    }

    // One event or one pass, whichever is due first. False when the run ends or stops here.
    function advance() {
        var events = ScenarioData.events();
        if (_event < events.size() && events[_event][0] <= _t) {
            var event = events[_event];
            _event++;
            return fire(event[0], event[1], event.size() > 2 ? event[2] : null);
        }
        var t = _t;
        _t += 300;
        if (!inside(ScenarioData.off(), t)) { pass(t); }
        return true;
    }

    function inside(windows, t) {
        for (var i = 0; i < windows.size(); i++) {
            if (t >= windows[i][0] && t < windows[i][1]) { return true; }
        }
        return false;
    }

    function clock(t) {
        Connect.clock = t;
        _transport.away = inside(ScenarioData.away(), t);
    }

    // What RaringService.onTemporalEvent does, at `t` in place of the watch's clock.
    function pass(t) {
        clock(t);
        Store.keep = false;
        Store.flush();
        Collect.run(t);
        PersonalReads.morning(t, method(:answered), false, true);
        Remind.check(t);
        watch(t, 2);
    }

    function answered(code, nights) as Void {}

    // Prints each day's Recovery the first time a pass or a reply leaves one, with the nights behind it.
    // `back` is how many days before today can have gained a score: an open repairs far ones.
    function watch(t, back) {
        var today = Clock.day(t, Clock.offset(t));
        var seen = Store.get("scenSeen");
        if (!(seen instanceof Array)) { seen = []; }
        for (var d = today - back; d <= today; d++) {
            if (d < ScenarioData.FIRST_DAY || seen.indexOf(d) >= 0) { continue; }
            var dd = Store.readDay(Store.dayKey(d));
            if (dd == null || dd["rc"] == null) { continue; }
            seen.add(d);
            Store.put("scenSeen", seen);
            System.println("SCEN score " + d + " at=" + t + " rc=" + dd["rc"] + " hv=" + dd["hv"] + " rh=" + dd["rh"] +
                " sl=" + dd["sl"] + " nd=" + dd["nd"]);
            var line = "";
            for (var n = d - 60; n < d; n++) {
                var night = Store.readDay(Store.dayKey(n));
                // Every night with a reading: resting heart rate counts toward its baseline without HRV.
                if (night != null && (night["hv"] != null || night["rh"] != null)) {
                    line += night["hv"] + "," + night["rh"] + "," + night["sl"] + "," + night["nd"] + ";";
                }
            }
            System.println("SCEN base " + d + " " + line);
        }
    }

    function fire(t, kind, detail) {
        clock(t);
        if (kind.equals("setup")) {
            Store.put(PersonalReads.KEY, {"version" => 1, "revision" => 1, "key" => ScenarioData.KEY});
            Goals.confirm(Clock.day(t, Clock.offset(t)), ScenarioData.goals());
            Store.keep = true;
            PersonalForegroundReads.history(t, null, null, false, true, false);
            _doing = [kind, 1, t];
        } else if (kind.equals("receipt")) {
            // RaringService.onActivityCompleted at `t`.
            Store.keep = false;
            Store.flush();
            Collect.receipt(detail[0], detail[1], t);
            Collect.run(t);
        } else if (kind.equals("open")) {
            System.println("SCEN open " + t);
            Store.keep = true;
            Store.flush();
            Collect.run(t);
            PersonalReads.fresh = true;
            PersonalForegroundReads.opening(t, method(:answered));
            _doing = [kind, 1, t];
        } else if (kind.equals("week")) {
            week(detail, t);
        } else if (kind.equals("restart")) {
            Store.put("scen", [_t, _event, null]);
            System.println("SCEN restart " + t);
            _timer.stop();
            return false;
        } else if (kind.equals("end")) {
            report();
            System.println("SCEN done");
            _timer.stop();
            return false;
        }
        return true;
    }

    // The steps of a foreground visit that follow its replies.
    function resume() {
        var kind = _doing[0];
        var step = _doing[1];
        var t = _doing[2] + step * 70;
        clock(t);
        if (step == 1) {
            PersonalForegroundReads.clearMorning();
            Weight.visit(t);
            _doing = [kind, 2, _doing[2]];
            return;
        }
        // The next visit reads what earlier nights lack, sleep, HRV and resting heart rate.
        if (step == 2 && kind.equals("open")) {
            PersonalForegroundReads.fill(t, method(:filled), false, true);
            _doing = [kind, 3, _doing[2]];
            return;
        }
        PersonalAppHost.settleImport(t);
        if (kind.equals("open")) { Goals.confirm(Clock.day(t, Clock.offset(t)), Goals.settings()); }
        System.println("SCEN " + kind + " finished imported=" + Store.get("historyImported") + " through=" +
            Store.get("personalThrough"));
        PersonalForegroundReads.clearMorning();
        watch(t, 60);
        Store.flush();
        Store.keep = false;
        _doing = null;
    }

    function week(ws, t) {
        Store.flush();
        var thisWeek = Clock.weekStart(Clock.day(t, Clock.offset(t)));
        var result = Goals.result(ws, ScenarioData.goals());
        var score = Plan.Week.goals(ws, thisWeek);
        System.println("SCEN week " + ws + " rows=" + result[0] + " met=" + result[1] + " scored=" + result[2] +
            " why=" + score[0] + " pct=" + score[1] + " atLeast=" + score[2]);
    }

    function report() {
        Store.flush();
        var days = Store.days();
        for (var i = 0; i < days.size(); i++) {
            var d = days[i];
            if (d < ScenarioData.FIRST_DAY) { continue; }
            var dd = Store.readDay(Store.dayKey(d));
            System.println("SCEN day " + d + " t=" + dd["t"] + " c=" + dd["c"] + " lf=" + dd["lf"] + " rc=" + dd["rc"] +
                " hv=" + dd["hv"] + " rh=" + dd["rh"] + " sl=" + dd["sl"] + " nd=" + dd["nd"]);
            var rows = Goals.activities(dd);
            for (var j = 0; j < rows.size(); j++) { System.println("SCEN row " + d + " " + rows[j]); }
        }
        var saved = Weight.load(Weight.revision())["days"];
        var keys = saved.keys();
        for (var i = 0; i < keys.size(); i++) { System.println("SCEN weight " + keys[i] + " " + saved[keys[i]]); }
    }
}
