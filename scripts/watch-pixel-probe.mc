// Simulator-only harness; watch-partial-pixels.py adds this and a generated
// PixelPlan.mc to a copied build. PLAN packs five hex bytes a step: a
// LAYOUTS index (or 200 + a place HR moves to through the menu), theme, old
// HR, new HR (255 for none) and a READINGS index (flat key, value pairs). Each step draws the old HR in full, changes it on the
// very next partial (PART), holds, then draws the new value in full (FULL).
// A minute draw inside the hold spoils the step, which then repeats.
import Toybox.Complications;
import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

module PixelProbe {
    var step = 0;
    var state = 0;
    var ticks = 0;
    var hr = null;
    // Ticks each frame stays up for its screenshots.
    const HOLD_PART = 4;
    const HOLD_FULL = 2;

    function steps() { return PLAN.length() / 10; }
    function at(i) {
        var k = 10 * step + 2 * i;
        return PLAN.substring(k, k + 2).toNumberWithBase(16);
    }
    function value(i) { return at(i) == 255 ? null : at(i); }

    function configure() {
        if (step >= steps()) { return; }
        if (state <= 2) {
            if (state == 2) { System.println("SPOIL " + step); }
            if (at(0) < 200) {
                var slots = LAYOUTS[at(0)];
                Data.cfg["style"] = STYLE;
                Style.use();
                Data.cfg[STYLE] = slots.slice(0, null);
                Data.cfg["stress"] = slots.indexOf("hr") != 3;
            } else {
                // Settings while running: the menu's exchange of places.
                var move = at(0) - 200;
                if (move == 3) { Data.cfg["stress"] = false; }
                Data.setComp(move, "hr");
            }
            Data.cfg["theme"] = at(1) == 0 ? "dark" : "light";
            Data.cfg["temp"] = "C";
            Data.cfg["batt"] = "days";
            var n = READINGS[at(4)];
            for (var i = 0; i < n.size(); i += 2) { DEMO["n"][n[i]] = n[i + 1]; }
            Data.subscribeNative();
            hr = value(2);
            state = 1;
        } else if (state == 3) {
            hr = value(3);
            if (value(2) == value(3)) { DEMO["n"]["sn"] = value(2) == 74 ? null : 100; }
            state = 4;
            ticks = 0;
        }
    }

    function drawn() {
        if (step >= steps()) { return; }
        if (state == 1) { System.println("BASE " + step); }
        if (state == 4 && ticks == 0) { System.println("FULL " + step); }
    }

    // Before each partial.
    function before() {
        if (step >= steps()) {
            if (state != 9) { state = 9; System.println("DONE " + steps()); }
            return;
        }
        if (state == 1) {
            hr = value(3);
            if (value(2) == value(3)) { DEMO["n"]["sn"] = value(2) == 74 ? null : 100; }
            state = 2;
            ticks = 0;
            return;
        }
        ticks++;
        if (state == 2 && ticks > HOLD_PART) {
            state = 3;
            WatchUi.requestUpdate();
        } else if (state == 4 && ticks > HOLD_FULL) {
            step++;
            state = 0;
            WatchUi.requestUpdate();
        }
    }

    function after(ms) {
        if (state == 2 && ticks == 0) { System.println("PART " + step + " " + ms); }
    }

    function garmin(type, realValue) {
        if (type == Complications.COMPLICATION_TYPE_HEART_RATE) { return hr; }
        return realValue;
    }
}
