import Toybox.Activity;
import Toybox.Communications;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.Timer;

module StartupCheck {
    const NOW = 1797422400; // 12:00 UTC, away from the automatic morning and evening pages.
    var _timer;
    var _reply;
    var _requests = 0;

    function prepare() {
        Nav.clock = NOW;
        Connect.clock = NOW;
        Source.scheduleFeed = [NOW + 10 * 3600, NOW + 18 * 3600];
        Source.stepsFeed = 5370;
        Source.feed = new Lang.Method(StartupCheck, :pulse);
        Source.activityFeed = new Lang.Method(StartupCheck, :activities);
        Connect.transport = new StartupTransport();
        var d = PersonalReads.today(NOW);
        var fresh = Store.get("fixtureStartup") == null;
        if (fresh) {
            for (var day = d - Store.KEEP_DAYS + 1; day <= d; day++) {
                var start = Clock.start(day, 0);
                var i = day % 7;
                var dd = {"c" => 46000, "t" => 42.0 + i * 8, "rh" => 54 + i, "hv" => 44 + i,
                    "sl" => 415 + i, "nd" => 462, "nb" => 450, "rc" => 55 + i * 3,
                    "ws" => start - 3600, "we" => start + 6 * 3600, "s" => 5300};
                if (i % 2 == 0) { dd["as"] = [[start + 8 * 3600, 45, Act.CARDIO, 24, 5, 93, 39.0, Act.kind(Activity.SPORT_RUNNING, Act.CARDIO, start, start, [])]]; }
                Store.putDay(day, dd);
            }
            Goals.confirm(d, [[1, 2], [1, 135], [1, 25]]);
            Store.put("cs", {"at" => NOW - (STARTUP_STRESS ? Collect.LOOKBACK : 300)});
            Store.put(PersonalReads.KEY, {"version" => 1, "revision" => 1, "key" => "synthetic-startup"});
            Store.put(PersonalReads.IMPORTED, {"revision" => 1, "end" => d});
            Store.put("fx", NOW);
            Snap.refresh(NOW, false);
            Store.drop(Store.USUAL);
            Store.put("fixtureStartup", 1);
        }
        Store.flush();
        trace(fresh ? "launch" : "reopen");
    }

    function pulse(from, now) { return new StartupPulse(from, now); }
    function activities() { return new StartupActivities(); }

    function trace(stage) { System.println("STARTUP " + System.getTimer() + " " + stage); }

    function page(id) {
        var names = {:dashboard => "dashboard", :today => "today", :stress => "stress", :sleep => "sleep", :week => "week",
            :trends => "trends", :bigger => "bigger"};
        return names[id];
    }

    function slice(phase) {
        return {:measure => "heart rate", :walk => "activity scan", :ingest => "activity tally",
            :records => "records", :publish => "publish", :done => "complete"}[phase];
    }

    function input(action) {
        trace(action);
        // Leave a real opening request pending until the next navigation event.
        if (_requests == 1 && _reply != null && _timer == null) { release(); }
    }

    function savedWorkout() {
        var at = NOW - 3600;
        var day = Store.day(PersonalReads.today(at));
        var starts = 0;
        var rows = day["as"];
        if (rows instanceof Array) {
            for (var i = 0; i < rows.size(); i++) { if (rows[i][0] == at) { starts++; } }
        }
        return starts;
    }

    function caughtUp() {
        var snap = SnapText.saved();
        if (Store.get("cs")["at"] != NOW || savedWorkout() != 1 || snap["t"] != NOW) {
            System.println("PERSONAL FAIL collection did not publish or duplicated the activity");
        }
        trace("caught-up");
    }

    function openingDone(code) {
        var d = PersonalReads.today(NOW);
        if (STARTUP_OFFLINE ? code != Communications.UNKNOWN_ERROR || _requests != 1 :
            code != 200 || _requests != 5 || Store.get("personalMorning") != d || Store.get("personalSettle") != null ||
                SnapText.saved()["r"] != Store.day(d)["rc"]) {
            System.println("PERSONAL FAIL opening refresh did not settle");
        }
        trace("opening-done " + code);
    }

    function request(callback) {
        _requests++;
        _reply = callback;
        trace("request " + _requests);
        if (_requests > 1) { release(); }
    }

    function release() {
        if (_reply == null) { return; }
        if (_timer == null) { _timer = new Timer.Timer(); }
        _timer.start(new Lang.Method(StartupCheck, :respond), 50, false);
    }

    function respond() as Void {
        var reply = _reply;
        _reply = null;
        var request = _requests;
        trace("reply-begin " + request);
        if (STARTUP_OFFLINE) { reply.invoke(Communications.UNKNOWN_ERROR, null); }
        else if (request == 1) { reply.invoke(200, "synthetic.token.reply"); }
        else { reply.invoke(200, StartupReplies.get(request - 2)); }
        trace("reply-end " + request);
    }

    function close() {
        PersonalAppHost.exit();
        if (_timer != null) { _timer.stop(); }
        trace("saved " + (NOW - Store.get("cs")["at"]) + " " + savedWorkout());
        trace("closed");
    }
}

class StartupTransport {
    function invoke(url, params, options, callback) { StartupCheck.request(callback); }
}

class StartupPulse {
    var when;
    var data;
    private var _at;
    private var _end;
    private var _interval = STARTUP_STRESS ? 15 : 60;
    function initialize(from, now) {
        var oldest = now - Collect.LOOKBACK;
        _at = (from < oldest ? oldest : from) - _interval;
        _end = now;
    }
    function next() {
        _at += _interval;
        if (_at >= _end) { return null; }
        when = new Time.Moment(_at);
        data = 64 + (_at / 60) % 34;
        return self;
    }
}

class StartupActivities {
    var type = Activity.SPORT_RUNNING;
    var startTime;
    var duration = new Time.Duration(2700);
    private var _i = 0;
    function next() {
        var count = STARTUP_STRESS ? 200 : 40;
        if (_i == count) { return null; }
        // Mixed order like firmware that does not promise newest-first.
        var n = _i * 37 % count;
        _i++;
        startTime = new Time.Moment(StartupCheck.NOW - 3600 - (n < 3 ? n * 5400 : n * 21600));
        return self;
    }
}
