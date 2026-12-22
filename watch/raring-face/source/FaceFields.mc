import Toybox.Lang;
import Toybox.Math;
import Toybox.System;

// The two number-only places share formats, but not the Exertion column.
module FaceFields {
    const MIDDLE = ["stress", "solar", "weather", "bb", "steps", "imin"];
    const TOP = ["exertion", "bb", "steps", "hr", "solar", "imin", "none"];
    function name(key) {
        if (key.equals("stress")) { return "Stress"; }
        if (key.equals("exertion")) { return "Exertion"; }
        if (key.equals("weather")) { return "Weather high/low"; }
        if (key.equals("none")) { return "None"; }
        return Opt.name(key);
    }
    function solarAvailable() {
        if (DEMO != null && DEMO["n"] != null && DEMO["n"].hasKey("solar")) { return DEMO["n"]["solar"] != null; }
        var stats = System.getSystemStats();
        return stats has :solarIntensity && stats.solarIntensity != null;
    }
    function choices(top) {
        var out = []; var all = top ? TOP : MIDDLE;
        for (var i = 0; i < all.size(); i++) {
            if (!all[i].equals("solar") || solarAvailable()) { out.add(all[i]); }
        }
        return out;
    }
    function selected(top) {
        var key = Config.cfg == null ? null : Config.cfg[top ? "top" : "middle"];
        return key == null ? (top ? "exertion" : "stress") : key;
    }
    function count(v) {
        if (v == null || v < 0) { return "--"; }
        return v > 9999 ? "9999+" : Data.n0(v);
    }
    function steps(v) {
        if (v == null || v < 0) { return "--"; }
        if (v >= 1000000) { return "999k+"; }
        return v < 100000 ? (Math.floor(v / 100) / 10.0).format("%.1f") + "k" : (v / 1000).toNumber() + "k";
    }
    function pct(v) { return v == null || v < 0 ? "--" : Data.n0(Ui.min(100, v)) + "%"; }
    function value(key, m) {
        var r = m[:r];
        if (key.equals("exertion")) { return Data.n0(m[:exe]); }
        if (key.equals("none")) { return ""; }
        if (key.equals("stress")) { return Style.r.duration(m[:stress]); }
        if (key.equals("steps")) { return steps(r[:steps]); }
        if (key.equals("bb")) { return pct(r[:bb]); }
        if (key.equals("solar")) { return pct(r[:solar]); }
        if (key.equals("hr")) { return count(r[:hr]); }
        if (key.equals("imin")) { return count(r[:imin]); }
        if (key.equals("weather")) {
            return r[:lo] == null || r[:hi] == null ? "--" : Data.deg(r[:lo]) + " " + Data.deg(r[:hi]);
        }
        return "--";
    }
    function ratio(value, goal) {
        return value == null || value < 0 || goal == null || goal <= 0 ? null : Ui.min(100, 100.0 * value / goal);
    }
    function level(key, m) {
        var r = m[:r];
        if (key.equals("stress")) { return m[:level]; }
        if (key.equals("solar")) { return ratio(r[:solar], 100); }
        if (key.equals("bb")) { return ratio(r[:bb], 100); }
        if (key.equals("steps")) { return ratio(r[:steps], r[:stepsGoal]); }
        if (key.equals("imin")) { return ratio(r[:imin], r[:iminGoal]); }
        if (key.equals("weather")) { return markPercent(r); }
        return null;
    }
    // How full the top-right slot's bar is, 0-100, for a reading with a natural
    // scale; null for any other reading or a missing value. A solar reading past
    // 100 stays full. The battery bar is its percentage even when the number
    // shows days.
    function barPercent(key, r) {
        if (key.equals("steps")) { return ratio(r[:steps], r[:stepsGoal]); }
        if (key.equals("solar")) { return ratio(r[:solar], 100); }
        if (key.equals("bb")) { return ratio(r[:bb], 100); }
        if (key.equals("sleep")) { return ratio(r[:sleep], 100); }
        if (key.equals("battery")) { return ratio(r[:battP], 100); }
        return null;
    }
    // Today's low and high make a range to draw only when the high is above the low.
    function rangeKnown(r) { return r[:lo] != null && r[:hi] != null && r[:hi] > r[:lo]; }
    // Where the temperature now sits in today's range, 0-100, held to the ends.
    function markPercent(r) {
        if (r[:temp] == null || !rangeKnown(r)) { return null; }
        return Ui.max(0, Ui.min(100, 100.0 * (r[:temp] - r[:lo]) / (r[:hi] - r[:lo])));
    }
    // The number and its bar share this colour. Only Stress takes a hue; every
    // other measure is ink, since the watch palette gives blue to Exertion
    // alone and green is a status colour, not a family.
    function colour(key, light) {
        if (key.equals("stress")) { return Theme.stress(light); }
        return Theme.fg(light);
    }
}
