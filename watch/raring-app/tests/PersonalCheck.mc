import Toybox.Application;
import Toybox.Communications;
import Toybox.Lang;
import Toybox.PersistedContent;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;

class PersonalCheck extends Application.AppBase {
    function initialize() { AppBase.initialize(); }

    function onStop(state as Dictionary?) as Void { System.println("PERSONAL closed"); }

    function getInitialView() {
        Connect.transport = new PersonalCheckTransport();
        Connect.clock = PersonalCheckData.morningTime();
        Source.scheduleFeed = [null, null];
        Store.keep = true;
        return [new PersonalCheckView(), new WatchUi.BehaviorDelegate()];
    }
}

// Validate the logical SDK request before substituting the only reachable host.
class PersonalCheckTransport {
    const HOST = "https://personal.connectapi.garmin.com";
    const TOKEN = "/personalapitoken-service/personal-api/personal-api-key/token";
    const SLEEP = "/sleep-service/sleep/dailySleepSummariesByDate?startDate=";
    const HRV = "/hrv-service/hrv/daily/";
    const WEIGHT = "/weight-service/weight/range/";
    const AGE = "/fitnessage-service/fitnessage/v2/";
    const HEART = "/wellness-service/wellness/dailyHeartRate?date=";
    // The service's morning job asks for sleep as text; foreground jobs ask for JSON.
    var sleepText = false;
    const RUNNING = "/metrics-service/metrics/maxmet/daily/";

    function dateAt(path, first) {
        if (path.length() < first + 10) { return false; }
        var raw = path.substring(first, first + 10);
        var day = Calendar.parse(raw);
        return day != null && raw.equals(Clock.iso(day));
    }

    function single(path, prefix) { return path.length() == prefix.length() + 10 && dateAt(path, prefix.length()); }

    function pair(path, prefix, separator, suffix) {
        var i = prefix.length();
        var j = i + 10;
        var k = j + separator.length();
        return path.length() == k + 10 + suffix.length() && dateAt(path, i) && dateAt(path, k) &&
            separator.equals(path.substring(j, k)) && suffix.equals(path.substring(k + 10, null));
    }

    function route(path) {
        if (path.equals(TOKEN)) { return "token"; }
        if (path.find(SLEEP) == 0 && pair(path, SLEEP, "&endDate=", "")) { return "sleep"; }
        if (path.find(HRV) == 0 && pair(path, HRV, "/", "")) { return "hrv"; }
        if (path.find(WEIGHT) == 0 && pair(path, WEIGHT, "/", "?includeAll=false")) { return "weight"; }
        if (path.find(AGE) == 0 && single(path, AGE)) { return "age"; }
        if (path.find(HEART) == 0 && single(path, HEART)) { return "hr"; }
        if (path.find(RUNNING) == 0 && pair(path, RUNNING, "/", "?sport=RUNNING")) { return "vo2"; }
        return null;
    }

    function invoke(url, params, options, callback) {
        var path = url instanceof String && url.find(HOST + "/") == 0 ? url.substring(HOST.length(), null) : "";
        var source = route(path);
        var token = "token".equals(source);
        var text = token || sleepText && ("sleep".equals(source) || "weight".equals(source));
        var methodType = token ? Communications.HTTP_REQUEST_METHOD_POST : Communications.HTTP_REQUEST_METHOD_GET;
        var response = text ? Communications.HTTP_RESPONSE_CONTENT_TYPE_TEXT_PLAIN : Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON;
        var auth = token ? "ApiKey " + PersonalFixture.key() : "Bearer " + PersonalFixture.token();
        var headers = options instanceof Dictionary ? options[:headers] : null;
        if (source == null || params != null || !(headers instanceof Dictionary) || headers.size() != 1 ||
                !auth.equals(headers["Authorization"]) || options.size() != 3 || options[:method] != methodType ||
                options[:responseType] != response) {
            refused(callback);
            return;
        }
        var reply = new PersonalCheckReply(source, callback);
        Communications.makeWebRequest(PersonalFixture.baseUrl() + path, null, options, new Lang.Method(reply, :received));
    }

    function refused(callback) {
        PersonalCheckData.fail("unexpected logical SDK request");
        callback.invoke(-1, null);
    }
}

class PersonalTransportRejection extends PersonalCheckTransport {
    private var _refused = 0;

    function run() {
        var options = {:method => Communications.HTTP_REQUEST_METHOD_POST,
            :headers => {"Authorization" => "ApiKey " + PersonalFixture.key()},
            :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_TEXT_PLAIN};
        invoke("https://personal.connectapi.garmin.com.invalid" + TOKEN, null, options, method(:rejected));
        invoke(HOST + TOKEN + "?redirect=1", null, options, method(:rejected));
        invoke(HOST + TOKEN, {"extra" => 1}, options, method(:rejected));
        return _refused == 3;
    }

    function refused(callback) { callback.invoke(-1, null); }

    function rejected(code, data) {
        if (code == -1 && data == null) { _refused++; }
    }
}

class PersonalCheckReply {
    private var _source;
    private var _callback;
    private var _started;
    function initialize(source, callback) {
        _source = source;
        _callback = callback;
        _started = System.getTimer();
    }
    function received(code as Number, body as Null or ByteArray or Dictionary or String or PersistedContent.Iterator) as Void {
        PersonalCheckData.sample(_source);
        System.println("PERSONAL reply " + _source + " " + (System.getTimer() - _started) + " " + code);
        _callback.invoke(code, body);
    }
}

module PersonalCheckData {
    const LAST = 59;
    const RECOMMENDATION_SLOT = 24;

    function fail(reason) { System.println("PERSONAL FAIL " + reason); }

    function sample(label) {
        System.println("PERSONAL sample " + label + " " + System.getSystemStats().usedMemory);
    }

    function day(index) {
        var d = PersonalFixture.today();
        return Calendar.civil(d / 10000, d / 100 % 100, d % 100) - (LAST - index);
    }

    function morningTime() { return Clock.start(day(LAST), 0) + 8 * 3600; }

    function field(row, key) { return row instanceof Dictionary ? row[key] : null; }

    function words(v) { return v == null ? "-" : v.toString(); }

    const SUMMARY_KEYS = ["nb", "nx", "be", "ab", "ws", "we"];

    function dayResult(index, dd, rec, debt, bt) {
        var fields = "";
        var keys = Night.keys();
        for (var i = 0; i < keys.size(); i++) { fields += (i == 0 ? "" : ",") + words(field(dd, keys[i])); }
        for (var j = 0; j < SUMMARY_KEYS.size(); j++) { fields += "," + words(field(dd, SUMMARY_KEYS[j])); }
        System.println("PERSONAL day " + index + " " + fields + " " + words(rec) + " " +
            (debt == null ? "-" : debt.format("%.4f")) + " " + words(bt));
    }

    function done(mode) {
        sample("completion");
        System.println("PERSONAL done " + mode);
    }
}

class PersonalCheckRun {
    private var _mode;
    private var _timer;
    private var _index = 0;
    private var _progress = 0;

    function initialize() {
        _mode = PersonalFixture.mode();
        _timer = new Timer.Timer();
    }

    function advance() { _timer.start(method(:step), 50, false); }

    function matches(dd, expected) {
        if (dd == null) { return expected.size() == 0; }
        var keys = ["rh", "hv", "sl", "nd", "ss", "nb", "nx", "be", "ab", "ws", "we"];
        for (var i = 0; i < keys.size(); i++) {
            var key = keys[i];
            if (dd[key] != expected[key]) { return false; }
        }
        return true;
    }

    function save(index, dd) {
        if (dd.size() == 0) { return; }
        var d = PersonalCheckData.day(index);
        Collect.settle(d, dd, true);
        Store.putDay(d, dd);
    }

    function observe(index) {
        var d = PersonalCheckData.day(index);
        var dd = Store.readDay(Store.dayKey(d));
        var expected = PersonalFixture.expected(index);
        if (!matches(dd, expected) ||
                (index == PersonalCheckData.RECOMMENDATION_SLOT && dd.size() != expected.size())) {
            PersonalCheckData.fail("normalized fields at index " + index);
            return false;
        }
        var bed = Pages.BedPlan.tonight(Clock.start(d, 0) + 8 * 3600);
        var bt = bed != null && bed[:wakeFrom] == :usual ? bed[:bed] : null;
        PersonalCheckData.dayResult(index, dd, PersonalCheckData.field(dd, "rc"), Collect.debt(dd), bt);
        return true;
    }

    function step() as Void {
        var last = PersonalCheckData.LAST;
        if (_mode.find("controls") == 0) {
            if (_mode.equals("controls")) {
                if (!new PersonalTransportRejection().run()) { PersonalCheckData.fail("unexpected destination not refused"); return; }
                PersonalReadingsCheck.run(method(:readingsDone));
            } else { PersonalFixture.controls(method(:controlsDone)); }
            return;
        }
        if (_mode.equals("fitness-age")) {
            var cases = PersonalFixture.ageCases();
            var row = cases[_index];
            var d = PersonalCheckData.day(last);
            var got = PersonalFixture.age(row[1], d);
            if (row[2] == null ? got != null : got == null || got[0] != d + row[3] || got[1] != row[2]) {
                PersonalCheckData.fail("fitness age case " + row[0]);
                return;
            }
            System.println("PERSONAL age case " + row[0]);
            _index++;
            if (_index == cases.size()) { PersonalCheckData.done(_mode); }
            else { advance(); }
            return;
        }
        if (historyMode() || _mode.equals("weekly")) {
            PersonalFixture.seed();
            if (!PersonalFixture.start(_mode, PersonalCheckData.morningTime(), method(:received), method(:progress), method(:weeklyDone))) {
                PersonalCheckData.fail("job refused");
            }
            return;
        }
        if (_mode.equals("reference")) {
            save(_index, PersonalFixture.expected(_index));
            if (!observe(_index)) { return; }
            if (_index < last) { _index++; advance(); return; }
            if (!referenceFitness()) { return; }
            var d = PersonalCheckData.day(last);
            Store.drop(Store.dayKey(d));
            var fields = PersonalFixture.expected(last);
            fields["nd"] = fields["nb"];
            save(last, fields);
            var dd = Store.day(d);
            if (dd["nd"] != dd["nb"] || dd["rc"] == null) { PersonalCheckData.fail("reference fallback"); return; }
            System.println("PERSONAL fallback " + dd["rc"]);
            PersonalCheckData.done(_mode);
            return;
        }
        if (_index < last - 1) {
            save(_index, PersonalFixture.expected(_index));
            _index++;
            advance();
            return;
        }
        PersonalFixture.seed();
        // The two-day job reads no heart rate: the nights already hold the estimate the watch's ring gave them.
        for (var i = last - 1; i <= last; i++) {
            var rh = PersonalFixture.expected(i)["rh"];
            if (rh != null) {
                var kept = Store.dayOrNew(PersonalCheckData.day(i));
                kept["rh"] = rh;
                Store.putDay(PersonalCheckData.day(i), kept);
            }
        }
        var transport = Connect.transport;
        transport.sleepText = _mode.find("morning") == 0;
        if (!PersonalFixture.start(_mode, PersonalCheckData.morningTime(), method(:received), method(:progress), method(:weeklyDone))) {
            PersonalCheckData.fail("two-day job refused");
        }
    }

    function readingsDone(ok) {
        if (ok) { PersonalFixture.controls(method(:controlsDone)); }
        else { controlsDone(false); }
    }

    function controlsDone(ok) {
        if (ok) { PersonalCheckData.done(_mode); }
        else { PersonalCheckData.fail("controls did not pass"); }
    }

    function progress(nights) { _progress = nights; }

    function historyMode() { return _mode.equals("history") || _mode.equals("oversize"); }

    function received(code, nights) {
        if (code != 200 || !(nights instanceof Number)) {
            PersonalCheckData.fail("job response " + code);
            return;
        }
        System.println("PERSONAL nights " + nights + " " + _progress);
        _index = historyMode() ? 0 : PersonalCheckData.LAST - 1;
        _timer.start(method(:observeNext), 50, false);
    }

    function observeNext() {
        if (!observe(_index)) { return; }
        if (_index < PersonalCheckData.LAST) {
            _index++;
            _timer.start(method(:observeNext), 50, false);
            return;
        }
        if (historyMode() && (!savedFitness(false) || !historyControls())) { return; }
        if (_mode.equals("opening")) {
            if (Store.get("gh") == null) { PersonalCheckData.fail("opening released the caller gate"); return; }
            Connect.free();
            if (!savedFitness(true)) { return; }
        }
        PersonalCheckData.done(_mode);
    }

    function weeklyDone(code) {
        if (code != 200) { PersonalCheckData.fail("weekly response " + code); return; }
        if (savedFitness(true)) { PersonalCheckData.done(_mode); }
    }

    function referenceFitness() {
        var data = PersonalFixture.fitness();
        var ages = data[:age];
        for (var i = 0; i < ages.size(); i++) { Pages.Reads.putAge(ages[i][0], ages[i][1]); }
        var running = data[:vo2];
        for (var j = 0; j < running.size(); j++) { Pages.Reads.put("vo", running[j][0], running[j][1], Pages.Reads.KEEP_VO2); }
        return savedFitness(false);
    }

    function fitnessPoints(values, wanted) {
        if (!(values instanceof Array) || values.size() != wanted.size()) { return null; }
        var out = "";
        for (var i = 0; i < values.size(); i++) {
            if (values[i][0] != wanted[i][0] || values[i][1] != wanted[i][1]) { return null; }
            out += (i == 0 ? "" : ",") + values[i][1];
        }
        return out;
    }

    function savedFitness(weekly) {
        var want = PersonalFixture.fitness();
        var ages = want[:age];
        var age = fitnessPoints(PersonalCheckData.field(Store.get("fa"), "days"), weekly ? [ages[1]] : ages);
        var running = weekly && Store.get("vo") == null ? "-" : fitnessPoints(Store.get("vo"), want[:vo2]);
        if (age == null || running == null) { PersonalCheckData.fail("fitness points did not match"); return false; }
        System.println("PERSONAL fitness " + age + " " + running);
        return true;
    }

    function historyControls() {
        var shifted = PersonalFixture.shiftedWake();
        var d = PersonalCheckData.day(shifted[:index]);
        var row = {"calendarDate" => Clock.iso(d), "sleepEndTimestampLocal" => shifted[:text]};
        var key = Store.dayKey(d);
        var text = PersonalFixture.mapSleep([row], d, d);
        row["sleepEndTimestampLocal"] = shifted[:ms];
        var epoch = PersonalFixture.mapSleep([row], d, d);
        if (PersonalCheckData.field(text, key) != null ||
                PersonalCheckData.field(PersonalCheckData.field(epoch, key), "be") != shifted[:relative] ||
                Connect.wakeSeconds(shifted[:ms], d) != shifted[:relative]) {
            PersonalCheckData.fail("shifted wake comparison");
            return false;
        }
        System.println("PERSONAL wake text refused");
        var today = PersonalCheckData.day(PersonalCheckData.LAST);
        var wrong = Store.readDay(Store.dayKey(today));
        var saved = wrong["hv"];
        wrong["hv"] += 1;
        var detected = !matches(wrong, PersonalFixture.expected(PersonalCheckData.LAST));
        wrong["hv"] = saved;
        if (!detected) { PersonalCheckData.fail("injected HRV difference not found"); return false; }
        System.println("PERSONAL injection detected");
        if (!nestedWakeControl()) { PersonalCheckData.fail("nested sleep date control"); return false; }
        return true;
    }

    function nestedWakeControl() {
        var index = PersonalCheckData.RECOMMENDATION_SLOT;
        var d = PersonalCheckData.day(index);
        var now = Clock.start(d, 0) + 8 * 3600;
        var row = PersonalFixture.nestedWake();
        var date = row["sleepNeed"]["calendarDate"];
        row["calendarDate"] = "not a calendar date";
        if (PersonalFixture.mapSleep([row], d, d) != null) { return false; }
        row["calendarDate"] = Clock.iso(d + 1);
        if (PersonalFixture.mapSleep([row], d, d) != null) { return false; }
        row["calendarDate"] = "";
        for (var i = 0; i < 3; i++) {
            row["sleepNeed"]["calendarDate"] = [null, "2026-11-31", Clock.iso(d + 1)][i];
            if (PersonalFixture.mapSleep([row], d, d) != null) { return false; }
        }
        row["sleepNeed"]["calendarDate"] = date;
        var days = PersonalFixture.mapSleep([row], d, d);
        var clean = Store.day(d);
        var dd = PersonalCheckData.field(days, Store.dayKey(d));
        if (!(dd instanceof Dictionary) || dd.size() != 2) { return false; }
        dd["hv"] = clean["hv"];
        save(index, dd);
        if (!matches(Store.readDay(Store.dayKey(d)), PersonalFixture.expected(index))) { return false; }
        // These summaries have no comparable confirmed starts. The nested
        // recommendation cannot supply a wake, even for a passive bedtime.
        var bed = Pages.BedPlan.tonight(now);
        if (bed != null || dd["be"] != null || dd["ab"] != null) { return false; }
        Store.putDay(d, clean);
        System.println("PERSONAL nested wake ignored");
        return true;
    }
}

class PersonalCheckView extends WatchUi.View {
    private var _runner;
    function initialize() { View.initialize(); }
    function onShow() {
        if (_runner != null) { return; }
        if (!PersonalFixture.mode().equals("controls-resume") && Store.days().size() != 0) {
            PersonalCheckData.fail("initial history");
            return;
        }
        _runner = new PersonalCheckRun();
        _runner.advance();
    }
    function onUpdate(dc) { dc.clear(); }
}

// Other walks compile this file but never select this entry point. Only the
// private build replaces this module with fixture data and production bindings.
module PersonalFixture {
    function mode() { return "unconfigured"; }
    function baseUrl() { return "http://127.0.0.1:1"; }
    function today() { return 0; }
    function key() { return ""; }
    function token() { return ""; }
    function expected(index) { return {}; }
    function fitness() { return {}; }
    function ageCases() { return []; }
    function age(body, day) { return null; }
    function shiftedWake() { return {}; }
    function nestedWake() { return {}; }
    function mapSleep(body, first, last) { return null; }
    function seed() {}
    function start(mode, now, done, progress, weeklyDone) { return false; }
    function controls(done) {}
}
