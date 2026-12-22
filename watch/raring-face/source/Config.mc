import Toybox.Application.Storage;
import Toybox.Complications;
import Toybox.Lang;
import Toybox.System;

module Config {
    var cfg = null;
    var _native = [];
    var _subscriptionsReady = false;

    function equal(a, b) {
        if (!(a instanceof Array) || a.size() != b.size()) { return false; }
        for (var i = 0; i < b.size(); i++) { if (!(a[i] instanceof String) || !a[i].equals(b[i])) { return false; } }
        return true;
    }
    function valid(p, n) {
        if (!(p instanceof Array) || p.size() != n) { return false; }
        for (var i = 0; i < n; i++) { if (!(p[i] instanceof String)) { return false; } }
        return true;
    }
    function normalize(saved) {
        var c = (saved instanceof Dictionary ? saved : {}) as Dictionary;
        // Keep the slots selected by installations that predate the rename.
        if (c["slots"] == null) { c["slots"] = c["ci"]; }
        c.remove("ci");
        if (valid(c["slots"], 2)) { c["slots"] = [c["slots"][0], c["slots"][1], "battery"]; }
        else if (!valid(c["slots"], 3) && !valid(c["slots"], 4)) { c["slots"] = ["hr", "steps", "battery"]; }
        if (c["slots"].size() == 3) {
            var options = ["weather", "sleep", "bb", "notif", "floors"];
            var next = "none";
            for (var slot = 0; slot < options.size(); slot++) {
                var key = options[slot];
                if (c["slots"].indexOf(key) < 0 && !key.equals(c["middle"]) && !key.equals(c["top"])) {
                    next = key;
                    break;
                }
            }
            c["slots"].add(next);
        }
        for (var i = 0; i < c["slots"].size(); i++) {
            if (Opt.KEYS.indexOf(c["slots"][i]) < 0) { c["slots"][i] = "none"; }
        }
        var obsolete = ["style", "edge", "fl", "pos", "stress"];
        for (var i = 0; i < obsolete.size(); i++) { c.remove(obsolete[i]); }
        if (c["theme"] == null) { c["theme"] = "auto"; }
        if (c["temp"] == null) { c["temp"] = System.getDeviceSettings().temperatureUnits == System.UNIT_STATUTE ? "F" : "C"; }
        if (c["batt"] == null) { c["batt"] = "days"; }
        if (FaceFields.MIDDLE.indexOf(c["middle"]) < 0) { c["middle"] = "stress"; }
        if (FaceFields.TOP.indexOf(c["top"]) < 0) { c["top"] = "exertion"; }
        c["v"] = 4;
        return c;
    }
    function load() as Void {
        cfg = normalize(Storage.getValue("cfg"));
        // Migrate real storage before applying ephemeral simulator fixtures.
        Storage.setValue("cfg", cfg);
        Storage.deleteValue("fit_edge"); Storage.deleteValue("fit_fl");
        if (DEMO != null && DEMO["cfg"] instanceof Dictionary) {
            var d = DEMO["cfg"]; var keys = d.keys();
            for (var i = 0; i < keys.size(); i++) { cfg[keys[i]] = d[keys[i]]; }
            cfg = normalize(cfg);
        }
        Data.cfg = cfg;
    }
    function save() as Void { Storage.setValue("cfg", cfg); if (_subscriptionsReady) { subscribeNative(); } }
    function slots() { return cfg["slots"]; }
    function shown() { return slots().slice(0, null); }
    function offered() { if (Style.r == null) { Style.use(); } return Style.r.shown(); }
    function readingKeys() {
        var keys = shown();
        keys.add(FaceFields.selected(false)); keys.add(FaceFields.selected(true));
        return keys;
    }
    function swapFrom(pos, key) {
        if (key.equals("none")) { return -1; }
        var s = slots();
        for (var i = 0; i < s.size(); i++) { if (i != pos && key.equals(s[i])) { return i; } }
        return -1;
    }
    function canSet(pos, key) {
        if (Style.r == null || pos < 0 || pos >= slots().size()) { return false; }
        var s = slots(); var other = swapFrom(pos, key); var was = s[pos];
        if (other >= 0) { s[other] = was; }
        s[pos] = key;
        var ok = Fit.fits(pos, key) && (other < 0 || Fit.fits(other, was));
        s[pos] = was;
        if (other >= 0) { s[other] = key; }
        return ok;
    }
    function setComp(pos, key) as Void {
        if (!canSet(pos, key)) { return; }
        var s = slots(); var other = swapFrom(pos, key);
        if (other >= 0) { s[other] = s[pos]; }
        s[pos] = key; save();
    }
    function optionsFor(pos, more) {
        var out = [];
        for (var i = 0; i < Opt.KEYS.size(); i++) {
            var key = Opt.KEYS[i];
            if (Opt.isMore(key) == more && canSet(pos, key)) { out.add(key); }
        }
        return out;
    }
    function battPctFits() {
        var ok = true; var s = slots();
        for (var i = 0; i < s.size(); i++) { if (s[i].equals("battery") && !Fit.percentFits(i)) { ok = false; } }
        return ok;
    }
    // Whether the theme follows the sun: never on an AMOLED face, which is always dark.
    function autoTheme() { return cfg["theme"].equals("auto") && !Screen.amoled(); }
    function nativeTypes() {
        var out = []; var s = readingKeys();
        for (var i = 0; i < s.size(); i++) {
            if (s[i].equals("exertion") || s[i].equals("solar")) { continue; }
            var types = Opt.reads(s[i]);
            for (var j = 0; j < types.size(); j++) { if (out.indexOf(types[j]) < 0) { out.add(types[j]); } }
        }
        if (autoTheme()) {
            if (out.indexOf(Complications.COMPLICATION_TYPE_SUNRISE) < 0) { out.add(Complications.COMPLICATION_TYPE_SUNRISE); }
            if (out.indexOf(Complications.COMPLICATION_TYPE_SUNSET) < 0) { out.add(Complications.COMPLICATION_TYPE_SUNSET); }
        }
        return out;
    }
    function subscribeNative() as Void {
        var wanted = nativeTypes();
        for (var i = 0; i < _native.size(); i++) {
            if (wanted.indexOf(_native[i]) < 0) {
                try { Complications.unsubscribeFromUpdates(new Complications.Id(_native[i])); }
                catch (e instanceof Lang.Exception) { System.println("native unsubscribe=" + _native[i] + " error=" + e.getErrorMessage()); }
            }
        }
        var active = [];
        for (var i = 0; i < wanted.size(); i++) {
            var type = wanted[i];
            if (active.indexOf(type) >= 0) { continue; }
            if (_native.indexOf(type) >= 0) { active.add(type); continue; }
            try { if (Complications.subscribeToUpdates(new Complications.Id(type))) { active.add(type); } }
            catch (e instanceof Lang.Exception) { System.println("native subscribe=" + type + " error=" + e.getErrorMessage()); }
        }
        _native = active;
    }
}
