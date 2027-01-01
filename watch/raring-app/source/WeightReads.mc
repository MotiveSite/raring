import Toybox.Communications;
import Toybox.Lang;
import Toybox.WatchUi;
using Pages.ForegroundTimers as Timer;

module Weight {
    const PATH = "/weight-service/weight/range/";
    var sent = null;
    var hold = null;
    var job = null;
    // A view that found a read already out, told when it ends.
    var follow = null;
    var retry = null;
    // Between automatic asks while today's reading is missing or after a failure.
    const AGAIN = 60 * 60;

    // A request without a callback can hold the slot for this whole window.
    // Don't start one when the morning read will need that slot.
    function morningAt(now) {
        if (PersonalForegroundReads.due(now, true)) { return now; }
        var hi = now + Connect.HOLD + 1;
        if (!PersonalForegroundReads.due(hi, true)) { return null; }
        var lo = now;
        while (hi - lo > 1) {
            var mid = lo + (hi - lo) / 2;
            if (PersonalForegroundReads.due(mid, true)) { hi = mid; }
            else { lo = mid; }
        }
        return hi;
    }

    function priority(now) {
        if (Nav.boot != null || Menu.syncing || PersonalForegroundReads.historyDue(now)) { return true; }
        var at = morningAt(now);
        if (at == null) { return false; }
        PersonalForegroundReads.reserveMorning(now, at);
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

    function reading() { return job != null && job.current(); }

    function lately(at, now) { return at instanceof Number && at <= now && now - at < AGAIN; }

    // The dates an automatic read would ask for now, or null: the recent ones first, then the newest
    // unread ones of the window.
    function wanted(now) {
        var revision = Weight.revision();
        if (revision == null || PersonalReads.stopped() || Connect.backedOff(now)) { return null; }
        var saved = Weight.load(revision);
        var today = PersonalReads.today(now);
        var tried = saved["tried"];
        var asked = lately(tried, now) && PersonalReads.today(tried) == today;
        var held = Weight.row(saved, today);
        // Today's reading is checked again as a finished night is: Garmin may have a later one.
        var current = Weight.fresh(saved, now) && held != null && held.size() > 0 && now - saved["checked"] < PersonalReads.RECHECK_GAP;
        if (!current && !asked) { return Weight.tail(today); }
        if ((asked && saved["failed"] == true) || lately(saved["back"], now)) { return null; }
        return Weight.next(saved, today, Weight.DAYS - 10);
    }

    // Called when the app opens and as a page that shows weight is drawn.
    function visit(now) {
        if (DEMO != null) { return; }
        Weight.collect();
        if (reading()) { return; }
        var range = wanted(now);
        if (range != null && !admit(now, range, new Lang.Method(Weight, :arrived), true)) {
            PersonalForegroundReads.wakeWeight(now);
        }
    }

    // A held gate brings no redraw of its own when it opens.
    function later(now) {
        var at = gateAt(now);
        if (at <= now || Connect.backedOff(now)) { return; }
        if (retry == null) { retry = new Timer.Timer(); }
        retry.start(new Lang.Method(Weight, :redraw), (at - now) * 1000, false);
    }

    function redraw() as Void { WatchUi.requestUpdate(); }

    function arrived(code) as Void { WatchUi.requestUpdate(); }

    function tell(code) {
        var told = follow;
        follow = null;
        if (told != null) { told.invoke(code); }
    }

    // Each read starts the gate's GAP, so essential work is checked first.
    function start(now, range, done) { return admit(now, range, done, false); }

    // The wearer's own read of the recent dates counts as failed until it is saved. A visit's
    // leaves the cache as it stands until it knows better.
    function admit(now, range, done, visiting) {
        if (DEMO != null || priority(now)) { return false; }
        var record = PersonalReads.ready(now);
        if (record == null) { return false; }
        if (range[1] == PersonalReads.today(now)) {
            Weight.asked(record["revision"], now);
            if (!visiting) { Weight.failed(record["revision"]); }
        }
        var next = new Weight.ReadJob(now, record, range, done, visiting);
        PersonalForegroundReads.watchExpiry(next);
        job = next;
        next.start(record["key"]);
        return true;
    }

    // Include the day just outside the longest reminder's 14-day window.
    function tail(today) { return [today - Weight.CHUNK, today]; }

    class ReadJob extends PersonalReadJob {
        private var _today;
        private var _range;
        private var _rows;
        private var _width;
        private var _lastDay;
        private var _queries = 0;
        private var _visiting;
        private var _yielded = false;

        function initialize(now, record, range, done, visiting) {
            PersonalReadJob.initialize(now, record, done, true);
            _today = PersonalReads.today(now);
            _range = range;
            _rows = [];
            _width = range[1] - range[0] + 1;
            _visiting = visiting;
        }

        function allowed() {
            var now = Connect.stamp();
            if (Weight.priority(now)) {
                _yielded = true;
                return false;
            }
            Weight.sent = now;
            Weight.hold = _hold;
            return true;
        }

        function next() {
            var first = _range[0] + _rows.size();
            _lastDay = first + _width - 1;
            if (_lastDay > _range[1]) { _lastDay = _range[1]; }
            _queries++;
            get(:weight, Weight.PATH + Clock.iso(first) + "/" + Clock.iso(_lastDay) + "?includeAll=false");
        }

        function received(kind, code, body) {
            var first = _range[0] + _rows.size();
            if (code == Communications.NETWORK_RESPONSE_TOO_LARGE || code == Communications.NETWORK_RESPONSE_OUT_OF_MEMORY) {
                var size = _lastDay - first + 1;
                if (size > 1 && _queries < 6) { _width = size / 2; next(); return; }
            }
            if (code != 200) { ended(code); return; }
            var rows = Weight.decode(body, first, _lastDay);
            if (rows == null) { ended(PersonalReads.INVALID); return; }
            for (var i = 0; i < rows.size(); i++) { _rows.add(rows[i]); }
            if (_lastDay < _range[1]) {
                if (_queries < 6) { next(); }
                else { ended(Communications.NETWORK_RESPONSE_TOO_LARGE); }
                return;
            }

            var now = Connect.stamp();
            var saved = Weight.save(_revision, _today, _range[0], _rows, now);
            if (_range[1] == _today) { Weight.observe(saved, now); }
            PersonalAppHost._weightTries = 0;
            // An automatic read goes on through the unread dates, saving each chunk as it arrives.
            var older = _visiting ? Weight.next(saved, _today, Weight.DAYS - 10) : null;
            if (older == null) {
                PersonalAppHost.settleImport(now);
                ended(200);
                return;
            }
            Weight.tell(200);
            WatchUi.requestUpdate();
            _range = older;
            _rows = [];
            _width = older[1] - older[0] + 1;
            _queries = 0;
            next();
        }

        function ended(code) {
            PersonalForegroundReads.unwatchExpiry(self);
            var done = finish();
            if (done != null) {
                if (code != 200) { unanswered(code); }
                Weight.job = null;
                done.invoke(code);
                Weight.tell(code);
                PersonalForegroundReads.resumePriority();
            }
        }

        // An automatic read that gave way may ask again; one Garmin left unanswered has failed.
        private function unanswered(code) {
            if (!_visiting || Weight.revision() != _revision) { return; }
            var recent = _range[1] == _today;
            if (!_yielded) {
                Weight.gaveUp(_revision, recent, Connect.stamp());
                PersonalAppHost.weightFailed(code, Connect.stamp());
                return;
            }
            if (recent) { Weight.asked(_revision, null); }
            PersonalForegroundReads.wakeWeight(Connect.stamp());
        }

        // Leaving cancels a visit's request: hand back its slot and let the next look ask again.
        function leave() {
            if (!_visiting || !current()) { return; }
            if (_range[1] == _today) { Weight.asked(_revision, null); }
            Connect.free();
            Store.drop("gr");
            // A reply that still arrives finds nothing to finish.
            _active = false;
            _pending = null;
            _done = null;
            Weight.job = null;
            Weight.follow = null;
        }

        function discard() {
            var done = _done;
            PersonalReadJob.discard();
            if (done != null) { abandoned(done); }
        }

        function abandoned(done) {
            PersonalForegroundReads.unwatchExpiry(self);
            unanswered(null);
            Weight.job = null;
            done.invoke(null);
            Weight.tell(null);
            PersonalForegroundReads.resumePriority();
        }
    }
}
