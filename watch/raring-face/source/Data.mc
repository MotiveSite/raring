import Toybox.Application;
import Toybox.Application.Storage;
import Toybox.Complications;
import Toybox.Lang;
import Toybox.Math;
import Toybox.SensorHistory;
import Toybox.System;
import Toybox.Time;
import Toybox.Time.Gregorian;
import Toybox.ActivityMonitor;
import Toybox.Activity;
import Toybox.Weather;

// Readings and snapshot sources: Garmin's native data and Raring's published
// numbers. Config owns settings and subscriptions; Opt owns option formats.
module Data {
    // Weather.CONDITION_* to an icon: sun, partly, cloud, rain, snow (w).
    const SKY = "spcrwcrwccrrrrrrwwwwcwpsrrrrrccrrcwcrcccsrrwwrwwwrwwpc";
    // Weather.CONDITION_* names for the lines' longer form; 53 is unknown.
    const CONDITIONS = ["Clear", "Partly cloudy", "Mostly cloudy", "Rain", "Snow", "Windy",
        "Thunderstorms", "Wintry mix", "Fog", "Hazy", "Hail", "Scattered showers", "Scattered storms",
        "Precipitation", "Light rain", "Heavy rain", "Light snow", "Heavy snow", "Light rain/snow",
        "Heavy rain/snow", "Cloudy", "Rain and snow", "Partly clear", "Mostly clear", "Light showers",
        "Showers", "Heavy showers", "Chance of showers", "Chance of storms", "Mist", "Dust", "Drizzle",
        "Tornado", "Smoke", "Ice", "Sand", "Squall", "Sandstorm", "Volcanic ash", "Haze", "Fair",
        "Hurricane", "Tropical storm", "Chance of snow", "Chance of rain/snow", "Cloudy, chance of rain",
        "Cloudy, chance of snow", "Cloudy, chance of rain/snow", "Flurries", "Freezing rain", "Sleet",
        "Ice and snow", "Thin clouds"];

    var cfg = null;
    var _ids = [null, null];
    var _subscribed = [null, null];
    const LABELS = ["Raring Recovery", "Raring Exertion"];
    const NONE = "—";
    // The app schedules a five-minute refresh; Garmin can defer background work.
    const MAX_AGE = 30 * 60;
    const PREVIEW_KEY = "raring_summary";
    const GAP_KEY = "raring_missing_since";
    const SEEN_KEY = "raring_has_summary";
    var _preview = {};
    var _removed = [false, false];
    var _discoverAt = 0;
    var sourceStates = ["missing", "missing"];
    var _stressAt = -1;
    var _stress = null;
    var readErrors = {};

    // Settings live in Config. Keep forwarding hooks for existing harnesses.
    function load() as Void { Config.load(); }
    function save() as Void { Config.save(); }
    function subscribeNative() as Void { Config.subscribeNative(); }
    function swapFrom(pos, key) { return Config.swapFrom(pos, key); }
    function setComp(pos, key) as Void { Config.setComp(pos, key); }
    function shown() { return Config.shown(); }
    function battPctFits() { return Config.battPctFits(); }

    // ---------------------------------------------------------------- Garmin

    function garmin(type) { return garminId(type, new Complications.Id(type)); }

    function garminId(type, id) {
        if (DEMO != null && DEMO["n"] != null && DEMO["n"].hasKey(type)) { return DEMO["n"][type]; }
        try {
            var c = Complications.getComplication(id);
            return c == null ? null : c.value;
        } catch (e instanceof Lang.Exception) {
            // println is suppressed on hardware during partial updates. Flush
            // one error per type at the next full draw instead of hiding it.
            readErrors[type] = e.getErrorMessage();
            return null;
        }
    }

    function num(v) {
        if (v instanceof Lang.Number || v instanceof Lang.Float || v instanceof Lang.Double || v instanceof Lang.Long) {
            return v;
        }
        return null;
    }

    // Read on every update: a native complication can be null for the first
    // minutes after the face starts.
    function needs(keys, key) { return keys.indexOf(key) >= 0; }

    // Only shown native keys, HR, and sunrise/sunset for automatic theme.
    function readings() {
        var keys = Config.readingKeys();
        var sun = needs(keys, "sun") || Config.autoTheme();
        var battery = needs(keys, "battery");
        var stats = battery || needs(keys, "solar") ? System.getSystemStats() : null;
        var goals = needs(keys, "steps") || needs(keys, "imin") ? ActivityMonitor.getInfo() : null;
        var r = {
            :hr => num(garmin(Complications.COMPLICATION_TYPE_HEART_RATE)),
            :battD => battery ? (DEMO != null && DEMO["n"] != null && DEMO["n"].hasKey("bd") ? DEMO["n"]["bd"] : stats.batteryInDays) : null,
            :battP => battery ? (DEMO != null && DEMO["n"] != null && DEMO["n"].hasKey("bp") ? DEMO["n"]["bp"] : stats.battery) : null,
            :solar => needs(keys, "solar") ? demoNative("solar", stats has :solarIntensity ? num(stats.solarIntensity) : null) : null,
            :stepsGoal => needs(keys, "steps") ? demoNative("stepsGoal", goals.stepGoal) : null,
            :iminGoal => needs(keys, "imin") ? demoNative("iminGoal", goals has :activeMinutesWeekGoal ? goals.activeMinutesWeekGoal : null) : null,
            :rise => sun ? num(garmin(Complications.COMPLICATION_TYPE_SUNRISE)) : null,
            :set => sun ? num(garmin(Complications.COMPLICATION_TYPE_SUNSET)) : null,
            :bb => needs(keys, "bb") ? num(garmin(Complications.COMPLICATION_TYPE_BODY_BATTERY)) : null,
            :steps => needs(keys, "steps") ? num(garmin(Complications.COMPLICATION_TYPE_STEPS)) : null,
            :sleep => needs(keys, "sleep") && Opt.sleepAvailable() ? num(garmin(Opt.typeOf("sleep", null))) : null,
            :alt => needs(keys, "alt") ? num(garmin(Complications.COMPLICATION_TYPE_ALTITUDE)) : null,
            :event => needs(keys, "event") ? garmin(Complications.COMPLICATION_TYPE_CALENDAR_EVENTS) : null,
            :notif => nativeValue(keys, "notif"), :floors => nativeValue(keys, "floors"), :imin => nativeValue(keys, "imin"),
            :kcal => nativeValue(keys, "kcal"), :press => nativeValue(keys, "press"), :spo2 => nativeValue(keys, "spo2"),
            :resp => nativeValue(keys, "resp"), :rtime => nativeValue(keys, "rtime"),
            :vo2r => nativeValue(keys, "vo2r"), :vo2b => nativeValue(keys, "vo2b"),
            :temp => null, :cond => null, :hi => null, :lo => null,
        };
        if (needs(keys, "weather")) { weather(r); }
        if (sun && r[:rise] != null && r[:set] != null) {
            var kept = Storage.getValue("sun");
            if (!(kept instanceof Array) || kept[0] != r[:rise] || kept[1] != r[:set]) { Storage.setValue("sun", [r[:rise], r[:set]]); }
        }
        return r;
    }

    function demoNative(key, value) {
        return DEMO != null && DEMO["n"] != null && DEMO["n"].hasKey(key) ? DEMO["n"][key] : value;
    }

    function nativeValue(keys, key) { return needs(keys, key) ? num(garmin(Opt.typeOf(key, null))) : null; }

    // One observation for all four figures, Celsius: the high/low
    // complication is only a display string. Any of them can be null until
    // the phone sends weather, and each is checked before it's drawn.
    function weather(r) as Void {
        if (DEMO != null && DEMO["n"] != null && DEMO["n"].hasKey(8)) {
            var d = DEMO["n"];
            r[:cond] = d[8]; r[:temp] = d[38]; r[:hi] = d["hi"]; r[:lo] = d["lo"];
        } else if (Toybox has :Weather) {
            try {
                var w = Weather.getCurrentConditions();
                if (w != null) {
                    r[:cond] = w.condition; r[:temp] = w.temperature;
                    r[:hi] = w.highTemperature; r[:lo] = w.lowTemperature;
                }
            } catch (e instanceof Lang.Exception) {
                readErrors["weather"] = e.getErrorMessage();
            }
        }
        r[:cond] = num(r[:cond]);
        r[:temp] = num(r[:temp]);
        r[:hi] = num(r[:hi]);
        r[:lo] = num(r[:lo]);
    }

    function worstReadings() {
        return {:hr => 220, :battD => 48, :battP => 100, :solar => 100, :rise => 28200, :set => 65100,
            :bb => 100, :steps => 9900, :sleep => 100, :alt => 8848, :temp => 40, :cond => 1, :hi => 40, :lo => 38,
            :event => "20:08", :notif => 99, :floors => 999, :imin => 9999,
            :kcal => 2450, :press => 101300, :spo2 => 97, :resp => 14, :rtime => 1080,
            :vo2r => 52, :vo2b => 55};
    }

    function hm(sec) {
        var m = (sec / 60).toNumber();
        return (m / 60 % 24).format("%02d") + ":" + (m % 60).format("%02d");
    }

    // Rounded before formatting so -0.4 reads "0", not "-0".
    function deg(c) {
        if (c == null) { return "--"; }
        return Math.round(cfg["temp"].equals("F") ? c * 9 / 5.0 + 32 : c).toNumber().toString();
    }

    function condition(cond) {
        if (cond == null) { return null; }
        var i = cond.toNumber();
        return i >= 0 && i < CONDITIONS.size() ? CONDITIONS[i] : null;
    }

    function n0(v) { return v == null ? "--" : v.format("%.0f"); }

    // Sunrise until it passes, then sunset, then tomorrow's (≈ today's) sunrise.
    function nextSun(r) {
        if (r[:rise] == null || r[:set] == null) { return [Icons.SUNRISE, null, Complications.COMPLICATION_TYPE_SUNRISE]; }
        var t = System.getClockTime();
        var sec = t.hour * 3600 + t.min * 60;
        if (sec < r[:rise] || sec >= r[:set]) { return [Icons.SUNRISE, r[:rise], Complications.COMPLICATION_TYPE_SUNRISE]; }
        return [Icons.SUNSET, r[:set], Complications.COMPLICATION_TYPE_SUNSET];
    }

    function sky(cond) {
        if (cond == null || cond < 0 || cond >= SKY.length()) { return Icons.CLOUD; }
        var i = cond.toNumber();
        var c = SKY.substring(i, i + 1);
        return c.equals("s") ? Icons.SUN : c.equals("p") ? Icons.PARTLY : c.equals("r") ? Icons.RAIN
            : c.equals("w") ? Icons.SNOW : Icons.CLOUD;
    }

    // The next-event complication's value is only the event's time ("14:30"
    // or "2:30 PM"); it carries no title.
    function evTime(v) {
        if (!(v instanceof Lang.String)) { return null; }
        var colon = v.find(":");
        if (colon == null || colon == 0) { return null; }
        var h = v.substring(0, colon).toNumber();
        var m = v.substring(colon + 1, colon + 3).toNumber();
        if (h == null || m == null) { return null; }
        var low = v.toLower();
        if (low.find("p") != null && h < 12) { h += 12; }
        if (low.find("a") != null && h == 12) { h = 0; }
        return h.format("%02d") + ":" + m.format("%02d");
    }

    // Light from sunrise to sunset; without sun times keep the last theme.
    function light(r) {
        // An AMOLED face is always on black paper.
        if (Screen.amoled()) { return false; }
        var theme = cfg["theme"];
        if (theme.equals("light")) { return true; }
        if (theme.equals("dark")) { return false; }
        var sun = [r[:rise], r[:set]];
        if (sun[0] == null || sun[1] == null) {
            var kept = Storage.getValue("sun");
            if (!(kept instanceof Array)) { return Storage.getValue("light") == true; }
            sun = kept;
        }
        var t = System.getClockTime();
        var sec = t.hour * 3600 + t.min * 60;
        var on = sec >= sun[0] && sec < sun[1];
        if (Storage.getValue("light") != on) { Storage.setValue("light", on); }
        return on;
    }

    // ---------------------------------------------------------------- Raring

    function discover() as Void {
        _discoverAt = DEMO != null && DEMO["now"] != null ? DEMO["now"] : Time.now().value();
        var found = [null, null];
        // Connect IQ exposes custom publishers by their complication labels, not app IDs.
        try {
            var it = Complications.getComplications();
            var c = it.next();
            while (c != null) {
                for (var i = 0; i < LABELS.size(); i++) {
                    if (found[i] == null && LABELS[i].equals(c.longLabel)) { found[i] = c.complicationId; }
                }
                c = it.next();
            }
        } catch (e instanceof Lang.Exception) {
            readErrors["Raring discovery"] = e.getErrorMessage();
            return;
        }
        for (var i = 0; i < _ids.size(); i++) {
            // Only a completed discovery can establish that a known ID went away.
            var known = _ids[i] != null ? _ids[i] : _subscribed[i];
            if (known != null && (found[i] == null || !known.equals(found[i]))) { _removed[i] = true; }
        }
        _ids = found;
        for (var i = 0; i < _ids.size(); i++) {
            var old = _subscribed[i];
            if (old != null && (_ids[i] == null || !old.equals(_ids[i]))) {
                try {
                    Complications.unsubscribeFromUpdates(old);
                    _subscribed[i] = null;
                } catch (e instanceof Lang.Exception) { System.println("raring unsubscribe=" + i + " threw"); }
            }
        }
        for (var i = 0; i < _ids.size(); i++) {
            var id = _ids[i];
            if (id == null || _subscribed[i] != null) { continue; }
            try { if (Complications.subscribeToUpdates(id)) { _subscribed[i] = id; } }
            catch (e instanceof Lang.Exception) { System.println("raring subscribe=" + i + " error=" + e.getErrorMessage()); }
        }
    }

    function raringId() { return _ids[0] != null ? _ids[0] : _ids[1]; }

    // Stress is a launch target only; it has no published reading to subscribe to.
    function stressId() {
        try {
            var it = Complications.getComplications();
            for (var c = it.next(); c != null; c = it.next()) {
                if ("Raring Stress".equals(c.longLabel)) { return c.complicationId; }
            }
        } catch (e instanceof Lang.Exception) {
            readErrors["Stress discovery"] = e.getErrorMessage();
        }
        return null;
    }

    function publication(i) {
        if (_ids[i] == null) { return null; }
        try {
            var c = Complications.getComplication(_ids[i]);
            if (c != null) { return c.value; }
        } catch (e instanceof Lang.Exception) {
            readErrors[LABELS[i]] = e.getErrorMessage();
        }
        return null;
    }

    // toNumber alone also accepts a prefix such as "7x".
    function integer(s) {
        var n = s.toNumber();
        return n != null && n.toString().equals(s) ? n : null;
    }

    // Null is an explicit absence; false is a malformed score.
    function score(s) {
        if (NONE.equals(s)) { return null; }
        var n = integer(s);
        return n != null && n >= 0 && n <= 100 ? n : false;
    }

    function readAim(out, e, lo, hi, flag, yes, no) {
        var exertion = score(e);
        var low = score(lo);
        var high = score(hi);
        if (exertion instanceof Lang.Boolean || low instanceof Lang.Boolean || high instanceof Lang.Boolean) { return false; }
        if (!(yes.equals(flag) || no.equals(flag) || NONE.equals(flag))) { return false; }
        out["e"] = exertion;
        if (low != null && high != null) {
            if (low > high) { return false; }
            if (!NONE.equals(flag)) {
                out["lo"] = low; out["hi"] = high; out["prov"] = yes.equals(flag);
            }
        }
        return true;
    }

    // Validate the whole publication before looking at the other source.
    function record(raw, i, now, midnight) {
        if (raw == null) { return :missing; }
        if (!(raw instanceof Lang.String)) { return :invalid; }
        if (LABELS[i].equals(raw)) { return :missing; }
        var f = Ui.split(raw, "|");
        if (f.size() != (i == 0 ? 6 : 13) || !f[0].equals("1")) { return :invalid; }
        var stamp = integer(f[1]);
        if (stamp == null || stamp < 0 || stamp > now) { return :invalid; }
        var extra = f[i == 0 ? 4 : 5];
        var complete = !NONE.equals(extra);
        var out = {"t" => stamp, :complete => complete};
        if (i == 0) {
            var rec = score(f[2]);
            if (rec instanceof Lang.Boolean) { return :invalid; }
            out["r"] = rec;
            // The app is waiting for last night from Garmin.
            out["w"] = "W".equals(f[5]);
            if (complete) {
                if (extra.find("X:") != 0 || extra.length() <= 2) { return :invalid; }
                var x = Ui.split(extra.substring(2, extra.length()), ",");
                if (x.size() != 4 || !readAim(out, x[0], x[1], x[2], x[3], "1", "0")) { return :invalid; }
            }
        } else {
            if (!readAim(out, f[2], f[3], f[4], f[12], "true", "false")) { return :invalid; }
            if (complete) {
                if (extra.find("R:") != 0 || extra.length() <= 2) { return :invalid; }
                var rec = score(extra.substring(2, extra.length()));
                if (rec instanceof Lang.Boolean) { return :invalid; }
                out["r"] = rec;
            }
        }
        if (stamp < midnight || now - stamp > MAX_AGE) { return :expired; }
        if (complete) { out[:packet] = [i, raw]; }
        return out;
    }

    function readPair(now, midnight) {
        var raw = DEMO != null && DEMO["publications"] != null ? DEMO["publications"] : [publication(0), publication(1)];
        return [record(raw[0], 0, now, midnight), record(raw[1], 1, now, midnight)];
    }

    function freshness(r) {
        return r == :missing ? "missing" : r == :expired ? "expired" : r == :invalid ? "invalid" : "fresh";
    }

    function needsDiscovery(i, value) {
        var id = _ids[i];
        var sub = _subscribed[i];
        // A publisher can be readable even when it couldn't be subscribed to.
        return id == null || sub == null || !sub.equals(id) || value == :missing || value == :expired;
    }

    function localMidnight() {
        return DEMO != null && DEMO["midnight"] != null ? DEMO["midnight"] : Time.today().value();
    }

    function snapshot(now) {
        var midnight = localMidnight();
        if (DEMO != null && DEMO["snap"] != null) {
            var d = DEMO["snap"];
            d["t"] = now - (d["age"] == null ? 0 : d["age"]);
            return d["t"] >= midnight && now - d["t"] <= MAX_AGE ? d : {"status" => "STALE"};
        }
        var pair = readPair(now, midnight);
        // Discovery can replace the IDs, so read both again after a retry.
        if (now - _discoverAt >= 600 && (needsDiscovery(0, pair[0]) || needsDiscovery(1, pair[1]))) {
            discover();
            pair = readPair(now, midnight);
        }
        var rec = pair[0]; var exe = pair[1];
        sourceStates[0] = freshness(rec); sourceStates[1] = freshness(exe);
        var haveRec = rec instanceof Lang.Dictionary;
        var haveExe = exe instanceof Lang.Dictionary;
        if (haveRec && haveExe) {
            if (rec["t"] > exe["t"]) { return rec; }
            if (rec["t"] < exe["t"]) { return exe; }
            if (rec[:complete]) { return rec; }
            if (!exe[:complete]) { exe["r"] = rec["r"]; }
            return exe;
        }
        if (haveRec) { return rec; }
        if (haveExe) { return exe; }
        if (rec == :expired || exe == :expired) { return {"status" => "STALE"}; }
        if (rec == :invalid || exe == :invalid) { return {"status" => "UPDATE"}; }
        return {"status" => "NO DATA"};
    }

    function previewState() {
        if (DEMO == null) { return _preview; }
        if (DEMO["returnPreview"] == null) { DEMO["returnPreview"] = {}; }
        return DEMO["returnPreview"];
    }

    function remember(state, packet, persist) as Void {
        var old = state[:packet];
        if (old == packet || (packet != null && old instanceof Array && old.size() == 2 &&
            old[0] instanceof Lang.Number && old[0] == packet[0] && old[1] instanceof Lang.String && packet[1].equals(old[1]))) { return; }
        state[:packet] = packet;
        if (!persist) { return; }
        try {
            if (packet == null) { Storage.deleteValue(PREVIEW_KEY); }
            else { Storage.setValue(PREVIEW_KEY, packet); }
        } catch (e instanceof Lang.Exception) {
            // A failed replacement must not keep an obsolete packet if it can be removed.
            if (packet != null) {
                try { Storage.deleteValue(PREVIEW_KEY); } catch (ignored instanceof Lang.Exception) { }
            }
        }
    }

    function setMissingSince(state, since, persist) as Void {
        if (state[:missingSince] == since) { return; }
        state[:missingSince] = since;
        if (!persist) { return; }
        // The face can be started again during the same outage, even with no summary.
        try {
            if (since == null) { Storage.deleteValue(GAP_KEY); }
            else { Storage.setValue(GAP_KEY, since); }
        } catch (e instanceof Lang.Exception) { }
    }

    function cachedSummary(packet, now) {
        if (packet instanceof Array && packet.size() == 2 && packet[0] instanceof Lang.Number &&
            (packet[0] == 0 || packet[0] == 1)) {
            return record(packet[1], packet[0], now, localMidnight());
        }
        return null;
    }

    function markSummarySeen(state, persist) as Void {
        state[:hasSummary] = true;
        if (persist) {
            try { Storage.setValue(SEEN_KEY, true); } catch (e instanceof Lang.Exception) { }
        }
    }

    function displaySnapshot(now) {
        var discoveredAt = _discoverAt;
        var selected = snapshot(now);
        if (DEMO != null && DEMO["snap"] != null) {
            return "STALE".equals(selected["status"]) ? {"status" => :refresh} : selected;
        }
        var state = previewState();
        var missing = "NO DATA".equals(selected["status"]);
        if (missing && state[:retry] == true) {
            state[:retry] = false;
            if (_discoverAt == discoveredAt && (_ids[0] == null || _ids[1] == null)) {
                discover();
                selected = snapshot(now);
                missing = "NO DATA".equals(selected["status"]);
            }
        }
        var persist = DEMO == null;
        if (!state.hasKey(:packet)) {
            var saved = null;
            if (persist) {
                // If the read fails, still let a live result replace or clear the old value.
                try { saved = Storage.getValue(PREVIEW_KEY); } catch (e instanceof Lang.Exception) { saved = false; }
            }
            state[:packet] = saved;
        }
        if (persist && !state.hasKey(:missingSince)) {
            try { state[:missingSince] = Storage.getValue(GAP_KEY); }
            catch (e instanceof Lang.Exception) { state[:missingSince] = false; }
        }
        if (!state.hasKey(:hasSummary)) {
            state[:hasSummary] = false;
            if (persist) {
                try { state[:hasSummary] = Storage.getValue(SEEN_KEY) == true; } catch (e instanceof Lang.Exception) { }
            }
            if (!state[:hasSummary]) {
                // A cache from before the marker is evidence, even after it ages out.
                var savedSummary = cachedSummary(state[:packet], now);
                if (savedSummary == :expired || (savedSummary instanceof Lang.Dictionary && savedSummary[:complete])) {
                    markSummarySeen(state, persist);
                }
            }
        }
        var removed = _removed;
        _removed = [false, false];
        var status = selected["status"];
        var stale = "STALE".equals(status);
        if (!state[:hasSummary] && (status == null || stale)) { markSummarySeen(state, persist); }
        if (!missing) {
            remember(state, selected[:packet], persist);
            if (status == null) {
                setMissingSince(state, null, persist);
                state[:retry] = false;
            }
            return stale ? {"status" => :refresh} : selected;
        }
        var since = state[:missingSince];
        if (!(since instanceof Lang.Number) || since < 0 || since > now) {
            since = now;
            setMissingSince(state, since, persist);
            state[:retry] = true;
        }
        var packet = state[:packet];
        var kept = cachedSummary(packet, now);
        if (!(kept instanceof Lang.Dictionary) || !kept[:complete] || removed[packet[0]]) {
            remember(state, null, persist);
        } else if (now - since < 60) { return kept; }
        return {"status" => state[:hasSummary] ? :refresh : :setup};
    }

    // Today's stressed time from the watch when the snapshot has none, as
    // Garmin counts its day: samples at 51–100 (medium and high) since
    // midnight, 3 minutes each. Re-read every 15 minutes and at midnight;
    // history is sometimes empty.
    function watchStress(nowSec, midnight) {
        if (_stress != null && nowSec - _stressAt < 900 && _stressAt >= midnight) { return _stress; }
        if (!(Toybox has :SensorHistory) || !(SensorHistory has :getStressHistory)) { return null; }
        if (midnight >= nowSec) { return null; }
        // A period shorter than one sample is a fatal Invalid Value, so ask for at
        // least an hour; the loop skips what came before midnight.
        var span = nowSec - midnight < 3600 ? 3600 : nowSec - midnight;
        var it = SensorHistory.getStressHistory({:period => new Time.Duration(span)});
        _stress = stressBetween(it, midnight, nowSec);
        _stressAt = nowSec;
        return _stress;
    }

    function stressBetween(it, midnight, nowSec) {
        var s = it == null ? null : it.next();
        var hit = 0;
        var seen = 0;
        while (s != null) {
            if (s.when != null && s.when.value() >= midnight && s.when.value() <= nowSec && s.data != null) {
                seen++;
                if (s.data >= 51) { hit++; }
            }
            s = it.next();
        }
        if (seen == 0) { return null; }
        return [hit * 3, seen * 180 < (nowSec - midnight) * 3 / 4];
    }

    function recording() {
        if (!(Toybox has :Activity)) { return false; }
        var a = Activity.getActivityInfo();
        return a != null && a has :timerState && a.timerState != null && a.timerState != Activity.TIMER_STATE_OFF;
    }

    // Garmin's stress right now, 0–100, newest first: the native stress
    // complication, the rolling score, a stress-history sample from the last
    // ten minutes. None while an activity's timer runs.
    function stressNow(nowSec, snap, recording) {
        if (DEMO != null && DEMO["n"] != null && DEMO["n"].hasKey("sn")) { return DEMO["n"]["sn"]; }
        if (recording) { return null; }
        var c = num(garmin(Complications.COMPLICATION_TYPE_STRESS));
        if (c != null) { return c.toNumber(); }
        var info = ActivityMonitor.getInfo();
        if (info has :stressScore && info.stressScore instanceof Lang.Number) { return info.stressScore; }
        if (Toybox has :SensorHistory && SensorHistory has :getStressHistory) {
            var it = SensorHistory.getStressHistory({:period => 1});
            var s = it == null ? null : it.next();
            if (s != null && s.data != null && s.when != null && nowSec - s.when.value() <= 600) { return s.data.toNumber(); }
        }
        if (DEMO != null && snap != null && snap["sn"] instanceof Lang.Number && snap["snt"] instanceof Lang.Number && nowSec - snap["snt"] <= 600) {
            return snap["sn"];
        }
        return null;
    }
}
