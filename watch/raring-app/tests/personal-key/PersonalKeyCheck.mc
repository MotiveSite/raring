import Toybox.Application;
import Toybox.Communications;
import Toybox.Lang;
import Toybox.PersistedContent;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;

(:glance :background)
class PersonalKeyCheck extends Application.AppBase {
    private var _scenarios;
    private var _context;

    function initialize() { AppBase.initialize(); }

    function getInitialView() {
        _context = :foreground;
        _scenarios = new KeyScenarios(new KeyCheckPort());
        return [new KeyCheckView(_scenarios)];
    }

    function onSettingsChanged() {
        if (_scenarios != null) { _scenarios.consume(); }
    }

    (:glance :keyCheckGlance)
    function getGlanceView() {
        _context = :glance;
        return [new KeyCheckGlance()];
    }

    function getServiceDelegate() {
        _context = :service;
        Connect.transport = new KeyCheckNoNetwork();
        if ("passive-lifecycle".equals(PersonalKeyInput.phase)) { System.println("KEYCHECK service-start"); }
        return [new RaringService()];
    }

    function onStop(state as Dictionary or Null) as Void {
        if (_context == :foreground) { System.println("KEYCHECK stopped"); }
        if (!"passive-lifecycle".equals(PersonalKeyInput.phase)) { return; }
        if (_context == :glance) {
            System.println("KEYCHECK glance-stop");
            System.println("KEYCHECK done");
            System.println("KEYCHECK stopped");
        }
        if (_context == :service) { System.println("KEYCHECK service-stop"); }
    }
}

(:glance :keyCheckGlance)
class KeyCheckGlance extends WatchUi.GlanceView {
    private var _shown = false;

    function initialize() { GlanceView.initialize(); }

    function onUpdate(dc) {
        if (!_shown) {
            _shown = true;
            System.println("KEYCHECK glance-start");
        }
    }
}

(:background)
class KeyCheckNoNetwork {
    function invoke(url, params, options, callback) { KeyCheckAssert.that(false, "no service request"); }
}

class KeyCheckView extends WatchUi.View {
    private var _scenarios;
    private var _timer;

    function initialize(scenarios) {
        View.initialize();
        _scenarios = scenarios;
    }

    function onShow() {
        _timer = new Timer.Timer();
        _timer.start(method(:run), 1, false);
    }

    function run() as Void { _scenarios.run(); }
}

(:glance :background)
module KeyCheckAssert {
    function that(condition, label) {
        if (!condition) {
            System.println("Key assertion: " + label);
            System.println("KEYCHECK fail");
            throw new Lang.Exception();
        }
    }
}

class KeyCheckPort extends PersonalAppHost.KeyStorage {
    var phoneRequests = 0;
    var fault = null;
    var onClear = null;
    private var _hideCommit = false;

    function initialize() { PersonalAppHost.KeyStorage.initialize(); }

    function requestPhone() { phoneRequests++; }

    function clearSubmission() {
        var cleared = PersonalAppHost.KeyStorage.clearSubmission();
        if (fault == :clearWrite) { throw new Lang.Exception(); }
        if (fault == :secondSave) {
            Application.Properties.setValue(PROPERTY, PersonalKeyInput.additionalKey);
            Application.getApp().onSettingsChanged();
        }
        if (onClear != null) { onClear.invoke(); }
        return cleared;
    }

    function writeAccepted(record) {
        if (fault == :commitWrite) { return false; }
        var written = PersonalAppHost.KeyStorage.writeAccepted(record);
        if (fault == :commitReadback) { _hideCommit = true; }
        return written;
    }

    function readAccepted() {
        if (_hideCommit) { throw new Lang.Exception(); }
        return PersonalAppHost.KeyStorage.readAccepted();
    }

    function storedAccepted() { return PersonalAppHost.KeyStorage.readAccepted(); }
}

class KeyCheckTransport {
    const PATH = "/personalapitoken-service/personal-api/personal-api-key/token";
    private var _port;
    private var _finished;
    private var _callback;
    var manual = false;
    // The key a manually delayed request must carry; the candidate unless a case says otherwise.
    var key = null;
    var posts = 0;

    function initialize(port, finished) {
        _port = port;
        _finished = finished;
    }

    function invoke(url, params, options, callback) {
        KeyCheckAssert.that(("https://personal.connectapi.garmin.com" + PATH).equals(url), "token URL");
        KeyCheckAssert.that(params == null && options[:method] == Communications.HTTP_REQUEST_METHOD_POST &&
            options[:responseType] == Communications.HTTP_RESPONSE_CONTENT_TYPE_TEXT_PLAIN, "bodyless text POST");
        KeyCheckAssert.that("".equals(_port.readSubmission()), "empty setting before transport");
        KeyCheckAssert.that(_callback == null && Store.get("gh") != null && Store.get("gr") == Connect.clock,
            "one admitted job with a request timestamp");
        posts++;
        System.println("KEYCHECK post");
        _callback = callback;
        if (manual) {
            var expected = key == null ? PersonalKeyInput.candidate : key;
            KeyCheckAssert.that(("ApiKey " + expected).equals(options[:headers]["Authorization"]),
                "manually delayed request preserves the exact key");
        } else {
            Communications.makeWebRequest(PersonalKeyInput.baseUrl + PATH, null, options, method(:onReply));
        }
    }

    function onReply(code as Number, body as Null or ByteArray or Dictionary or String or PersistedContent.Iterator) as Void {
        var callback = takeCallback();
        _finished.invoke(callback, code, body);
    }

    function takeCallback() {
        var callback = _callback;
        _callback = null;
        KeyCheckAssert.that(callback != null, "pending validation callback");
        return callback;
    }
}
