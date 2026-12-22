import Toybox.Application.Storage;
import Toybox.Lang;
import Toybox.System;

// Compact per-slot arrays avoid a string-key dictionary for every option/font
// combination. Each slot's measured envelopes include the active units.
module Fit {
    const FIT_CI_V = 8;
    function version(id) { return FIT_CI_V; }
    var widths = null;
    var percent = null;
    var current = null;
    function reset() { widths = null; percent = null; current = null; }
    function measure(dc) {
        var id = Style.r.id();
        var units = Config.cfg["temp"] + "." + Config.cfg["batt"] + "." + System.getDeviceSettings().elevationUnits + "." + System.getDeviceSettings().distanceUnits;
        if (current != null && current.equals(id + units) && widths != null) { return; }
        var canaries = [];
        for (var i = 0; i < Style.r.slotCount(); i++) {
            canaries.add(dc.getTextWidthInPixels("0123456789:%°-+", Style.r.font(i, "hr")));
        }
        var raw = Storage.getValue("fit_" + id);
        var stored = raw instanceof Dictionary ? raw as Dictionary : null;
        var good = stored != null && stored["v"] == version(id) && stored["units"] instanceof String && stored["units"].equals(units) &&
            stored["c"] instanceof Array && stored["c"].size() == canaries.size() && stored["w"] instanceof Array &&
            stored["p"] instanceof Array && stored["p"].size() == canaries.size();
        if (good) {
            for (var i = 0; i < canaries.size(); i++) {
                if (stored["c"][i] != canaries[i]) { good = false; break; }
            }
        }
        current = id + units;
        if (good) { widths = stored["w"]; percent = stored["p"]; return; }
        var next = []; var pct = [];
        for (var slot = 0; slot < Style.r.slotCount(); slot++) {
            var row = [];
            for (var j = 0; j < Opt.KEYS.size(); j++) {
                var option = Opt.KEYS[j]; var env = Opt.envelope(option);
                var font = Style.r.font(slot, option); var max = 0;
                for (var e = 0; e < env.size(); e++) {
                    var w = dc.getTextWidthInPixels(env[e], font);
                    if (w > max) { max = w; }
                }
                row.add(max);
            }
            next.add(row);
            pct.add(dc.getTextWidthInPixels("100%", Style.r.font(slot, "battery")));
        }
        widths = next; percent = pct;
        Storage.setValue("fit_" + id, {"v" => version(id), "units" => units, "c" => canaries, "w" => widths, "p" => percent});
    }
    function measured(slot, option) {
        var j = Opt.KEYS.indexOf(option);
        return widths == null || j < 0 || slot >= widths.size() ? null : widths[slot][j];
    }
    function fits(slot, option) {
        if (option.equals("none")) { return true; }
        if (Style.r.id().equals("column") && !Style.r.allowed(slot, option)) { return false; }
        if (option.equals("battery") && Config.cfg["batt"].equals("pct") &&
            (Style.r.id().equals("column") && slot == 1)) { return false; }
        var w = measured(slot, option);
        if (w == null) { return false; }
        var mask = Opt.value(option, Data.worstReadings())[0];
        var iconWidth = mask == null ? 0 : Style.r.id().equals("column") ? ColumnIcons.width(mask) : Icons.width(mask);
        // The forecast's icon can be wider than the example condition.
        if (option.equals("weather")) { iconWidth = ColumnIcons.width(Icons.CLOUD); }
        return iconWidth + (mask == null ? 0 : Style.r.gap(slot, option)) + w <= Style.r.room(slot);
    }
    // Test the percent envelope even when the selected units (and cached
    // battery widths) still describe days.
    function percentFits(slot) {
        if (percent == null || slot >= percent.size() || !Style.r.allowed(slot, "battery")) { return false; }
        if (Style.r.id().equals("column") && slot == 1) { return false; }
        return ColumnIcons.width(Icons.BATT) + Style.r.gap(slot, "battery") + percent[slot] <= Style.r.room(slot);
    }
    function hrWorst(fontClass) {
        if (widths == null) { return 0; }
        for (var i = 0; i < Style.r.slotCount(); i++) {
            if (Style.r.fontClass(i, "hr").equals(fontClass)) { return measured(i, "hr"); }
        }
        return 0;
    }
}
