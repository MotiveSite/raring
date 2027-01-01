import Toybox.Communications;
import Toybox.Lang;
using Pages.ForegroundTimers as Timer;
import Toybox.WatchUi;

module PersonalAppHost {
    const WAITING = "Waiting for Garmin";
    // While the app is open, a first read that could not start or stopped early tries again this often.
    const AGAIN = 30;
    var flow;
    var actions;
    // Where the next try is scheduled, for tests: an object with invoke(callback). Null means a timer.
    var retryPace = null;
    var _retry = null;
    var _opened = false;
    var _showLaunchResult = false;
    // This open's morning read has gone ahead of the unfinished import.
    var _morningWent = false;
    // Earlier nights are repaired at most once per open.
    var _repaired = false;
    // The morning read's gate is waiting for the repair's callback.
    var _handover = false;
    var _next = null;

    function port() { return new PersonalAppPort(); }

    function enter() {
        _opened = false;
        _morningWent = false;
        _repaired = false;
        PersonalReads.fresh = true;
        actions = new PersonalAccountActions();
        flow = new KeyFlow(port());
        flow.accepted = new Lang.Method(PersonalAppHost, :saved);
        clearPriorStop();
        Weight.collect();
        // Left by earlier versions.
        Store.drop("personalBearer");
        Store.drop("gk");
        flow.enter();
        _showLaunchResult = flow.state != :idle;
    }

    // Do not cover the weekly goals screen with a delivered key's result.
    function settingsChanged() {
        if (flow == null) { return; }
        var before = flow.state;
        flow.consume();
        if (flow.state == before) { return; }
        var view = WatchUi.getCurrentView()[0];
        if (view instanceof Pages.ReviewView) {
            _showLaunchResult = true;
        } else if (!(view instanceof KeyView)) {
            openAccount(null);
        }
    }
    function exit() {
        Menu.leave();
        // As for a read cut short: the next open asks at once.
        if (_handover) {
            _handover = false;
            Connect.free();
            Store.drop("gr");
        }
        if (Weight.job != null) { Weight.job.leave(); }
        PersonalForegroundReads.closeDeadlines();
        if (_retry != null) { _retry.stop(); }
        if (flow != null) { flow.exit(); }
    }
    function openAccount(menu) {
        var view = KeyView.open(flow, actions);
        if (firstImport() && (connection() == :unconnected || (flow.state == :saved && flow.revision() == 1))) {
            view.followFirstImport();
        }
        view.setupMenu = menu;
        return view;
    }

    function firstImport() { return !(Store.get(PersonalForegroundReads.IMPORTED) instanceof Dictionary); }

    function clearPriorStop() {
        var record = PersonalReads.record();
        if (record == null) { return; }
        var stopped = Store.get(PersonalReads.STOPPED);
        if (stopped != null && stopped != record["revision"]) { Store.drop(PersonalReads.STOPPED); }
    }

    function saved() as Void {
        clearPriorStop();
        Store.drop(PersonalReads.BEARER);
        var now = Nav.now();
        if (_opened && PersonalForegroundReads.historyDue(now)) {
            var deferred = flow.deferOpening(new Lang.Method(PersonalAppHost, :continueOpening));
            if (firstImport()) {
                // A competing request can invalidate the validation's continuation.
                if (deferred) { resumeSoon(); }
                else { actions.resume(now); }
            }
        }
        // A new key leaves the weights to be read again even when no nights are.
        else if (_opened) { Weight.visit(now); }
        PersonalForegroundReads.recheckMorning();
        Menu.refresh();
    }

    function connection() {
        return PersonalReads.record() == null ? :unconnected : PersonalReads.stopped() ? :stopped : :connected;
    }

    function status(now) {
        var state = connection();
        if (state == :stopped) { return "Sync stopped"; }
        if (state == :unconnected) { return "Connect Garmin"; }
        if (Store.get(PersonalForegroundReads.CURSOR) instanceof Dictionary && !olderImport(now)) { return "Reading your nights"; }
        var dd = Store.day(PersonalReads.today(now));
        return Connect.hasRecoveryInputs(dd) ? null : WAITING;
    }

    function opening(now) {
        if (_opened) { return; }
        _opened = true;
        if (_showLaunchResult) {
            _showLaunchResult = false;
            var view = WatchUi.getCurrentView()[0];
            if (view instanceof PageView && (view.id == :dashboard || view.id == :evening) && !view.pushed && flow.state != :idle) {
                openAccount(null);
            }
        }
        // A fill that was cut short still owes Recovery its settlement, whether or not a request is due.
        if (!PersonalForegroundReads.fillNights(now).settle(now, new Lang.Method(PersonalAppHost, :startReads))) { startReads(); }
    }

    function startReads() as Void {
        var now = Nav.now();
        resumeImport(now);
        var historyDue = PersonalForegroundReads.historyDue(now);
        PersonalForegroundReads.keepAsking(now);
        var due = historyDue || PersonalForegroundReads.due(now, true) ||
            (actions.connection() == :connected && (PersonalForegroundReads.ageDue(now) || PersonalForegroundReads.fillDue(now)));
        if (!due) {
            Weight.visit(now);
            return;
        }
        if (!flow.deferOpening(new Lang.Method(PersonalAppHost, :continueOpening))) { continueOpening(); }
        else if (historyDue && firstImport()) { resumeSoon(); }
    }

    // Takes up the first read again once the gate may let it through.
    function resumeSoon() {
        if (retryPace != null) {
            retryPace.invoke(new Lang.Method(PersonalAppHost, :resume));
            return;
        }
        if (_retry == null) { _retry = new Timer.Timer(); }
        _retry.start(new Lang.Method(PersonalAppHost, :resume), AGAIN * 1000, false);
    }

    function resume() as Void {
        var now = Nav.now();
        if (PersonalForegroundReads.historyDue(now) && !morningFirst(now)) { actions.resume(now); }
    }

    // Once per open: an unanswered morning read must not starve the import.
    function morningFirst(now) {
        if (_morningWent || !olderImport(now) || !PersonalForegroundReads.due(now, true)) { return false; }
        _morningWent = PersonalForegroundReads.opening(now, new Lang.Method(PersonalAppHost, :openingDone));
        // The import follows once this morning's read is back or its hold has run out.
        resumeSoon();
        return true;
    }

    function continueOpening() as Void {
        var now = Nav.now();
        if (PersonalForegroundReads.historyDue(now)) {
            if (!morningFirst(now)) { actions.resume(now); }
            PersonalForegroundReads.awaitRepair(now);
        } else if (!PersonalForegroundReads.opening(now, new Lang.Method(PersonalAppHost, :openingDone))) {
            PersonalForegroundReads.keepAsking(now);
            if (Clock.secondOf(now, Clock.offset(now)) >= Bed.CUTOFF) {
                if (PersonalForegroundReads.weekly(now, new Lang.Method(PersonalAppHost, :weeklyDone), false, true)) {
                    PersonalForegroundReads.awaitRepair(now);
                } else { repair(now, false); }
            }
        }
        // Last: it waits behind everything above.
        Weight.visit(now);
        WatchUi.requestUpdate();
    }

    // Earlier nights wait for the import, Sync now, the launch catch-up, a weight read and the request gate,
    // and are taken up again in the same open once those clear.
    function repair(now, held) {
        if (_repaired) { return false; }
        var busy = Nav.boot != null || Menu.syncing || Weight.reading() || PersonalForegroundReads.historyDue(now);
        if (!busy) { _repaired = PersonalForegroundReads.fill(now, new Lang.Method(PersonalAppHost, :fillDone), held, true); }
        if (!_repaired && (busy || PersonalForegroundReads.fillDue(now))) { PersonalForegroundReads.awaitRepair(now); }
        return _repaired;
    }

    function openingDone(code, nights) as Void {
        // The reader only invokes this callback for its current lease. Today's read is in; the repair takes over
        // the gate from a callback of its own, as this one's stack has no room left.
        if (code == 200 && !_repaired) {
            _handover = true;
            _next = PersonalForegroundReads.later(_next, new Lang.Method(PersonalAppHost, :repairAfterToday));
        } else { Connect.free(); }
        PersonalForegroundReads.recheckMorning();
        PersonalForegroundReads.keepAsking(Nav.now());
        Menu.refresh();
        WatchUi.requestUpdate();
    }

    function repairAfterToday() as Void {
        if (!_handover) { return; }
        _handover = false;
        if (repair(Nav.now(), true)) { return; }
        Connect.free();
        PersonalForegroundReads.recheckMorning();
    }

    function weeklyDone(code) as Void { Menu.refresh(); }
    function fillDone(code) as Void {
        PersonalForegroundReads.recheckMorning();
        Menu.refresh();
        WatchUi.requestUpdate();
    }
}

// Nested only to stay out of the global table the service loads, so left unindented.
module PersonalAppHost {
class PersonalAppPort extends KeyStorage {
    function initialize() { KeyStorage.initialize(); }

    function commitAccepted(record) {
        var prior = KeyStorage.readAccepted();
        try {
            if (KeyStorage.commitAccepted(record)) { return true; }
        } catch (e instanceof Lang.Exception) { }
        if (prior == null) { Store.drop(KeyStorage.ACCEPTED); }
        else { KeyStorage.writeAccepted(prior); }
        return false;
    }

    function requestPhone() {
        Communications.openWebPage(KeyFlow.KEY_PAGE, null, null);
    }
}

class PersonalAccountActions {
    private var _history = :idle;
    private var _freshRevision = null;
    // How many times a read that stopped early may start again by itself before the person is asked.
    const AUTO = 3;
    private var _auto = AUTO;
    private var _again = false;

    function connection() {
        var record = PersonalReads.record();
        var state = PersonalAppHost.connection();
        if (_freshRevision != null && (state != :connected || _freshRevision != record["revision"])) {
            _freshRevision = null;
        }
        return state;
    }

    function history(now, again) {
        if (_history == :reading || connection() != :connected) { return false; }
        var previous = _history;
        _history = :reading;
        _again = false;
        if (PersonalForegroundReads.history(now, method(:completed), method(:progress), false, true, again || _freshRevision != null)) {
            _freshRevision = null;
            return true;
        }
        _history = previous;
        return false;
    }

    // Starts the first read, or takes it up where it stopped. When the gate is closed (a job that was cut off
    // still holds it for two minutes) it tries again shortly instead of waiting for the next open.
    function resume(now) {
        if (_history == :reading) { return; }
        // A refusal stands for an hour, also across opens; Start still asks.
        var fail = PersonalAppHost.nightFailure();
        if (fail != null && PersonalAppHost.refused(fail[0]) && now >= fail[1] && now - fail[1] < Weight.AGAIN) {
            _history = :failed;
            _again = false;
            WatchUi.requestUpdate();
            return;
        }
        if (history(now, false)) { return; }
        if (connection() != :connected || !PersonalForegroundReads.historyDue(now)) { return; }
        _history = Connect.backedOff(now) ? :throttled : :pending;
        // A failure on screen gives way to the account's choices.
        WatchUi.requestUpdate();
        PersonalAppHost.resumeSoon();
    }

    function progress(nights) as Void { WatchUi.requestUpdate(); }

    function completed(code, nights) as Void {
        _history = code == 200 ? :done : code == 429 ? :throttled : :failed;
        if (code == 200) {
            _auto = AUTO;
        } else if (_auto > 0 && !PersonalAppHost.refused(code) && PersonalForegroundReads.historyDue(Nav.now())) {
            _auto--;
            _again = true;
            PersonalAppHost.resumeSoon();
        }
        var view = WatchUi.getCurrentView()[0];
        if (view instanceof KeyView) { view.finishFirstImport(code); }
        Menu.refresh();
    }

    // Waiting for the gate to start again (:pending) keeps the account's choices on screen.
    function historyVisible() { return _history == :reading || _history == :done || historyRetry(); }
    function historyDone() { return _history == :done; }
    function historyBusy() { return _history == :wait; }
    function historyRetry() { return _history == :failed || _history == :throttled || _history == :wait; }

    function dismissHistory() {
        if (!historyRetry() && _history != :done) { return false; }
        _freshRevision = null;
        _history = :idle;
        return true;
    }

    function historyStatus() {
        if (_history == :throttled) { return ["Garmin asked to wait", "Your saved data is safe."]; }
        if (_history == :wait) { return ["Garmin is busy", "Your saved data is safe."]; }
        if (_history == :failed) { return ["Couldn't read your nights", _again ? "Trying again shortly." : "Your saved data is safe."]; }
        if (_history == :done) { return done(); }
        if (_history == :idle || _history == :pending) { return ["Waiting to read", "Starting automatically."]; }
        var stage = PersonalForegroundReads.stage;
        if (stage == null || stage[0] == 0) {
            return ["Reading your nights", stage != null && stage[1] > 0 ? stage[1] + " of " + stage[2] + " days" : "One moment."];
        }
        if (stage[0] == 1) { return ["Reading your nights", "Adding HRV."]; }
        if (stage[0] == 2) { return ["Reading heart rate", "Day " + (stage[1] < stage[2] ? stage[1] + 1 : stage[2]) + " of " + stage[2] + "."]; }
        if (stage[0] == 5) { return ["Reading your weight", stage[1] + " of " + stage[2] + " days"]; }
        if (stage[0] == 6) { return ["Finishing up", "Working out Recovery."]; }
        return ["Reading your fitness", "Nearly there."];
    }

    // The finished import: every day Garmin answered for, those without sleep named without alarm, and when it ended.
    private function done() {
        var read = Store.get(PersonalForegroundReads.IMPORTED);
        var days = read instanceof Dictionary && read["days"] instanceof Number ? read["days"] : 0;
        var empty = read instanceof Dictionary && read["nights"] instanceof Number ? days - read["nights"] : 0;
        var out = [days > 1 ? "All " + days + " days read" : "Up to date"];
        if (empty > 0) { out.add(empty + " without sleep"); }
        var t = Nav.now();
        if (Weight.unread(Weight.load(Weight.revision()), PersonalReads.today(t))) { out.add("Weight not all read"); }
        var z = Store.get("gz");
        if (z instanceof Array && z[0] == Clock.day(t, Clock.offset(t))) { out.add("Last " + Calendar.hhmm(z[1])); }
        return out;
    }

    function readAgain() { requestHistory(Nav.now(), true); }

    function retryHistory() {
        var now = Nav.now();
        requestHistory(now, !PersonalForegroundReads.historyDue(now));
    }

    private function requestHistory(now, again) {
        if (connection() != :connected || _history == :reading) { return; }
        if (!history(now, again)) {
            if (again) { _freshRevision = PersonalReads.record()["revision"]; }
            _history = Connect.backedOff(now) ? :throttled : :wait;
        }
    }
}
}
