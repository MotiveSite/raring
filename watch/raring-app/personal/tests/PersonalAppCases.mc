import Toybox.Application;
import Toybox.Application.Properties;
import Toybox.Communications;
import Toybox.Lang;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;

// Whether the one night the fill tried without an estimate is `d`.
function onlyTried(d) {
    var tried = Store.get("pt");
    return tried instanceof Array && tried.size() == 1 && tried[0][0] == d;
}

// When Garmin was last read, from the account's last-read record.
function lastReadAt() {
    var last = Store.get("gz");
    return last == null ? null : Clock.start(last[0], Clock.offset(Nav.now())) + last[1];
}

class PersonalFixturePort extends PersonalAppHost.PersonalAppPort {
    private var _badReadback = false;

    function initialize() { PersonalAppHost.PersonalAppPort.initialize(); }

    function requestPhone() { PersonalAppCases.phoneIntent(PersonalAppHost.KeyFlow.KEY_PAGE); }

    function writeAccepted(record) {
        var written = PersonalAppHost.KeyStorage.writeAccepted(record);
        _badReadback = PersonalAppCases.gate(1) && PersonalAppCases._gateRound == 3;
        return written;
    }

    function readAccepted() {
        if (_badReadback) {
            _badReadback = false;
            throw new Lang.Exception();
        }
        return PersonalAppHost.KeyStorage.readAccepted();
    }

}

class PersonalRefusalCheck extends PersonalCheckTransport {
    private var _refused = 0;

    function run() {
        var options = {:method => Communications.HTTP_REQUEST_METHOD_POST,
            :headers => {"Authorization" => "ApiKey " + PersonalFixture.key()},
            :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_TEXT_PLAIN};
        invoke("https://personal.connectapi.garmin.com.invalid" + TOKEN, null, options, null);
        invoke(HOST + TOKEN + "?redirect=1", null, options, null);
        invoke(HOST + TOKEN, {"extra" => true}, options, null);
        options[:headers]["extra"] = "invented";
        invoke(HOST + TOKEN, null, options, null);
        options[:headers].remove("extra");
        options[:headers]["Authorization"] = "Basic invented";
        invoke(HOST + TOKEN, null, options, null);
        options[:headers]["Authorization"] = "ApiKey " + PersonalFixture.key();
        options[:method] = Communications.HTTP_REQUEST_METHOD_GET;
        invoke(HOST + TOKEN, null, options, null);
        return _refused == 6;
    }

    function refused(callback) { _refused++; }
}

class PersonalSleepSetup extends WatchUi.View {
    function initialize() { View.initialize(); }
    function onUpdate(dc) { dc.clear(); PersonalAppCases.mark("sleep-setup"); }
}

module PersonalAppCases {
    const NOW = 1797408000;
    var intent = false;
    var posts = 0;
    var gets = 0;
    // Weight reads, counted apart so the night reads' counts stay their own.
    var weighs = 0;
    var _observer;
    var _stage = 0;
    var _leftImport = false;
    var _reopened = false;
    var _phase = 0;
    var _gateRound = 0;
    var _gateState = null;
    var _staleReply = null;
    var _progressCount = false;
    var _failedReplacement = false;
    var _goalsSeen = false;

    function port() { return new PersonalFixturePort(); }
    function history(i) { return PersonalFixture.scenario().equals("history-and-renewal") && _phase == i; }
    function syncStopRenewal() { return PersonalFixture.scenario().equals("sync-stop-renewal"); }
    function freshInstall() { return PersonalFixture.scenario().equals("fresh-install"); }
    function isolation() { return PersonalFixture.scenario().equals("isolation"); }
    function weekly() { return PersonalFixture.scenario().equals("foreground-weekly"); }
    function missed() { return PersonalFixture.scenario().equals("missed-night"); }
    function midnight() { return PersonalFixture.scenario().equals("history-across-midnight"); }
    function fill() { return PersonalFixture.scenario().equals("fill-on-open"); }
    function gate(i) { return PersonalFixture.scenario().equals("gate-and-results") && _phase == i; }
    function competition(i) { return PersonalFixture.scenario().equals("gate-competition") && _phase == i; }
    function coldSave() { return PersonalFixture.scenario().equals("first-save-closed") && _phase == 1; }
    function firstSetup() { return coldSave() || history(0) || PersonalFixture.scenario().equals("first-save-open"); }
    function arm() { return (PersonalFixture.scenario().equals("first-save-closed") && _phase == 0); }

    function phoneIntent(url) {
        require("https://connect.garmin.com/app/settings/personalApiToken".equals(url), "phone intent");
        intent = true;
    }

    function require(ok, name) { if (!ok) { System.println("PERSONAL FAIL " + name); } }
    function mark(name) { System.println("APP " + name); }
    function noPulse(from, now) { return null; }
    function noActivities() { return null; }

    function closed() {
        var scenario = PersonalFixture.scenario();
        return scenario.find("closed-") == 0;
    }

    function prepare() {
        _phase = Store.get("fixturePhase");
        if (_phase == null) {
            _phase = 0;
            // A closed turn can leave a save for the foreground to find.
            if (Store.get("fixtureTurn") == null) { Properties.setValue(PersonalAppHost.KeyStorage.PROPERTY, ""); }
        }
        // The first launch of turn 5 finds the closed save; the service launch after it finds it cleared.
        if (PersonalFixture.scenario().equals("closed-stop-and-settings") && Store.get("fixtureTurn") == 5) {
            var expected = Store.get("fixtureCleared") == null ? PersonalReads.record()["key"] : "";
            require(expected.equals(Properties.getValue(PersonalAppHost.KeyStorage.PROPERTY)),
                "the foreground launch did not find the setting it expected");
        }
        advance(history(1) ? 181 : history(2) ? 400 : gate(1) ? 1800 : competition(1) ? 121 :
            midnight() && _phase == 1 ? 181 : fill() && _phase == 1 ? 120 : fill() && _phase == 2 ? 300 : 0);
        // These walks press through failed and refused reads by hand. The import's own retry would race them
        // on a real timer, so it is held here; the unit tests drive it.
        if (history(1) || history(2) || syncStopRenewal()) { PersonalAppHost.retryPace = new PersonalHeldRetry(); }
        if (coldSave()) {
            require(PersonalFixture.key().equals(Properties.getValue(PersonalAppHost.KeyStorage.PROPERTY)),
                "closed save did not arrive in preserved settings");
            _stage = 3;
        }
        PersonalFixture.requested = new Lang.Method(PersonalAppCases, :collect);
        PersonalFixture.replied = new Lang.Method(PersonalAppCases, :reply);
        Source.feed = new Lang.Method(PersonalAppCases, :noPulse);
        Source.activityFeed = new Lang.Method(PersonalAppCases, :noActivities);
        Source.stepsFeed = 0;
        Source.scheduleFeed = [null, null];
        var day = PersonalReads.today(NOW);
        // A fresh install keeps the goals unconfirmed, as a new watch has them.
        if (Snap.reviewOwed(day) != null && !freshInstall()) { Goals.confirm(day, [[1, 3], [1, 135], [0, 25]]); }
        if (!closed()) { Store.put("cs", {"at" => NOW}); }
        if (history(1)) {
            var cursor = Store.get(PersonalForegroundReads.CURSOR);
            require(cursor["dirty"] != null && PersonalReads.record()["revision"] == 1,
                "cold restart lost owed history settlement or accepted key");
            require(cursor["nights"] == 5, "cold restart lost reported history progress");
        }
        if (history(2) || competition(1)) {
            if (history(2)) { require(PersonalReads.stopped(), "history rejection was not durable"); }
            else { require(PersonalForegroundReads.historyDue(Nav.now()), "competing read lost pending history across cold restart"); }
            var kept = Store.dayOrNew(day);
            kept["mu"] = 1;
            Store.putDay(day, kept);
        }
        if (missed()) {
            Store.put(PersonalAppHost.KeyStorage.ACCEPTED, {"version" => 1, "revision" => 17, "key" => PersonalFixture.key()});
            Store.put(PersonalForegroundReads.IMPORTED, {"end" => day - 1, "revision" => 17});
            Store.put("personalMorning", day);
            Store.put("fx", NOW);
            Store.putDay(day, {"hv" => 51, "sl" => 420, "nd" => 480, "mu" => 1});
            // The nights before the first import ended are whole, so today's is the only one missing.
            for (var i = 1; i <= 3; i++) { Store.putDay(day - i, {"rh" => 69, "hv" => 50, "sl" => 420, "nd" => 480}); }
            // Weight already read with the old key, so opening asks for nothing before the new one is saved.
            var weighed = {};
            for (var d = day - Weight.DAYS + 1; d <= day; d++) { weighed[d.toString()] = []; }
            Store.put(Weight.HISTORY_KEY, {"revision" => 17, "days" => weighed, "tried" => NOW, "failed" => false});
            var month = Clock.month(day);
            for (var i = 0; i < Pages.Reads.MONTHS; i++) { Pages.Reads.put("vo", month - i, 43, Pages.Reads.KEEP_VO2); }
        }
        if (syncStopRenewal()) {
            Store.put(PersonalAppHost.KeyStorage.ACCEPTED, {"version" => 1, "revision" => 17, "key" => PersonalFixture.key()});
            Store.put(PersonalForegroundReads.CURSOR, {"end" => day, "first" => day - 59, "next" => day - 54,
                "phase" => 0, "width" => 5, "revision" => 17, "nights" => 5});
            Store.put("gr", NOW - 59);
            Store.putDay(day, {"rh" => 51, "mu" => 1});
        }
        if ((midnight() || fill()) && _phase == 0) { prepareHeart(day); }
        if (midnight() && _phase == 1) {
            // The first date of the last night and the first night's estimate were saved before the kill.
            var cursor = Store.get(PersonalForegroundReads.CURSOR);
            require(cursor != null && cursor["phase"] == 2 && cursor["next"] == day && Store.day(day - 1)["rh"] == PersonalExpected.heart(58) &&
                !Store.day(day).hasKey("rh"), "cold restart lost the all-day heart rate progress");
        }
        if (weekly()) {
            Store.put(PersonalAppHost.KeyStorage.ACCEPTED, {"version" => 1, "revision" => 17, "key" => PersonalFixture.renewal()});
            Store.put(PersonalForegroundReads.IMPORTED, {"end" => day, "revision" => 17});
            Store.put("personalMorning", day);
            Store.put("fx", NOW - Pages.Reads.WEEK);
            Store.putDay(day, {"rh" => 51, "hv" => 47, "sl" => 420, "nd" => 480, "mu" => 1});
        }
        if (gate(0)) {
            Store.put(PersonalAppHost.KeyStorage.ACCEPTED, {"version" => 1, "revision" => 17, "key" => PersonalFixture.key()});
            Store.put(PersonalForegroundReads.IMPORTED, {"end" => day, "revision" => 17});
            Store.put("personalMorning", day);
            Store.put("fx", NOW);
            Store.put("gr", NOW - 59);
            Store.putDay(day, {"rh" => 51, "hv" => 47, "sl" => 420, "nd" => 480, "nb" => 470, "mu" => 1, "eu" => 1});
        }
        if (gate(1)) {
            require(Connect.backedOff(Nav.now()) && Store.get("gb") == NOW + 1, "no durable 429 backoff at 1799 seconds");
            checkGateRecord();
        }
        if (isolation()) {
            require(new PersonalRefusalCheck().run(), "unexpected logical request was permitted");
            Source.stepsFeed = 1000;
            Store.putDay(day, {"c" => 10000, "t" => 6.0, "s" => 0, "mu" => 1, "eu" => 1});
        }
        if (closed()) {
            prepareClosed(day);
            // The service reads only the settings of the turn it is about to run.
            var next = Store.get("fixtureTurn");
            if (next == null) { next = 0; }
            var turns = PersonalFixture.turns();
            if (next < turns.size()) { Store.put("fixtureNext", turns[next]); }
        }
        if (PersonalFixture.scenario().equals("app-publication")) {
            Store.putDay(day, {"c" => 10000, "t" => 6.0, "s" => 0, "rc" => 72, "mu" => 1, "eu" => 1});
        }
        Menu.probe = new Lang.Method(PersonalAppCases, :menu);
    }

    function night(i) {
        var dd = PersonalExpected.day(i);
        var window = PersonalExpected.window(i);
        dd["ws"] = window[0];
        dd["we"] = window[1];
        return dd;
    }

    // A connected, up-to-date app with nights that have a sleep window and no estimate.
    function prepareHeart(day) {
        Store.put(PersonalAppHost.KeyStorage.ACCEPTED, {"version" => 1, "revision" => 17, "key" => PersonalFixture.key()});
        Store.put("fx", NOW);
        var month = Clock.month(day);
        for (var i = 0; i < Pages.Reads.MONTHS; i++) { Pages.Reads.put("vo", month - i, 43, Pages.Reads.KEEP_VO2); }
        if (midnight()) {
            // The import is at the heart-rate phase for the last two nights, the last one crossing midnight.
            Store.put(PersonalForegroundReads.CURSOR, {"end" => day, "first" => day - 1, "next" => day - 1, "phase" => 2, "width" => 5,
                "revision" => 17});
            Store.putDay(day - 1, night(58));
            Store.putDay(day, night(59));
        } else {
            Store.put(PersonalForegroundReads.IMPORTED, {"end" => day, "revision" => 17});
            Store.put("personalMorning", day);
            // The last request was 59 seconds ago.
            Store.put("gr", NOW - 59);
            Store.putDay(day, {"rh" => 51, "hv" => 47, "sl" => 420, "nd" => 480, "nb" => 470, "mu" => 1, "eu" => 1});
            var nights = [51, 52, 55, 56, 57];
            for (var i = 0; i < nights.size(); i++) { Store.putDay(day + nights[i] - 59, night(nights[i])); }
        }
    }

    // The short sequences that end in a measured resume.
    function sequence(scenario) {
        return scenario.equals("closed-recheck") || scenario.equals("closed-hrv-pending") || scenario.equals("closed-hrv-failed");
    }

    function keptLead() {
        var lead = PersonalFixture.storedLead();
        var want = lead < 0 ? 60 : lead;
        require(Remind.settings()[0] == want && (Remind.settings()[0] != 0) == (want != 0) &&
            (Store.get(Remind.SETTINGS) == null) == (lead < 0), "sleep reminder lead did not persist");
    }

    function prepareClosed(day) {
        var scenario = PersonalFixture.scenario();
        var reminder = scenario.equals("closed-reminder");
        advance(reminder || scenario.equals("closed-sleep-trial") ? 0 : -242 * 60);
        var turn = Store.get("fixtureTurn");
        // Opening is permitted even at this early clock. Keep the foreground inside its
        // request gap so subsequent observations belong to the registered temporal event.
        Store.put("gr", Nav.now());
        if (turn == null) {
            Store.put("cs", {"at" => PersonalFixture.previousCollection()});
            if (!scenario.equals("closed-no-key")) {
                Store.put(PersonalAppHost.KeyStorage.ACCEPTED, {"version" => 1, "revision" => 17, "key" => PersonalFixture.key()});
                Store.put(PersonalForegroundReads.IMPORTED, {"end" => day, "revision" => 17});
            }
            Store.put("fx", NOW);
            Store.putDay(day, {"c" => 10000, "t" => 6.0, "s" => 0, "mu" => 1, "eu" => 1});
            if (scenario.equals("closed-faults") || sequence(scenario)) {
                Store.putDay(day - 1, {"rh" => 51});
                var lead = PersonalFixture.storedLead();
                if (lead >= 0) { Store.put(Remind.SETTINGS, [lead, -1]); }
            }
            if (scenario.equals("closed-morning") || scenario.equals("closed-stop-and-settings")) {
                for (var i = 1; i <= 3; i++) { Store.putDay(day - i, {"be" => 7 * 3600}); }
            }
            if (reminder || scenario.equals("closed-sleep-trial")) {
                // The trial has saved Off. The reminder case saves nothing unless it names a lead.
                var lead = reminder ? PersonalFixture.storedLead() : 0;
                if (lead >= 0) {
                    // What earlier builds left behind; the saved choice wins over it.
                    Store.put("sleepCue", [90, -1]);
                    Store.put("br", 1);
                    Store.put(Remind.SETTINGS, [lead, -1]);
                }
                Store.put("bm", day - 1);
                // No measured sleep yet; the last foreground plan is from yesterday.
                Store.put("sleepPlan", {"bv" => day - 1, "bt" => NOW - 10 * 3600});
            }
            if (scenario.equals("closed-structured") || scenario.equals("closed-recommendation") || scenario.equals("closed-faults") ||
                    scenario.equals("closed-empty-ring") || sequence(scenario)) {
                // The watch's own night. For the structured and recommendation cases the ring covers last night's
                // window and not this morning's; for faults it holds this morning's night up to the last pass,
                // which the service's passes complete; the empty ring has nothing.
                if (PersonalFixture.ring() != null) {
                    Store.put("hb", PersonalFixture.ring());
                    Store.put("hz", PersonalFixture.top());
                }
                for (var i = 0; i < 58; i++) {
                    var dd = PersonalExpected.day(i);
                    if (dd.size() == 0) { continue; }
                    var d = day + i - 59;
                    Store.putDay(d, dd);
                }
            }
        } else if (reminder) {
            var seen = Store.get("bm");
            var due = NOW + 13 * 3600;
            require(turn <= 2 ? seen == day - 1 : seen instanceof Array && seen[0] == day && seen[1] == due,
                "cue was not attempted exactly once");
            var lead = PersonalFixture.storedLead();
            require(Remind.settings()[0] == (lead < 0 ? 60 : lead) && (Store.get(Remind.SETTINGS) == null) == (lead < 0) &&
                (Store.get("sleepCue") == null) == (lead < 0), "registered cue changed the saved choice");
            require(Store.day(day)["pn"] == 480 && Store.get("personalMorning") == day,
                "late sleep summary did not persist");
        } else if (scenario.equals("closed-sleep-trial")) {
            Source.scheduleFeed = [NOW + 15 * 3600, NOW + 22 * 3600];
            var prefs = Store.get("sleepCue");
            var lead = turn <= 2 ? 90 : turn == 3 ? 60 : 30;
            require(prefs[0] == lead && prefs[1] == -1 && Store.get("br") == 1 && !(Remind.settings()[0] != 0),
                "trial changed bedtime preferences");
            require(Store.get("bm") == day - 1 && Store.get("sleepPlan")["bv"] == day - 1,
                "trial attempted a bedtime notification or changed the foreground plan");
            require(Store.day(day)["pn"] == 480 && Store.get("personalMorning") == day,
                "late sleep summary did not persist");
            if (turn <= 3) {
                var next = turn == 1 ? lead : lead - 30;
                var bed = NOW + 14 * 3600;
                var due = bed - next * 60;
                var p = Pages.WindDown.plan(day, Plan.ctx(due, Clock.offset(due)));
                require(p != null && p[:bed] == bed, "silence fixture has no actionable bedtime");
                if (next != lead) { Store.put("sleepCue", [next, -1]); }
            }
        } else if (scenario.equals("closed-stop-and-settings")) {
            require(PersonalReads.stopped() == (turn >= 3), "closed token classification did not persist");
            require(PersonalReads.record()["revision"] == 17, "closed service replaced the active revision");
        } else if (sequence(scenario)) {
            checkSequence(day, scenario, turn);
        } else if (scenario.equals("closed-faults") && turn <= 5) {
            keptLead();
            var row = Store.day(day);
            var prior = Store.day(day - 1);
            require(prior["rh"] == 51 && row["rh"] == null && Store.get("personalMorning") == null && Store.get("gz") == null,
                "failed background read changed saved data or freshness");
            var keys = ["sl", "hv", "be", "ws", "we"];
            for (var i = 0; i < keys.size(); i++) {
                require(prior[keys[i]] == null && row[keys[i]] == null, "failed background read saved a partial night");
            }
            require(Store.get("gh") == null, "failed background read left its lease held");
            require(Store.get("gb") == NOW - 140 * 60, "failed background read changed the original backoff");
        } else if (scenario.equals("closed-faults") || scenario.equals("closed-empty-ring")) {
            // After the service binned the rest of the night: the ring ends at the bin of the last sample and,
            // when the ring began before the pass, this morning's night has its estimate.
            var row = Store.day(day);
            var faults = scenario.equals("closed-faults");
            require(row != null && row["ws"] != null && Store.get("hz") == PersonalFixture.endTop(),
                "service did not bin the rest of the night into the ring");
            // Samples were binned, fed or the simulator's own: the newest bin moved past the seeded one and holds a value.
            var seeded = PersonalFixture.ring() == null ? 0 : PersonalFixture.top();
            var ring = Store.get("hb");
            require(Store.get("hz") > seeded && ring instanceof Lang.ByteArray && ring[Store.get("hz") % Overnight.BINS] > 0,
                "service did not bin any heart-rate sample");
            // Without the test feed the simulator's own heart rate is binned, so only a fed service has a known estimate.
            require(!faults || ((!PersonalFixture.fed() || row["rh"] == PersonalFixture.estimate()) && Store.day(day - 1)["rh"] == 51),
                "service did not estimate this morning's night from the ring it binned, or an uncovered night replaced a stored one");
        } else if (scenario.equals("closed-recommendation")) {
            // Sleep need and an empty HRV reply don't complete today's night or trigger a read of yesterday.
            var snap = SnapText.get();
            var row = Store.day(day);
            var wanted = PersonalExpected.day(59);
            var prior = Store.day(day - 1);
            require((prior == null || (prior["hv"] == null && prior["sl"] == null)) &&
                row != null && row["nb"] == wanted["nb"] && row["nx"] == wanted["nx"],
                "recommendation reads stored the wrong nights");
            var keys = ["rh", "hv", "sl", "nd", "ss", "be", "ab", "ws", "we", "rc"];
            for (var i = 0; i < keys.size(); i++) { require(row[keys[i]] == null, "recommendation stored a measured night"); }
            require(Store.get("personalMorning") == null && snap != null && snap["r"] == null && snap["w"] == true,
                "a night without sleep completed the morning or the face was not told to wait");
        } else if (scenario.equals("closed-structured")) {
            // The service snapshot is still current here, before foreground startup.
            var snap = SnapText.get();
            for (var i = 58; i <= 59; i++) {
                var d = day + i - 59;
                var row = Store.day(d);
                var wanted = PersonalExpected.day(i);
                wanted["rh"] = PersonalExpected.rh(i);
                foreachNight(row, wanted);
                var window = i == 58 ? [1797291807, 1797317367] : [1797378147, 1797403827];
                require(row["ws"] == window[0] && row["we"] == window[1], "service did not store the GMT window");

                var foreground = {};
                var keys = row.keys();
                for (var k = 0; k < keys.size(); k++) { foreground[keys[k]] = row[keys[k]]; }
                foreground.remove("sdb");
                foreground.remove("rc");
                Collect.settle(d, foreground, true);
                var recovery = foreground["rc"];
                require(recovery == row["rc"], "foreground Recovery did not match the service day");
                if (d == day) {
                    require(snap != null && snap["r"] == recovery && recovery instanceof Number && snap["w"] == false,
                        "foreground Recovery did not match the service publication");
                }
            }
        }
    }

    // What the turns before this launch left: a whole morning, or one still waiting for today's HRV.
    function checkSequence(day, scenario, turn) {
        keptLead();
        var row = Store.day(day);
        var prior = Store.day(day - 1);
        var wanted = PersonalExpected.day(59);
        var before = PersonalExpected.day(58);
        var window = PersonalExpected.window(59);
        require(Store.get("gh") == null && Store.get("gb") == null, "a morning left its lease held or backed off");
        require(row != null && row["ws"] == window[0] && row["we"] == window[1] && row["rh"] == PersonalFixture.estimate() &&
            prior["rh"] == 51, "service did not keep this morning's window and resting HR, or replaced the stored one");
        if (scenario.equals("closed-recheck") || turn >= 2) {
            wanted["rh"] = PersonalFixture.estimate();
            before["rh"] = 51;
            foreachNight(row, wanted);
            foreachNight(prior, before);
            var snap = SnapText.get();
            require(Store.get("personalMorning") == day && row["rc"] instanceof Number && snap != null && snap["w"] == false,
                "a whole morning was not finished");
            return;
        }
        require(row["sl"] == wanted["sl"] && row["nd"] == wanted["nd"] && row["hv"] == null && row["rc"] == null &&
            Store.get("personalMorning") == null, "a morning without HRV lost its sleep or was finished");
        if (scenario.equals("closed-hrv-failed")) {
            require(prior["sl"] == null && prior["hv"] == null && Store.get("gz") == null,
                "a failed read changed yesterday or the last read");
        } else {
            require(prior["sl"] == before["sl"] && prior["hv"] == before["hv"], "yesterday's night was not read");
        }
    }

    function foreachNight(row, expected) {
        var keys = ["rh", "hv", "sl", "nd", "ss", "nb", "nx", "be", "ab"];
        for (var i = 0; i < keys.size(); i++) {
            require(row != null && row[keys[i]] == expected[keys[i]], "registered service did not preserve the expected night fields");
        }
    }

    function watch() {
        if (_observer != null) { return; }
        _observer = new Timer.Timer();
        _observer.start(new Lang.Method(PersonalAppCases, :observe), 50, true);
    }

    function advance(seconds) {
        // This walk counts one token request per job, so the token held from the last one is taken as expired.
        if (PersonalFixture.scenario().equals("history-and-renewal")) { Store.drop(PersonalReads.BEARER); }
        Connect.clock = NOW + seconds;
        Nav.clock = Connect.clock;
    }

    function menu(what) as Void {
        if (what != :shown) { return; }
        if (freshInstall()) {
            require("Connect Garmin".equals(Menu.line(Nav.now())) && "Not connected".equals(Menu.account(Nav.now())),
                "ordinary Start menu did not offer the Personal connection");
        }
        mark("menu");
    }

    function observe() as Void {
        var flow = PersonalAppHost.flow;
        var view = WatchUi.getCurrentView()[0];
        if (PersonalFixture.scenario().equals("app-publication")) {
            if (_stage == 0 && view instanceof PageView && view.id == :dashboard && Nav.boot == null) {
                _stage = 1;
                advance(30);
                Source.stepsFeed = 4000;
                Collect.run(Nav.now());
                mark("published");
            }
            return;
        }
        if (PersonalFixture.scenario().equals("closed-stop-and-settings") && Store.get("fixtureTurn") == 5) {
            if (_stage == 0 && Nav.boot == null) {
                require("".equals(Properties.getValue(PersonalAppHost.KeyStorage.PROPERTY)) && posts == 0 && gets == 0 &&
                    PersonalReads.stopped(), "foreground clear revalidated or altered the stopped revision");
                _stage = 1;
                Store.put("fixtureCleared", true);
                mark("cleared");
            }
            return;
        }
        if (midnight()) { observeMidnight(); return; }
        if (fill()) { observeFill(); return; }
        if (weekly()) {
            if (_stage == 0 && posts == 1 && gets == 1 && Store.get("fx") == Nav.now() && Store.get("gh") == null) {
                _stage = 6;
                var wanted = PersonalExpected.fitness()["age"];
                var age = Store.get("fa");
                require(age != null && age["days"][0][1] == wanted[wanted.size() - 1] && Store.get("vo") == null,
                    "weekly Fitness Age did not keep exactly the new age");
                mark("weekly");
            }
            return;
        }
        if (observeGate(view, flow)) { return; }
        if (syncStopRenewal()) { observeSyncStopRenewal(view, flow); return; }
        if (observeHistory(view, flow) || observeCompetition(view, flow)) { return; }
        if (freshInstall() && !_goalsSeen) {
            // An empty store opens the initial goals, and keeping them leads to the dashboard.
            if (view instanceof Pages.ReviewView && Nav.boot == null) {
                _goalsSeen = true;
                require(posts == 0 && gets == 0 && Snap.reviewOwed(PersonalReads.today(NOW)) != null && PersonalReads.record() == null,
                    "fresh install did not open the initial goals");
                mark("goals");
            }
            return;
        }
        if (_stage == 0 && view instanceof PageView && view.id == :dashboard && Nav.boot == null) {
            _stage = 1;
            require(posts == 0 && gets == 0, "request before save");
            if (freshInstall()) {
                require(Snap.reviewOwed(PersonalReads.today(NOW)) == null, "initial goals were not kept before the dashboard");
                require(PersonalReads.record() == null && "Connect Garmin".equals(Plan.dashboard(Nav.context())[:status]),
                    "fresh dashboard did not show Connect Garmin");
            }
            if (isolation()) {
                var day = Store.day(PersonalReads.today(NOW));
                require(day["s"] == 1000 && day["t"] > 6.39 && Score.exertion(day) != null &&
                    Snap.reviewOwed(PersonalReads.today(NOW)) == null && PersonalReads.record() == null,
                    "watch-only goals and Exertion unavailable");
            }
            mark("dashboard");
        } else if (_stage == 1 && view instanceof PersonalAppHost.KeyView && flow.state == :idle) {
            _stage = 2;
            require(posts == 0 && gets == 0, "request before phone intent");
            if (freshInstall()) {
                require(!intent && PersonalAppHost.actions.connection() == :unconnected,
                    "fresh account was not the unconnected key screen");
            }
            if (history(2)) { checkStopped(); }
            mark(history(2) ? "stopped" : missed() ? "connected" : "unconnected");
        } else if (_stage == 2 && intent && flow.state == :phone) {
            _stage = 3;
            require(posts == (_failedReplacement ? 1 : 0) && gets == 0, "request before settings save");
            mark("phone");
        } else if (_stage == 3 && coldSave() && view instanceof PersonalAppHost.KeyView && flow.state == :checking) {
            _stage = 4;
            require(Nav.boot == null && !intent && posts == 1 && gets == 0, "cold save must lead the opening chain");
            mark("checking");
        } else if (_stage == 4 && missed() && flow.state == :idle && Store.get("gh") == null) {
            _stage = 6;
            var last = PersonalReads.today(NOW);
            var wanted = PersonalExpected.day(59);
            var today = Store.day(last);
            var prior = Store.day(last - 1);
            require(Store.get(PersonalForegroundReads.IMPORTED)["revision"] == 18 && Store.get(PersonalForegroundReads.IMPORTED)["end"] == last &&
                posts == 2 && gets == 6 && weighs == 8 && today["sl"] == wanted["sl"] && today["hv"] == wanted["hv"] && today["rh"] == PersonalExpected.heart(59) &&
                prior["rh"] == 69 && prior["hv"] == 50 && prior["sl"] == 420,
                "renewal did not fill only the missed night and keep saved history");
            mark("caught-up");
        } else if (_stage == 4 && firstSetup() && view instanceof PersonalAppHost.KeyView && view.showFirstImport() && PersonalAppHost.actions.historyVisible()) {
            _stage = 5;
            require(Store.get(PersonalForegroundReads.CURSOR) != null && posts == 2 && gets <= 1, "first import did not show progress on its own");
            mark("progress");
        } else if (_stage == 5 && !_progressCount && !history(0) && gets == 2) {
            _progressCount = true;
            require("5 of 60 days".equals(PersonalAppHost.actions.historyStatus()[1]), "history progress copy or count differs");
            mark("history-count");
        } else if (_stage == 5 && view instanceof PageView && Store.get(PersonalForegroundReads.IMPORTED) != null &&
                Store.get("gh") == null && PersonalAppHost.actions.historyDone()) {
            _stage = 6;
            require(flow.state == :idle && view.id == :dashboard && Menu._menu == null,
                "first import did not return directly to the dashboard");
            require(posts == 2 && PersonalReads.record()["revision"] == 1, "duplicate save started another check or import");
            require(Store.get(PersonalForegroundReads.CURSOR) == null && Store.get(PersonalForegroundReads.IMPORTED)["end"] == PersonalReads.today(NOW),
                "full history did not complete");
            checkHistory();
            require(PersonalAppHost.actions.historyVisible() && "All 60 days read".equals(PersonalAppHost.actions.historyStatus()[0]),
                "completed import did not say it read all 60 days");
            mark("all-read");
        }
    }

    function observeMidnight() {
        var day = PersonalReads.today(NOW);
        if (_stage == 0 && _phase == 1 && Store.get(PersonalForegroundReads.IMPORTED) != null && Store.get("gh") == null) {
            _stage = 1;
            // The cursor said the date before the last one was done, and the night that crosses midnight read it again.
            require(posts == 0 && gets == 4 && weighs == 8 && Store.get(PersonalForegroundReads.CURSOR) == null && Store.get("pt") == null,
                "resumed import did not re-read exactly the date before its cursor");
            for (var i = 58; i <= 59; i++) {
                var row = Store.day(day + i - 59);
                require(row["rh"] == PersonalExpected.heart(i) && row["rh"] != null, "night " + i + " did not get its all-day estimate");
            }
            mark("midnight-filled");
        }
    }

    // Night 58, which `fill-on-open` leaves for the repair to read.
    function lateStored(d) {
        var late = PersonalExpected.day(58);
        var got = Store.day(d);
        return got != null && got["sl"] == late["sl"] && got["nd"] == late["nd"] && got["hv"] == late["hv"] &&
            got["rh"] == PersonalExpected.heart(58) && got["rh"] != null;
    }

    function observeFill() {
        var day = PersonalReads.today(NOW);
        if (_stage == 0 && Nav.boot == null && PersonalAppHost._opened) {
            if (_phase == 0) {
                // The gate refuses the fill 59 seconds after the last request, and lets it through a second later.
                require(posts == 0 && gets == 0 && PersonalForegroundReads.fillDue(Nav.now()), "fill ignored the gap after the last request");
                _stage = 1;
                advance(1);
                PersonalAppHost.continueOpening();
                require(posts == 1 && gets == 0 && Store.get("gh") != null, "fill did not start after the gap");
            } else {
                _stage = 3;
            }
        } else if (_stage == 1 && gets == 10 && Store.get("gh") == null) {
            _stage = 2;
            // Night 52 has no 12-bin window: it stays without an estimate and is not asked for again.
            require(posts == 1 && onlyTried(day - 7) && Store.get("personalSettle") == null && Store.get("fillSettle") == null && !PersonalForegroundReads.fillDue(Nav.now()),
                "fill did not finish its nights");
            require(Store.day(day - 8)["rh"] == PersonalExpected.heart(51) && PersonalExpected.heart(51) != null &&
                !Store.day(day - 7).hasKey("rh") && PersonalExpected.heart(52) == null &&
                Store.day(day - 4)["rh"] == PersonalExpected.heart(55) && PersonalExpected.heart(55) != null &&
                Store.day(day - 3)["rh"] == PersonalExpected.heart(56) && PersonalExpected.heart(56) != null &&
                Store.day(day - 2)["rh"] == PersonalExpected.heart(57) && PersonalExpected.heart(57) != null,
                "fill stored the wrong estimates");
            require(lateStored(day - 1), "the late night was not repaired");
            mark("filled");
        // The reopen saves the weight window a range at a time: closing before the job ends loses the range in
        // flight. A failed or missing reply leaves days unsaved, or the job running until the walk's deadline.
        } else if (_stage == 3 && (_phase != 1 || weighs > 0 && !Weight.reading())) {
            _stage = 4;
            require(PersonalAppHost.weightChecked(Weight.load(Weight.revision()), day) == Weight.DAYS,
                "the weight window was not all saved");
            require(posts == 0 && gets == 0 && onlyTried(day - 7) && !PersonalForegroundReads.fillDue(Nav.now()) &&
                !Store.day(day - 7).hasKey("rh"), "a night already tried made a request");
            require(lateStored(day - 1), "the repaired night did not survive a cold restart");
            mark("quiet");
        }
    }

    function observeCompetition(view, flow) {
        if (competition(1)) {
            if (_stage == 0 && Store.get(PersonalForegroundReads.IMPORTED) != null && Store.get("gh") == null) {
                _stage = 6;
                checkHistory();
                require(posts == 0 && flow.state == :idle, "cold pending import repeated validation");
                mark("import-resumed");
            }
            return true;
        }
        if (!competition(0) || _stage < 4) { return false; }
        // Back leaves the import screen for the menu.
        if (_stage == 4 && view instanceof WatchUi.Menu2) {
            _stage = 8;
            advance(60);
            mark("menu");
        } else if (_stage == 8 && (Menu.syncing || lastReadAt() == Nav.now())) {
            flow.tick();
            flow.tick();
            _stage = 9;
        } else if (_stage == 9 && !Menu.syncing && lastReadAt() == Nav.now()) {
            _stage = 10;
            require(posts == 2 && gets == 4 && weighs == 1 && Store.get(PersonalForegroundReads.CURSOR) == null && PersonalForegroundReads.historyDue(Nav.now()),
                "competing sync duplicated the opening chain or lost pending history");
            mark("synced");
        }
        return true;
    }

    function checkGateRecord() {
        var record = PersonalReads.record();
        var day = Store.day(PersonalReads.today(NOW));
        require(record != null && record["version"] == 1 && record["revision"] == 17 &&
            PersonalFixture.key().equals(record["key"]) && !PersonalReads.stopped() &&
            day != null && day["rh"] == 51 && day["hv"] == 47 && day["nb"] == 470,
            "candidate failure changed the active key or saved readings");
    }

    function observeGate(view, flow) {
        if (!gate(0) && !gate(1)) { return false; }
        if (_stage == 0 && Nav.boot == null) {
            if (view instanceof PageView && view.id == :dashboard) {
                _stage = 1;
                require(posts == 0 && gets == 0, "unrequested read through held gap or backoff");
                mark("dashboard");
            }
        } else if (view instanceof PersonalAppHost.KeyView && flow.state != _gateState) {
            var previous = _gateState;
            _gateState = flow.state;
            if (flow.state == :idle) {
                if (previous != null) { _gateRound++; }
                checkGateRecord();
                mark("connected");
            } else if (flow.state == :phone) {
                mark("phone");
            } else if (flow.state == :checking) {
                mark(gate(1) && _gateRound == 5 ? "held-check" : "checking");
            } else if (flow.state == :busy) {
                if (gate(0)) {
                    require(_gateRound == 1 ? flow.busyReason == :gap && posts == 0 :
                        flow.busyReason == :throttle && posts == 1, "unexpected gate result");
                } else {
                    require(_gateRound == 4 && flow.busyReason == :held && posts == 4 && Store.get("gh") == Nav.now(),
                        "a held job did not keep its admission");
                    Connect.free();
                }
                checkGateRecord();
                mark(flow.busyReason == :gap ? "busy-gap" : flow.busyReason == :held ? "busy-held" : "busy-throttle");
            } else if (flow.state == :unfinished) {
                require(gate(1) && posts == (_gateRound == 6 ? 6 : _gateRound + 1) && gets == 0,
                    "unexpected validation error sequence round " + _gateRound + " POSTs " + posts + " GETs " + gets);
                checkGateRecord();
                mark("unfinished");
            }
        }
        return true;
    }

    function observeHistory(view, flow) {
        var actions = PersonalAppHost.actions;
        if (history(1)) {
            if (_stage == 0 && Nav.boot == null && actions.historyRetry() && view instanceof PageView && view.id == :dashboard) {
                _stage = 1;
                var cursor = Store.get(PersonalForegroundReads.CURSOR);
                require(cursor["dirty"] == null && cursor["next"] == PersonalReads.today(NOW) - 54 && !PersonalReads.stopped(),
                    "failed resume skipped its cursor or lost settlement");
                advance(241);
                mark("dashboard");
            } else if (_stage == 1 && view instanceof PersonalAppHost.KeyView) {
                _stage = 2;
                require(!view.move(0), "account entry masked the pending history retry");
                mark("history-error");
            } else if (_stage == 2 && view instanceof PersonalAppHost.KeyView && posts == 2 && actions.historyRetry() && Store.get("gh") == null) {
                _stage = 3;
                require(Store.get(PersonalForegroundReads.CURSOR)["phase"] == 3 && !PersonalReads.stopped(),
                    "inconclusive Fitness Age reply lost its cursor or stopped the key");
                advance(301);
                mark("retry-age");
            } else if (_stage == 3 && view instanceof PersonalAppHost.KeyView && PersonalReads.stopped() && Store.get("gh") == null) {
                _stage = 6;
                require(Store.get(PersonalForegroundReads.CURSOR)["phase"] == 3 && Menu.line(Nav.now()).equals("Sync stopped") &&
                    Menu.account(Nav.now()).equals("Sync stopped"), "token 401 during fitness resume did not stop active sync");
                require(Menu.sync(Nav.now(), null) == :wait && !PersonalForegroundReads.sync(Nav.now(), null, false, true),
                    "stopped key could still be read manually");
                mark("history-stopped");
            }
            return true;
        }
        if (!history(2)) { return false; }
        if (_stage == 4 && flow.state == :rejected && !_failedReplacement) {
            _stage = 10;
            _failedReplacement = true;
            checkStopped();
            mark("rejected");
        } else if (_stage == 10 && flow.state == :idle && view instanceof PersonalAppHost.KeyView) {
            _stage = 2;
            advance(460);
            checkStopped();
            mark("stopped-again");
        } else if (_stage == 4 && flow.state == :idle && view instanceof PersonalAppHost.KeyView && Store.get(PersonalForegroundReads.IMPORTED) != null &&
                Store.get("gh") == null && actions.historyDone()) {
            _stage = 5;
            checkHistory();
            require(!PersonalReads.stopped() && Store.get(PersonalReads.STOPPED) == null &&
                PersonalReads.record()["revision"] == 2, "verified renewal did not replace stopped revision");
            require("All 60 days read".equals(actions.historyStatus()[0]), "renewed import did not say it read all 60 days");
            mark("all-read");
        } else if (_stage == 5 && !_leftImport && view instanceof WatchUi.Menu2) {
            // Back leaves the import screen for the menu; reopening still shows the finished read once.
            _leftImport = true;
            mark("menu");
        } else if (_stage == 5 && _leftImport && !_reopened && view instanceof PersonalAppHost.KeyView && actions.historyDone()) {
            _reopened = true;
            mark("all-read-again");
        } else if (_stage == 5 && flow.state == :idle && view instanceof PersonalAppHost.KeyView && !actions.historyVisible()) {
            _stage = 6;
            var day = PersonalReads.today(NOW);
            // A persisted retry can exist without an in-memory failure on this view.
            Store.put(PersonalForegroundReads.CURSOR, {"end" => day, "first" => day - 59, "next" => day - 54,
                "phase" => 0, "width" => 5, "revision" => 2});
            advance(579);
            mark("connected");
        } else if (_stage == 6 && actions.historyRetry()) {
            _stage = 7;
            var cursor = Store.get(PersonalForegroundReads.CURSOR);
            require(posts == 3 && Store.get("gr") == NOW + 520 && Store.get("gh") == null &&
                cursor["next"] == PersonalReads.today(NOW) - 54 && cursor["nights"] == null,
                "refused Read again issued a request or replaced the old cursor");
            require("Garmin is busy".equals(actions.historyStatus()[0]), "Read again was not denied before admission");
            advance(580);
            mark("history-denied");
        } else if (_stage == 7 && actions.historyRetry() && posts == 4 && Store.get("gh") == null) {
            _stage = 8;
            var cursor = Store.get(PersonalForegroundReads.CURSOR);
            require(cursor["nights"] == 5 && cursor["next"] == PersonalReads.today(NOW) - 54,
                "fresh history did not keep its progress after 429");
            require("Garmin asked to wait".equals(actions.historyStatus()[0]), "history throttle lost its retry copy");
            advance(2380);
            mark("history-throttled");
        } else if (_stage == 8 && actions.historyRetry() && posts == 5 && Store.get("gh") == null) {
            _stage = 9;
            require("Couldn't read your nights".equals(actions.historyStatus()[0]), "resumed history did not report failure");
            advance(2440);
            mark("history-error");
        } else if (_stage == 9 && view instanceof WatchUi.Menu2) {
            require(false, "Back from history failure exited instead of showing Connected");
        } else if (_stage == 9 && view instanceof PersonalAppHost.KeyView && !actions.historyRetry()) {
            _stage = 11;
            var cursor = Store.get(PersonalForegroundReads.CURSOR);
            require(actions.connection() == :connected && cursor["nights"] == 5 && cursor["next"] == PersonalReads.today(NOW) - 54,
                "dismissal removed progress or the active connection");
            mark("history-dismissed");
        } else if (_stage == 11 && view instanceof WatchUi.Menu2) {
            _stage = 12;
            mark("menu");
        } else if (_stage == 12 && view instanceof PersonalAppHost.KeyView) {
            _stage = 13;
            require(!actions.historyRetry(), "reopening the account restored a dismissed failure");
            intent = false;
            mark("connected");
        } else if (_stage == 13 && flow.state == :phone) {
            _stage = 14;
            require(intent && posts == 5 && Store.get(PersonalForegroundReads.CURSOR)["nights"] == 5,
                "Renew key could not ask for the phone from the account choices");
            mark("renew-phone");
        } else if (_stage == 14 && view instanceof PersonalAppHost.KeyView && flow.state == :idle) {
            _stage = 15;
            mark("renew-cancelled");
        } else if (_stage == 15 && view instanceof WatchUi.Menu2) {
            _stage = 16;
            mark("menu");
        } else if (_stage == 16 && !Menu.syncing && lastReadAt() == Nav.now()) {
            _stage = 17;
            require(view instanceof WatchUi.Menu2 && flow.state == :idle, "Sync now entered renewal or stole focus");
            mark("synced");
        }
        return _stage >= 4;
    }

    function renewalCursorAt(revision) {
        var cursor = Store.get(PersonalForegroundReads.CURSOR);
        return cursor != null && cursor["revision"] == revision && cursor["phase"] == 0 &&
            cursor["next"] == PersonalReads.today(NOW) - 54 && cursor["nights"] == 5;
    }

    function observeSyncStopRenewal(view, flow) {
        var actions = PersonalAppHost.actions;
        if (_stage == 0 && view instanceof PageView && view.id == :dashboard && Nav.boot == null) {
            _stage = 1;
            require(posts == 0, "opening used the held gap before Sync now");
            advance(1);
            mark("dashboard");
        } else if (_stage == 1 && Menu.syncing && posts == 1) {
            _stage = 2;
            mark("sync-held");
        } else if (_stage == 2 && view instanceof PersonalAppHost.KeyView) {
            _stage = 5;
            require(actions.connection() == :connected && !actions.historyVisible(), "in-flight Sync now masked the account choices");
            mark("connected");
        } else if (_stage == 5 && actions.historyRetry()) {
            _stage = 6;
            require(Menu.syncing && Store.get("gh") == Nav.now() && posts == 1 && gets == 0,
                "Read again was not refused by the in-flight Sync now");
            require(renewalCursorAt(17), "refused Read again changed the old history cursor");
            mark("history-denied");
        } else if (_stage == 6 && !Menu.syncing && PersonalReads.stopped()) {
            _stage = 7;
            require(view instanceof PersonalAppHost.KeyView && Store.get(PersonalReads.STOPPED) == 17 && posts == 1,
                "Sync now token 401 did not stop the old revision");
            advance(61);
            mark("history-stopped");
        } else if (_stage == 7 && flow.state == :phone && intent) {
            _stage = 3;
            mark("phone");
        } else if (_stage == 4 && flow.state == :idle && actions.historyRetry() && posts == 3 && gets == 1 && Store.get("gh") == null) {
            _stage = 8;
            require(PersonalReads.record()["revision"] == 18 && !PersonalReads.stopped(), "verified renewal did not reconnect the account");
            require(renewalCursorAt(18), "resumed failure lost the saved history cursor");
            mark("resumed");
        }
    }

    function checkStopped() {
        var c = Plan.ctx(Nav.now(), Clock.offset(Nav.now()));
        var dashboard = Plan.dashboard(c);
        require(PersonalReads.record()["revision"] == 1 && PersonalReads.stopped() && gets == 0 &&
            Menu.line(Nav.now()).equals("Sync stopped") && Menu.account(Nav.now()).equals("Sync stopped"),
            "failed replacement did not preserve the stopped connection");
        require(dashboard[:rec] != null && dashboard[:status] == null, "stopped status hid good readings");
        c[:dd] = null;
        require("Sync stopped".equals(Plan.dashboard(c)[:status]), "Dashboard did not show stopped fallback");
        var snap = SnapText.get();
        Store.drop("sn");
        var sleep = Plan.sleep(c);
        if (snap != null) { Store.put("sn", snap); }
        require(sleep[:bed] == null && "Sync stopped".equals(sleep[:status]), "Sleep did not show stopped fallback without bedtime");
        PersonalAppHost.actions.readAgain();
        require(!PersonalAppHost.actions.historyVisible() && Menu.sync(Nav.now(), null) == :wait,
            "stopped key permitted a manual read");
    }

    function checkHistory() {
        var last = PersonalReads.today(NOW);
        var fields = ["rh", "hv", "sl", "nd", "ss", "nb", "nx", "be", "ab"];
        for (var i = 0; i < 60; i++) {
            var day = Store.day(last - 59 + i);
            var expected = PersonalExpected.day(i);
            expected["rh"] = PersonalExpected.heart(i);
            for (var j = 0; j < fields.size(); j++) {
                var k = fields[j];
                require((day == null ? null : day[k]) == expected[k], "history field differs from independent fixture");
            }
        }
        var points = PersonalExpected.fitness();
        checkPoints(Store.get("fa")["days"], points["age"], "age");
        checkPoints(Store.get("vo"), points["vo2"], "vo2");
    }

    function checkPoints(points, expected, kind) {
        require(points != null && points.size() == expected.size(), "history fitness count " + kind);
        if (points == null || points.size() != expected.size()) { return; }
        for (var i = 0; i < points.size(); i++) {
            require(points[i][1] == expected[i], "history fitness value differs " + kind + " " + i);
        }
    }

    function input(evt) {
        if ((gate(0) || gate(1)) && _gateState == :phone && evt.getKey() == WatchUi.KEY_DOWN) {
            if (gate(1)) {
                advance(1801 + 60 * _gateRound + (_gateRound == 6 ? 61 : 0));
                if (_gateRound == 4) { require(Connect.admit(Nav.now()), "could not seed a competing held slot"); }
            }
            else if (_gateRound == 2) { advance(1); }
            // The first round saves the key already in use: no request, and the phone screen stays.
            var same = gate(0) && _gateRound == 0;
            Properties.setValue(PersonalAppHost.KeyStorage.PROPERTY, same ? PersonalFixture.key() : PersonalFixture.renewal());
            Application.getApp().onSettingsChanged();
            require("".equals(Properties.getValue(PersonalAppHost.KeyStorage.PROPERTY)), "gate case left a delivered setting");
            if (same) {
                require(posts == 0 && PersonalAppHost.flow.state == :phone, "a save of the key in use made a request");
                checkGateRecord();
                mark("same-key");
            }
            return true;
        }
        if (_stage != 3 || arm() || coldSave() || evt.getKey() != WatchUi.KEY_DOWN) { return false; }
        _stage = 4;
        var key = history(2) || missed() || syncStopRenewal() ? PersonalFixture.renewal() : PersonalFixture.key();
        if (firstSetup()) {
            Properties.setValue(PersonalAppHost.KeyStorage.PROPERTY, "");
            Application.getApp().onSettingsChanged();
            require(posts == 0 && PersonalAppHost.flow.state == :phone, "an empty save started a check or left setup");
        }
        Properties.setValue(PersonalAppHost.KeyStorage.PROPERTY, key);
        Application.getApp().onSettingsChanged();
        if (firstSetup()) { Application.getApp().onSettingsChanged(); }
        require("".equals(Properties.getValue(PersonalAppHost.KeyStorage.PROPERTY)) && PersonalAppHost.flow.state == :checking,
            "save did not clear setting and begin validation");
        mark("checking");
        return true;
    }

    function reply(source, callback, code, body) {
        var validation = source.equals("token") && PersonalAppHost.flow.state == :checking;
        callback.invoke(code, body);
        if (validation && !gate(0) && !gate(1)) {
            if (history(2) && !_failedReplacement) { return; }
            var flow = PersonalAppHost.flow;
            var saves = history(2) || syncStopRenewal() ? 2 : 1;
            require(flow.state == :saved && posts == saves && gets == 0, "validation did not commit before reads");
            if (firstSetup()) {
                var view = WatchUi.getCurrentView()[0];
                require(view instanceof PersonalAppHost.KeyView && view.showFirstImport() &&
                    PersonalAppHost.actions.historyStatus()[0].equals("Waiting to read"), "first key did not advance to automatic import");
                Properties.setValue(PersonalAppHost.KeyStorage.PROPERTY, PersonalFixture.key());
                Application.getApp().onSettingsChanged();
                require(posts == saves && flow.revision() == 1, "resaving the accepted key started a check");
                mark("key-accepted");
            } else { mark("saved"); }
            var base = history(2) ? 460 : syncStopRenewal() ? 61 : 0;
            advance(base + 59);
            flow.tick();
            require(posts == saves && gets == 0, "read at 59 seconds");
            if (competition(0)) { return; }
            advance(base + 60);
            flow.tick();
            flow.tick();
            require(posts == saves + 1, "no history import after verified save at 60 seconds");
            require(flow.state == :saved && WatchUi.getCurrentView()[0] instanceof PersonalAppHost.KeyView, "import changed the account view before completing");
            if (!history(2) && !firstSetup()) { mark("import"); }
        }
    }

    function collect(kind, callback) {
        if (kind.equals("token")) { posts++; }
        else if (kind.equals("weight")) { weighs++; }
        else { gets++; }
        if (gate(1) && _gateRound == 2) {
            callback.invoke(Communications.UNKNOWN_ERROR, null);
            return false;
        }
        if (gate(1) && _gateRound == 5) {
            _staleReply = callback;
            return false;
        }
        if (gate(1) && _gateRound == 6) {
            var hold = Store.get("gh");
            require(_staleReply != null, "missing delayed validation response");
            _staleReply.invoke(200, PersonalFixture.token());
            _staleReply = null;
            require(hold == Nav.now() && Store.get("gh") == hold && PersonalAppHost.flow.state == :checking,
                "stale validation released a newer slot or changed its state");
            checkGateRecord();
        }
        if (syncStopRenewal() && kind.equals("token") && posts == 3) {
            require(renewalCursorAt(18), "automatic import after renewal did not resume the existing history cursor");
        }
        if (history(2) && kind.equals("token") && (_stage == 7 || _stage == 8)) {
            var cursor = Store.get(PersonalForegroundReads.CURSOR);
            var day = PersonalReads.today(NOW);
            if (_stage == 7) {
                require(cursor["next"] == day - 59 && cursor["nights"] == null,
                    "Retry after refused Read again did not start fresh history");
            } else {
                require(cursor["next"] == day - 54 && cursor["nights"] == 5,
                    "Retry after admitted failure restarted the new history");
            }
        }
        if (midnight() && _phase == 0 && kind.equals("hr") && gets == 3) {
            // The first of the two nights is done; the request for the date after midnight never leaves.
            var cursor = Store.get(PersonalForegroundReads.CURSOR);
            var day = PersonalReads.today(NOW);
            require(cursor["next"] == day && Store.day(day - 1)["rh"] == PersonalExpected.heart(58) && !Store.day(day).hasKey("rh"),
                "the night before midnight was not committed with its cursor");
            Store.put("fixturePhase", 1);
            mark("history-point");
            return false;
        }
        if (history(0) && kind.equals("sleep") && gets == 2) {
            var cursor = Store.get(PersonalForegroundReads.CURSOR);
            require(cursor["dirty"] != null && cursor["next"] == PersonalReads.today(NOW) - 54,
                "history interruption lost first saved batch or owed settlement");
            Store.put("fixturePhase", 1);
            mark("history-point");
            return false;
        }
        return true;
    }

    function close() as Void {
        PersonalAppHost.exit();
        stop();
    }

    function stop() {
        if (_observer != null) { _observer.stop(); }
        if (PersonalFixture.scenario().equals("closed-competition") && Store.get("fixtureTurn") == null) {
            require(Connect.admit(NOW - 2 * 3600), "could not seed the foreground gate lease");
        }
        if (PersonalFixture.scenario().equals("closed-stop-and-settings") && Store.get("fixtureTurn") == 4) {
            // A copy of the key in use: the glance and service leave it, and the foreground clears it with no request.
            Properties.setValue(PersonalAppHost.KeyStorage.PROPERTY, PersonalReads.record()["key"]);
        }
        if (freshInstall()) {
            require(_stage == 2 && posts == 0 && gets == 0 && !intent, "fresh install made an unsolicited request");
        }
        if (arm()) {
            require(posts == 0 && gets == 0 && PersonalAppHost.flow.state == :phone, "arm made a network request");
            Store.put("fixturePhase", 1);
        } else if (gate(0) || competition(0)) {
            Store.put("fixturePhase", 1);
        } else if (history(1)) {
            Store.put("fixturePhase", 2);
        } else if (fill()) {
            Store.put("fixturePhase", _phase + 1);
        }
        mark("foreground-exit");
    }
}

// A retry pace that never fires: the walk's own presses are the only reads.
class PersonalHeldRetry {
    function invoke(callback) {}
}
