import Toybox.Application.Properties;
import Toybox.Communications;
import Toybox.Lang;
using Pages.ForegroundTimers as Timer;
import Toybox.WatchUi;

// Nested only to stay out of the global table the service loads, so left unindented.
module PersonalAppHost {
// Foreground persistence. Hosts supply the phone request; simulator drivers
// can substitute individual I/O calls without changing the flow or gate.
class KeyStorage {
    static const PROPERTY = "personalKeySubmission";
    static const ACCEPTED = "personalKey";

    function initialize() {}
    function readSubmission() { return Properties.getValue(PROPERTY); }
    function clearSubmission() { Properties.setValue(PROPERTY, ""); return true; }
    function readAccepted() { return Store.get(ACCEPTED); }
    function writeAccepted(record) { Store.put(ACCEPTED, record); return true; }

    function commitAccepted(record) {
        if (!writeAccepted(record)) { return false; }
        var readback = readAccepted();
        return readback != null && readback["version"] == 1 && readback["revision"] == record["revision"] &&
            record["key"].equals(readback["key"]);
    }
}

// Use only from the foreground. No candidate is shared with the glance or
// service, and candidate results say nothing about ongoing sync.
class KeyFlow {
    static const KEY_PAGE = "https://connect.garmin.com/app/settings/personalApiToken";
    static const URL = "https://personal.connectapi.garmin.com/personalapitoken-service/personal-api/personal-api-key/token";
    const FIELD_LIMIT = 265;
    const TOKEN_LIMIT = 8192;

    var state = :idle;
    var busyReason = null;
    var retryAt = null;
    var accepted = null;

    private var _port;
    private var _closed = false;
    private var _consuming = false;
    private var _entry = false;
    private var _job = null;
    private var _launchCheck = null;
    private var _opening = null;
    private var _timer = null;
    // Moves when the person cancels or starts over, so a save already being
    // read cannot validate afterwards.
    private var _generation = 0;

    function initialize(port) { _port = port; }

    function revision() {
        var record = _port.readAccepted();
        return record == null ? 0 : record["revision"];
    }

    // The last four characters of the key in use, the most of it ever shown.
    function keyEnd() {
        var record = _port.readAccepted();
        if (record == null) { return null; }
        var key = record["key"];
        var n = key.length();
        return key.substring(n > 4 ? n - 4 : 0, n);
    }

    private function setState(next) {
        state = next;
        WatchUi.requestUpdate();
    }

    function enter() {
        _entry = true;
        consume();
        _entry = false;
    }

    // Connect or Renew key: Garmin's key page on the phone; the key arrives as a save.
    function start() {
        _generation++;
        forgetCheck();
        busyReason = null;
        retryAt = null;
        try {
            setState(:phone);
            _port.requestPhone();
        } catch (e instanceof Lang.Exception) {
            setState(:unfinished);
        }
    }

    // Back. Only a check in flight is abandoned: an opening already deferred
    // behind a finished check still runs.
    function cancel() {
        _generation++;
        if (state == :checking) { forgetCheck(); }
        setState(:idle);
    }

    function exit() {
        _generation++;
        _closed = true;
        forgetCheck();
        if (_timer != null) { _timer.stop(); _timer = null; }
    }

    private function forgetCheck() {
        if (_job != null) { _job.key = null; }
        _opening = null;
        _launchCheck = null;
    }

    function consume() {
        if (_closed || _consuming) { return; }
        _consuming = true;
        try {
            readSave();
        } catch (e instanceof Lang.Exception) {
            setState(:unfinished);
        } finally {
            _consuming = false;
        }
    }

    private function readSave() {
        var field = _port.readSubmission();
        // A save made during a check waits in the setting until that check ends.
        if (field == null || "".equals(field) || state == :checking) { return; }
        var generation = _generation;
        if (!_port.clearSubmission() || !"".equals(_port.readSubmission())) {
            setState(:unfinished);
            return;
        }
        var record = _port.readAccepted();
        if (record != null && field.equals(record["key"])) { return; }
        if (_closed || generation != _generation || !(field instanceof String) || field.length() >= FIELD_LIMIT ||
                !validKey(field)) {
            setState(:unfinished);
            return;
        }
        validate(field, record == null ? 0 : record["revision"]);
    }

    private function validKey(key) {
        if (key == null || key.length() == 0) { return false; }
        var chars = key.toCharArray();
        for (var i = 0; i < chars.size(); i++) {
            var n = chars[i].toNumber();
            if (n < 33 || n > 126) { return false; }
        }
        return true;
    }

    private function validToken(body) {
        if (!(body instanceof String) || body.length() > TOKEN_LIMIT) { return false; }
        var chars = body.toCharArray();
        var dots = 0;
        var segment = 0;
        for (var i = 0; i < chars.size(); i++) {
            var n = chars[i].toNumber();
            if (n == 46) {
                dots++;
                if (segment == 0 || dots > 2) { return false; }
                segment = 0;
            } else {
                if (!((n >= 65 && n <= 90) || (n >= 97 && n <= 122) || (n >= 48 && n <= 57) ||
                    n == 45 || n == 95)) { return false; }
                segment++;
            }
        }
        return dots == 2 && segment > 0;
    }

    private function setBusy(reason, when) {
        busyReason = reason;
        retryAt = when;
        setState(:busy);
    }

    private function denied(now) {
        if (Connect.backedOff(now)) { setBusy(:throttle, Store.get("gb") + Connect.BACKOFF); return; }
        var held = Store.get("gh");
        var last = Store.get("gr");
        if (held instanceof Number) {
            var since = last instanceof Number && last > held ? last : held;
            if (now >= since && now - since <= Connect.HOLD) { setBusy(:held, since + Connect.HOLD + 1); return; }
        }
        setBusy(:gap, last + Connect.GAP);
    }

    private function validate(key, revision) {
        var now = Connect.stamp();
        if (!Connect.admit(now)) { denied(now); return; }
        if (_job != null) { _job.key = null; }
        var job = new KeyValidation(self, revision, key, now);
        _job = job;
        if (_entry) { _launchCheck = job; }
        setState(:checking);
        try {
            Connect.request(URL, null, {:method => Communications.HTTP_REQUEST_METHOD_POST,
                :headers => {"Authorization" => "ApiKey " + key},
                :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_TEXT_PLAIN}, job);
        } catch (e instanceof Lang.Exception) {
            job.onReply(Communications.UNKNOWN_ERROR, null);
        }
        job.requestAt = Store.get("gr");
        schedule();
    }

    private function owns(job, now) {
        return Store.get("gh") == job.admittedAt && now >= job.admittedAt && now < job.deadline();
    }

    function reply(job, code, body) {
        var now = Connect.stamp();
        if (code == 429) { Store.put("gb", now); }
        if (_job != job) { return; }
        if (job.requestAt == null) { job.requestAt = Store.get("gr"); }
        if (!owns(job, now)) { tick(); return; }
        var key = job.key;
        job.key = null;
        _job = null;
        var saved = false;
        try {
            if (!_closed && key != null) {
                // Another key accepted since admission makes this reply stale.
                if (job.revision != revision()) { setState(:unfinished); }
                else if (code == 429) { setBusy(:throttle, now + Connect.BACKOFF); }
                else if (code == 401) { setState(:rejected); }
                else if (code == 200 && validToken(body) && commit(job.revision, key)) {
                    saved = true;
                    setState(:saved);
                }
                else { setState(:unfinished); }
            }
        } catch (e instanceof Lang.Exception) {
            setState(:unfinished);
        } finally {
            // A stale callback must not free a slot now owned by a different job.
            if (owns(job, Connect.stamp())) { Connect.free(); }
        }
        if (saved && accepted != null) {
            _launchCheck = job;
            accepted.invoke();
        }
        tick();
        consume();
    }

    private function commit(revision, key) {
        return _port.commitAccepted({"version" => 1, "revision" => revision + 1, "key" => key});
    }

    // A launch check can displace a due opening chain. A later check can
    // claim the same one-shot continuation only after a verified save.
    function deferOpening(callback) {
        if (_closed || _launchCheck == null || _opening != null || Connect.waiting()) { return false; }
        _opening = callback;
        tick();
        return true;
    }

    function tick() as Void {
        var now = Connect.stamp();
        if (_job != null && !owns(_job, now)) {
            var expired = _job.key != null;
            _job.key = null;
            _job = null;
            if (!_closed && expired) { setState(:unfinished); }
            consume();
        }
        if (_opening != null) {
            var held = Store.get("gh");
            var launch = _launchCheck;
            if (Connect.backedOff(now) || Store.get("gr") != launch.requestAt ||
                (held != null && held != launch.admittedAt)) {
                _launchCheck = null;
                _opening = null;
            } else if (_job != launch && now >= launch.requestAt + Connect.GAP) {
                var callback = _opening;
                _launchCheck = null;
                _opening = null;
                callback.invoke();
            }
        }
        schedule();
    }

    private function schedule() {
        if (_closed || Connect.clock != null) { return; }
        if (_timer != null) { _timer.stop(); _timer = null; }
        var due = _job != null ? _job.deadline() :
            (_opening != null ? _launchCheck.requestAt + Connect.GAP : null);
        if (due != null) {
            var remaining = due - Connect.stamp();
            _timer = new Timer.Timer();
            _timer.start(method(:tick), remaining > 0 ? remaining * 1000 : 1, false);
        }
    }
}

class KeyValidation {
    var t0 = 0;
    var revision;
    var key;
    var admittedAt;
    var requestAt = null;
    private var _flow;

    function initialize(flow, base, candidate, stamp) {
        _flow = flow;
        revision = base;
        key = candidate;
        admittedAt = stamp;
    }

    function deadline() {
        var latest = requestAt != null && requestAt > admittedAt ? requestAt : admittedAt;
        return latest + Connect.HOLD + 1;
    }

    function onReply(code, body) {
        var flow = _flow;
        _flow = null;
        if (flow != null) { flow.reply(self, code, body); }
    }
}
}
