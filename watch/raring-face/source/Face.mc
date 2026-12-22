import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.Time.Gregorian;

// The active style renders; Face owns only the shared frame and probe hooks.
module Face {
    var placed = [];
    var lastR = null;
    function num(s, k) {
        if (s == null) { return null; }
        var v = s[k];
        return v instanceof Lang.Number || v instanceof Lang.Float ? v.toNumber() : null;
    }
    function nowMoment() { return DEMO != null && DEMO["now"] != null ? new Time.Moment(DEMO["now"]) : Time.now(); }

    function model(dc) {
        if (Config.cfg == null) { Config.load(); }
        Style.use();
        Style.r.load();
        Fit.measure(dc);
        var nowM = nowMoment();
        var now = nowM.value();
        var ct = System.getClockTime();
        var info = Gregorian.info(nowM, Time.FORMAT_MEDIUM);
        var r = Data.readings(); lastR = r;
        var s = Data.displaySnapshot(now);
        var midnight = Data.localMidnight(); var stress = null;
        if (DEMO != null && DEMO["snap"] != null) { stress = num(s, "stress"); }
        else { var w = Data.watchStress(now, midnight); if (w != null) { stress = w[0]; } }
        var hour = ct.hour; var minute = ct.min;
        var day = info.day_of_week.toString().toUpper(); var date = info.day;
        if (DEMO != null && DEMO["clock"] instanceof Array && DEMO["clock"].size() >= 4) {
            var clock = DEMO["clock"]; hour = clock[0]; minute = clock[1]; day = clock[2]; date = clock[3];
        }
        var settings = System.getDeviceSettings();
        var h24 = DEMO != null && DEMO["h24"] != null ? DEMO["h24"] : settings.is24Hour;
        var ampm = suffix(hour, h24);
        var rec = num(s, "r");
        var rprov = DEMO != null && rec != null && s["rp"] == true;
        var recording = Data.recording();
        return {
            :light => Data.light(r), :h24 => h24, :hour => hour, :min => minute,
            :hh => hours(hour, h24),
            :mm => minute.format("%02d"), :suffix => ampm,
            :wd => day, :day => date,
            :r => r, :s => s, :stress => stress, :level => Data.stressNow(now, s, recording), :recording => recording,
            :rec => rec, :exe => num(s, "e"), :lo => num(s, "lo"), :hi => num(s, "hi"),
            :prov => s["prov"] == true, :rprov => rprov, :raringStatus => status(s, rec, hour),
            :status => FaceStatus.read(settings),
        };
    }
    // From 04:00, while the app waits for last night from Garmin, Recovery's dashes say so.
    function status(s, rec, hour) {
        return s["status"] != null ? s["status"] : rec == null && s["w"] == true && hour >= 4 ? "WAITING" : null;
    }
    function draw(dc, m, focus) {
        Style.r.draw(dc, m, focus);
        placed = Style.r.placed;
    }
    function hours(hour, h24) { return h24 ? hour.format("%02d") : (hour % 12 == 0 ? 12 : hour % 12).toString(); }
    function suffix(hour, h24) { return h24 ? null : hour < 12 ? "am" : "pm"; }
    function drawAmbient(dc) {
        Style.r.ambient(dc);
        placed = [];
    }
    function preparePartial(dc, m) { Live.prepare(dc, m); }
    function partial(dc, m) { return Live.partial(dc, m); }
    function zoneAt(x, y) { return Holds.target(Style.r.zoneAt(x, y)); }
}
