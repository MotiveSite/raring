import Toybox.Lang;
import Toybox.System;

const PREFIX_LENGTH = 8;
// Synthetic cap: a value of this length or longer is rejected, so input a
// settings field might have truncated to the cap is never accepted.
const LENGTH_CAP = 265;

// One cold delivery of the numbered save: the setting is classified once,
// a matching attempt is marked consumed and the setting cleared before the
// local counter, which stands in for validation, is called.
class Transfer {
    private var _store;
    private var _live as Boolean;
    private var _calls as Number = 0;

    // A live transfer reports each step and honours the build's stop point.
    function initialize(store, live as Boolean) {
        _store = store;
        _live = live;
    }

    function calls() as Number {
        return _calls;
    }

    private function note(text as String) as Void {
        if (_live) {
            Probe.note(text);
        }
    }

    private function seedKind(value as String) as String {
        if (value.length() == 0) {
            return "none";
        } else if (value.equals(Config.NUMBER_NEW + Config.SUFFIX)) {
            return "current";
        } else if (value.equals(Config.NUMBER_OLD + Config.SUFFIX)) {
            return "stale";
        }
        return "other";
    }

    static function isPrefix(value as String) as Boolean {
        if (value.length() < PREFIX_LENGTH) {
            return false;
        }
        var chars = value.substring(0, PREFIX_LENGTH).toCharArray();
        for (var i = 0; i < chars.size(); i++) {
            var code = chars[i].toNumber();
            if (code < 0x30 || code > 0x39) {
                return false;
            }
        }
        return true;
    }

    static function isVisibleAscii(text as String) as Boolean {
        var chars = text.toCharArray();
        for (var i = 0; i < chars.size(); i++) {
            var code = chars[i].toNumber();
            if (code < 0x21 || code > 0x7E) {
                return false;
            }
        }
        return true;
    }

    // Stops the flow once, after the step just completed, so the runner can
    // kill the simulator at exactly this point. The fault build instead
    // exits early so the runner's missing-marker check can be exercised.
    private function stop(point as String) as Boolean {
        if (!_live || !Config.STOP.equals(point)) {
            return false;
        }
        if (Config.FAULT.equals("exit-before-stop")) {
            System.exit();
        } else {
            Probe.note("stop " + point);
        }
        return true;
    }

    private function discard(outcome as String) as String {
        _store.setProperty("");
        note("cleared empty=" + Probe.flag(_store.getProperty().length() == 0));
        return outcome;
    }

    function deliver() as String {
        var value = _store.getProperty();
        note("pre nonempty=" + Probe.flag(value.length() > 0) + " seed=" + seedKind(value));
        if (value.length() == 0) {
            return "NONE";
        }
        if (!isPrefix(value)) {
            return discard("BAD_PREFIX");
        }
        var number = value.substring(0, PREFIX_LENGTH);
        if (!number.equals(_store.getRecord("attempt"))) {
            return discard("OTHER_NUMBER");
        }
        if (number.equals(_store.getRecord("consumed"))) {
            return discard("ALREADY_CONSUMED");
        }
        _store.setRecord("consumed", number);
        if (!number.equals(_store.getRecord("consumed"))) {
            return "CONSUME_FAILED";
        }
        note("consumed");
        if (stop("A")) {
            return "STOPPED";
        }
        _store.setProperty("");
        if (_store.getProperty().length() != 0) {
            return "CLEAR_FAILED";
        }
        note("cleared empty=1");
        if (stop("B")) {
            return "STOPPED";
        }
        var suffix = value.substring(PREFIX_LENGTH, value.length());
        if (value.length() >= LENGTH_CAP) {
            return "OVERSIZE";
        } else if (suffix.length() == 0) {
            return "EMPTY_SUFFIX";
        } else if (!isVisibleAscii(suffix)) {
            return "MALFORMED_SUFFIX";
        }
        var exact = suffix.equals(Config.SUFFIX);
        note("check exact=" + Probe.flag(exact) + " consumed=1 empty=1");
        if (!exact) {
            return "NOT_EXACT";
        }
        _calls++;
        note("counter-call");
        var record = Config.FAULT.equals("wrong-record") ? "unexpected" : "new";
        _store.setRecord("record", record);
        if (!record.equals(_store.getRecord("record"))) {
            return "RECORD_FAILED";
        }
        note("record written");
        if (stop("C")) {
            return "STOPPED";
        }
        return "VALID";
    }

    // The final state, as the next cold start would find it.
    function report() as Void {
        var attempt = _store.getRecord("attempt");
        var open = attempt.length() > 0 && !attempt.equals(_store.getRecord("consumed"));
        note("state attempt_open=" + Probe.flag(open)
            + " consumed_current=" + Probe.flag(attempt.length() > 0 && attempt.equals(_store.getRecord("consumed")))
            + " record=" + _store.getRecord("record")
            + " property_empty=" + Probe.flag(_store.getProperty().length() == 0)
            + " calls=" + _calls);
    }
}
