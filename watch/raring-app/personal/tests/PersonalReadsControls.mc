import Toybox.Communications;
import Toybox.Lang;
import Toybox.Timer;

module PersonalReadsControls {
    function run(done) { new PersonalReadsControlRun(done).run(); }
}

// Holds the real SDK callback until the test advances the clock or delivers a reply.
class PersonalDeferredTransport {
    var url;
    var options;
    var reply;
    var count = 0;
    var onRequest;

    function invoke(path, params, opts, callback) {
        url = path;
        options = opts;
        reply = callback;
        count++;
        if (onRequest != null) {
            var notify = onRequest;
            onRequest = null;
            notify.invoke();
        }
    }

    function deliver(code, body) {
        var cb = reply;
        reply = null;
        cb.invoke(code, body);
    }
}

class PersonalReadsControlRun {
    private var _done;
    private var _net;
    private var _now;
    private var _day;
    private var _code;
    private var _calls = 0;
    private var _recovery;
    private var _step = 0;
    private var _timer;

    function initialize(done) {
        _done = done;
        _now = PersonalCheckData.morningTime();
        _day = PersonalReads.today(_now);
        _net = new PersonalDeferredTransport();
        Connect.transport = _net;
        Connect.clock = _now;
    }

    function check(ok, reason) {
        if (!ok) { PersonalCheckData.fail(reason); }
        return ok;
    }

    function done(code, count) { _code = code; _calls++; }
    function ageDone(code) { done(code, null); }

    function seed(revision) {
        Store.put(PersonalReads.KEY, {"version" => 1, "revision" => revision, "key" => PersonalFixture.key()});
    }

    function tick(seconds) { Connect.clock += seconds; }
    function nothing(t) {
        return !PersonalReads.morning(t, null, false, true) && !(PersonalForegroundReads.due(t, true) && PersonalReads.ready(t) != null) &&
            !PersonalForegroundReads.sync(t, null, false, true) && !PersonalForegroundReads.weekly(t, null, false, true) &&
            !PersonalForegroundReads.history(t, null, null, false, true, false);
    }

    // A sync that has to fetch its token first; bearerIsKept() covers the reuse.
    function begin() {
        Store.drop(PersonalReads.BEARER);
        return again();
    }
    function again() { return PersonalForegroundReads.sync(Connect.clock, method(:done), false, true); }

    // One token serves later jobs: an expired job's reply can't remove it, and one Garmin refuses is
    // erased, so the next job asks for a new one.
    function bearerIsKept() {
        var bearer = "Bearer " + PersonalFixture.token();
        var token = PersonalReads.HOST + PersonalReads.TOKEN;
        tick(60);
        if (!check(begin(), "bearer control refused")) { return false; }
        _net.deliver(200, PersonalFixture.token());
        var first = Store.get(PersonalReads.BEARER);
        var stale = _net.reply;
        if (!check(first instanceof Array && bearer.equals(first[2]) && bearer.equals(_net.options[:headers]["Authorization"]),
                "first read did not send the stored bearer")) { return false; }
        tick(121);
        if (!check(again() && !_net.url.equals(token) && bearer.equals(_net.options[:headers]["Authorization"]),
                "a later job did not reuse the token")) { return false; }
        stale.invoke(500, null);
        if (!check(Store.get(PersonalReads.BEARER) != null, "an expired job removed the token")) { return false; }
        _net.deliver(401, null);
        if (!check(_code == 401 && !PersonalReads.stopped() && Store.get(PersonalReads.BEARER) == null, "a refused kept token was not erased")) { return false; }
        tick(121);
        if (!check(again() && _net.url.equals(token), "the next job did not fetch a new token")) { return false; }
        _net.deliver(500, null);
        return true;
    }

    function run() {
        if ("controls-resume".equals(PersonalFixture.mode())) { restart(); return; }
        if (!check(nothing(_now) && _net.count == 0 && !PersonalReads.stopped(), "unconnected app attempted an account read")) { return; }
        seed(1);
        Source.stepsFeed = 0;
        var start = Clock.start(_day, 0);
        var rules = [[3 * 3600, PersonalReads.OTHER_GAP], [5 * 3600, PersonalReads.MORNING_GAP],
            [13 * 3600, PersonalReads.OTHER_GAP]];
        for (var i = 0; i < rules.size(); i++) {
            var at = start + rules[i][0];
            Store.put("ga", at);
            if (!check(PersonalForegroundReads.due(at + PersonalReads.OPEN_GAP, true) && !PersonalForegroundReads.due(at + PersonalReads.OPEN_GAP - 1, true) &&
                    !PersonalForegroundReads.due(at + rules[i][1] - 1, false) && PersonalForegroundReads.due(at + rules[i][1], false),
                    "asks are not spaced by the time of day")) { return; }
        }
        // An ask that was never answered holds nothing up.
        Store.put("ga", -(start + 5 * 3600));
        if (!check(PersonalForegroundReads.due(start + 5 * 3600 + 1, false), "an unanswered ask held the next one up")) { return; }
        Store.putDay(_day, {"rh" => 51, "hv" => 51});
        Store.put("personalMorning", _day);
        Store.drop("ga");
        if (!check(PersonalForegroundReads.due(_now, false), "HRV alone was treated as complete")) { return; }
        Store.putDay(_day, {"rh" => 51, "hv" => 51, "sl" => 400, "nd" => 480});
        if (!check(!PersonalForegroundReads.due(_now, false), "complete morning polled")) { return; }
        Store.drop("personalMorning");

        if (!check(begin() && _net.count == 1, "first job refused")) { return; }
        var expired = _net.reply;
        tick(120);
        if (!check(!begin(), "held job expired early")) { return; }
        tick(1);
        if (!check(begin(), "stale job did not recover")) { return; }
        expired.invoke(401, null);
        if (!check(_code == null && _calls == 1 && !PersonalReads.stopped() && !begin() && _net.count == 2, "stale callback changed the new job")) { return; }
        _net.deliver(200, "bad..token");
        if (!check(_code == PersonalReads.INVALID && _calls == 2 && _net.count == 2 && !PersonalReads.stopped(), "malformed token reached a read")) { return; }
        tick(59);
        if (!check(!begin(), "request gap is too short")) { return; }
        tick(1);
        if (!check(Connect.admit(Connect.clock) && PersonalForegroundReads.sync(Connect.clock, method(:done), true, false), "held admission failed")) { return; }
        _net.deliver(403, null);
        if (!check(_code == 403 && !PersonalReads.stopped() && Store.get("gh") != null, "token 403 changed key or released held gate")) { return; }
        Connect.free();

        tick(60);
        if (!check(begin(), "offline job refused")) { return; }
        _net.deliver(Communications.BLE_NO_DATA, null);
        if (!check(!PersonalReads.stopped() && Store.get("gh") == null && _code == Communications.BLE_NO_DATA, "offline stopped sync or leaked the gate")) { return; }
        tick(60);
        if (!check(begin(), "GET control refused")) { return; }
        _net.deliver(200, PersonalFixture.token());
        var get = _net.reply;
        _net.deliver(401, null);
        get.invoke(429, null);
        if (!check(_code == 401 && !PersonalReads.stopped() && Store.get("gb") == null, "GET or duplicate callback changed the connection")) { return; }
        Log.capture = [];
        var bearerKept = bearerIsKept();
        var lines = Log.capture;
        Log.capture = null;
        if (!bearerKept) { return; }
        if (!logsCarryFreeMemory(lines)) { return; }
        tick(60);
        if (!check(begin(), "stale token control refused")) { return; }
        var completions = _calls;
        tick(121);
        _net.deliver(401, null);
        if (!check(_code == null && _calls == completions + 1 && !PersonalReads.stopped(), "expired token reply stopped sync")) { return; }
        if (!check(begin(), "throttle control refused")) { return; }
        _net.deliver(429, null);
        tick(1799);
        var count = _net.count;
        if (!check(nothing(Connect.clock) && _net.count == count, "throttle not shared across entry points")) { return; }
        tick(1);
        if (!check(begin(), "throttle survived its boundary")) { return; }
        _net.deliver(200, PersonalFixture.token());
        if (!check(sleepWindow(_day, 1), "morning did not start with today's sleep")) { return; }
        _net.deliver(200, repeatSleep(_day));
        _net.deliver(Communications.NETWORK_RESPONSE_OUT_OF_MEMORY, null);
        var kept = Store.day(_day);
        if (!check(_code == -403 && !PersonalReads.stopped() && kept["sl"] == 420 && kept["rh"] == 51 && kept["hv"] == 51 &&
                Store.day(_day - 1) == null, "allocation failure overwrote good observations")) { return; }

        tick(60);
        if (!check(begin(), "revision control refused")) { return; }
        seed(2);
        _net.deliver(401, null);
        if (!check(!PersonalReads.stopped() && _code == null, "prior revision reply changed the committed key")) { return; }
        tick(121);
        if (!check(PersonalForegroundReads.history(Connect.clock, method(:done), null, false, true, false), "history control refused")) { return; }
        _net.deliver(200, PersonalFixture.token());
        var first = _day - 59;
        if (!check(sleepWindow(first, 5), "incorrect first sleep window")) { return; }
        _net.deliver(-402, null);
        if (!check(sleepWindow(first, 2), "incorrect two-day retry window")) { return; }
        _net.deliver(-402, null);
        if (!check(sleepWindow(first, 1), "incorrect single-day retry window")) { return; }
        _net.deliver(-402, null);
        var q = Store.get(PersonalForegroundReads.CURSOR);
        if (!check(_code == -402 && q["next"] == first && q["width"] == 1 && Store.day(first) == null,
                "oversized single night advanced cursor")) { return; }
        tick(60);
        Store.drop(PersonalReads.BEARER);
        if (!check(PersonalForegroundReads.history(Connect.clock, method(:throttled), null, false, true, false), "history restart refused")) { return; }
        _net.deliver(200, PersonalFixture.token());
        if (!check(sleepWindow(first, 1), "history lost narrowed window")) { return; }
        _net.deliver(200, [{"calendarDate" => Clock.iso(first), "sleepTimeSeconds" => 25200}]);
        _net.deliver(429, null);
    }

    // Each request line says how much memory was left, and never carries a credential.
    function logsCarryFreeMemory(lines) {
        var net = 0;
        for (var i = 0; i < lines.size(); i++) {
            var line = lines[i];
            if (line.find("NET personal ") != 0) { continue; }
            net++;
            var at = line.find(" free=");
            var digits = at == null ? "" : line.substring(at + 6, line.length());
            if (!check(at != null && digits.length() > 0 && digits.toNumber() != null && digits.toNumber().toString().equals(digits),
                    "a NET personal line has no free= memory count")) { return false; }
            if (!check(line.find(PersonalFixture.key()) == null && line.find(PersonalFixture.token()) == null &&
                    line.find("Bearer") == null && line.find("ApiKey") == null, "a NET personal line carries a credential")) { return false; }
        }
        return check(net >= 3, "too few NET personal lines to check free=");
    }

    function sleepWindow(first, width) {
        return _net.url.equals(PersonalReads.HOST + "/sleep-service/sleep/dailySleepSummariesByDate?startDate=" +
            Clock.iso(first) + "&endDate=" + Clock.iso(first + width - 1));
    }

    function throttled(code, nights) as Void {
        if (!check(code == 429 && nights == 1, "wrong history throttle completion")) { return; }
        var q = Store.get(PersonalForegroundReads.CURSOR);
        var first = _day - 59;
        if (!check(q["next"] == first + 1 && q["end"] == _day && Store.day(first)["sl"] == 420,
                "throttled history lost its durable boundary")) { return; }
        tick(1800);
        Store.drop(PersonalReads.BEARER);
        if (!check(PersonalForegroundReads.history(Connect.clock, method(:done), null, false, true, false), "history could not retry")) { return; }
        _net.deliver(401, null);
        var requests = _net.count;
        tick(60);
        if (!check(PersonalReads.stopped() && nothing(Connect.clock) && _net.count == requests &&
                Store.get(PersonalForegroundReads.CURSOR)["next"] == first + 1 && Store.get(PersonalReads.KEY)["revision"] == 2,
                "definitive denial did not retain history and stop all reads")) { return; }
        // Record the journal image between the day write and the cursor advance.
        var day = _day - 1;
        var key = Store.dayKey(day);
        var fields = {"sl" => 420};
        Store.put("personalControlCut", {"end" => _day, "first" => first, "next" => day, "dirty" => day,
            "last" => day, "batch" => {key => fields}, "width" => 1, "phase" => 0, "revision" => 3, "recovery" => day});
        var dd = Store.dayOrNew(day);
        dd["sl"] = fields["sl"];
        Store.putDay(day, dd);
        Store.put("personalControlClock", Connect.clock);
        _done.invoke(true);
    }

    function restart() {
        var oldTime = Store.get("personalControlClock");
        if (!check(oldTime instanceof Number, "cold restart did not load the test clock")) { return; }
        if (!check(Connect.backedOff(oldTime - 61) && !Connect.backedOff(oldTime - 60), "cold restart lost shared throttle")) { return; }
        Connect.clock = oldTime + Clock.DAY * 3;
        var q = Store.get(PersonalForegroundReads.CURSOR);
        var first = _day - 59;
        var saved = Store.day(first);
        if (!check(PersonalReads.stopped() && nothing(Connect.clock) && _net.count == 0 && q instanceof Dictionary &&
                q["next"] == first + 1 && saved instanceof Dictionary && saved["sl"] == 420,
                "cold restart lost rejection or progress")) { return; }
        seed(3);
        if (!check(!PersonalReads.stopped() && PersonalForegroundReads.history(Connect.clock, method(:done), null, false, true, false),
                "verified revision did not unblock history")) { return; }
        q = Store.get(PersonalForegroundReads.CURSOR);
        if (!check(q["end"] == _day && q["revision"] == 3 && Store.get(PersonalReads.STOPPED) == null,
                "renewal did not rebind the original cursor")) { return; }
        _net.deliver(200, PersonalFixture.token());
        // Three days on, the oldest date the watch still keeps is 60 before today.
        if (!check(sleepWindow(first + 2, 1), "rolling retention used expired dates")) { return; }
        _net.deliver(-403, null);
        if (!check(_code == -403 && Store.get(PersonalForegroundReads.CURSOR)["next"] == first + 2 && !PersonalReads.stopped(),
                "failed renewal read advanced cursor or stopped sync")) { return; }
        tick(60);
        var now = Connect.clock;
        Store.drop(PersonalReads.BEARER);
        if (!check(PersonalForegroundReads.weekly(now, method(:ageDone), false, true), "renewal weekly refused")) { return; }
        _net.deliver(200, PersonalFixture.token());
        _net.deliver(200, {"lastUpdated" => Clock.iso(_day + 3), "fitnessAge" => 43.5});
        if (!check(_code == 200 && Store.get("fa")["days"][0][1] == 435, "renewal weekly did not save")) { return; }
        if (!check(!PersonalForegroundReads.weekly(now + Pages.Reads.WEEK - 1, null, false, true), "weekly reads too early")) { return; }
        Connect.clock = now + Pages.Reads.WEEK;
        if (!check(PersonalForegroundReads.weekly(Connect.clock, method(:ageDone), false, true), "weekly boundary refused")) { return; }
        _net.deliver(403, null);
        if (!check(!PersonalReads.stopped(), "ambiguous token forbidden stopped sync")) { return; }
        nightJournal();
    }

    function nightJournal() {
        // Restore the alternate durable image without patching the production Store.
        tick(60);
        var cut = Store.get("personalControlCut");
        if (!check(cut instanceof Dictionary, "missing interrupted journal on disk")) { return; }
        Store.put(PersonalForegroundReads.CURSOR, cut);
        Store.drop(PersonalReads.BEARER);
        if (!check(PersonalForegroundReads.history(Connect.clock, method(:journalStopped), null, false, true, false),
                "interrupted day did not resume")) { return; }
        _net.deliver(200, PersonalFixture.token());
        var saved = Store.day(_day - 1);
        if (!check(sleepWindow(_day, 1) && saved["sl"] == 420 && !saved.hasKey("rh"),
                "journal replay fetched a committed day or overwrote its readings")) { return; }
        _net.deliver(Communications.BLE_CONNECTION_UNAVAILABLE, null);
    }

    function journalStopped(code, nights) {
        if (!check(code == Communications.BLE_CONNECTION_UNAVAILABLE && Store.get(PersonalForegroundReads.CURSOR)["next"] == _day,
                "journal did not advance after the committed day")) { return; }
        fitnessResume();
    }

    function fitnessResume() {
        tick(60);
        var end = PersonalReads.today(Connect.clock);
        var month = Clock.month(end);
        Pages.Reads.put("vo", month - 1, 43, Pages.Reads.KEEP_VO2);
        // A cold cursor can have the decoded reply and the destination write,
        // but not the next-work write. Neither requires another month request.
        Store.put(PersonalForegroundReads.CURSOR, {"end" => end, "first" => end - 59, "next" => month - 1,
            "revision" => 3, "phase" => 4, "width" => 1, "dirty" => null, "fitness" => 54});
        Store.drop(PersonalReads.BEARER);
        if (!check(PersonalForegroundReads.history(Connect.clock, method(:done), null, false, true, false), "journaled month not resumed")) { return; }
        _net.deliver(200, PersonalFixture.token());
        var first = Calendar.firstOf(month);
        if (!check(_net.url.equals(PersonalReads.HOST + "/metrics-service/metrics/maxmet/daily/" + Clock.iso(first) +
                "/" + Clock.iso(end) + "?sport=RUNNING"), "replayed a completed month or used non-calendar bounds")) { return; }
        _net.deliver(200, [{"generic" => {"calendarDate" => Clock.iso(first), "vo2MaxValue" => 48}}]);
        if (!check(_net.url.equals(PersonalReads.HOST + Weight.PATH + Clock.iso(end - Weight.CHUNK + 1) + "/" + Clock.iso(end) +
                "?includeAll=false"), "weight did not follow VO2 max")) { return; }
        var weighed = 0;
        for (; _net.reply != null && weighed < 9; weighed++) { _net.deliver(200, {"dailyWeightSummaries" => []}); }
        if (!check(weighed == 8, "weight import did not cover its window once")) { return; }
        var vo = Store.get("vo");
        if (!check(_code == 200 && vo.size() == 2 && vo[0][1] == 43 && vo[1][1] == 48 &&
                Store.get(PersonalForegroundReads.CURSOR) == null, "running import overwrote a native point")) { return; }
        tick(60);
        Store.drop(PersonalReads.BEARER);
        if (!check(!PersonalForegroundReads.history(Connect.clock, null, null, false, true, false) &&
                PersonalForegroundReads.history(Connect.clock, method(:done), null, false, true, true), "completed dates replayed without Read again")) { return; }
        _net.deliver(200, PersonalFixture.token());
        if (!check(sleepWindow(end - 59, 5), "Read again did not reset the import range")) { return; }
        _net.deliver(Communications.BLE_CONNECTION_UNAVAILABLE, null);
        // Clipped windows must shrink by the size that was actually requested.
        var q = Store.get(PersonalForegroundReads.CURSOR);
        q["next"] = end - 1;
        Store.put(PersonalForegroundReads.CURSOR, q);
        tick(60);
        Store.drop(PersonalReads.BEARER);
        if (!check(PersonalForegroundReads.history(Connect.clock, method(:done), null, false, true, false), "last two nights retry refused")) { return; }
        _net.deliver(200, PersonalFixture.token());
        if (!check(sleepWindow(end - 1, 2), "history did not clip to the last two dates")) { return; }
        _net.deliver(-402, null);
        if (!check(sleepWindow(end - 1, 1), "history repeated a clipped two-date window")) { return; }
        _net.deliver(-402, null);
        q = Store.get(PersonalForegroundReads.CURSOR);
        q["width"] = 5;
        q["next"] = end;
        Store.put(PersonalForegroundReads.CURSOR, q);
        tick(60);
        Store.drop(PersonalReads.BEARER);
        if (!check(PersonalForegroundReads.history(Connect.clock, method(:done), null, false, true, false), "last night retry refused")) { return; }
        _net.deliver(200, PersonalFixture.token());
        if (!check(sleepWindow(end, 1), "history did not clip its last window")) { return; }
        _net.deliver(-402, null);
        if (!check(_code == -402 && _net.reply == null && Store.get(PersonalForegroundReads.CURSOR)["next"] == end,
                "history retried a clipped single-date response")) { return; }
        recoveryAcrossRetention();
    }

    function repeatSleep(day) {
        return [{"calendarDate" => Clock.iso(day), "sleepTimeSeconds" => 25200,
            "sleepNeed" => {"actual" => 420, "baseline" => 420}}];
    }

    function recoveryAcrossRetention() {
        tick(60);
        _day = PersonalReads.today(Connect.clock);
        var yesterday = _day - 1;
        // Today's save drops the oldest of yesterday's sixty prior nights.
        for (var d = _day - 61; d < yesterday; d++) {
            Store.putDay(d, {"hv" => d < _day - 31 ? 40 : 64, "rh" => 52, "sl" => 420, "nd" => 420, "nb" => 420});
        }
        var night = {"hv" => 64, "sl" => 420, "nd" => 420, "nb" => 420};
        Collect.settle(yesterday, night, true);
        Store.putDay(yesterday, night);
        _recovery = night["rc"];
        if (!check(_recovery != null && begin(), "scored night or Sync now missing")) { return; }
        _net.deliver(200, PersonalFixture.token());
        _net.deliver(200, []);
        _net.deliver(200, {"hrvSummaries" => [{"calendarDate" => Clock.iso(_day), "lastNightAvg" => 64}]});
        _net.deliver(200, repeatSleep(yesterday));
        _net.deliver(200, {"hrvSummaries" => [{"calendarDate" => Clock.iso(yesterday), "lastNightAvg" => 64}]});
        if (!check(_net.url.equals(PersonalReads.HOST + Weight.PATH + Clock.iso(_day - Weight.CHUNK) + "/" + Clock.iso(_day) +
                "?includeAll=false"), "Sync now did not read weight after the nights")) { return; }
        _net.deliver(200, {"dailyWeightSummaries" => []});
        var recomputed = {"hv" => 64, "sl" => 420, "nd" => 420, "nb" => 420};
        Collect.settle(yesterday, recomputed, true);
        if (!check(_code == 200 && Store.day(_day)["hv"] == 64 && !Store.day(_day).hasKey("rh") && Store.day(_day - 61) == null &&
                recomputed["rc"] != null && recomputed["rc"] != _recovery, "retention control did not change the baseline")) { return; }
        if (!check(Store.day(yesterday)["rc"] == _recovery, "unchanged morning reply rewrote saved Recovery")) { return; }
        // History was interrupted after writing today's inputs but before settling them.
        Store.putDay(_day, {"hv" => 64, "rh" => 52, "sl" => 420, "nd" => 420, "nb" => 480});
        Store.put(PersonalForegroundReads.CURSOR, {"end" => _day, "first" => _day - 59, "next" => _day + 1,
            "revision" => 3, "phase" => 2, "width" => 5, "dirty" => _day, "recovery" => _day});
        tick(60);
        Store.drop(PersonalReads.BEARER);
        if (!check(PersonalForegroundReads.history(Connect.clock, method(:repeatStopped), null, false, true, true), "Recovery Read again refused")) { return; }
        _net.deliver(200, PersonalFixture.token());
        _net.onRequest = method(:repeatNext);
        _net.deliver(200, repeatSleep(_day - 59));
    }

    function repeatNext() {
        // The first window committed unchanged fields; a failed second window ends the pass.
        _net.deliver(Communications.BLE_CONNECTION_UNAVAILABLE, null);
    }

    function repeatStopped(code, nights) {
        if (!check(code == Communications.BLE_CONNECTION_UNAVAILABLE && nights == 1 &&
                Store.day(_day - 1)["rc"] == _recovery, "unchanged Read again rewrote saved Recovery")) { return; }
        var settled = Store.day(_day);
        if (!check(settled["rc"] != null && settled["sdb"] == 30, "Read again lost pending Recovery and sleep debt")) { return; }
        tick(60);
        allDay();
    }

    // A night's window and an invented heart rate for it: 58-68 bpm by the minute, 9 lower for 30 minutes.
    const NIGHT_START = 1797291807;
    const NIGHT_END = 1797317367;
    const NIGHT_FIRST = 1797288240;

    function nightHr(t) {
        return 58 + (t / 60 * 7) % 11 - (t >= NIGHT_START + 9000 && t < NIGHT_START + 10800 ? 9 : 0);
    }

    // Garmin's pairs for the night on the two-minute grid, with a kind of damage (see the cases below).
    function nightPairs(kind) {
        var pairs = [];
        for (var t = NIGHT_FIRST; t < NIGHT_END + 3600; t += 120) {
            var b = t / 120;
            var dip = t >= NIGHT_START + 9000 && t < NIGHT_START + 10800;
            var bpm = nightHr(t);
            if (kind == 3 && t >= NIGHT_START + 9360 && t < NIGHT_START + 10320) { continue; }
            if (kind == 4 || ((kind == 1 || kind == 2 || kind == 5) && dip && b % 5 == 0)) { bpm = null; }
            else if (kind == 2 && dip && b % 5 == 1) { bpm = b % 2 == 1 ? 255 : 12; }
            else if (kind == 5 && (t < NIGHT_START || t >= NIGHT_END)) { bpm = 30; }
            pairs.add([t.toLong() * 1000, bpm]);
        }
        return pairs;
    }

    // One step per timer event: each reads a day of heart rate, which the watchdog allows one at a time.
    function allDay() {
        if (_timer == null) { _timer = new Timer.Timer(); }
        _timer.start(method(:allDayStep), 50, false);
    }

    function allDayStep() as Void {
        var n = _step;
        _step++;
        if (n < 4 ? !sameAsTheWatch(60 + n / 2 * 60, n % 2 == 1) : n < 9 ? !damaged(n - 4) : n == 9 ? !coverOfTwelveBins() : !notReadings(n - 10)) { return; }
        if (n < 12) { allDay(); } else { _done.invoke(true); }
    }

    // Both sources see the same heart rate and must give the same estimate, however the readings fall
    // in the bins. The expected 54 comes from the independent reference.
    function sameAsTheWatch(step, garmin) {
        var rh;
        if (garmin) {
            var pairs = [];
            for (var t = NIGHT_FIRST; t < NIGHT_END + 3600; t += step) { pairs.add([t.toLong() * 1000, nightHr(t)]); }
            rh = estimate(pairs, NIGHT_START, NIGHT_END);
        } else {
            Overnight.open();
            for (var t = NIGHT_FIRST; t < NIGHT_END + 3600; t += step) { Overnight.add(t, nightHr(t)); }
            Overnight.roll();
            rh = Overnight.low(Overnight._ring, Overnight._top, NIGHT_START, NIGHT_END);
            Overnight._ring = null;
        }
        return check(rh == 54, "all-day estimate differs from the watch's on the same heart rate " + step + (garmin ? " from Garmin" : " from the watch"));
    }

    // The estimate the service's rule gives Garmin's pairs for a window, binned in one go.
    function estimate(pairs, ws, we) {
        if (!(ws instanceof Number && we instanceof Number)) { return null; }
        var held = [new [Overnight.BINS]b, (we + Overnight.BIN - 1) / Overnight.BIN - 1, 0, 0, 0];
        Overnight.binValues(held, pairs, ws, we, 0, pairs.size());
        return Overnight.low(held[0], held[1], ws, we);
    }

    // Nulls, readings out of range, a gap and heart rate outside the window; the expected values come
    // from the independent reference.
    function damaged(i) {
        var cases = [[1, 54], [2, 58], [3, 60], [4, null], [5, 54]];
        return check(estimate(nightPairs(cases[i][0]), NIGHT_START, NIGHT_END) == cases[i][1], "all-day nulls and gaps case " + cases[i][0]);
    }

    // Twelve of fifteen bins qualify a window of 30 minutes; eleven do not.
    function coverOfTwelveBins() {
        var start = 1797292800;
        for (var nulls = 3; nulls <= 4; nulls++) {
            var pairs = [];
            for (var b = 0; b < 15; b++) { pairs.add([(start + b * 120).toLong() * 1000, b < nulls ? null : 60 + b % 3]); }
            if (!check(estimate(pairs, start, start + 1800) == (nulls == 3 ? 61 : null), "all-day cover of twelve bins " + nulls)) { return false; }
        }
        return true;
    }

    // What is not a reading is skipped, and a window that is no night has no estimate.
    function notReadings(i) {
        var pairs = nightPairs(1);
        pairs.addAll([[1], "reading", null, [1797300000000L, "70"], [1797300000000L, 70.5], [1797300000000.0, 70], [1797300000000L, 70, 1]]);
        if (i == 0) {
            return check(estimate(pairs, NIGHT_START, NIGHT_END) == 54 && estimate([], NIGHT_START, NIGHT_END) == null,
                "all-day estimate used something that is not a reading");
        }
        if (i == 1) { return check(estimate(pairs, NIGHT_START, NIGHT_START + 90000) == null, "all-day estimate for a day-long window"); }
        return check(estimate(pairs, NIGHT_END, NIGHT_START) == null && estimate(pairs, null, NIGHT_END) == null &&
            estimate(pairs, NIGHT_START, 1.5) == null, "all-day estimate for a reversed or missing window");
    }
}
