// Simulator-only harness; watch-matrix.py adds this to a copied build with a
// generated MatrixCases.mc. Each case is one option in one place, theme and
// data state; the face draws it for STEP full updates, then the next. Logs
// each case's draw time (model, draw and partial set-up, in ms) and memory.
import Toybox.Lang;
import Toybox.Graphics;
import Toybox.System;
import Toybox.Time;

module MatrixProbe {
    const STEP = 2;
    var updates = 0;
    var index = -1;
    var mode = "";
    var started = 0;

    // Readings by complication type, as scripts/watch-face-shots.sh's
    // fixture: 18 HR, 2 steps, 38 temperature (°C), 8 condition, 13/14 sun,
    // 12 next event, 23 Body Battery, 42 Sleep Score, 37 solar, 15 altitude.
    function readingsFor(variant) {
        var n = {18 => 72, 2 => 8400, 38 => 12, 8 => 1, 13 => 27180, 14 => 64800, 12 => "08:00",
            23 => 63, 42 => 78, 37 => 38, 15 => 212, 17 => 3, 4 => 14, 5 => 120,
            3 => 2450, 16 => 101300, 35 => 97, 36 => 14, 21 => 1080, 24 => 52, 25 => 55, "hi" => 15, "lo" => 6, "bd" => 18, "bp" => 100, "sn" => 72};
        var v = MatrixCases.VARIANTS[variant];
        if (v.equals("missing")) {
            var keys = n.keys();
            for (var i = 0; i < keys.size(); i++) { if (!"sn".equals(keys[i])) { n[keys[i]] = null; } }
        } else if (v.equals("no-cond")) { n[8] = null; }
        else if (v.equals("unknown-cond")) { n[8] = 53; }
        else if (v.equals("no-temp")) { n[38] = null; }
        else if (v.equals("no-hilo")) { n["hi"] = null; n["lo"] = null; }
        else if (v.equals("negative")) { n[38] = -25.4; n["hi"] = -18; n["lo"] = -32; }
        else if (v.equals("large") || v.equals("fahrenheit")) { n[38] = 45.0; n["hi"] = 48; n["lo"] = 38; }
        else if (v.equals("long-cond")) { n[8] = 47; }
        else if (v.equals("float-cond")) { n[8] = 2.0; }
        else if (v.equals("solar-zero")) { n[37] = 0; }
        else if (v.equals("solar-full")) { n[37] = 100; }
        else if (v.equals("extreme")) { n[18] = 172; n[2] = 18400; n[17] = 109; n[38] = -12; }
        return n;
    }

    // Two hex digits for the key (the catalogue has more than 16 choices).
    function field(i, f) {
        var start = 6 * i + (f == 0 ? 0 : f == 3 ? 4 : f + 1);
        return MatrixCases.CASES.substring(start, start + (f == 0 || f == 3 ? 2 : 1)).toNumberWithBase(16);
    }

    function setup(i, dc) {
        var key = Opt.KEYS[field(i, 0)];
        var pos = field(i, 1);
        var theme = field(i, 2) == 0 ? "dark" : "light";
        var v = MatrixCases.VARIANTS[field(i, 3)];
        // The default face with this option moved here, as the menu would.
        var p = MatrixCases.STYLE.equals("edge") ? ["hr", "bb", "weather", "alt"] : ["hr", "steps", "battery"];
        for (var j = 0; j < p.size(); j++) { if (key.equals(p[j])) { p[j] = "none"; } }
        p[pos] = "none";
        var cfg = {"style" => MatrixCases.STYLE, "edge" => ["hr", "bb", "weather", "alt"],
            "slots" => ["hr", "steps", "battery"], "theme" => theme, "stress" => pos != 3,
            "temp" => v.equals("fahrenheit") ? "F" : "C", "batt" => v.equals("battery-pct") ? "pct" : "days",
            "events" => true};
        cfg[MatrixCases.STYLE] = p;
        DEMO["cfg"] = cfg;
        DEMO["h24"] = !v.equals("h12");
        DEMO["clock"] = v.equals("extreme") ? [23, 58, "WED", 28] : [8, 8, "WED", 28];
        DEMO["n"] = readingsFor(field(i, 3));
        var snap = {"v" => 1, "r" => 67, "e" => 68, "lo" => 50, "hi" => 70, "stress" => 210, "age" => 0};
        if (v.equals("provisional")) { snap["prov"] = true; snap["rp"] = true; }
        if (v.equals("red")) { snap["r"] = 21; snap["e"] = 84; }
        if (v.equals("over")) { snap["e"] = 90; snap["hi"] = 60; }
        if (v.equals("missing")) { snap["r"] = null; snap["e"] = null; }
        if (v.equals("calibrating")) { snap["r"] = null; }
        if (v.equals("stale")) { snap["age"] = 27 * 3600; }
        if (v.equals("titled")) {
            snap["ev"] = "Easy ride with the club";
            snap["evt"] = Time.now().value() + 2400;
        }
        DEMO["snap"] = snap;
        Data.load();
        Style.use(); Style.r.load(); Fit.measure(dc);
        // What the place's menu offers beside the row's other choice; then,
        // as a user would, empty the partner to make room.
        mode = "pair";
        if (MatrixCases.STYLE.equals("edge") && pos < 2 && !Fit.fits(pos, key)) {
            Config.cfg["edge"][pos ^ 1] = "none";
            mode = "alone";
        }
        if (!Fit.fits(pos, key) || Config.optionsFor(pos, Opt.isMore(key)).indexOf(key) < 0) { mode = "hidden"; }
        if (!mode.equals("hidden")) { Config.setComp(pos, key); }
        return key + " " + pos + " " + theme + " " + v;
    }

    function event(drawn, ev) {
        if (index >= 0 && ev != null) { System.println("EVENT " + drawn + "|" + ev[1]); }
    }

    function box(dc, s, x, y, font, just) {
        if (index < 0) { return; }
        var w = dc.getTextWidthInPixels(s, font);
        var left = just == Graphics.TEXT_JUSTIFY_CENTER ? x - w / 2 : just == Graphics.TEXT_JUSTIFY_RIGHT ? x - w : x;
        System.println("BOX " + index + " " + s + "|" + left + "," + (y - Graphics.getFontAscent(font)) + "," + (left + w) + "," + y);
    }

    // Before each full draw: hold a case for STEP draws, skipping hidden ones.
    function configure(dc) {
        choose(dc);
        started = System.getTimer();
    }

    function choose(dc) {
        updates++;
        // The first draw measures the widest readings the menus judge by.
        if (updates < 3) { return; }
        var next = (updates - 3) / STEP;
        if (next == index) { setup(index, dc); return; }
        var total = MatrixCases.CASES.length() / 6;
        while (next < total) {
            var label = setup(next, dc);
            if (!mode.equals("hidden")) {
                index = next;
                System.println("MATRIX " + next + " " + label + " " + mode);
                // As the settings do when a place changes while the face runs.
                Data.subscribeNative();
                return;
            }
            System.println("MATRIX " + next + " " + label + " hidden");
            updates += STEP;
            next++;
        }
        if (index != -2) { System.println("MATRIX DONE"); index = -2; }
    }

    // After the draw: the drawn places and what a hold resolves to at each
    // place's centre and at the scales' ends, middles and numbers.
    function after(dc, m) {
        if (index < 0) { return; }
        var stats = System.getSystemStats();
        System.println("STATS " + index + " " + (System.getTimer() - started) + " " + stats.usedMemory + " " + stats.freeMemory);
        var out = "PLACED " + index;
        var pts = [];
        for (var i = 0; i < Face.placed.size(); i++) {
            var p = Face.placed[i];
            out += " " + p[0] + ":" + p[1] + "-" + p[2] + ":" + p[3] + "-" + p[4];
            pts.add([(p[1] + p[2]) / 2, (p[3] + p[4]) / 2]);
        }
        System.println(out);
        var fixed = MatrixCases.STYLE.equals("edge") ? [[16, 130], [244, 130]] : [[128, 100], [200, 95], [200, 145]];
        for (var i = 0; i < fixed.size(); i++) { pts.add(fixed[i]); }
        out = "ZONES " + index;
        for (var i = 0; i < pts.size(); i++) {
            out += " " + pts[i][0] + "," + pts[i][1] + "=" + Face.zoneAt(pts[i][0], pts[i][1])[0];
        }
        System.println(out);
    }
}
