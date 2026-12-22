import Toybox.Complications;
import Toybox.Lang;
import Toybox.System;
import Toybox.Math;

module Opt {
    const KEYS = ["hr", "bb", "steps", "sleep", "weather", "sun", "event", "solar", "alt", "notif", "floors", "imin", "battery", "none", "kcal", "press", "spo2", "resp", "rtime", "vo2r", "vo2b"];
    const NAMES = ["Heart rate", "Body Battery", "Steps", "Sleep Score", "Weather", "Sunrise / sunset", "Next event", "Solar input", "Altitude", "Notifications", "Floors climbed", "Intensity minutes", "Watch battery", "Empty", "Calories", "Pressure", "Pulse ox", "Respiration", "Recovery time", "VO2 max (running)", "VO2 max (cycling)"];
    const SHORT = ["Heart rate", "Body Battery", "Steps", "Sleep", "Weather", "Sun", "Event", "Solar", "Altitude", "Notifications", "Floors", "Intensity", "Battery", "Empty", "Calories", "Pressure", "Pulse ox", "Respiration", "Recovery time", "VO2 running", "VO2 cycling"];
    const MORE = ["kcal", "press", "spo2", "resp", "rtime", "vo2r", "vo2b"];
    function isMore(key) { return MORE.indexOf(key) >= 0; }
    function sleepAvailable() as Boolean { return Complications has :COMPLICATION_TYPE_SLEEP_SCORE; }
    function name(key) { var i = KEYS.indexOf(key); return i < 0 ? key : NAMES[i]; }
    function shortName(key) { var i = KEYS.indexOf(key); return i < 0 ? key : SHORT[i]; }
    function value(key, r) {
        if (key.equals("hr")) { return [Icons.HEART, Data.n0(r[:hr])]; }
        if (key.equals("bb")) { return [Icons.BB, Data.n0(r[:bb])]; }
        if (key.equals("sleep")) { return [Icons.SLEEP, Data.n0(r[:sleep])]; }
        if (key.equals("notif")) { var n = r[:notif]; return [Icons.NOTIF, n == null ? "--" : n > 99 ? "99+" : Data.n0(n)]; }
        if (key.equals("floors")) { return [Icons.FLOORS, Data.n0(r[:floors])]; }
        if (key.equals("imin")) { return [Icons.IMIN, Data.n0(r[:imin])]; }
        if (key.equals("kcal")) { return [Icons.KCAL, Data.n0(r[:kcal])]; }
        if (key.equals("press")) { var pa = r[:press]; var inch = System.getDeviceSettings().distanceUnits == System.UNIT_STATUTE; return [Icons.PRESS, pa == null ? "--" : inch ? (pa / 3386.389).format("%.2f") : (pa / 100.0).format("%.0f")]; }
        if (key.equals("spo2")) { return [Icons.SPO2, r[:spo2] == null ? "--" : Data.n0(r[:spo2]) + "%"]; }
        if (key.equals("resp")) { return [Icons.RESP, Data.n0(r[:resp])]; }
        if (key.equals("rtime")) { var minutes = r[:rtime]; return [Icons.RTIME, minutes == null ? "--" : minutes < 60 ? Data.n0(minutes) + "m" : Math.ceil(minutes / 60.0).toNumber() + "h"]; }
        if (key.equals("vo2r")) { return [Icons.VO2R, Data.n0(r[:vo2r])]; }
        if (key.equals("vo2b")) { return [Icons.VO2B, Data.n0(r[:vo2b])]; }
        if (key.equals("weather")) { return [Data.sky(r[:cond]), r[:temp] == null ? "--" : Data.deg(r[:temp]) + "°"]; }
        if (key.equals("steps")) {
            var n = r[:steps];
            return [Icons.STEPS, n == null ? "--" : n < 1000 ? n.format("%.0f") : n < 100000 ? (Math.floor(n / 100) / 10.0).format("%.1f") + "k" : Ui.min(999, (n / 1000).toNumber()) + "k"];
        }
        if (key.equals("sun")) { var s = Data.nextSun(r); return [s[0], s[1] == null ? "--" : Data.hm(s[1])]; }
        if (key.equals("event")) { var t = Data.evTime(r[:event]); return [Icons.CAL, t == null ? "--" : t]; }
        if (key.equals("solar")) { return [Icons.SOLAR, r[:solar] == null ? "--" : r[:solar].format("%.0f") + "%"]; }
        if (key.equals("alt")) {
            var ft = System.getDeviceSettings().elevationUnits == System.UNIT_STATUTE;
            return [Icons.ALT, r[:alt] == null ? "--" : (ft ? r[:alt] * 3.28084 : r[:alt]).format("%.0f") + (ft ? "ft" : "m")];
        }
        if (key.equals("battery")) {
            var pct = Config.cfg["batt"].equals("pct"); var v = pct ? r[:battP] : r[:battD];
            return [Icons.BATT, v == null ? "--" : v.format("%.0f") + (pct ? "%" : "d")];
        }
        return [null, ""];
    }
    function envelope(key) {
        // Barlow's 4 and Spartan's 0 are wider than 8. Reserve three of
        // each widest digit so a live 204 cannot escape the partial clip.
        if (key.equals("hr")) { return ["888", "000", "444"]; }
        if (key.equals("bb") || key.equals("sleep")) { return ["100"]; }
        if (key.equals("steps")) { return ["99.9k", "999k"]; }
        if (key.equals("weather")) { return Config.cfg["temp"].equals("F") ? ["-40°", "122°"] : ["-40°", "50°"]; }
        if (key.equals("sun") || key.equals("event")) { return ["08:08", "18:48", "20:58", "23:59"]; }
        if (key.equals("solar")) { return ["100%"]; }
        if (key.equals("alt")) { return System.getDeviceSettings().elevationUnits == System.UNIT_STATUTE ? ["29029ft", "-1378ft"] : ["8848m", "-420m"]; }
        if (key.equals("battery")) { return Config.cfg["batt"].equals("pct") ? ["100%"] : ["99d"]; }
        if (key.equals("notif")) { return ["99+"]; }
        if (key.equals("floors")) { return ["888"]; }
        if (key.equals("imin") || key.equals("kcal")) { return ["8888"]; }
        if (key.equals("press")) { return System.getDeviceSettings().distanceUnits == System.UNIT_STATUTE ? ["32.01"] : ["1084"]; }
        if (key.equals("spo2")) { return ["100%"]; }
        if (key.equals("resp") || key.equals("vo2r") || key.equals("vo2b")) { return ["88"]; }
        if (key.equals("rtime")) { return ["96h", "59m"]; }
        return [""];
    }
    function typeOf(key, r) {
        if (key.equals("stress")) { return Complications.COMPLICATION_TYPE_STRESS; }
        if (key.equals("sun")) { return r == null ? Complications.COMPLICATION_TYPE_SUNRISE : Data.nextSun(r)[2]; }
        if (key.equals("weather")) { return Complications.COMPLICATION_TYPE_CURRENT_WEATHER; }
        var i = KEYS.indexOf(key);
        if (key.equals("sleep") && !sleepAvailable()) { return null; }
        var types = [18, 23, 2, 42, null, null, 12, 37, 15, 17, 4, 5, 1, null, 3, 16, 35, 36, 21, 24, 25];
        return i < 0 ? null : types[i];
    }
    function reads(key) {
        if (key.equals("sun")) { return [Complications.COMPLICATION_TYPE_SUNRISE, Complications.COMPLICATION_TYPE_SUNSET]; }
        if (key.equals("battery")) { return []; }
        var type = typeOf(key, null);
        return type == null ? [] : [type];
    }
}
