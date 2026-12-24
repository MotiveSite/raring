import Toybox.Communications;
import Toybox.Lang;
import Toybox.Timer;

module WeightReads {
    const PATH = "/weight-service/weight/range/";
    var sent = null;
    var hold = null;
    var _morningTimer = null;

    // A request without a callback can hold the slot for this whole window.
    // Don't start one when the morning read will need that slot.
    function morningAt(now) {
        if (PersonalReads.due(now, true)) { return now; }
        var hi = now + Connect.HOLD + 1;
        if (!PersonalReads.due(hi, true)) { return null; }
        var lo = now;
        while (hi - lo > 1) {
            var mid = lo + (hi - lo) / 2;
            if (PersonalReads.due(mid, true)) { hi = mid; }
            else { lo = mid; }
        }
        return hi;
    }

    function priority(now) {
        if (Nav.boot != null || Menu.syncing || PersonalForegroundReads.historyDue(now)) { return true; }
        var at = morningAt(now);
        if (at == null) { return false; }
        wakeMorning(now, at);
        return true;
    }

    // The ordinary gate remains the only admission check. This is its next
    // possible opening, to avoid polling or clearing a live request's lease.
    function gateAt(now) {
        var at = now;
        var last = Store.get("gr");
        var held = Store.get("gh");
        var backedOff = Store.get("gb");
        if (last instanceof Number && last <= now && last + Connect.GAP > at) { at = last + Connect.GAP; }
        if (held instanceof Number) {
            var since = last instanceof Number && last > held ? last : held;
            if (since <= now && since + Connect.HOLD + 1 > at) { at = since + Connect.HOLD + 1; }
        }
        if (backedOff instanceof Number && backedOff <= now && backedOff + Connect.BACKOFF > at) { at = backedOff + Connect.BACKOFF; }
        return at;
    }

    function blocksSync(now) {
        if (sent == null || sent != Store.get("gr")) { return false; }
        var held = Store.get("gh");
        return (held == null || held == hold) && gateAt(now) > now;
    }

    function wakeMorning(now, at) {
        if (Connect.clock != null) { return; }
        var gate = gateAt(now);
        if (gate > at) { at = gate; }
        if (_morningTimer == null) { _morningTimer = new Timer.Timer(); }
        _morningTimer.start(new Lang.Method(WeightReads, :resumeMorning), at > now ? (at - now) * 1000 : 50, false);
    }

    function resumeMorning() as Void {
        var now = Connect.stamp();
        if (Menu.syncing || Nav.boot != null || PersonalForegroundReads.historyDue(now)) { return; }
        var at = morningAt(now);
        if (at == null) { return; }
        if (at > now || gateAt(now) > now) { wakeMorning(now, at); }
        else { PersonalForegroundReads.opening(now, new Lang.Method(PersonalAppHost, :openingDone)); }
    }

    function finished() {
        Menu.resumeQueued();
        resumeMorning();
    }

    // Only an explicit Weight action can admit a read. Even an idle gate
    // cannot make an unsolicited read safe: its last request starts GAP.
    function start(now, range, done) {
        if (DEMO != null || priority(now)) { return false; }
        var record = PersonalReads.ready(now, false);
        if (record == null) { return false; }
        if (range[1] == PersonalReads.today(now)) { WeightHistory.failed(record["revision"]); }
        var job = new PersonalWeight(now, record, range, done);
        PersonalForegroundReads.watchExpiry(job);
        job.start(record["key"]);
        return true;
    }

    // Include the day just outside the longest reminder's 14-day window.
    function tail(today) { return [today - WeightHistory.CHUNK, today]; }
}

class PersonalWeight extends PersonalReadJob {
    private var _today;
    private var _range;
    private var _rows;
    private var _width;
    private var _lastDay;
    private var _queries = 0;

    function initialize(now, record, range, done) {
        PersonalReadJob.initialize(now, record, done, true);
        _today = PersonalReads.today(now);
        _range = range;
        _rows = [];
        _width = range[1] - range[0] + 1;
    }

    function allowed() {
        var now = Connect.stamp();
        if (WeightReads.priority(now)) { return false; }
        WeightReads.sent = now;
        WeightReads.hold = _hold;
        return true;
    }

    function next() {
        var first = _range[0] + _rows.size();
        _lastDay = first + _width - 1;
        if (_lastDay > _range[1]) { _lastDay = _range[1]; }
        _queries++;
        get(:weight, WeightReads.PATH + Clock.iso(first) + "/" + Clock.iso(_lastDay) + "?includeAll=false");
    }

    function received(kind, code, body) {
        var first = _range[0] + _rows.size();
        if (code == Communications.NETWORK_RESPONSE_TOO_LARGE || code == Communications.NETWORK_RESPONSE_OUT_OF_MEMORY) {
            var size = _lastDay - first + 1;
            if (size > 1 && _queries < 6) { _width = size / 2; next(); return; }
        }
        if (code != 200) { ended(code); return; }
        var rows = WeightHistory.decode(body, first, _lastDay);
        if (rows == null) { ended(PersonalReads.INVALID); return; }
        for (var i = 0; i < rows.size(); i++) { _rows.add(rows[i]); }
        if (_lastDay < _range[1]) {
            if (_queries < 6) { next(); }
            else { ended(Communications.NETWORK_RESPONSE_TOO_LARGE); }
            return;
        }

        var now = Connect.stamp();
        var saved = WeightHistory.save(_revision, _today, _range[0], _rows, now);
        if (_range[1] == _today) { WeightNudges.observe(saved, now); }
        ended(200);
    }

    function ended(code) {
        PersonalForegroundReads.unwatchExpiry(self);
        var done = finish();
        if (done != null) { done.invoke(code); WeightReads.finished(); }
    }

    function abandoned(done) {
        PersonalForegroundReads.unwatchExpiry(self);
        done.invoke(null);
        WeightReads.finished();
    }
}
