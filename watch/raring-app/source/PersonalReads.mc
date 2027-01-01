import Toybox.Communications;
import Toybox.Lang;
import Toybox.StringUtil;
import Toybox.System;
using Pages.ForegroundTimers as Timer;

(:background)
module PersonalReads {
    // A verified key handoff commits this record; reading jobs never replace it.
    const KEY = "personalKey";
    const STOPPED = "personalStopped";
    // [key revision, fetched at, "Bearer …"]: one token serves every job until TOKEN_KEEP has passed, it
    // is refused or the key changes. It is never logged.
    const BEARER = "personalToken";
    // Garmin's tokens last a day; a refused one is replaced at once.
    const TOKEN_KEEP = 20 * 3600;
    const HOST = "https://personal.connectapi.garmin.com";
    const TOKEN = "/personalapitoken-service/personal-api/personal-api-key/token";
    const INVALID = Communications.INVALID_HTTP_BODY_IN_NETWORK_RESPONSE;

    function record() {
        var r = Store.get(KEY);
        return r instanceof Dictionary && r["version"] == 1 && r["revision"] instanceof Number &&
            r["key"] instanceof String && r["key"].length() > 0 ? r : null;
    }

    function stopped() {
        var r = record();
        return r != null && Store.get(STOPPED) == r["revision"];
    }

    function ready(now) {
        var r = record();
        if (r == null || Connect.backedOff(now)) { return null; }
        var marker = Store.get(STOPPED);
        if (marker == r["revision"]) { return null; }
        if (!Connect.admit(now)) { return null; }
        if (marker != null) { Store.drop(STOPPED); }
        return r;
    }

    function token(body) {
        if (!(body instanceof String) || body.length() > 8192 || body.length() < 5) { return false; }
        var b = StringUtil.convertEncodedString(body, {:fromRepresentation => StringUtil.REPRESENTATION_STRING_PLAIN_TEXT,
            :toRepresentation => StringUtil.REPRESENTATION_BYTE_ARRAY, :encoding => StringUtil.CHAR_ENCODING_UTF8});
        var parts = 1;
        var segment = 0;
        for (var i = 0; i < b.size(); i++) {
            var c = b[i];
            if (c == 46) {
                parts++;
                if (segment == 0 || parts > 3) { return false; }
                segment = 0;
            } else if (c == 45 || c == 95 || (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122)) {
                segment++;
            } else { return false; }
        }
        return parts == 3 && segment > 0;
    }

    function today(now) { return Clock.day(now, Clock.offset(now)); }

    // Between asks for a missing night: while the app is open, and closed from MORNING_FROM to
    // MORNING_TO (every other five-minute pass) or at other times of day (hourly).
    // Longer than GAP and HOLD together, so a Weight read still finds a slot between two asks.
    const OPEN_GAP = 5 * 60;
    const MORNING_GAP = 9 * 60;
    const OTHER_GAP = 59 * 60;
    const MORNING_FROM = 4 * 3600;
    const MORNING_TO = 12 * 3600;
    const RECHECK_GAP = 2 * 3600;
    // Set when the app has just been opened: it asks at once.
    var fresh = false;


    // When the last ask that got an answer was made. "ga" is negative while one is out, so an ask
    // that never ends, the app left or the service killed, holds nothing up.
    function lastAttempt(now) {
        var last = Store.get("ga");
        return last instanceof Number && last >= 0 && last <= now ? last : null;
    }

    function completedAt(d) {
        var at = Store.get("gq");
        return at instanceof Number && today(at.abs()) == d ? at : null;
    }

    // Whether the closed app asks now; PersonalForegroundReads.due also answers for the open one.
    function due(now) {
        if (record() == null || stopped() || Connect.backedOff(now)) { return false; }
        var last = lastAttempt(now);
        var since = last == null ? Clock.DAY : now - last;
        var d = today(now);
        if (Store.get("personalMorning") == d && Connect.hasRecoveryInputs(Store.readDay(Store.dayKey(d)))) {
            // Revisit a finished night once automatically; Garmin may extend it after another sleep.
            var check = completedAt(d);
            return check != null && check > 0 && since >= RECHECK_GAP && now - check.abs() >= RECHECK_GAP;
        }
        var sec = Clock.secondOf(now, Clock.offset(now));
        return since >= (sec >= MORNING_FROM && sec < MORNING_TO ? MORNING_GAP : OTHER_GAP);
    }

    // What happened on each of the last three mornings, for "This morning": times of day in seconds,
    // counts and result codes, never readings.
    // [day, first ask, asks, replies, closed passes, last closed pass, passes that asked,
    //  sleep seen, HRV seen, Recovery ready, Exertion ready, last result, its time, last failure]
    // `i` says what happened: 2 an ask, 3 a reply (`value` its code), 4 a closed pass (`value` whether
    // it asked).
    function note(now, i, value) {
        var tz = Clock.offset(now);
        var d = Clock.day(now, tz);
        var t = Clock.secondOf(now, tz);
        var list = Store.get("tm");
        if (!(list instanceof Array)) { list = []; }
        var r = list.size() > 0 ? list[list.size() - 1] : null;
        if (r == null || r[0] != d) {
            r = new [14];
            for (var k = 1; k < 7; k++) { r[k] = 0; }
            r[0] = d;
            if (list.size() > 2) { list = list.slice(1, null); }
            list.add(r);
        }
        r[i]++;
        if (i == 4) {
            r[5] = t;
            if (value) { r[6]++; }
        } else if (i == 2) {
            if (r[1] == 0) { r[1] = t; }
        } else {
            r[11] = value;
            r[12] = t;
            if (value != 200) { r[13] = value; }
        }
        var dd = Store.readDay(Store.dayKey(d));
        if (dd != null) {
            var got = [dd["sl"], dd["hv"], dd["rc"], Score.exertion(dd)];
            for (var k = 0; k < 4; k++) {
                if (r[7 + k] == null && got[k] != null) { r[7 + k] = t; }
            }
        }
        Store.put("tm", list);
    }

    // A closed pass, whether or not it asks. The open app's reads go through PersonalForegroundReads.
    function morning(now, done, opened, own) {
        var r = due(now) ? ready(now) : null;
        note(now, 4, r != null);
        if (r == null) { return false; }
        new PersonalMorning(now, r, done, own, true, true).start(r["key"]);
        return true;
    }

    const UNCHANGED = 0;
    const CHANGED = 1;
    const RECOVERY_CHANGED = 2;

    // Prepare the day in memory; callers journal the changes before writing it.
    function merge(dd, fields) {
        var keys = fields.keys();
        var change = UNCHANGED;
        // An estimate belongs to a particular main sleep window, not just its date.
        var previousStart = dd["ws"];
        var start = fields["ws"];
        if (dd["rh"] != null && previousStart instanceof Number && previousStart > 0 && start instanceof Number && start > 0 &&
                (previousStart != start || dd["we"] != fields["we"])) {
            dd.remove("rh");
            change = RECOVERY_CHANGED;
        }
        for (var i = 0; i < keys.size(); i++) {
            var k = keys[i];
            if (dd[k] == fields[k]) { continue; }
            dd[k] = fields[k];
            if (k.equals("hv") || k.equals("rh") || k.equals("sl") || k.equals("nd")) { change = RECOVERY_CHANGED; }
            else if (change == UNCHANGED) { change = CHANGED; }
        }
        return change;
    }

    function settle(d, quiet, rescore) {
        var dd = Store.readDay(Store.dayKey(d));
        if (dd != null) {
            var saved = dd["rc"];
            if (rescore) { dd.remove("rc"); }
            Collect.settle(d, dd, quiet);
            // Rolling retention can remove the baseline that supported a saved score.
            if (dd["rc"] == null && saved != null) { dd["rc"] = saved; }
            Store.putDay(d, dd);
        }
    }

}

// Only the foreground opens these jobs; the temporal image needs the morning reader alone.
module PersonalForegroundReads {
    const CURSOR = "personalHistory";
    const IMPORTED = "personalThrough";
    // The day the first import ended: nights more than two days older are not asked for again.
    const FIRST = "nightsFrom";
    // [key revision, {night => [sleep asks, day of the last, HRV asks, day of the last]}].
    const ASKS = "nightAsks";
    // [key revision, {date => [sleep, HRV, heart rate, heart rate failures in a row]}]: when a request
    // for the date last failed, else null.
    const FAILS = "nightFails";
    // Repaired nights whose resting heart rate is still to be tried: they are not scored before it is.
    const PENDING = "nightPending";
    const TRIES = 3;
    // Where the steps of a job's own work are scheduled, for tests: an object with invoke(callback).
    // Null means a timer.
    var pace = null;

    // Where the running import is, for the account screen: [phase, days read, days to read]; null when none runs.
    var stage = null;

    // Runs `callback` in a callback of its own, on `timer` (made here the first time) and returned.
    function later(timer, callback) {
        if (pace != null) {
            pace.invoke(callback);
            return timer;
        }
        if (timer == null) { timer = new Timer.Timer(); }
        timer.start(callback, 50, false);
        return timer;
    }

    var _watchedJob = null;
    var _syncAt = null;
    var _morningAt = null;
    var _deadlineTimer = null;
    var _morning = null;
    var _weightAt = null;
    var _retryAt = null;
    var _repairAt = null;
    // The last morning read this app started, whose gate is handed back if the app is left.
    var _reading = null;

    // A morning read is out: asked, not answered, and its gate still held.
    function checking(now) {
        var asked = Store.get("ga");
        return asked instanceof Number && asked < 0 && Store.get("gh") != null && now + asked >= 0 && now + asked <= Connect.HOLD;
    }

    // While the app is open and last night is missing, it asks again by itself.
    function keepAsking(now) {
        if (!PersonalAppHost._opened || PersonalAppHost.holdsMorning(now) || !PersonalAppHost.WAITING.equals(PersonalAppHost.status(now))) { return; }
        var last = PersonalReads.lastAttempt(now);
        reserveMorning(now, last == null || PersonalReads.fresh ? now : last + PersonalReads.OPEN_GAP);
    }

    class MorningWake {
        var due;
        private var _revision;
        private var _day;
        private var _attempt;

        function initialize(at) {
            due = at;
            _day = PersonalReads.today(at);
            _revision = Weight.revision();
            _attempt = Store.get("ga");
        }

        function current(now) {
            return _revision != null && Weight.revision() == _revision && Store.get(PersonalReads.STOPPED) != _revision &&
                Store.get("ga") == _attempt && (now < due || PersonalReads.today(now) == _day);
        }
    }

    function watchExpiry(job) {
        if (_watchedJob != null) { _watchedJob.discard(); }
        _watchedJob = job;
        scheduleDeadline();
    }

    function unwatchExpiry(job) {
        if (_watchedJob != job) { return; }
        _watchedJob = null;
        scheduleDeadline();
    }

    function wakeSync(at) {
        _syncAt = at;
        scheduleDeadline();
    }

    function reserveMorning(now, due) {
        if (_morning == null || !_morning.current(now)) { _morning = new MorningWake(due); }
        _morningAt = morningGate(now);
        scheduleDeadline();
    }

    // The SDK promises a callback when a request returns, not that every request returns.
    function expire() as Void {
        var job = _watchedJob;
        if (job != null && !job.current()) { job.discard(); }
        var now = Connect.stamp();
        if (_syncAt != null && now >= _syncAt) { resumePriority(); }
        else if (_morningAt != null && now >= _morningAt) { resumeMorning(now); }
        if (_repairAt != null && now >= _repairAt) {
            _repairAt = null;
            // A morning retry about to ask goes first.
            if (_morningAt != null && _morningAt - now < Connect.GAP) { _repairAt = _morningAt + Connect.GAP; }
            else { PersonalAppHost.repair(now, false); }
        }
        if (_weightAt != null && now >= _weightAt) {
            _weightAt = null;
            Weight.visit(now);
        }
        if (_retryAt != null && now >= _retryAt) {
            _retryAt = null;
            PersonalAppHost.retryWeight(now);
        }
        scheduleDeadline();
    }

    // Priority work or the gate kept the repair from starting: try again once either may have cleared.
    function awaitRepair(now) {
        var at = Weight.gateAt(now);
        _repairAt = at > now ? at : now + Connect.GAP;
        scheduleDeadline();
    }

    function retryWeightAt(at) {
        _retryAt = at;
        scheduleDeadline();
    }

    function wakeWeight(now) {
        var at = Weight.gateAt(now);
        _weightAt = at > now ? at : now + Connect.GAP;
        scheduleDeadline();
    }

    function resumePriority() {
        var now = Connect.stamp();
        _syncAt = Menu.resumeQueued();
        if (_morning == null && !PersonalAppHost.holdsMorning(now)) {
            var due = Weight.morningAt(now);
            if (due != null) { _morning = new MorningWake(due); }
        }
        resumeMorning(now);
        scheduleDeadline();
    }

    function morningGate(now) {
        var gate = Weight.gateAt(now);
        return gate > _morning.due ? gate : _morning.due;
    }

    function resumeMorning(now) {
        _morningAt = null;
        if (_morning == null) { return; }
        if (!_morning.current(now) || PersonalAppHost.holdsMorning(now)) {
            _morning = null;
            keepAsking(now);
            return;
        }
        // These completion paths will hand the work back, not the timer.
        if (Nav.boot != null || Menu.syncing) { return; }
        var at = morningGate(now);
        if (at > now) { _morningAt = at; return; }
        if (opening(now, new Lang.Method(PersonalAppHost, :openingDone))) { return; }
        // Admission can lose to a service request after the first gate check.
        at = morningGate(now);
        if (at > now) { _morningAt = at; }
        else { _morning = null; }
    }

    function recheckMorning() {
        // A finished read frees the slot well before a wake set against its hold.
        if (_repairAt != null) {
            var at = Weight.gateAt(Connect.stamp());
            if (at < _repairAt) {
                _repairAt = at;
                scheduleDeadline();
            }
        }
        if (_weightAt != null) {
            var at = Weight.gateAt(Connect.stamp());
            if (at < _weightAt) {
                _weightAt = at;
                scheduleDeadline();
            }
        }
        if (_morning == null) { return; }
        resumeMorning(Connect.stamp());
        scheduleDeadline();
    }

    function clearMorning() {
        _morning = null;
        _morningAt = null;
    }

    function closeDeadlines() {
        // Leaving cancels the reply: free the gate and the minute's gap, so the next pass or open asks at once.
        if (_reading != null && _reading.current()) {
            Connect.free();
            Store.drop("gr");
        }
        _reading = null;
        clearMorning();
        _syncAt = null;
        _weightAt = null;
        _retryAt = null;
        _repairAt = null;
        _watchedJob = null;
        if (_deadlineTimer != null) { _deadlineTimer.stop(); _deadlineTimer = null; }
    }

    // Lease expiry and both admission deadlines share one timer, leaving room
    // for sliced catch-up and Stress history on devices with limited timers.
    function scheduleDeadline() {
        if (Connect.clock != null) { return; }
        var at = _syncAt;
        if (_morningAt != null && (at == null || _morningAt < at)) { at = _morningAt; }
        if (_weightAt != null && (at == null || _weightAt < at)) { at = _weightAt; }
        if (_retryAt != null && (at == null || _retryAt < at)) { at = _retryAt; }
        if (_repairAt != null && (at == null || _repairAt < at)) { at = _repairAt; }
        if (_watchedJob != null) {
            var expires = _watchedJob.expiresAt();
            if (at == null || expires < at) { at = expires; }
        }
        if (at == null) {
            if (_deadlineTimer != null) { _deadlineTimer.stop(); _deadlineTimer = null; }
            return;
        }
        if (_deadlineTimer == null) { _deadlineTimer = new Timer.Timer(); }
        var delay = (at - Connect.stamp()) * 1000;
        _deadlineTimer.start(new Lang.Method(PersonalForegroundReads, :expire), delay > 0 ? delay : 50, false);
    }

    function admitMorning(now, opened) {
        return due(now, opened) ? PersonalReads.ready(now) : null;
    }

    // The opening chain may add one due Fitness Age read without a second token.
    function opening(now, done) {
        var r = admitMorning(now, true);
        if (r == null) { return false; }
        if (_morning != null) { clearMorning(); scheduleDeadline(); }
        _reading = new PersonalOpening(now, r, done);
        _reading.start(r["key"]);
        // Should the reply never come, this asks again.
        keepAsking(now);
        return true;
    }

    function sync(now, done, held, own) {
        var r = PersonalForegroundReads.ready(now, held);
        if (r == null) { return false; }
        var job = new PersonalSync(now, r, done, own);
        _reading = job;
        watchExpiry(job);
        if (_morning != null) { clearMorning(); scheduleDeadline(); }
        job.start(r["key"]);
        return true;
    }

    function age(job, d) { job.get(:age, "/fitnessage-service/fitnessage/v2/" + Clock.iso(d)); }
    function running(job, a, b) { job.get(:vo2, "/metrics-service/metrics/maxmet/daily/" + Clock.iso(a) + "/" + Clock.iso(b) + "?sport=RUNNING"); }

    function ageDue(now) {
        var last = Store.get("fx");
        return !(last instanceof Number && last <= now && now - last < Pages.Reads.WEEK);
    }

    function saveAge(now, body) {
        var v = PersonalForegroundReads.PersonalFitness.age(body, PersonalReads.today(now));
        if (v != null) {
            Pages.Reads.putAge(v[0], v[1]);
            Plan.takeAge(body, v[0]);
        }
        Store.put("fx", now);
    }

    function weekly(now, done, held, own) {
        if (!ageDue(now)) { return false; }
        var r = PersonalForegroundReads.ready(now, held);
        if (r == null) { return false; }
        new PersonalWeekly(now, r, done, own).start(r["key"]);
        return true;
    }

    const FILL_DAYS = 14;

    function fillNights(now) {
        var d = PersonalReads.today(now);
        var nights = new PersonalAllDay(d - FILL_DAYS + 1, d, Clock.offset(now));
        nights.also(Store.get(PENDING));
        var r = PersonalReads.record();
        if (r != null) { nights.avoid(fails(r["revision"]), now); }
        return nights;
    }

    // Half 0 of a night is its sleep and need, half 1 its HRV.
    function lacks(dd, half) {
        return dd == null || (half == 0 ? dd["sl"] == null || dd["nd"] == null : dd["hv"] == null);
    }

    function asks(revision) {
        var kept = Store.get(ASKS);
        return kept instanceof Array && kept[0] == revision ? kept[1] : {};
    }

    function fails(revision) {
        var kept = Store.get(FAILS);
        return kept instanceof Array && kept[0] == revision ? kept[1] : {};
    }

    // Notes that the request of `kind` (0 sleep, 1 HRV, 2 heart rate) for the dates failed at `at`; null clears it.
    function failed(revision, today, from, to, kind, at) {
        var old = fails(revision);
        var keys = old.keys();
        var kept = {};
        for (var i = 0; i < keys.size(); i++) {
            if (keys[i] > today - Store.KEEP_DAYS) { kept[keys[i]] = old[keys[i]]; }
        }
        for (var d = from; d <= to; d++) {
            var n = kept[d];
            if (n == null) {
                if (at == null) { continue; }
                n = [null, null, null, 0];
            }
            n[kind] = at;
            if (kind == 2) { n[3] = at == null ? 0 : n[3] + 1; }
            if (n[0] == null && n[1] == null && n[2] == null) { kept.remove(d); }
            else { kept[d] = n; }
        }
        if (kept.size() > 0) { Store.put(FAILS, [revision, kept]); }
        else { Store.drop(FAILS); }
    }

    // The oldest night the repair may still ask for; null while there is none to speak of. Today's is the
    // morning read's.
    function firstNight(now) {
        var imported = Store.get(IMPORTED);
        if (PersonalReads.record() == null || !(imported instanceof Dictionary) || historyDue(now)) { return null; }
        var kept = Store.get(FIRST);
        var first = (kept instanceof Number ? kept : imported["end"]) - 2;
        var floor = PersonalReads.today(now) - Store.IMPORT_DAYS + 1;
        return first < floor ? floor : first;
    }

    // Whether this half of night `d` is missing and may be asked for today.
    function wanting(asked, d, half, today) {
        var n = asked[d];
        return lacks(Store.day(d), half) && (n == null || (n[half * 2] < TRIES && n[half * 2 + 1] != today));
    }

    // The first and last night of the next request for one half, at most `width` dates; null when none is due.
    // A date whose request failed isn't among them: it waits its turn in `overdue`.
    function gap(now, half, width) {
        var first = firstNight(now);
        if (first == null) { return null; }
        var revision = PersonalReads.record()["revision"];
        var today = PersonalReads.today(now);
        var asked = asks(revision);
        var broken = fails(revision);
        var from = null;
        var to = null;
        for (var d = first; d < today && (from == null || d < from + width); d++) {
            if (!wanting(asked, d, half, today)) { continue; }
            var n = broken[d];
            if (n != null && n[half] != null) {
                if (from != null) { break; }
                continue;
            }
            if (from == null) { from = d; }
            to = d;
        }
        return from == null ? null : [from, to];
    }

    // The failed request that has waited longest and is still wanted, not one made at `now`: [0 or 1, date],
    // or [2, the dates of a night] that `heart` still owes an estimate. Null when none.
    function overdue(now, heart) {
        var r = PersonalReads.record();
        if (r == null) { return null; }
        var first = firstNight(now);
        var today = PersonalReads.today(now);
        var asked = asks(r["revision"]);
        var broken = fails(r["revision"]);
        var keys = broken.keys();
        var what = null;
        var date = 0;
        var since = 0;
        for (var i = 0; first != null && i < keys.size(); i++) {
            var d = keys[i];
            for (var kind = 0; kind < 2; kind++) {
                var at = (broken[d] as Array)[kind];
                if (at == null || at == now || (what != null && (at > since || (at == since && d >= date)))) { continue; }
                if (d >= first && d < today && wanting(asked, d, kind, today)) {
                    what = kind;
                    date = d;
                    since = at;
                }
            }
        }
        var night = heart.longestWaiting();
        if (night != null && (what == null || night[2] < since)) { return [2, night]; }
        return what == null ? null : [what, date];
    }

    function fillDue(now) {
        if (PersonalReads.record() == null || PersonalReads.stopped()) { return false; }
        if (gap(now, 0, 1) != null || gap(now, 1, 1) != null) { return true; }
        var heart = fillNights(now);
        return heart.wanted(0) != null || overdue(now, heart) != null;
    }

    // Reads the sleep and HRV missing from earlier nights, then the estimate of a night that has a sleep
    // window and none: oldest first, once per window.
    function fill(now, done, held, own) {
        if (!fillDue(now)) { return false; }
        var r = PersonalForegroundReads.ready(now, held);
        if (r == null) { return false; }
        var job = new PersonalFill(now, r, done, own);
        _reading = job;
        watchExpiry(job);
        job.start(r["key"]);
        return true;
    }

    function historyDue(now) {
        var r = PersonalReads.record();
        if (r == null || PersonalReads.stopped()) { return false; }
        if (Store.get(PersonalForegroundReads.CURSOR) instanceof Dictionary) { return true; }
        var imported = Store.get(PersonalForegroundReads.IMPORTED);
        return !(imported instanceof Dictionary) ||
            (imported["revision"] != r["revision"] && imported["end"] < PersonalReads.today(now));
    }

    // `held` skips admission after a caller has acquired the shared gate;
    // `own` releases it on completion. The caller owns the gate otherwise.
    // History and morning completion are (code, nights); weekly is (code).
    // History and manual sync report a discarded job with a null code.
    function history(now, done, progress, held, own, again) {
        var d = PersonalReads.today(now);
        var q = Store.get(PersonalForegroundReads.CURSOR);
        var r = PersonalReads.record();
        if (r == null) { return false; }
        if (again || !(q instanceof Dictionary)) {
            var first = d - Store.IMPORT_DAYS + 1;
            var imported = Store.get(PersonalForegroundReads.IMPORTED);
            if (!again && imported instanceof Dictionary) {
                if (imported["revision"] == r["revision"] || imported["end"] >= d) { return false; }
                var through = imported["end"];
                var morning = Store.get("personalMorning");
                if (morning instanceof Number && morning < d && morning > through) { through = morning; }
                if (through >= first) { first = through + 1; }
            }
            // Read again replaces request progress, not settlement owed for saved days.
            var dirty = q instanceof Dictionary ? q["dirty"] : null;
            var recovery = q instanceof Dictionary ? q["recovery"] : null;
            q = {"end" => d, "first" => first, "next" => first, "phase" => 0, "width" => 5, "dirty" => dirty,
                "recovery" => recovery, "revision" => r["revision"]};
        }
        r = PersonalForegroundReads.ready(now, held);
        if (r == null) { return false; }
        // Read again takes every night again, including those tried before without an estimate.
        if (again) {
            Store.drop("pt");
            Store.drop(ASKS);
        }
        var job = new PersonalHistory(now, r, done, progress, own, q);
        watchExpiry(job);
        job.start(r["key"]);
        return true;
    }
}

(:background)
class PersonalReply {
    var t0;
    private var _job;
    var kind;

    function initialize(job, source) { _job = job; kind = source; }

    function onReply(code, body) as Void {
        if (_job == null) { return; }
        var job = _job;
        _job = null;
        job.reply(self, code, body);
    }
}

(:background)
class PersonalReadJob {
    hidden var _now;
    hidden var _revision;
    hidden var _done;
    hidden var _own;
    hidden var _hold;
    hidden var _lease;
    // The reply waited for; once one arrives, when it did. Null when a send asked nothing.
    hidden var _pending;
    hidden var _active = true;
    // The service reads sleep as text for PersonalJson; the foreground keeps the SDK decoder.
    hidden var _text = false;
    private var _transport;
    private var _last;
    private var _room;

    function initialize(now, r, done, own) {
        _now = now;
        _revision = r["revision"];
        _done = done;
        _own = own;
        _hold = Store.get("gh");
        var last = Store.get("gr");
        _last = last instanceof Number && last > _hold && last <= now ? last : _hold;
        _transport = Connect.transport;
        Store.flush();
        var lease = Store.get("personalLease");
        _lease = lease instanceof Number ? lease + 1 : 1;
        Store.put("personalLease", _lease);
    }

    function current() {
        if (!_active || _transport != Connect.transport || _hold != Store.get("gh") || _lease != Store.get("personalLease")) { return false; }
        var r = PersonalReads.record();
        if (r == null || r["revision"] != _revision) { return false; }
        var now = Connect.stamp();
        return now >= _last && now < expiresAt();
    }

    function expiresAt() { return _last + Connect.HOLD + 1; }

    function start(key) {
        var b = Store.get(PersonalReads.BEARER);
        var held = b instanceof Array && b[0] == _revision && _now >= b[1] && _now - b[1] < PersonalReads.TOKEN_KEEP;
        b = null;
        if (held) { next(); }
        else { send(:token, PersonalReads.TOKEN, "ApiKey " + key); }
    }

    // The token waits in storage between requests: a 4 KB reply needs the
    // service's free memory more than the job needs a 1.2 KB copy.
    function get(kind, path) {
        var b = Store.get(PersonalReads.BEARER);
        send(kind, path, b instanceof Array && b[0] == _revision ? b[2] : null);
    }

    function send(kind, path, authorization) {
        _pending = null;
        if (!current()) { discard(); return; }
        if (Connect.waiting()) { ended(429); return; }
        if (!allowed()) { ended(Communications.UNKNOWN_ERROR); return; }
        if (!(authorization instanceof String)) { ended(PersonalReads.INVALID); return; }
        var tok = kind == :token;
        // Closed, sleep and weight are taken as text: the SDK's dictionary of either doesn't fit.
        var large = _text && (kind == :sleep || kind == :weight);
        var plain = tok || large;
        var opts = {:method => tok ? Communications.HTTP_REQUEST_METHOD_POST : Communications.HTTP_REQUEST_METHOD_GET,
            :headers => {"Authorization" => authorization},
            :responseType => plain ? Communications.HTTP_RESPONSE_CONTENT_TYPE_TEXT_PLAIN : Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON};
        _pending = new PersonalReply(self, kind);
        _last = Connect.stamp();
        // The SDK builds a text reply in two blocks of its size and cannot move what the request allocated to
        // make room. Taking the rest of the heap meanwhile keeps those allocations out of the middle of it.
        // 16 KB already holds both. reply() frees it too, for a request that answers before it returns.
        var spare = System.getSystemStats().freeMemory - authorization.length() - 1024;
        if (spare > 16384) { spare = 16384; }
        _room = large && spare > 0 ? new [spare]b : null;
        Connect.request(PersonalReads.HOST + path, null, opts, _pending);
        _room = null;
    }

    function reply(call, code, body) {
        _room = null;
        // A real 429 applies to the shared gate even after this lease expires.
        if (code == 429) { Store.put("gb", Connect.stamp()); }
        if (call != _pending) { return; }
        if (!current()) { discard(); return; }
        _pending = Connect.stamp();
        Log.line("NET personal " + call.kind + " status=" + code + " ms=" + (System.getTimer() - call.t0) + " free=" + System.getSystemStats().freeMemory);
        if (call.kind == :token) {
            if (code == 401) {
                Store.put(PersonalReads.STOPPED, _revision);
                Store.drop(PersonalReads.BEARER);
            }
            if (code != 200) { ended(code); return; }
            if (!PersonalReads.token(body)) { ended(PersonalReads.INVALID); return; }
            Store.put(PersonalReads.BEARER, [_revision, Connect.stamp(), "Bearer " + body]);
            next();
            return;
        }
        // A token Garmin no longer takes: the next read asks for a new one.
        if (code == 401 || code == 403) { Store.drop(PersonalReads.BEARER); }
        if (code == 204 && call.kind == :hrv) {
            // Garmin answers 204, with no body, for dates it has no HRV for.
            received(:hrv, 200, {"hrvSummaries" => []});
        } else {
            received(call.kind, code, body);
        }
    }

    function discard() {
        _active = false;
        _pending = null;
        _done = null;
    }

    function finish() {
        if (!current()) { discard(); return null; }
        var done = _done;
        _done = null;
        if (_own) { Connect.free(); }
        discard();
        return done;
    }

    function allowed() { return true; }
    function next() {}
    function received(kind, code, body) {}
    function ended(code) {}
}

(:background)
class PersonalMorning extends PersonalReadJob {
    private var _day;
    private var _end;
    private var _automatic;
    // With _day this also numbers the stored failure stages: 0 token, 1 sleep, 2 HRV, 3 prior sleep,
    // 4 prior HRV, 5 weight, which is only asked after the prior night.
    private var _step = -1;
    private var _fields;
    private var _todayComplete = false;
    hidden var _nights = 0;

    function initialize(now, r, done, own, automatic, background) {
        PersonalReadJob.initialize(now, r, done, own);
        _text = background;
        // Today first, then yesterday.
        _end = PersonalReads.today(now);
        _day = _end;
        _automatic = automatic;
    }

    function start(key) {
        Store.put("ga", -_now);
        PersonalReads.note(_now, 2, null);
        PersonalReadJob.start(key);
    }

    function allowed() { return PersonalReads.today(Connect.stamp()) == _end; }

    function next() {
        var date = Clock.iso(_day);
        if (_step <= 0) {
            _step = 0;
            get(:sleep, "/sleep-service/sleep/dailySleepSummariesByDate?startDate=" + date + "&endDate=" + date);
        }
        else { get(:hrv, "/hrv-service/hrv/daily/" + date + "/" + date); }
    }

    function received(kind, code, body) {
        if (kind == :weight) {
            if (code == 200) {
                var yes = true;
                Store.put("weightSeen", [_revision, _now, PersonalJson.read(body, {"dailyWeightSummaries" =>
                    {"summaryDate" => yes, "latestWeight" => {"calendarDate" => yes, "weight" => yes, "bodyFat" => yes}}}), _end]);
            }
            morningDone(code);
            return;
        }
        if (code != 200) { ended(code); return; }
        var rows = PersonalReadings.oneNight(body, _day, kind == :sleep);
        if (rows == null) { ended(PersonalReads.INVALID); return; }
        var fields = rows[Store.dayKey(_day)];
        if (fields != null) {
            if (_fields == null) { _fields = fields; }
            else { _fields["hv"] = fields["hv"]; }
        }
        _step++;
        // HRV and sleep can arrive independently for today. Yesterday is a catch-up,
        // not a substitute for the night being checked.
        var empty = _automatic && (_fields == null || !_fields.hasKey("sl"));
        if (_step == 2 || (empty && _day < _end)) {
            if (_day == _end) { _todayComplete = Connect.hasRecoveryInputs(_fields); }
            save();
            if (empty || _day < _end) {
                Connect.heard();
                ended(200);
                return;
            }
            _step = 0;
            _day--;
        }
        next();
    }

    private function save() {
        if (_fields == null) { return; }
        // Only a sleep window in this reply can supply its resting HR.
        var we = _fields["we"];
        if (we instanceof Number && we > 0) {
            var rh = Overnight.fromRing(_fields["ws"], we);
            if (rh != null) { _fields["rh"] = rh; }
        }
        var dd = Store.dayOrNew(_day);
        var change = PersonalReads.merge(dd, _fields);
        if (change != PersonalReads.UNCHANGED) {
            var pending = Store.get("personalSettle");
            if (pending == null) { pending = [_day, null]; }
            if (_day < pending[0]) { pending[0] = _day; }
            // Catching up by itself never changes a saved score; only today's own revision does.
            if (change == PersonalReads.RECOVERY_CHANGED && (!_automatic || _day == _end) &&
                    (pending[1] == null || _day < pending[1])) { pending[1] = _day; }
            Store.put("personalSettle", pending);
        }
        if (change != PersonalReads.UNCHANGED || Store.days().indexOf(_day) < 0) { Store.putDay(_day, dd); }
        if (Connect.hasNight(_fields)) { _nights++; }
        _fields = null;
    }

    function ended(code) {
        if (current()) {
            save();
            var pending = Store.get("personalSettle");
            if (pending != null) {
                Store.flush();
                var floor = _end - Store.KEEP_DAYS + 1;
                for (var d = pending[0] < floor ? floor : pending[0]; d <= _end; d++) {
                    PersonalReads.settle(d, false, pending[1] != null && (_automatic ? d == pending[1] : d >= pending[1]));
                }
                Connect.bump();
                Store.drop("personalSettle");
                Snap.refresh(_now, _text);
            }
            if (_todayComplete) {
                var check = PersonalReads.completedAt(_end);
                if (check == null) { Store.put("gq", _now); }
                else if (_now - check.abs() >= PersonalReads.RECHECK_GAP) { Store.put("gq", -_now); }
                Store.put("personalMorning", _end);
            }
            Store.put("ga", _now);
            PersonalReads.note(Connect.stamp(), 3, code);
        }
        morningDone(code);
    }

    function morningDone(code) {
        // The closed app's first and latest failed request, until the app reads: r[15] and r[16] of the
        // row, each [stage, code, reply time]. A request held back unsent has no reply time and is left out;
        // a reply time also means reply() found the lease current.
        if (_text && code != 200 && _pending != null) {
            var list = Store.get("tm");
            var r = list[list.size() - 1];
            // A reply after midnight starts the next day's row; the failure stays with the morning asked for.
            if (r[0] != _end) { r = list[list.size() - 2]; }
            if (r[2] == r[6]) {
                while (r.size() < 17) { r.add(null); }
                r[16] = [1 + _step + (_end - _day) * 2, code, _pending];
                if (r[15] == null) { r[15] = r[16]; }
                Store.put("tm", list);
            }
        }
        // Closed, weight follows a complete night, so a pending morning asks for nothing more.
        if (_text && _todayComplete && code == 200) {
            _todayComplete = false;
            _step = 2;
            get(:weight, "/weight-service/weight/range/" + Clock.iso(_end) + "/" + Clock.iso(_end) + "?includeAll=false");
            return;
        }
        var done = finish();
        if (done != null) { done.invoke(code, _nights); }
    }
}

// Nested only to stay out of the global table the service loads, so left unindented.
module PersonalForegroundReads {
// Until the app makes a read of its own, every answer on today's row is the closed app's:
// [code, time, last failure]. Done here so the service carries none of it.
function keepClosed(now) {
    var list = Store.get("tm");
    if (!(list instanceof Array) || list.size() == 0) { return; }
    var r = list[list.size() - 1];
    if (r[0] != PersonalReads.today(now) || r[2] != r[6]) { return; }
    var closed = [r[11], r[12], r[13]];
    if (r.size() > 14) { r[14] = closed; } else { r.add(closed); }
    Store.put("tm", list);
}

// PersonalReads.due, or for the open app, which asks on opening and then every OPEN_GAP.
function due(now, opened) {
    if (!opened) { return PersonalReads.due(now); }
    if (PersonalReads.record() == null || PersonalReads.stopped() || Connect.backedOff(now)) { return false; }
    var last = PersonalReads.lastAttempt(now);
    var since = last == null ? Clock.DAY : now - last;
    var d = PersonalReads.today(now);
    if (Store.get("personalMorning") == d && Connect.hasRecoveryInputs(Store.readDay(Store.dayKey(d)))) {
        var check = PersonalReads.completedAt(d);
        return check != null && since >= PersonalReads.RECHECK_GAP && now - check.abs() >= PersonalReads.RECHECK_GAP;
    }
    return PersonalReads.fresh || since >= PersonalReads.OPEN_GAP;
}

// PersonalReads.ready, or for a job that already holds the gate, the same without asking for it again.
function ready(now, held) {
    if (!held) { return PersonalReads.ready(now); }
    var r = PersonalReads.record();
    if (r == null || Connect.backedOff(now) || PersonalReads.stopped() || !(Store.get("gh") instanceof Number)) { return null; }
    // Dropping an absent key would still invalidate the pages.
    if (Store.get(PersonalReads.STOPPED) != null) { Store.drop(PersonalReads.STOPPED); }
    return r;
}

class PersonalSync extends PersonalMorning {
    private var _weighing = false;

    function initialize(now, r, done, own) { PersonalMorning.initialize(now, r, done, own, false, false); }

    function start(key) {
        keepClosed(_now);
        // This read answers the app's opening.
        PersonalReads.fresh = false;
        PersonalMorning.start(key);
    }

    // The user's own read goes on past midnight; an automatic one stops there.
    function allowed() { return true; }

    // Sync now reads the recent weights after the nights.
    function morningDone(code) {
        if (_weighing || code != 200) { PersonalMorning.morningDone(code); return; }
        _weighing = true;
        var today = PersonalReads.today(_now);
        get(:weight, Weight.PATH + Clock.iso(today - Weight.CHUNK) + "/" + Clock.iso(today) + "?includeAll=false");
    }

    function received(kind, code, body) {
        if (kind != :weight) { PersonalMorning.received(kind, code, body); return; }
        Weight.take(_revision, _now, body);
        PersonalMorning.morningDone(code);
    }

    function discard() {
        PersonalForegroundReads.unwatchExpiry(self);
        var done = _done;
        PersonalMorning.discard();
        if (done != null) { abandoned(done); }
    }

    function abandoned(done) { done.invoke(null, _nights); }
}

class PersonalOpening extends PersonalMorning {
    private var _readingAge = false;

    function initialize(now, r, done) { PersonalMorning.initialize(now, r, done, false, true, false); }

    function start(key) {
        keepClosed(_now);
        // This read answers the app's opening.
        PersonalReads.fresh = false;
        PersonalMorning.start(key);
    }

    function morningDone(code) {
        if (code == 200 && current() && Clock.secondOf(_now, Clock.offset(_now)) >= Bed.CUTOFF && PersonalForegroundReads.ageDue(_now)) {
            _readingAge = true;
            PersonalForegroundReads.age(self, PersonalReads.today(_now));
        } else { PersonalMorning.morningDone(code); }
    }

    function received(kind, code, body) {
        if (kind != :age) { PersonalMorning.received(kind, code, body); return; }
        if (code == 200) { PersonalForegroundReads.saveAge(_now, body); }
        PersonalMorning.morningDone(200);
    }

    function ended(code) {
        if (_readingAge) { PersonalMorning.morningDone(200); }
        else { PersonalMorning.ended(code); }
    }
}

class PersonalWeekly extends PersonalReadJob {
    function initialize(now, r, done, own) { PersonalReadJob.initialize(now, r, done, own); }
    function next() { PersonalForegroundReads.age(self, PersonalReads.today(_now)); }
    function received(kind, code, body) {
        if (code == 200) { PersonalForegroundReads.saveAge(_now, body); }
        ended(code);
    }
    function ended(code) {
        var done = finish();
        if (done != null) { done.invoke(code); PersonalForegroundReads.recheckMorning(); }
    }
}

class PersonalHistory extends PersonalReadJob {
    private var _q;
    private var _floor;
    private var _from;
    private var _to;
    private var _progress;
    private var _nights = 0;
    private var _timer;
    private var _status;
    private var _heart;

    function initialize(now, r, done, progress, own, cursor) {
        PersonalReadJob.initialize(now, r, done, own);
        _q = cursor;
        _floor = PersonalReads.today(now) - Store.KEEP_DAYS + 1;
        _progress = progress;
        if (_q["days"] == null && _q["phase"] == 0 && _q["next"] == _q["first"]) { _q["days"] = 0; }
        if (_q["nights"] instanceof Number) { _nights = _q["nights"]; }
        if (_q["revision"] != _revision) {
            // Journaled fields from an old revision have not advanced the cursor.
            _q.remove("batch");
            _q.remove("last");
            _q.remove("fitness");
            _q.remove("fail");
            _q["rebound"] = true;
            _q["revision"] = _revision;
        }
        saveCursor();
    }

    private function saveCursor() { Store.put(PersonalForegroundReads.CURSOR, _q); }

    // Tells the account screen where the import is: its phase and how far through the 60 days it has read.
    private function report() {
        var weight = _q["phase"] == 5;
        var days = weight ? Weight.DAYS : _q["end"] - _q["first"] + 1;
        var read = weight ? _q["next"] : _q["next"] - _q["first"];
        PersonalForegroundReads.stage = [_q["phase"], read < 0 ? 0 : read > days ? days : read, days];
        if (_progress != null) { _progress.invoke(_nights); }
    }

    function start(key) {
        report();
        if (_q["phase"] == 5 && _q["next"] >= Weight.DAYS) { ended(200); }
        else { PersonalReadJob.start(key); }
    }

    function next() {
        if (!current()) { discard(); return; }
        var phase = _q["phase"];
        var end = _q["end"];
        if (phase < 2) {
            if (_q["next"] < _floor) { _q["next"] = _floor; saveCursor(); }
            _from = _q["next"];
            if (_q.hasKey("batch")) { commitBatch(); return; }
            if (_from > end) {
                _q["phase"]++;
                _q["next"] = _q["first"];
                saveCursor();
                report();
                next();
                return;
            }
            _to = _from + (phase == 0 ? _q["width"] : 30) - 1;
            if (_to > end) { _to = end; }
            if (phase == 0) { get(:sleep, "/sleep-service/sleep/dailySleepSummariesByDate?startDate=" + Clock.iso(_from) + "&endDate=" + Clock.iso(_to)); }
            else { get(:hrv, "/hrv-service/hrv/daily/" + Clock.iso(_from) + "/" + Clock.iso(_to)); }
        } else if (phase == 2) {
            if (_heart == null) { _heart = new PersonalAllDay(_q["first"] > _floor ? _q["first"] : _floor, end, Clock.offset(_now)); }
            _from = _heart.wanted(_q["next"]);
            if (_from != null) { _heart.request(self, _from); return; }
            _q["phase"] = 3;
            _q["next"] = 0;
            saveCursor();
            report();
            next();
        } else if (phase == 3) {
            _from = _q["next"] == 0 ? end : end - Pages.Reads.AGE_SPAN;
            if (_q.hasKey("fitness")) { commitFitness(); }
            else { PersonalForegroundReads.age(self, _from); }
        } else if (phase == 4) {
            var currentMonth = Clock.month(end);
            _from = _q["next"];
            if (_q.hasKey("fitness")) { commitFitness(); return; }
            while (_from <= currentMonth && Pages.Reads.kept("vo", _from)) { _from++; }
            if (_from > currentMonth) {
                _q["phase"] = 5;
                _q["next"] = 0;
                saveCursor();
                report();
                next();
                return;
            }
            if (_q["next"] != _from) { _q["next"] = _from; saveCursor(); }
            _to = _from == currentMonth ? end : Calendar.firstOf(_from + 1) - 1;
            PersonalForegroundReads.running(self, Calendar.firstOf(_from), _to);
        } else if (_q["dirty"] != null) {
            // Recovery doesn't wait behind the weight requests.
            settle();
        } else {
            // Newest first: the cursor counts the dates read back from the end.
            var first = end - Weight.DAYS + 1;
            _to = end - _q["next"];
            if (_to < first) { ended(200); return; }
            _from = _to - (_q.hasKey("span") ? _q["span"] : Weight.CHUNK) + 1;
            if (_from < first) { _from = first; }
            get(:weight, Weight.PATH + Clock.iso(_from) + "/" + Clock.iso(_to) + "?includeAll=false");
        }
    }

    // A failed weight read ends the phase without failing the nights: the app asks for the rest later.
    private function weighed(code, body) {
        if ((code == Communications.NETWORK_RESPONSE_TOO_LARGE || code == Communications.NETWORK_RESPONSE_OUT_OF_MEMORY) && _to > _from) {
            _q["span"] = (_to - _from + 1) / 2;
            saveCursor();
            next();
            return;
        }
        if (code == 429) { ended(code); return; }
        var rows = code == 200 ? Weight.decode(body, _from, _to) : null;
        var now = Connect.stamp();
        var today = PersonalReads.today(now);
        if (rows == null) {
            Weight.gaveUp(_revision, _to == today, now);
            PersonalAppHost.weightFailed(code, now);
            ended(200);
            return;
        }
        if (_to == today) { Weight.asked(_revision, now); }
        Weight.observe(Weight.save(_revision, today, _from, rows, now), now);
        _q["next"] += _to - _from + 1;
        saveCursor();
        report();
        next();
    }

    function received(kind, code, body) {
        if (code == 200) { _q.remove("fail"); }
        if (kind == :sleep && code == Communications.NETWORK_RESPONSE_TOO_LARGE && _to > _from) {
            _q["width"] = _to - _from >= 2 ? 2 : 1;
            saveCursor();
            next();
            return;
        }
        if (kind == :hr && _heart.refused(code, body)) {
            // A date Garmin will never answer: its nights get no estimate and the import goes on.
            _q["next"] = _heart.lose(_from) + 1;
            saveCursor();
            next();
            return;
        }
        if (kind == :weight) { weighed(code, body); return; }
        if (code != 200) { ended(code); return; }
        if (kind == :age) {
            _q["fitness"] = PersonalForegroundReads.PersonalFitness.age(body, _from);
            if (_q["fitness"] != null) { Plan.takeAge(body, _q["fitness"][0]); }
        } else if (kind == :vo2) {
            _q["fitness"] = PersonalForegroundReads.PersonalFitness.running(body, Calendar.firstOf(_from), _to);
        } else if (kind == :hr) {
            _heart.take(_from, body, _q["next"], method(:heartTaken));
            return;
        } else {
            var batch = kind == :sleep ? PersonalForegroundReads.PersonalRanges.sleepRows(body, _from, _to) :
                PersonalForegroundReads.PersonalRanges.hrv(body, _from, _to);
            if (batch == null) { ended(PersonalReads.INVALID); return; }
            _q["batch"] = batch;
            _q["last"] = _to;
        }
        saveCursor();
        next();
    }

    private function commitFitness() {
        var value = _q["fitness"];
        if (_q["phase"] == 3) {
            // A cursor saved before an update holds the tenths alone, dated as asked.
            if (value instanceof Array) { Pages.Reads.putAge(value[0], value[1]); }
            else if (value != null) { Pages.Reads.putAge(_from, value); }
            if (_q["next"] == 0) { _q["next"] = 1; }
            else { _q["phase"] = 4; _q["next"] = Clock.month(_q["end"]) - Pages.Reads.MONTHS + 1; Store.put("fx", _now); }
        } else {
            if (value != null && !Pages.Reads.kept("vo", _from)) { Pages.Reads.put("vo", _from, value, Pages.Reads.KEEP_VO2); }
            _q["next"] = _from + 1;
        }
        _q.remove("fitness");
        saveCursor();
        report();
        next();
    }

    function heartTaken(found) as Void {
        if (!current()) { discard(); return; }
        for (var i = 0; i < found.size(); i++) { commit(found[i][0], {"rh" => found[i][1]}); }
        _q["next"] = _from + 1;
        saveCursor();
        report();
        next();
    }

    // Journal the owed settlement in the cursor, then write the day.
    private function commit(d, fields) {
        var dd = Store.dayOrNew(d);
        var change = PersonalReads.merge(dd, fields);
        var mark = false;
        if (change != PersonalReads.UNCHANGED && (_q["dirty"] == null || d < _q["dirty"])) {
            _q["dirty"] = d;
            mark = true;
        }
        if (change == PersonalReads.RECOVERY_CHANGED && (_q["recovery"] == null || d < _q["recovery"])) {
            _q["recovery"] = d;
            mark = true;
        }
        if (mark) { saveCursor(); }
        if (change != PersonalReads.UNCHANGED || Store.days().indexOf(d) < 0) { Store.putDay(d, dd); }
    }

    function commitBatch() as Void {
        if (!current()) { discard(); return; }
        var d = _q["next"];
        if (d <= _q["last"]) {
            var batch = _q["batch"];
            var k = Store.dayKey(d);
            var fields = batch[k];
            if (fields != null && fields.size() != 0) { commit(d, fields); }
            _q["next"] = d + 1;
            batch.remove(k);
            var night = _q["phase"] == 0 && fields != null && fields.hasKey("sl");
            if (night) {
                _nights++;
                _q["nights"] = _nights;
            }
            // Older imports didn't count answered days. Their cursor also advances over expired dates,
            // so it can't tell us that count after an update.
            if (_q["phase"] == 0 && _q["days"] instanceof Number) { _q["days"]++; }
            saveCursor();
            if (_q["phase"] == 0) { report(); }
            if (d < _q["last"]) { timer(method(:commitBatch)); return; }
        }
        _q.remove("batch");
        _q.remove("last");
        saveCursor();
        next();
    }

    private function timer(callback) { _timer = PersonalForegroundReads.later(_timer, callback); }

    function ended(code) {
        if (!current()) { discard(); return; }
        _status = code;
        if (code != 200) {
            _q["fail"] = [code, Connect.stamp()];
            saveCursor();
        }
        if (_q["dirty"] != null) { settle(); }
        else { completed(); }
    }

    private function settle() {
        PersonalForegroundReads.stage = [6, 0, 0];
        Store.flush();
        _from = _q["dirty"] > _floor ? _q["dirty"] : _floor;
        settleNext();
    }

    function settleNext() as Void {
        if (!current()) { discard(); return; }
        if (_from <= PersonalReads.today(_now)) {
            PersonalReads.settle(_from, true, _q["recovery"] != null && _from >= _q["recovery"]);
            _from++;
            timer(method(:settleNext));
        } else {
            _q["dirty"] = null;
            _q.remove("recovery");
            saveCursor();
            Connect.bump();
            Snap.refresh(_now, false);
            if (_status != null) { completed(); }
            else {
                report();
                next();
            }
        }
    }

    function discard() {
        PersonalForegroundReads.stage = null;
        PersonalForegroundReads.unwatchExpiry(self);
        var done = _done;
        PersonalReadJob.discard();
        if (done != null) { abandoned(done); }
    }

    // No reply at all.
    function abandoned(done) {
        var q = Store.get(PersonalForegroundReads.CURSOR);
        if (q instanceof Dictionary && q["revision"] == _revision) {
            q["fail"] = [null, Connect.stamp()];
            Store.put(PersonalForegroundReads.CURSOR, q);
        }
        done.invoke(null, _nights);
    }

    private function completed() {
        PersonalForegroundReads.stage = null;
        if (_status == 200 && current()) {
            var end = _q["end"];
            var revision = _q["rebound"] == true && end < PersonalReads.today(_now) ? null : _revision;
            if (Store.get(PersonalForegroundReads.FIRST) == null) {
                var prior = Store.get(PersonalForegroundReads.IMPORTED);
                Store.put(PersonalForegroundReads.FIRST, prior instanceof Dictionary ? prior["end"] : end);
            }
            Store.put(PersonalForegroundReads.IMPORTED, {"end" => end, "revision" => revision, "days" => _q["days"], "nights" => _nights});
            Store.drop(PersonalForegroundReads.CURSOR);
            PersonalAppHost.settleImport(Connect.stamp());
            Connect.heard();
        }
        var done = finish();
        if (done != null) { done.invoke(_status, _nights); }
    }
}

// The all-day heart rate of the nights of days `first` to `last` that have a sleep window and no
// estimate, read one local date at a time. A night's window touches one date or two, so the job
// keeps the date it read last for the night that continues into the next.
class PersonalAllDay {
    private var _first;
    private var _nights = [];
    private var _to;
    private var _last;
    private var _tz;
    private var _held = null;
    private var _values = null;
    private var _found;
    private var _todo;
    private var _taken;
    private var _night;
    private var _state;
    private var _at;
    private var _scan;
    private var _best;
    private var _timer;
    private var _tried = null;
    private var _now;
    private var _day;
    private var _done;
    // The fill's failed requests, the moment of the run asking, and the night whose failed dates it tries again.
    private var _fails = null;
    private var _run = null;
    private var _again = null;
    private var _unscored = [];
    // The readings binned and the windows searched in one callback.
    const PAIRS = 240;
    const WINDOWS = 80;

    function initialize(first, last, tz) {
        _first = first;
        _last = last;
        _tz = tz;
        for (var d = first; d <= last; d++) { _nights.add(d); }
    }

    // Adds the listed nights older than the range.
    function also(nights) {
        for (var i = 0; nights instanceof Array && i < nights.size(); i++) {
            if (nights[i] < _first) { _nights.add(nights[i]); }
        }
    }

    function avoid(fails, now) {
        _fails = fails;
        _run = now;
    }

    // Lets `wanted` name the dates of `night` whose requests failed before.
    function retry(night) { _again = night; }

    private function failedAt(d) {
        var n = _fails == null ? null : _fails[d];
        return n == null ? null : n[2];
    }

    // A date that has failed twice no longer holds the later nights back.
    private function stuck(d) { return failedAt(d) != null && _fails[d][3] > 1; }

    // Whether a night's window waits on a date that failed.
    private function waits(s) {
        for (var d = s[0]; d <= s[1]; d++) {
            var at = failedAt(d);
            if (at != null && (at == _run || _again == null || d < _again[0] || d > _again[1])) { return true; }
        }
        return false;
    }

    // [first date, last date, last failure] of the night owed an estimate that failed longest ago, not in
    // this run; null when none has failed. A night goes to the back each time one of its dates fails.
    function longestWaiting() {
        var night = null;
        var since = 0;
        for (var i = 0; i < _nights.size(); i++) {
            var s = span(_nights[i]);
            if (s == null) { continue; }
            var last = null;
            for (var d = s[0]; d <= s[1]; d++) {
                var at = failedAt(d);
                if (at != null && (last == null || at > last)) { last = at; }
            }
            if (last != null && last != _run && (night == null || last < since)) {
                night = s;
                since = last;
            }
        }
        return night == null ? null : [night[0], night[1], since];
    }

    function request(job, d) { job.get(:hr, "/wellness-service/wellness/dailyHeartRate?date=" + Clock.iso(d)); }

    // The kept nights whose all-day heart rate gave no estimate, as [night, window start, window end]:
    // a foreground-only key, which the service never loads. A night is tried for the window it had, so a
    // window that arrives late or is corrected is read again, and one that is unchanged is not.
    private function record() {
        if (_tried == null) {
            var kept = Store.get("pt");
            _tried = kept instanceof Array ? kept : [];
        }
        return _tried;
    }

    private function wasTried(d, ws, we) {
        var kept = record();
        for (var i = 0; i < kept.size(); i++) {
            if (kept[i][0] == d) { return kept[i][1] == ws && kept[i][2] == we; }
        }
        return false;
    }

    private function note(d, ws, we) {
        var old = record();
        var kept = [];
        for (var i = 0; i < old.size(); i++) {
            if (old[i][0] != d && old[i][0] > _last - Store.KEEP_DAYS) { kept.add(old[i]); }
        }
        kept.add([d, ws, we]);
        _tried = kept;
        Store.put("pt", kept);
    }

    // Whether a reply is Garmin's final word on a date: too large for the watch, not a heart rate reply at
    // all, or HTTP 400 or 404. Anything else, 401, 403, 429, 5xx and network errors included, may pass, and
    // the job ends to be tried again on a later open.
    function refused(code, body) {
        if (code == 200) { return !(body instanceof Dictionary); }
        return code == Communications.NETWORK_RESPONSE_TOO_LARGE || code == 400 || code == 404;
    }

    // Gives up on `date`: the nights whose windows touch it get no estimate and are tried for the window
    // they have. Returns the last date of those nights, which the caller reads past.
    function lose(date) {
        _held = null;
        _values = null;
        var last = date;
        for (var i = 0; i < _nights.size(); i++) {
            var d = _nights[i];
            var s = span(d);
            if (s != null && s[0] <= date && date <= s[1]) {
                if (s[1] > last) { last = s[1]; }
                var dd = Store.day(d);
                note(d, dd["ws"], dd["we"]);
            }
        }
        return last;
    }

    // The first and last local dates of night `d`'s window; null when the night has an estimate, no window
    // of at most two dates, or a window it is tried for.
    private function span(d) {
        var dd = Store.day(d);
        if (dd == null || dd["rh"] != null) { return null; }
        var ws = dd["ws"];
        var we = dd["we"];
        if (!(ws instanceof Number && we instanceof Number && we > ws) || wasTried(d, ws, we)) { return null; }
        var a = Clock.day(ws, _tz);
        var b = Clock.day(we - 1, _tz);
        return b - a <= 1 ? [a, b] : null;
    }

    // The next date to read, for the nights whose windows end on or after the date `next`: the oldest
    // date one of them still needs, which is the one before `next` for a night split across it when
    // the job has lost that date. Null when no night needs a read.
    function wanted(next) {
        var best = null;
        for (var i = 0; i < _nights.size(); i++) {
            var d = _nights[i];
            var s = span(d);
            if (s == null || s[1] < next || waits(s)) { continue; }
            var c = s[0] == _held ? s[1] : s[0];
            if (best == null || c < best) { best = c; }
        }
        return best;
    }

    // Takes the reply for `date`; `taken` is called with [night, estimate] for each night that ends on it and
    // has an estimate. A night with no estimate is left out and recorded as tried for its window. The
    // estimates take a callback or two each (`work`), so that one reply is never a watchdog's worth of
    // binning: a 24 h window of heart rate every two minutes is 1,440 readings and 700 windows to search.
    function take(date, body, next, taken) {
        var values = body["heartRateValues"];
        if (!(values instanceof Array)) { values = []; }
        var before = _held == date - 1 ? _values : null;
        _held = date;
        _values = values;
        _found = [];
        _todo = [];
        for (var i = 0; i < _nights.size(); i++) {
            var d = _nights[i];
            var s = span(d);
            if (s == null || s[1] != date || s[1] < next) { continue; }
            var night = values;
            if (s[0] != date) {
                night = before == null ? null : before.slice(null, null);
                if (night != null) { night.addAll(values); }
            }
            var dd = Store.day(d);
            // Only whole bins count, so the window is cut to them: its first bin rounded up, its last down.
            var ws = dd["ws"];
            var we = dd["we"];
            if (night != null) { _todo.add([d, night, (ws + Overnight.BIN - 1) / Overnight.BIN * Overnight.BIN, we / Overnight.BIN * Overnight.BIN, ws, we]); }
        }
        _taken = taken;
        _night = null;
        if (_todo.size() == 0) { taken.invoke(_found); } else { later(method(:work)); }
    }

    // One step of the estimates: a few hundred readings binned, or a few dozen windows searched.
    function work() as Void {
        if (_night == null) {
            if (_todo.size() == 0) {
                var taken = _taken;
                _taken = null;
                taken.invoke(_found);
                return;
            }
            _night = _todo[0];
            _todo = _todo.slice(1, null);
            _state = [new [Overnight.BINS]b, _night[3] / Overnight.BIN - 1, 0, 0, 0];
            _at = 0;
            _scan = null;
        }
        var values = _night[1];
        var ws = _night[2];
        var we = _night[3];
        var last = we / Overnight.BIN - Overnight.SPAN;
        if (_scan == null) {
            Overnight.binValues(_state, values, ws, we, _at, _at + PAIRS);
            _at += PAIRS;
            // The windows are searched in parts.
            if (_at >= values.size()) {
                _scan = ws / Overnight.BIN;
                _best = null;
            }
        } else if (_scan <= last) {
            var to = _scan + WINDOWS - 1 < last ? _scan + WINDOWS - 1 : last;
            var rh = Overnight.low(_state[0], _state[1], _scan * Overnight.BIN, (to + Overnight.SPAN) * Overnight.BIN);
            if (rh != null && (_best == null || rh < _best)) { _best = rh; }
            _scan = to + 1;
        }
        if (_scan != null && _scan > last) {
            if (_best != null) { _found.add([_night[0], _best]); }
            else { note(_night[0], _night[4], _night[5]); }
            _night = null;
        }
        later(method(:work));
    }

    private function later(step) { _timer = PersonalForegroundReads.later(_timer, step); }

    // Settles what a fill owes, a day to a timer step: sleep debt and any missing Recovery of every day from
    // the first night it filled to the last; saved scores stay. The journal ("fillSettle", the first of those
    // nights) stays until the last day is done, so a fill cut short is finished by a later open. A night still
    // owed its resting heart rate, and the days after it, wait for it; once its heart rate request has failed
    // twice it stays unscored by itself, kept only in the pending list, so that no later open settles for it
    // until its heart rate is found or given up. False when nothing can be settled.
    function settle(now, done) {
        var first = Store.get("fillSettle");
        var held = Store.get(PersonalForegroundReads.PENDING);
        var floor = _last - Store.KEEP_DAYS + 1;
        // A pending night no longer owed a heart rate read is owed its settlement.
        for (var i = 0; held instanceof Array && i < held.size(); i++) {
            var d = held[i];
            if (d >= floor && span(d) == null && (!(first instanceof Number) || d < first)) { first = d; }
        }
        if (!(first instanceof Number)) { return false; }
        Store.flush();
        var owed = [];
        _unscored = [];
        _to = _last;
        for (var i = 0; held instanceof Array && i < held.size(); i++) {
            var d = held[i];
            var s = d >= floor ? span(d) : null;
            if (s != null) {
                owed.add(d);
                if (stuck(s[0]) || stuck(s[1])) { _unscored.add(d); }
                else if (d <= _to) { _to = d - 1; }
            }
        }
        if (owed.size() > 0) { Store.put(PersonalForegroundReads.PENDING, owed); }
        else { Store.drop(PersonalForegroundReads.PENDING); }
        _now = now;
        _done = done;
        _day = first < floor ? floor : first;
        if (_day > _to) { return false; }
        later(method(:settleNext));
        return true;
    }

    function settleNext() as Void {
        if (_day <= _to) {
            if (_unscored.indexOf(_day) < 0) { PersonalReads.settle(_day, true, false); }
            else { debtOnly(_day); }
            _day++;
            later(method(:settleNext));
            return;
        }
        if (_to < _last) { Store.put("fillSettle", _to + 1); }
        else { Store.drop("fillSettle"); }
        Connect.bump();
        Snap.refresh(_now, false);
        if (_done != null) { _done.invoke(); }
    }

    private function debtOnly(d) {
        var dd = Store.readDay(Store.dayKey(d));
        if (dd == null) { return; }
        var scored = dd["rc"] != null;
        Collect.settle(d, dd, true);
        if (!scored) { dd.remove("rc"); }
        Store.putDay(d, dd);
    }
}

class PersonalFill extends PersonalReadJob {
    private var _heart;
    private var _date;
    private var _status;
    // 0 sleep, 1 HRV, 2 heart rate.
    private var _half = 0;
    private var _width = 5;
    private var _from;
    private var _to;
    private var _batch;
    private var _timer;
    // Replies for single dates the watch couldn't read: a second one ends the run.
    private var _unread = 0;

    function initialize(now, r, done, own) {
        PersonalReadJob.initialize(now, r, done, own);
        _heart = PersonalForegroundReads.fillNights(now);
    }

    function next() {
        if (!current()) { discard(); return; }
        while (_half < 2) {
            var window = PersonalForegroundReads.gap(_now, _half, _width);
            if (window == null) {
                _half++;
                _width = 30;
                // The nights just repaired are owed a heart rate too.
                if (_half == 2) { _heart = PersonalForegroundReads.fillNights(_now); }
                continue;
            }
            ask(window[0], window[1]);
            return;
        }
        _date = _heart.wanted(0);
        if (_date == null) {
            // With nothing untried left, what failed before gets its turn, so a bad date holds nothing back.
            var old = PersonalForegroundReads.overdue(_now, _heart);
            if (old != null && old[0] < 2) {
                _half = old[0];
                ask(old[1], old[1]);
                return;
            }
            if (old != null) {
                _heart.retry(old[1]);
                _date = _heart.wanted(0);
            }
        }
        if (_date == null) { ended(200); }
        else { _heart.request(self, _date); }
    }

    private function ask(from, to) {
        _from = from;
        _to = to;
        if (_half == 0) { get(:sleep, "/sleep-service/sleep/dailySleepSummariesByDate?startDate=" + Clock.iso(_from) + "&endDate=" + Clock.iso(_to)); }
        else { get(:hrv, "/hrv-service/hrv/daily/" + Clock.iso(_from) + "/" + Clock.iso(_to)); }
    }

    // A reply the watch can't take: too large for its memory, or not a body it can decode.
    private function unreadable(code) {
        return code == Communications.NETWORK_RESPONSE_OUT_OF_MEMORY || code == Communications.INVALID_HTTP_BODY_IN_NETWORK_RESPONSE;
    }

    // A failure that may belong to the dates asked, unlike the phone, the key or a rate limit.
    private function dated(code) {
        return code == Communications.NETWORK_REQUEST_TIMED_OUT || (code >= 400 && code != 401 && code != 403 && code != 429);
    }

    private function note(from, to, kind, at) {
        PersonalForegroundReads.failed(_revision, PersonalReads.today(_now), from, to, kind, at);
        _heart.avoid(PersonalForegroundReads.fails(_revision), _now);
    }

    // An answer Garmin will give again counts against each night it left missing; anything that may pass doesn't.
    // A range the watch can't take is halved until the date at fault stands alone.
    private function answered(code, body) {
        var large = unreadable(code) || code == Communications.NETWORK_RESPONSE_TOO_LARGE;
        if (large && _to > _from) {
            _width = (_to - _from + 1) / 2;
            next();
            return;
        }
        if (code != 200 && code != 204 && code != 400 && code != 404 && !large) {
            if (dated(code)) { note(_from, _to, _half, _now); }
            ended(code);
            return;
        }
        if (large) { _width = _half == 0 ? 5 : 30; }
        if (unreadable(code)) { _unread++; }
        // Which date of a range Garmin has no answer for is unknown, so none counts: each is asked by itself later.
        if (_to > _from && (code == 204 || code == 400 || code == 404)) {
            note(_from, _to, _half, _now);
            next();
            return;
        }
        var rows = null;
        if (code == 200) {
            rows = _half == 0 ? PersonalForegroundReads.PersonalRanges.sleepRows(body, _from, _to) :
                PersonalForegroundReads.PersonalRanges.hrv(body, _from, _to);
        }
        _batch = rows == null ? {} : rows;
        _date = _from;
        commitNext();
    }

    // A night to a timer step, as the import writes them.
    function commitNext() as Void {
        if (!current()) { discard(); return; }
        if (_date > _to) {
            _batch = null;
            asked();
            note(_from, _to, _half, null);
            if (_unread > 1) { ended(Communications.NETWORK_RESPONSE_OUT_OF_MEMORY); }
            else { next(); }
            return;
        }
        var fields = _batch[Store.dayKey(_date)];
        if (fields != null && PersonalForegroundReads.lacks(Store.day(_date), _half)) { repair(_date, fields); }
        _date++;
        _timer = PersonalForegroundReads.later(_timer, method(:commitNext));
    }

    // Journal what the night is then owed before writing it.
    private function repair(d, fields) {
        var dd = Store.dayOrNew(d);
        if (PersonalReads.merge(dd, fields) == PersonalReads.UNCHANGED) { return; }
        owe(d);
        if (dd["rh"] == null) {
            var pending = Store.get(PersonalForegroundReads.PENDING);
            if (!(pending instanceof Array)) { pending = []; }
            if (pending.indexOf(d) < 0) {
                pending.add(d);
                Store.put(PersonalForegroundReads.PENDING, pending);
            }
        }
        Store.putDay(d, dd);
    }

    private function asked() {
        var today = PersonalReads.today(_now);
        var old = PersonalForegroundReads.asks(_revision);
        var keys = old.keys();
        var kept = {};
        for (var i = 0; i < keys.size(); i++) {
            if (keys[i] > today - Store.KEEP_DAYS) { kept[keys[i]] = old[keys[i]]; }
        }
        for (var d = _from; d <= _to; d++) {
            if (!PersonalForegroundReads.lacks(Store.day(d), _half)) { continue; }
            var n = kept[d];
            if (n == null) { n = [0, null, 0, null]; }
            if (n[_half * 2 + 1] != today) {
                n[_half * 2]++;
                n[_half * 2 + 1] = today;
                kept[d] = n;
            }
        }
        if (kept.size() > 0) { Store.put(PersonalForegroundReads.ASKS, [_revision, kept]); }
        else { Store.drop(PersonalForegroundReads.ASKS); }
    }

    // The settlement of a night goes in the fill's own journal, never the service's.
    private function owe(d) {
        var first = Store.get("fillSettle");
        if (!(first instanceof Number) || d < first) { Store.put("fillSettle", d); }
    }

    function received(kind, code, body) {
        if (kind != :hr) { answered(code, body); return; }
        if (_heart.refused(code, body)) {
            note(_date, _date, 2, null);
            _heart.lose(_date);
            next();
            return;
        }
        if (code != 200) {
            // No estimate is given up for these: the date is tried again after the others.
            if (code == 204 || unreadable(code) || dated(code)) { note(_date, _date, 2, _now); }
            if (unreadable(code)) { _unread++; }
            if (code == 204 || (unreadable(code) && _unread < 2)) { next(); }
            else { ended(code); }
            return;
        }
        note(_date, _date, 2, null);
        _heart.take(_date, body, 0, method(:taken));
    }

    function taken(found) as Void {
        if (!current()) { discard(); return; }
        for (var i = 0; i < found.size(); i++) { commit(found[i][0], found[i][1]); }
        next();
    }

    private function commit(d, rh) {
        owe(d);
        var dd = Store.dayOrNew(d);
        dd["rh"] = rh;
        Store.putDay(d, dd);
    }

    function ended(code) {
        if (!current()) { discard(); return; }
        _status = code;
        _heart.avoid(PersonalForegroundReads.fails(_revision), _now);
        if (!_heart.settle(_now, method(:settled))) { completed(); }
    }

    function settled() as Void {
        if (!current()) { discard(); return; }
        completed();
    }

    function discard() {
        PersonalForegroundReads.unwatchExpiry(self);
        var done = _done;
        PersonalReadJob.discard();
        if (done != null) { abandoned(done); }
    }

    function abandoned(done) { done.invoke(null); }

    private function completed() {
        var done = finish();
        if (done != null) { done.invoke(_status); }
    }
}
}
