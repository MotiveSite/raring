import Toybox.Graphics;
import Toybox.System;
import Toybox.WatchUi;

// Nested only to stay out of the global table the service loads, so left unindented.
module PersonalAppHost {
class KeyView extends WatchUi.View {
    private var _flow;
    private var _actions;
    private var _pick = 0;
    private var _reading = false;
    private var _firstImport = false;
    var setupMenu = null;

    static function open(flow, actions) {
        var view = new KeyView(flow, actions);
        WatchUi.pushView(view, new KeyDelegate(view), WatchUi.SLIDE_LEFT);
        return view;
    }

    function initialize(flow, actions) {
        View.initialize();
        _flow = flow;
        _actions = actions;
    }

    function onUpdate(screen) {
        var dc = Draw.begin(screen);
        Draw.centre(dc, 44, "Garmin account", 18, Draw.ink);
        var state = _flow.state;
        var importing = showFirstImport();
        if (importing || (state == :idle && reading())) {
            var status = _actions.historyStatus();
            heading(dc, status[0], 21, Draw.ink);
            lines(dc, 114, status.slice(1, null), Draw.ink);
            if (_actions has :historyRetry && _actions.historyRetry()) {
                Draw.centre(dc, 203, "Start to try again", 18, Draw.ink);
            } else if (importing) {
                Draw.centre(dc, 203, "Key " + keyName() + " saved", 18, Draw.ink);
            } else if (_actions has :historyDone && _actions.historyDone()) {
                Draw.centre(dc, 214, "Back to account", 18, Draw.ink);
            }
        } else if (state == :idle) {
            account(dc);
        } else if (state == :phone) {
            phone(dc);
        } else {
            result(dc, state);
        }
    }

    private function heading(dc, title, size, colour) { Draw.centre(dc, 78, title, size, colour); }

    private function lines(dc, y, copy, colour) {
        for (var i = 0; i < copy.size(); i++) { Draw.centre(dc, y + 20 * i, copy[i], 18, colour); }
    }

    private function row(dc, y, label, selected) {
        if (selected) { Draw.ring(dc, 55, y, 150, 28); }
        Draw.centre(dc, y + 19, label, 20, Draw.link);
    }

    // "…x7Q2": which key is in use, by no more than its last four characters.
    private function keyName() { return "…" + _flow.keyEnd(); }

    private function account(dc) {
        var state = _actions.connection();
        var warning = Draw.sleep;
        if (state == :stopped) {
            heading(dc, "Sync stopped", 24, warning);
            lines(dc, 108, ["Garmin rejected key " + keyName() + ".", "Your saved data is safe.", "Sync needs a working key."], Draw.ink);
            row(dc, 160, "Renew key ›", true);
            Draw.centre(dc, 214, "Sync may stay off", 18, Draw.ink);
        } else if (state == :connected) {
            heading(dc, "Connected", 24, Draw.ink);
            lines(dc, 106, ["Key " + keyName() + " saved"], Draw.ink);
            lines(dc, 129, ["A new key may stop sync", "until it works."], warning);
            row(dc, 160, "Read again ›", _pick == 0);
            row(dc, 190, "Renew key ›", _pick == 1);
        } else {
            heading(dc, "Not connected", 24, Draw.ink);
            lines(dc, 108, ["Creating a key may stop", "Garmin sync until a", "new key works."], warning);
            row(dc, 160, "Connect ›", true);
        }
    }

    private function phone(dc) {
        heading(dc, "Look at your phone", 21, Draw.ink);
        lines(dc, 108, ["Open the Garmin notice", "or find the key page in", "Raring’s phone settings.", "Paste and save the key", "in those settings."], Draw.ink);
        Draw.centre(dc, 214, "Back to account", 18, Draw.ink);
    }

    private function retry() {
        if (_flow.busyReason == :held) { return "Try when sync finishes."; }
        var seconds = _flow.retryAt - Connect.stamp();
        if (seconds <= 0) { return "Try again now."; }
        var minutes = (seconds + 59) / 60;
        return minutes == 1 ? "Try again in 1 minute." : "Try again in " + minutes + " minutes.";
    }

    private function result(dc, state) {
        var title;
        var copy;
        var hint = "Back to account";
        var hintY = 203;
        var safe = "Your saved data is safe.";
        if (state == :checking) {
            title = "Checking key";
            copy = ["Waiting for Garmin.", safe];
            hint = null;
        } else if (state == :saved) {
            title = "Key saved";
            hintY = 215;
            copy = ["Garmin accepted key " + keyName() + ".", safe];
        } else if (state == :rejected) {
            title = "Key rejected";
            copy = ["Garmin didn’t accept it.", "Check what you pasted.", safe];
            hint = "Back to try again";
        } else if (state == :busy) {
            title = "Garmin is busy";
            copy = [retry(), "Then save the key again.", safe];
        } else {
            title = "Check didn’t finish";
            if (System.getDeviceSettings().phoneConnected) {
                copy = ["Save the key again", "to try once more.", safe];
            } else {
                copy = ["Reconnect your phone,", "then save the key again.", safe];
            }
        }
        heading(dc, title, state == :busy || state == :unfinished ? 21 : 24, Draw.ink);
        lines(dc, 108, copy, Draw.ink);
        Draw.centre(dc, hintY, hint, 14, Draw.ink);
    }

    function followFirstImport() { _firstImport = true; }

    function showFirstImport() {
        return _firstImport && _flow.state == :saved && _actions.connection() == :connected;
    }

    // Only unwind the account and the specific menu that opened this setup.
    function finishFirstImport(code) {
        if (!_firstImport || _flow.state != :saved) { return; }
        if (code != 200) {
            if (_actions.connection() == :stopped) { _flow.cancel(); }
            return;
        }
        _flow.cancel();
        if (setupMenu != null) { setupMenu.setupComplete = true; }
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
    }

    private function reading() {
        var connected = _actions.connection() == :connected;
        if (_actions has :historyVisible) { return connected && _actions.historyVisible(); }
        return _reading;
    }

    function move(which) {
        if (_flow.state != :idle || reading() || _actions.connection() != :connected) { return false; }
        _pick = which;
        WatchUi.requestUpdate();
        return true;
    }

    function start() {
        if (showFirstImport() || (_flow.state == :idle && reading())) {
            var retry = _actions has :historyRetry && _actions.historyRetry();
            if (retry && _actions has :retryHistory) {
                _actions.retryHistory();
                WatchUi.requestUpdate();
            }
            return true;
        }
        if (_flow.state != :idle) { return true; }
        if (_actions.connection() == :connected && _pick == 0) {
            _reading = true;
            _actions.readAgain();
            WatchUi.requestUpdate();
        } else {
            _flow.start();
        }
        return true;
    }

    function tap(x, y) {
        x = Draw.tap(x);
        y = Draw.tap(y);
        if (_flow.state != :idle || reading() || x < 55 || x >= 205 || y < 160 || y >= 219) { return false; }
        if (_actions.connection() == :connected) {
            _pick = y >= 189 ? 1 : 0;
        } else if (y >= 189) {
            return false;
        }
        return start();
    }

    function back() {
        var state = _flow.state;
        if (state == :idle) {
            if (reading() && _actions has :dismissHistory && _actions.dismissHistory()) {
                _pick = 0;
                WatchUi.requestUpdate();
            } else {
                WatchUi.popView(WatchUi.SLIDE_RIGHT);
                Menu.refresh();
            }
        } else {
            _pick = 0;
            _flow.cancel();
        }
        return true;
    }
}

class KeyDelegate extends WatchUi.BehaviorDelegate {
    private var _view;
    function initialize(view) { BehaviorDelegate.initialize(); _view = view; }
    function onNextPage() { return _view.move(1); }
    function onPreviousPage() { return _view.move(0); }
    function onSelect() { return false; }
    function onKey(evt) { return evt.getKey() == WatchUi.KEY_ENTER && _view.start(); }
    function onTap(evt) {
        var xy = evt.getCoordinates();
        return _view.tap(xy[0], xy[1]);
    }
    function onBack() { return _view.back(); }
}
}
