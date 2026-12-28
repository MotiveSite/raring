import Toybox.Application;
import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

(:background :glance)
class KeyWalkApp extends RaringApp {
    private var _walk;

    function getInitialView() {
        Store.keep = true;
        _walk = new KeyWalkCases();
        KeyWalk.current = _walk;
        _walk.enter();
        // The walk drives the background job with the same test clock as foreground admission.
        return Nav.first();
    }

    function onSettingsChanged() {
        if (_walk != null) { _walk.flow.consume(); }
    }

    function getServiceDelegate() {
        Connect.transport = new KeyCheckNoNetwork();
        return RaringApp.getServiceDelegate();
    }

    function onStop(state as Dictionary or Null) as Void {
        if (_walk != null) {
            _walk.stop();
            System.println("KEYCHECK done");
            System.println("KEYCHECK stopped");
        }
    }
}

module KeyWalk {
    const NOW = 1797408000;
    var current = null;

    function mark(label) { System.println("KEYWALK " + label); }
}

class KeyWalkPort extends KeyCheckPort {
    private var _notice;

    function initialize(notice) {
        KeyCheckPort.initialize();
        _notice = notice;
    }

    function requestPhone() {
        KeyCheckPort.requestPhone();
        _notice.invoke(PersonalAppHost.KeyFlow.KEY_PAGE);
    }
}

class KeyWalkActions {
    var historyBusy = false;

    function initialize() {}
    function connection() { return PersonalAppHost.connection(); }

    function lastReadAt() {
        var z = Store.get("gz");
        return z == null ? null : Clock.start(z[0], Clock.offset(Nav.now())) + z[1];
    }

    function readAgain() {
        historyBusy = true;
        if (!PersonalForegroundReads.history(Nav.now(), method(:readDone), null, false, true, true)) {
            historyBusy = false;
        }
    }

    // Not historyDone: the account screen asks the real actions for that, taking no arguments.
    function readDone(code, nights) as Void { historyBusy = false; }

    function historyStatus() { return [historyBusy ? "Reading your nights" : "Couldn't read your nights", "Your saved data is safe."]; }
}
