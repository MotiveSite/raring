import Toybox.Application;
import Toybox.Application.Properties;
import Toybox.Communications;
import Toybox.Lang;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;

class KeyWalkCases {
    var flow;
    private var _port;
    private var _actions;
    private var _transport;
    private var _observer;
    private var _dashboard = false;
    private var _opened = false;
    private var _account = false;
    private var _submitted = false;
    private var _checking = false;
    private var _outcome = false;
    private var _replied = false;
    private var _readBack = false;
    private var _syncDone = false;
    private var _arbitrated = false;
    private var _continuations = 0;
    private var _prior;
    private var _due;

    function initialize() {
        _port = new KeyWalkPort(method(:notice));
        flow = new PersonalAppHost.KeyFlow(_port);
        _actions = new KeyWalkActions();
        _transport = new KeyWalkTransport(_port, method(:onReply));
    }

    function enter() {
        Connect.transport = _transport;
        Source.feed = new Lang.Method(KeyWalkData, :noPulse);
        Source.activityFeed = new Lang.Method(KeyWalkData, :noActivities);
        Source.stepsFeed = 0;
        advance(KeyWalk.NOW);
        if (!"keep".equals(KeyWalkInput.seed)) { KeyWalkData.seed(); }
        if ("failed-commit".equals(PersonalKeyInput.phase)) { _port.fault = :commitWrite; }
        if (KeyWalkInput.opening.length() > 0 && !"not-due".equals(KeyWalkInput.opening)) { Store.drop("personalMorning"); }
        if ("deny".equals(KeyWalkInput.opening)) { Store.put("gr", KeyWalk.NOW); }
        if ("closed".equals(KeyWalkInput.delivery) && !"interrupted-reopen".equals(PersonalKeyInput.phase)) {
            checkDelivered();
        }
        Menu.probe = method(:menu);
        flow.enter();
        if ("same".equals(KeyWalkInput.closedFile)) {
            KeyCheckAssert.that(flow.state == :idle, "a delivered copy of the key in use changes nothing");
            checkRefused();
        }
        _observer = new Timer.Timer();
        _observer.start(method(:observe), 50, true);
    }

    function openAccount() {
        KeyCheckAssert.that(!_opened && _dashboard, "garmin account opens from the dashboard route");
        return showAccount();
    }

    private function showAccount() {
        _opened = true;
        return PersonalAppHost.KeyView.open(flow, _actions);
    }

    function arbitrate() {
        if (_arbitrated) { return false; }
        _arbitrated = true;
        // This walk keeps the weekly and historical-summary requests settled;
        // the real opening job is due only for the two-night morning window.
        var due = PersonalForegroundReads.due(Nav.now(), true);
        _due = due;
        if (due) { System.println("KEYCHECK launch-due"); }
        var deferred = due && flow.deferOpening(method(:continueOpening));
        var expected = KeyWalkInput.opening.length() > 0 && !"not-due".equals(KeyWalkInput.opening) &&
            !"deny".equals(KeyWalkInput.opening);
        KeyCheckAssert.that(deferred == expected, "only a due opening chain is deferred by launch validation");
        if (deferred) {
            KeyCheckAssert.that(flow.state == :checking && _transport.posts() == 1 && _transport.ordinary == 0,
                "launch save precedes automatic opening admission");
        }
        return deferred;
    }

    function continueOpening() as Void {
        KeyCheckAssert.that(_continuations == 0 && PersonalForegroundReads.due(Nav.now(), true) &&
            Store.get("gh") == null && Nav.now() - Store.get("gr") >= Connect.GAP && !Connect.waiting(),
            "only one due and eligible opening continuation in this launch");
        _continuations++;
        System.println("KEYCHECK opening-continuation");
        PersonalForegroundReads.opening(Nav.now(), method(:openingDone));
    }

    function openingDone(code, nights) as Void { Connect.free(); }

    // The settings file made by scripts/personal-key-settings, as the app first reads it.
    private function checkDelivered() {
        var file = KeyWalkInput.closedFile;
        var value = _port.readSubmission();
        var ok;
        if ("over-limit".equals(file)) {
            var key = PersonalKeyInput.candidate;
            ok = value.length() == flow.FIELD_LIMIT && value.substring(0, key.length()).equals(key);
        } else {
            ok = ("same".equals(file) ? PersonalKeyInput.oldKey : PersonalKeyInput.candidate).equals(value);
        }
        KeyCheckAssert.that(ok, "the delivered settings file arrived before foreground entry");
    }

    // The key in use, or one over the limit, makes no request and leaves nothing to read.
    private function checkRefused() {
        KeyCheckAssert.that(_transport.posts() == 0 && _transport.ordinary == 0 && "".equals(_port.readSubmission()),
            "a refused settings file makes no request");
    }

    function menu(what) as Void {
        if (what == :shown) {
            KeyCheckAssert.that(_dashboard && !_opened && Menu._menu.findItemById(:garmin) == 4,
                "native start menu with garmin account in its actual row");
            KeyWalk.mark("menu");
        }
    }

    function notice(url) as Void {
        KeyCheckAssert.that(_account && _port.phoneRequests == 1 && Store.get("gh") == null && flow.state == :phone &&
            "https://connect.garmin.com/app/settings/personalApiToken".equals(url),
            "account warning precedes one fixed phone intent and no gate reservation");
        KeyWalk.mark("intent");
    }

    private function submit() {
        Properties.setValue(PersonalAppHost.KeyStorage.PROPERTY, PersonalKeyInput.candidate);
        Application.getApp().onSettingsChanged();
        KeyCheckAssert.that("".equals(_port.readSubmission()), "simulated settings event clears its submission");
    }

    private function beginDelivery() {
        _submitted = true;
        if ("wait".equals(KeyWalkInput.delivery)) {
            advance(Nav.now() + 3600);
            flow.tick();
            KeyCheckAssert.that(flow.state == :phone && _transport.posts() == 0 && _transport.ordinary == 0 &&
                Store.get("gh") == null, "one idle hour on the phone screen makes no request or reservation");
            KeyWalk.mark("phone");
            return;
        }
        if ("back".equals(KeyWalkInput.delivery)) {
            KeyWalk.mark("phone");
            return;
        }
        if ("foreground".equals(KeyWalkInput.busy)) {
            KeyCheckAssert.that(PersonalForegroundReads.history(Nav.now(), null, null, false, true, true),
                "foreground history job holds the gate");
        } else if ("background".equals(KeyWalkInput.busy)) {
            Store.drop("personalMorning");
            KeyCheckAssert.that(PersonalReads.morning(Nav.now(), null, false, true), "background morning job holds the gate");
        } else if ("gap".equals(KeyWalkInput.busy)) {
            Store.put("gr", Nav.now());
        } else if ("prethrottle".equals(KeyWalkInput.busy)) {
            Store.put("gb", Nav.now());
        }
        submit();
    }

    function onReply(callback, code, body) as Void {
        callback.invoke(code, body);
        _replied = true;
        if (KeyWalkInput.opening.length() == 0) { return; }
        if ("continue".equals(KeyWalkInput.opening) || "competing".equals(KeyWalkInput.opening) ||
            "not-due".equals(KeyWalkInput.opening)) {
            advance(KeyWalk.NOW + Connect.GAP - 1);
            flow.tick();
            KeyCheckAssert.that(_continuations == 0 && _transport.ordinary == 0,
                "no opening continuation in the request gap");
        }
        advance(KeyWalk.NOW + Connect.GAP);
        if ("competing".equals(KeyWalkInput.opening)) { _actions.readAgain(); }
        flow.tick();
        flow.tick();
    }

    private function advance(now) {
        Connect.clock = now;
        Nav.clock = now;
    }

    function observe() as Void {
        var view = WatchUi.getCurrentView()[0];
        if (!_dashboard && view instanceof PageView && view.id == :dashboard && _arbitrated) {
            _dashboard = true;
            _prior = KeyWalkData.retained();
            KeyCheckAssert.that(_prior != null, "dashboard retains invented nights scores goals and baselines");
            KeyWalk.mark("dashboard");
            if (flow.state != :idle) { showAccount(); }
            return;
        }
        if (!_opened) { return; }
        if ("read-and-sync".equals(PersonalKeyInput.phase)) { manualReads(view); }
        if (!(view instanceof PersonalAppHost.KeyView)) { return; }
        if (!_account) {
            _account = true;
            if (flow.state == :idle) {
                KeyCheckAssert.that(_port.phoneRequests == 0, "account screen is visible before requesting the phone");
                var connection = _actions.connection();
                KeyWalk.mark(connection == :connected ? "connected" : connection == :stopped ? "stopped" : "unconnected");
            }
            return;
        }
        if (flow.state == :phone && !_submitted && _port.phoneRequests == 1) { beginDelivery(); }
        if ("back".equals(KeyWalkInput.delivery)) { checkBack(); }
        if (flow.state == :checking && !_checking) {
            _checking = true;
            KeyCheckAssert.that(flow.revision() == beforeRevision() && _transport.posts() == 1,
                "checking screen precedes any replacement");
            KeyWalk.mark("checking");
            if ("cancel".equals(KeyWalkInput.opening)) { flow.cancel(); }
        }
        outcome();
    }

    private function manualReads(view) {
        KeyCheckAssert.that(flow.state == :idle && _port.phoneRequests == 0 && _transport.posts() == 0,
            "neither manual read starts key renewal");
        if (!_outcome && _transport.ordinary == 1 && !_actions.historyBusy) {
            _outcome = true;
            advance(KeyWalk.NOW + Connect.GAP);
            KeyWalk.mark("history-done");
        }
        if (_outcome && !_readBack && view instanceof WatchUi.Menu2) {
            _readBack = true;
            KeyWalk.mark("menu");
        }
        // The history read, then Sync now's four night reads and the recent weights.
        if (_readBack && !_syncDone && _transport.ordinary == 6 && !Menu.syncing) {
            _syncDone = true;
            KeyCheckAssert.that(_actions.lastReadAt() == Nav.now(), "latest read updates its own last read status");
            KeyWalk.mark("sync-done");
        }
    }

    // Native Back from the phone screen returns to the account without a request.
    private function checkBack() {
        if (!_outcome && _submitted && flow.state == :idle) {
            _outcome = true;
            KeyCheckAssert.that(_transport.posts() == 0 && _transport.ordinary == 0 && _port.phoneRequests == 1 &&
                _actions.connection() == :unconnected, "native back returns to the unconnected account without a request");
            KeyWalk.mark("unconnected");
        }
    }

    private function outcome() {
        if (_outcome) {
            if (!_readBack && flow.state == :idle && "stopped".equals(KeyWalkInput.seed)) {
                _readBack = true;
                if ("rejected".equals(KeyWalkInput.result)) {
                    KeyCheckAssert.that(_actions.connection() == :stopped,
                        "candidate rejection does not change independently stopped sync");
                    KeyWalk.mark("stopped-again");
                } else if ("saved".equals(KeyWalkInput.result)) {
                    KeyCheckAssert.that(_actions.connection() == :connected && _transport.ordinary == 0,
                        "saved replacement supersedes stopped key without reading a night");
                    KeyWalk.mark("connected-again");
                }
            }
            return;
        }
        var label = null;
        if (flow.state == :saved && Store.get("gh") == null) {
            label = "saved";
        } else if (flow.state == :rejected) {
            label = "rejected";
        } else if (flow.state == :unfinished) {
            label = "unfinished";
        } else if (flow.state == :busy) {
            var reason = flow.busyReason;
            KeyCheckAssert.that(flow.retryAt != null && flow.retryAt >= Nav.now(), "busy has an eligible retry time");
            if (reason == :throttle) {
                KeyCheckAssert.that(flow.retryAt == Store.get("gb") + Connect.BACKOFF && Connect.waiting(),
                    "rate response or prior throttle uses shared backoff");
                label = "busy-throttle";
            } else if (reason == :held) {
                KeyCheckAssert.that(Store.get("gh") != null && flow.retryAt == Store.get("gh") + Connect.HOLD + 1,
                    "held job remains owned by the other request");
                label = "busy-held";
            } else {
                KeyCheckAssert.that(reason == :gap && flow.retryAt == Store.get("gr") + Connect.GAP,
                    "minute limit reports the existing request gap");
                label = "busy-gap";
            }
        } else if (_replied && "cancel".equals(KeyWalkInput.opening)) {
            KeyCheckAssert.that(flow.state == :idle && _continuations == 0, "cancelled validation does not resume opening");
            label = "cancelled";
        }
        if (label == null) { return; }
        _outcome = true;
        if ("over-limit".equals(KeyWalkInput.closedFile)) { checkRefused(); }
        checkRecord();
        KeyWalk.mark(label);
    }

    private function beforeRevision() {
        return "new".equals(KeyWalkInput.seed) || "setup-closed".equals(PersonalKeyInput.phase) ? 0 :
            KeyWalkData.REVISION;
    }

    private function checkRecord() {
        var record = _port.storedAccepted();
        if ("none".equals(KeyWalkInput.accepted)) {
            KeyCheckAssert.that(record == null, "no accepted record created on cancellation");
        } else {
            var changed = "candidate".equals(KeyWalkInput.accepted);
            var key = changed ? PersonalKeyInput.candidate : PersonalKeyInput.oldKey;
            KeyCheckAssert.that(record != null && record.size() == 3 && record["version"] == 1 &&
                record["revision"] == beforeRevision() + (changed ? 1 : 0) && key.equals(record["key"]),
                "only a confirmed commit replaces the complete accepted record");
        }
    }

    function stop() {
        _observer.stop();
        flow.exit();
        if (KeyWalkInput.opening.length() > 0) {
            var resumed = "continue".equals(KeyWalkInput.opening);
            advance(KeyWalk.NOW + Connect.BACKOFF + 1);
            flow.tick();
            KeyCheckAssert.that(_continuations == (resumed ? 1 : 0) &&
                (_due == resumed || PersonalForegroundReads.due(Nav.now(), true)),
                "opening resumes once or remains due for normal scheduling");
        }
        checkRecord();
        KeyCheckAssert.that(Store.get(PersonalReads.BEARER) == null, "no active bearer in app storage at foreground stop");
        KeyCheckAssert.that(_prior != null && _prior.equals(KeyWalkData.retained()),
            "history goals scores and baselines remain unchanged");
        KeyCheckAssert.that("".equals(_port.readSubmission()), "empty transfer setting at foreground stop");
    }
}

module KeyWalkData {
    const REVISION = 17;

    function day() { return Clock.day(KeyWalk.NOW, Clock.offset(KeyWalk.NOW)); }
    function noPulse(from, now) { return null; }
    function noActivities() { return null; }

    function seed() {
        Properties.setValue(PersonalAppHost.KeyStorage.PROPERTY, "");
        var today = day();
        var seed = KeyWalkInput.seed;
        for (var i = 1; i <= Score.CALIBRATING; i++) {
            Store.putDay(today - i, {"c" => 80000, "t" => 2.0 + i, "rh" => 49 + i,
                "hv" => 40 + i, "sl" => 420 + i, "nd" => 480, "nb" => 470});
        }
        Store.putDay(today, {"c" => 50000, "t" => 6.0, "rh" => 52, "hv" => 41,
            "sl" => 420, "nd" => 480, "nb" => 470, "mu" => 1, "eu" => 1});
        Store.put("cs", {"at" => KeyWalk.NOW});
        Store.put("sun", [6 * 3600, 18 * 3600]);
        Goals.confirm(today, [[1, 3], [1, 135], [0, 25]]);
        if (!"new".equals(seed)) {
            Store.put("gz", [today, 7 * 3600 + 15 * 60]);
            Store.put(PersonalAppHost.KeyStorage.ACCEPTED, {"version" => 1, "revision" => REVISION, "key" => PersonalKeyInput.oldKey});
            Store.put(PersonalForegroundReads.IMPORTED, {"end" => today, "revision" => REVISION});
            if ("stopped".equals(seed)) { Store.put(PersonalReads.STOPPED, REVISION); }
        }
        Store.put("fx", KeyWalk.NOW);
        Store.put("personalMorning", today);
    }

    function retained() {
        var today = day();
        var history = [];
        for (var i = 0; i <= Score.CALIBRATING; i++) {
            var dd = Store.day(today - i);
            if (dd == null || dd["rh"] == null || dd["hv"] == null || dd["nb"] != 470) { return null; }
            history.add([dd["rh"], dd["hv"], dd["sl"], dd["nd"], dd["nb"], Score.exertion(dd), dd["rc"]]);
        }
        var current = Store.day(today);
        if (Score.exertion(current) == null || current["rc"] == null || Snap.reviewOwed(today) != null) { return null; }
        var baseline = Score.baseline(Score.nights(today, new Lang.Method(Store, :day)));
        if (!baseline[:hrv] || !baseline[:rhr]) { return null; }
        return [Store.days(), history, Goals.settings(), baseline[:base]].toString();
    }
}

class KeyWalkTransport {
    private var _token;
    var ordinary = 0;

    function initialize(port, finished) { _token = new KeyCheckTransport(port, finished); }

    function posts() { return _token.posts; }

    function invoke(url, params, options, callback) {
        var headers = options[:headers];
        if (PersonalAppHost.KeyFlow.URL.equals(url)) {
            if (("ApiKey " + PersonalKeyInput.candidate).equals(headers["Authorization"]) &&
                    KeyWalk.current.flow.state == :checking) {
                _token.invoke(url, params, options, callback);
                return;
            }
            var record = PersonalReads.record();
            KeyCheckAssert.that(record != null && params == null && ("ApiKey " + record["key"]).equals(headers["Authorization"]) &&
                options[:method] == Communications.HTTP_REQUEST_METHOD_POST &&
                options[:responseType] == Communications.HTTP_RESPONSE_CONTENT_TYPE_TEXT_PLAIN, "read token exchange");
            if ("foreground".equals(KeyWalkInput.busy) || "background".equals(KeyWalkInput.busy)) {
                KeyWalk.mark(KeyWalkInput.busy + "-held");
            } else {
                callback.invoke(200, PersonalKeyInput.token);
            }
            return;
        }
        KeyCheckAssert.that(url.find(PersonalReads.HOST + "/") == 0 && params == null && headers.size() == 1 &&
            options[:method] == Communications.HTTP_REQUEST_METHOD_GET &&
            ("Bearer " + PersonalKeyInput.token).equals(headers["Authorization"]), "Personal read request");
        var path = url.substring(PersonalReads.HOST.length(), null);
        if (ordinary == 0) {
            KeyWalk.mark(Menu.syncing ? "sync-read" : "continue".equals(KeyWalkInput.opening) ? "opening-read" : "history-read");
        } else if (ordinary == 1 && "read-and-sync".equals(PersonalKeyInput.phase)) {
            KeyWalk.mark("sync-read");
        }
        ordinary++;
        Communications.makeWebRequest(PersonalKeyInput.baseUrl + path, null, options, callback);
    }
}
