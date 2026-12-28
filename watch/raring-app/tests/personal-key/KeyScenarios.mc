import Toybox.Application;
import Toybox.Application.Properties;
import Toybox.Communications;
import Toybox.Lang;
import Toybox.System;

class KeyScenarios {
    const NOW = 1786309200;
    const OLD_REVISION = 17;
    private var _port;
    private var _flow;
    private var _transport;
    private var _opening = 0;
    private var _reply = 0;
    private var _base = 0;
    private var _phase;

    function initialize(port) {
        _port = port;
        _flow = new PersonalAppHost.KeyFlow(port);
        _transport = new KeyCheckTransport(port, method(:onReply));
        _phase = PersonalKeyInput.phase;
        Connect.transport = _transport;
        Connect.clock = NOW;
    }

    function consume() { _flow.consume(); }

    function expectState(state, label) { KeyCheckAssert.that(_flow.state == state, label); }

    // The revision a validated save replaces, read before the flow sees anything.
    function open() {
        var record = _port.storedAccepted();
        _base = record == null ? 0 : record["revision"];
        _flow.enter();
    }

    function set(text) { Properties.setValue(PersonalAppHost.KeyStorage.PROPERTY, text); }

    function save(text) {
        set(text);
        Application.getApp().onSettingsChanged();
    }

    function oldRecord(revision) {
        return {"version" => 1, "revision" => revision, "key" => PersonalKeyInput.oldKey};
    }

    function seedOld() {
        Store.put(PersonalAppHost.KeyStorage.ACCEPTED, oldRecord(OLD_REVISION));
        expectAccepted(PersonalKeyInput.oldKey, OLD_REVISION);
    }

    function expectAccepted(key, revision) {
        var record = _port.storedAccepted();
        KeyCheckAssert.that(record != null, "accepted record present");
        KeyCheckAssert.that(record.size() == 3 && record["version"] == 1, "accepted record shape");
        KeyCheckAssert.that(record["revision"] == revision, "accepted record revision " + record["revision"] + " expected " + revision);
        KeyCheckAssert.that(key.equals(record["key"]), "accepted record key");
    }

    function expectEnd(key) {
        var n = key.length();
        KeyCheckAssert.that(key.substring(n - 4, n).equals(_flow.keyEnd()), "last four characters name the key in use");
    }

    function expectEmpty() { KeyCheckAssert.that("".equals(_port.readSubmission()), "empty SDK setting"); }

    function noPost() { KeyCheckAssert.that(_transport.posts == 0, "no logical POST"); }

    function advance(seconds) {
        Connect.clock = NOW + seconds;
        _flow.tick();
    }

    function openingRead() {
        KeyCheckAssert.that(Connect.admit(Connect.stamp()), "opening continuation is eligible");
        _opening++;
        Connect.free();
    }

    function checkpoint() { System.println("KEYCHECK checkpoint"); }

    function finish() {
        _flow.exit();
        System.println("KEYCHECK done");
        System.exit();
    }

    function run() {
        System.println("KEYCHECK ready");
        if (_phase.equals("seed-closed-save")) {
            seedOld();
            set(PersonalKeyInput.candidate);
            finish();
        } else if (_phase.equals("closed-save") || _phase.equals("closed-cancel-opening") ||
                _phase.equals("resume-after-lifecycle")) {
            assertColdSave();
            open();
            expectState(:checking, "first launch admission for the save");
            KeyCheckAssert.that(_port.phoneRequests == 0 && _flow.deferOpening(method(:openingRead)), "defer due opening work");
            if (_phase.equals("closed-cancel-opening")) { _flow.cancel(); }
        } else if (_phase.equals("replay-same")) {
            expectAccepted(PersonalKeyInput.candidate, OLD_REVISION + 1);
            KeyCheckAssert.that(PersonalKeyInput.candidate.equals(_port.readSubmission()), "restored copy of the saved key");
            open();
            expectEmpty();
            noPost();
            expectState(:idle, "a save of the key in use changes nothing");
            expectAccepted(PersonalKeyInput.candidate, OLD_REVISION + 1);
            finish();
        } else if (_phase.equals("same-key-open")) {
            sameKeyOpen();
        } else if (_phase.equals("invalid-values")) {
            invalidValues();
        } else if (_phase.equals("interrupt-before-consume")) {
            assertColdSave();
            checkpoint();
        } else if (_phase.equals("interrupt-after-clear")) {
            assertColdSave();
            _transport.manual = true;
            open();
            expectState(:checking, "cold save sent after verified clear");
            expectEmpty();
            expectAccepted(PersonalKeyInput.oldKey, OLD_REVISION);
            checkpoint();
        } else if (_phase.equals("interrupt-before-response") || _phase.equals("interrupt-after-commit") ||
                _phase.equals("interrupt-unconfirmed-commit")) {
            assertColdSave();
            if (_phase.equals("interrupt-unconfirmed-commit")) { _port.fault = :commitReadback; }
            open();
            expectState(:checking, "cold save checking at checkpoint");
        } else if (_phase.equals("recover-recheck")) {
            // After an abrupt stop the cleared setting may not have reached the file:
            // the same save is then checked again, once the killed job's lease is over.
            assertColdSave();
            Connect.clock = NOW + Connect.HOLD + 1;
            open();
            expectState(:checking, "the cut-off save is checked again");
        } else if (_phase.equals("recover-committed")) {
            recover();
        } else if (_phase.equals("clear-write-fails") || _phase.equals("second-save-during-clear")) {
            failedClear();
        } else if (_phase.equals("cancel-during-clear")) {
            seedOld();
            open();
            _port.onClear = new Lang.Method(_flow, :cancel);
            save(PersonalKeyInput.candidate);
            expectEmpty();
            noPost();
            expectAccepted(PersonalKeyInput.oldKey, OLD_REVISION);
            finish();
        } else if (_phase.equals("save-during-check")) {
            saveDuringCheck();
        } else if (_phase.equals("save-during-timeout") || _phase.equals("cancel-during-timeout")) {
            saveDuringTimeout();
        } else if (_phase.equals("cancelled-reply") || _phase.equals("restarted-reply") ||
                _phase.equals("revision-before-reply") || _phase.equals("late-after-timeout") ||
                _phase.equals("late-after-new-job")) {
            staleReply();
        } else if (_phase.equals("busy-held") || _phase.equals("busy-gap")) {
            busy();
        } else if (_phase.equals("response-results")) {
            seedOld();
            responseCase();
        } else if (_phase.equals("boundary-save") || _phase.equals("open-save") ||
                _phase.equals("commit-write-fails")) {
            if (_phase.equals("commit-write-fails")) {
                seedOld();
                _port.fault = :commitWrite;
            }
            open();
            save(_phase.equals("boundary-save") ? PersonalKeyInput.boundaryKey : PersonalKeyInput.candidate);
            expectState(:checking, "foreground save starts checking");
        } else {
            KeyCheckAssert.that(false, "known validation phase");
        }
    }

    // The key in use, saved again with the app open or after Renew key, makes no request.
    function sameKeyOpen() {
        seedOld();
        open();
        save(PersonalKeyInput.oldKey);
        expectState(:idle, "a save of the key in use changes nothing");
        expectEmpty();
        _flow.start();
        expectState(:phone, "renew key asks for the phone");
        KeyCheckAssert.that(_port.phoneRequests == 1 && Store.get("gh") == null, "one phone intent and no gate reservation");
        save(PersonalKeyInput.oldKey);
        expectState(:phone, "a save of the key in use leaves the screen as it was");
        expectEmpty();
        noPost();
        expectAccepted(PersonalKeyInput.oldKey, OLD_REVISION);
        expectEnd(PersonalKeyInput.oldKey);
        finish();
    }

    function invalidValues() {
        seedOld();
        open();
        var values = [" " + PersonalKeyInput.candidate, PersonalKeyInput.candidate + "\r\nZ",
            PersonalKeyInput.boundaryKey + "0", PersonalKeyInput.boundaryKey + "00"];
        for (var i = 0; i < values.size(); i++) {
            save(values[i]);
            expectState(:unfinished, "invalid or at/above maxLength does not validate");
            expectEmpty();
        }
        noPost();
        expectAccepted(PersonalKeyInput.oldKey, OLD_REVISION);
        finish();
    }

    function assertColdSave() {
        expectAccepted(PersonalKeyInput.oldKey, OLD_REVISION);
        KeyCheckAssert.that(PersonalKeyInput.candidate.equals(_port.readSubmission()), "cold save intact");
    }

    // The committed key is still in the setting after the kill; as the key in use it changes nothing.
    function recover() {
        expectAccepted(PersonalKeyInput.candidate, OLD_REVISION + 1);
        open();
        expectEmpty();
        noPost();
        expectState(:idle, "a save of the key in use changes nothing");
        expectAccepted(PersonalKeyInput.candidate, OLD_REVISION + 1);
        expectEnd(PersonalKeyInput.candidate);
        finish();
    }

    function failedClear() {
        seedOld();
        open();
        var second = _phase.equals("second-save-during-clear");
        _port.fault = second ? :secondSave : :clearWrite;
        save(PersonalKeyInput.candidate);
        expectState(:unfinished, "an unconfirmed clear does not validate");
        noPost();
        expectAccepted(PersonalKeyInput.oldKey, OLD_REVISION);
        _port.fault = null;
        // Callbacks never nest on the watch: the save that arrived during the clear
        // gets its own settings event after this one returns.
        consume();
        if (second) {
            // The newer save is a candidate of its own.
            expectState(:checking, "the newer save is checked");
            return;
        }
        expectEmpty();
        noPost();
        finish();
    }

    // A second save while a launch check runs waits in the setting, then meets the
    // request gap. Back on that result still lets the verified save's opening run.
    function saveDuringCheck() {
        seedOld();
        _transport.manual = true;
        set(PersonalKeyInput.candidate);
        open();
        expectState(:checking, "request awaiting response");
        KeyCheckAssert.that(_flow.deferOpening(method(:openingRead)), "defer due opening work");
        save(PersonalKeyInput.additionalKey);
        expectState(:checking, "a save during a check does not interrupt it");
        KeyCheckAssert.that(PersonalKeyInput.additionalKey.equals(_port.readSubmission()), "a save during a check waits");
        _transport.takeCallback().invoke(200, PersonalKeyInput.token);
        expectAccepted(PersonalKeyInput.candidate, OLD_REVISION + 1);
        expectState(:busy, "the waiting save meets the request gap");
        KeyCheckAssert.that(_flow.busyReason == :gap && _transport.posts == 1, "the waiting save makes no request in the gap");
        expectEmpty();
        _flow.cancel();
        advance(Connect.GAP);
        KeyCheckAssert.that(_opening == 1, "back on a later result keeps the saved key's opening");
        finish();
    }

    // A save waiting behind a check is checked as soon as that check's lease ends,
    // whether the check timed out or was abandoned with Back and never answered.
    function saveDuringTimeout() {
        var cancelled = _phase.equals("cancel-during-timeout");
        seedOld();
        _transport.manual = true;
        open();
        save(PersonalKeyInput.candidate);
        var late = _transport.takeCallback();
        save(PersonalKeyInput.additionalKey);
        if (cancelled) {
            _flow.cancel();
            expectState(:idle, "back abandons the check");
            KeyCheckAssert.that(PersonalKeyInput.additionalKey.equals(_port.readSubmission()), "the save still waits");
        }
        _transport.key = PersonalKeyInput.additionalKey;
        advance(Connect.HOLD + 1);
        expectState(:checking, "the waiting save is checked after the lease");
        KeyCheckAssert.that(_transport.posts == 2, "the waiting save makes one request");
        expectEmpty();
        late.invoke(200, PersonalKeyInput.token);
        expectState(:checking, "the earlier reply changes nothing");
        _transport.takeCallback().invoke(200, PersonalKeyInput.token);
        expectState(:saved, "the waiting save is saved");
        expectAccepted(PersonalKeyInput.additionalKey, OLD_REVISION + 1);
        expectEnd(PersonalKeyInput.additionalKey);
        finish();
    }

    function staleReply() {
        seedOld();
        _transport.manual = true;
        open();
        save(PersonalKeyInput.candidate);
        expectState(:checking, "request awaiting response");
        var callback = _transport.takeCallback();
        var revision = OLD_REVISION;
        var newerJob = _phase.equals("late-after-new-job");
        var late = newerJob || _phase.equals("late-after-timeout");
        if (late) {
            advance(Connect.GAP);
            expectState(:checking, "in-flight job still checking after request gap");
            KeyCheckAssert.that(!Connect.admit(Connect.stamp()), "pending job holds the slot beyond the request gap");
            advance(Connect.HOLD + 1);
            expectState(:unfinished, "timeout displayed before late reply");
            if (newerJob) { KeyCheckAssert.that(Connect.admit(Connect.stamp()), "new job acquires expired slot"); }
        } else if (_phase.equals("cancelled-reply")) {
            _flow.cancel();
        } else if (_phase.equals("restarted-reply")) {
            _flow.start();
        } else {
            revision++;
            Store.put(PersonalAppHost.KeyStorage.ACCEPTED, oldRecord(revision));
        }
        var now = Connect.stamp();
        callback.invoke(newerJob ? 429 : 200, newerJob ? null : PersonalKeyInput.token);
        KeyCheckAssert.that(_flow.state != :saved && _transport.posts == 1, "stale reply cannot save or post again");
        if (late) { expectState(:unfinished, "late response cannot replace timeout outcome"); }
        if (newerJob) {
            KeyCheckAssert.that(Store.get("gh") == now, "late throttle cannot free newer job");
            KeyCheckAssert.that(Store.get("gb") == now && !Connect.admit(now + Connect.BACKOFF - 1) &&
                Connect.admit(now + Connect.BACKOFF), "late token 429 shares gate backoff");
        }
        expectAccepted(PersonalKeyInput.oldKey, revision);
        expectEmpty();
        finish();
    }

    function busy() {
        open();
        if (_phase.equals("busy-held")) {
            KeyCheckAssert.that(Connect.admit(NOW), "competing job acquires gate");
        } else {
            Store.put("gr", NOW);
        }
        save(PersonalKeyInput.candidate);
        expectState(:busy, "held slot or request gap denies validation");
        var held = _phase.equals("busy-held");
        KeyCheckAssert.that(_flow.busyReason == (held ? :held : :gap) &&
            _flow.retryAt == NOW + (held ? Connect.HOLD + 1 : Connect.GAP), "busy reason and next eligible time");
        KeyCheckAssert.that(!_flow.deferOpening(method(:openingRead)), "denied validation does not defer opening");
        expectEmpty();
        noPost();
        finish();
    }

    function responseCase() {
        _transport.manual = _reply == 4 || _reply == 5;
        Connect.clock = NOW + _reply * Connect.GAP;
        if (_reply == 0) { open(); }
        save(PersonalKeyInput.candidate);
        expectState(:checking, "response case started");
        if (_transport.manual) {
            // Exercise classification without asking the SDK proxy to follow a redirect.
            onReply(_transport.takeCallback(), _reply == 4 ? 302 : Communications.UNKNOWN_ERROR, null);
        }
    }

    function onReply(callback, code, body) {
        if (_phase.equals("interrupt-before-response")) {
            KeyCheckAssert.that(code == 200 && PersonalKeyInput.token.equals(body), "invented success reached transport adapter");
            expectState(:checking, "reply reached adapter but has not reached flow");
            expectAccepted(PersonalKeyInput.oldKey, OLD_REVISION);
            checkpoint();
            return;
        }
        callback.invoke(code, body);
        expectEmpty();
        if (_phase.equals("response-results")) {
            checkResponse();
            return;
        }
        KeyCheckAssert.that(Store.get("gh") == null, "finished validation released its slot");
        if (_phase.equals("closed-cancel-opening")) {
            advance(Connect.GAP);
            KeyCheckAssert.that(_opening == 0 && _flow.state != :saved, "cancelled launch neither saves nor resumes opening");
            expectAccepted(PersonalKeyInput.oldKey, OLD_REVISION);
        } else if (_phase.equals("commit-write-fails")) {
            expectState(:unfinished, "failed commit cannot look saved");
            expectAccepted(PersonalKeyInput.oldKey, OLD_REVISION);
        } else if (_phase.equals("interrupt-unconfirmed-commit")) {
            expectState(:unfinished, "unconfirmed commit cannot look saved");
            expectAccepted(PersonalKeyInput.candidate, OLD_REVISION + 1);
            checkpoint();
            return;
        } else {
            expectState(:saved, "validated commit is saved");
            var key = _phase.equals("boundary-save") ? PersonalKeyInput.boundaryKey :
                _phase.equals("second-save-during-clear") ? PersonalKeyInput.additionalKey : PersonalKeyInput.candidate;
            expectAccepted(key, _base + 1);
            expectEnd(key);
            if (_phase.equals("interrupt-after-commit")) { checkpoint(); return; }
            callback.invoke(401, null);
            expectState(:saved, "duplicate callback cannot replace saved outcome");
            expectAccepted(key, _base + 1);
            if (_phase.equals("closed-save")) {
                advance(Connect.GAP - 1);
                KeyCheckAssert.that(_opening == 0, "opening does not resume within request gap");
                advance(Connect.GAP);
                advance(Connect.GAP + 1);
                KeyCheckAssert.that(_opening == 1, "one due same-launch opening continuation");
            }
        }
        finish();
    }

    function checkResponse() {
        expectState(_reply == 2 ? :rejected : (_reply == 6 ? :busy : :unfinished), "classified synthetic response");
        expectAccepted(PersonalKeyInput.oldKey, OLD_REVISION);
        KeyCheckAssert.that(Store.get("gh") == null, "response releases its slot");
        if (_reply == 6) {
            var stamp = NOW + _reply * Connect.GAP;
            KeyCheckAssert.that(_flow.busyReason == :throttle && _flow.retryAt == stamp + Connect.BACKOFF &&
                Store.get("gb") == stamp && !Connect.admit(stamp + Connect.BACKOFF - 1), "token 429 shares gate backoff");
            save(PersonalKeyInput.additionalKey);
            expectState(:busy, "next validation is denied during backoff");
            KeyCheckAssert.that(_transport.posts == 7 && Connect.admit(stamp + Connect.BACKOFF), "no POST in backoff; expiry reopens gate");
            Connect.free();
            expectEmpty();
            finish();
        } else {
            _reply++;
            responseCase();
        }
    }
}
