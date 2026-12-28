import Toybox.Application.Storage;
import Toybox.Graphics;
import Toybox.Math;
import Toybox.Lang;
import Toybox.System;
import Toybox.Test;
import Toybox.Time;

(:test)
function columnGeometryAndZones(logger as Test.Logger) as Boolean {
    var old = Config.cfg;
    Config.cfg = {"slots" => ["hr", "steps", "battery", "weather"], "batt" => "days", "temp" => "C"};
    var c = new ColumnStyle();
    Test.assert(c.slotCount() == 4 && Config.offered()[0] == 3);
    Test.assert(c.zoneAt(130, 100) == Z_EXE);
    Test.assert(c.zoneAt(200, 95) == Z_REC && c.zoneAt(200, 145) == Z_STRESS);
    Test.assert(c.zoneAt(178, 183) == 0 && c.zoneAt(185, 209) == 1 && c.zoneAt(130, 235) == 2);
    Test.assert(c.zoneAt(40, 125) == Z_NONE && c.zoneAt(200, 60) == 3);
    Config.cfg["slots"][1] = "none";
    Test.assert(c.zoneAt(185, 209) == Z_NONE);
    Test.assert(c.yOf(100, null) == 46 && c.yOf(0, null) == 213 && c.yOf(50, null) == 130);
    // The aim's top, or Exertion past it, sits 12 px
    // below the rule's top.
    Test.assert(c.yOf(64, 64) == 58 && c.yOf(0, 64) == 213 && c.yOf(88, 88) == 58);
    Test.assert(c.yOf(64, 88) > 58);
    // The left column's ink starts at 40 for every digit, as the design's
    // "15". The right column is one cell as wide as the widest digit, ending
    // at 109, with each digit's ink centred in it, so a 1 sits in the column
    // instead of its stem against the rule (a 1 is 20 px of ink, a 4 is 35).
    for (var d = 0; d < 10; d++) {
        var s = d.toString();
        Test.assert(c.digitX(s, 40, true) + c.LEFT[d] == 40);
        var ink = c.digitX(s, 109, false) + c.LEFT[d];
        var right = ink + c.WIDTH[d] - 1;
        Test.assert(ink >= 109 - c.CELL + 1 && right <= 109);
        var drift = ink + right - (2 * 109 - c.CELL + 1);
        Test.assert(drift >= -2 && drift <= 2);
    }
    Test.assert(c.digitX("1", 109, false) + c.LEFT[1] == 82);
    Test.assert(c.CELL == c.WIDTH[4]);
    Test.assert(c.digitX("4", 109, false) + c.LEFT[4] + c.WIDTH[4] - 1 == 109);
    Test.assert(c.allowed(0, "imin") && !c.allowed(1, "imin") && !c.allowed(2, "imin"));
    Test.assert(c.allowed(2, "event") && !c.allowed(1, "event"));
    Config.cfg = old; return true;
}

(:test)
function exertionAimStateAndColour(logger as Test.Logger) as Boolean {
    // Exertion's state: a bit extra is hi < v <= hi + (hi - lo).
    Test.assert(Edge.aimState(49, 50, 64) == 0 && Edge.aimState(50, 50, 64) == 1);
    Test.assert(Edge.aimState(64, 50, 64) == 1 && Edge.aimState(65, 50, 64) == 2);
    Test.assert(Edge.aimState(78, 50, 64) == 2 && Edge.aimState(79, 50, 64) == 3);
    Test.assert(Edge.aimState(null, 50, 64) == 0 && Edge.aimState(30, 50, null) == 0);
    // A ceiling has no width and is no target.
    Test.assert(Edge.aimState(10, null, 15) == 0 && Edge.aimState(16, null, 15) == 3);
    Test.assert(Edge.exTop(31, 64, null) == 64 && Edge.exTop(88, 64, null) == 88 && Edge.exTop(31, 64, 70) == 70);
    Test.assert(Edge.exTop(null, 64, null) == null && Edge.exTop(31, null, null) == null);
    Test.assert(Edge.aimColour(2, false, 0xFFFFFF) == Edge.GREEN && Edge.aimColour(3, true, 0) == Edge.AMBER_ON_WHITE);
    Test.assert(Edge.aimColour(0, true, 0) == 0);
    var m = {:exe => 88, :lo => 50, :hi => 64, :prov => false};
    Test.assert(Theme.aim(m, false) == Edge.AMBER && Theme.aim(m, true) == Edge.AMBER_ON_WHITE);
    // The aim's posts stay neutral while learning; the Raring Face number
    // always follows the blue fill, independently of the aim's state.
    m[:prov] = true; Test.assert(Theme.aim(m, false) == Theme.fg(false));
    m[:prov] = false; m[:exe] = 58;
    Test.assert(Theme.aim(m, false) == Edge.GREEN);
    Test.assert(Theme.blue(true) == Edge.BLUE_ON_WHITE && Theme.blue(false) == Edge.BLUE);
    var c = new ColumnStyle();
    Test.assert(c.numColour(m, false) == Edge.BLUE && c.numColour(m, true) == Edge.BLUE_ON_WHITE);
    m[:exe] = null;
    Test.assert(c.numColour(m, false) == Theme.fg(false) && c.numColour(m, true) == Theme.fg(true));
    return true;
}

(:test)
function columnClockAndPartialBoxes(logger as Test.Logger) as Boolean {
    Style.use();
    var c = Style.r; c.load();
    var dc = TestDc.layout(260);
    var old = Config.cfg;
    Config.cfg = {"slots" => ["hr", "steps", "battery", "weather"], "batt" => "days", "temp" => "C"};
    Data.cfg = Config.cfg;
    Fit.measure(dc);
    Test.assert(Fit.fits(3, "weather") && Fit.fits(3, "hr"));
    Test.assert(Fit.fits(0, "hr") && Fit.fits(2, "battery") && Fit.fits(1, "battery"));
    // Three eights are not the widest Barlow numerals: 204 escaped the
    // previous upper-slot partial clip, leaving pixels behind after a tick.
    Test.assert(Fit.hrWorst("column") >= dc.getTextWidthInPixels("204", c.valFont));
    Test.assert(Fit.hrWorst("column") >= dc.getTextWidthInPixels("244", c.valFont));
    Test.assert(Opt.envelope("battery")[0].equals("99d"));
    Test.assert(!Fit.fits(1, "event"));
    Test.assert(Fit.fits(1, "solar") == FaceFields.solarAvailable());
    Test.assert(Fit.fits(1, "steps"));
    Test.assert(Fit.fits(1, "hr"));
    Test.assert(ColumnIcons.width(Icons.SUN) == 14);
    // The converted font's widest sun time is longer than this 62 px cell.
    Test.assert(!Fit.fits(1, "sun"));
    for (var slot = 0; slot < c.slotCount(); slot++) {
        for (var j = 0; j < Opt.KEYS.size(); j++) {
            if (!c.allowed(slot, Opt.KEYS[j])) { continue; }
            var label = c.pickerName(dc, Opt.KEYS[j]);
            Test.assert(dc.getTextWidthInPixels(label[0], label[1]) <= 100);
            // col_word has no lower case: a mixed-case label there shows boxes.
            Test.assert(label[1] != c.wordFont || label[0].equals(label[0].toUpper()));
        }
    }
    Test.assert(c.pickerName(dc, "notif")[0].equals("Alerts"));
    var m = {:light => false, :hh => "08", :mm => "14", :suffix => null, :wd => "WED", :day => 28,
        :rec => 74, :exe => 58, :lo => 55, :hi => 69, :rprov => false, :prov => false,
        :stress => 105, :level => 28,
        :r => {:hr => 64, :steps => 6420, :battD => 12}, :s => null};
    c.draw(dc, m, null);
    Test.assert(c.placed.size() == 4);
    Config.cfg["slots"][1] = "battery";
    m[:r][:battD] = 120;
    c.draw(dc, m, null);
    Test.assert(Config.cfg["slots"][1].equals("battery") && c.placed.size() == 4);
    Config.cfg["slots"][1] = "steps";
    Test.assert(c.yOf(m[:hi], 69) < c.yOf(m[:lo], 69));
    m[:hh] = "12"; m[:suffix] = "pm"; c.draw(dc, m, null);
    m[:hh] = "1"; m[:suffix] = "am"; c.draw(dc, m, null);
    // A bit extra and well past, dark and light: the tint and stripes draw.
    m[:exe] = 80; c.draw(dc, m, null);
    m[:exe] = 100; m[:light] = true; c.draw(dc, m, null);
    m[:exe] = 58; m[:light] = false;
    m[:hi] = 75; m[:lo] = null; m[:prov] = true; m[:rprov] = true; c.draw(dc, m, null);
    m[:rec] = null; m[:exe] = null; m[:stress] = null; m[:level] = null; c.draw(dc, m, null);
    Config.cfg = old; Data.cfg = old; return true;
}

(:test)
function columnLowerSolarChoicesAndDrawing(logger as Test.Logger) as Boolean {
    var oldDemo = DEMO; var oldConfig = Config.cfg; var oldData = Data.cfg;
    var saved = Storage.getValue("cfg");
    DEMO = {"n" => {"solar" => 100, 18 => 72, 8 => 1, 38 => 12, "bd" => 18}};
    Config.cfg = Config.normalize({"slots" => ["hr", "steps", "battery", "weather"],
        "theme" => "dark", "batt" => "days", "temp" => "C"});
    Data.cfg = Config.cfg;
    Style.use(); var c = Style.r; c.load();
    var dc = TestDc.layout(260);
    Fit.measure(dc);
    try {
        var supported = Config.optionsFor(1, false);
        logger.debug("Lower line with solar hardware: " + supported);
        Test.assert(supported.indexOf("solar") >= 0);
        Test.assert(Fit.fits(0, "solar") && Fit.fits(1, "solar") && Fit.fits(2, "solar") && Fit.fits(3, "solar"));
        DEMO["n"]["solar"] = null;
        Test.assert(Config.equal(Config.optionsFor(1, false), TestDc.offered(["hr", "bb", "steps", "sleep", "weather", "notif", "floors", "battery", "none"])));
        Test.assert(Config.equal(supported, TestDc.offered(["hr", "bb", "steps", "sleep", "weather", "solar", "notif", "floors", "battery", "none"])));
        for (var i = 0; i < 4; i++) { Test.assert(!Fit.fits(i, "solar")); }

        DEMO["n"]["solar"] = 100;
        Data.setComp(1, "solar");
        Test.assert(Config.equal(Config.slots(), ["hr", "solar", "battery", "weather"]));
        Config.load();
        Test.assert(Config.equal(Config.slots(), ["hr", "solar", "battery", "weather"]));
        var m = Face.model(dc);
        Test.assert(14 + 2 + dc.getTextWidthInPixels("100%", c.valFont) <= c.room(1));
        var icon = Screen.amoled() ? Math.round(14 * Ui.k).toNumber() : 14;
        for (var i = 0; i < 2; i++) {
            var log = new PaintLog(dc);
            Ui.ink = Theme.fg(false);
            c.slot(log, m, 1, i == 0 ? null : 1, Theme.fg(false), Theme.bg(false));
            Test.assert(log.bitmaps.size() == 1 && log.bitmaps[0][0] == 152 && log.bitmaps[0][1] == 203);
            Test.assert(log.bitmaps[0][2].getWidth() == icon);
            Test.assert(log.texts.size() == 1 && log.texts[0][0] == 168 && log.texts[0][1].equals("100%"));
            Test.assert(log.texts[0][3] == c.valFont);
        }
        DEMO["n"]["solar"] = 0;
        Test.assert(Config.optionsFor(1, false).indexOf("solar") >= 0);
        m[:r] = Data.readings();
        var log = new PaintLog(dc);
        c.slot(log, m, 1, null, Theme.fg(false), Theme.bg(false));
        Test.assert(log.texts.size() == 1 && log.texts[0][0] == 168 && log.texts[0][1].equals("0%"));
        DEMO["n"]["solar"] = null;
        m[:r] = Data.readings();
        log = new PaintLog(dc);
        c.slot(log, m, 1, null, Theme.fg(false), Theme.bg(false));
        Test.assert(log.bitmaps.size() == 1 && log.texts.size() == 2 && log.texts[0][0] == 168);
        Test.assert(log.texts[0][1].equals("-") && log.texts[1][1].equals("-"));
        Test.assert(Config.slots()[1].equals("solar"));

        DEMO["n"]["solar"] = 100;
        Test.assert(Config.optionsFor(2, false).indexOf("solar") >= 0);
        Data.setComp(2, "solar");
        Test.assert(Config.equal(Config.slots(), ["hr", "battery", "solar", "weather"]));
        Data.setComp(1, "solar");
        Config.cfg["batt"] = "pct";
        Config.save(); Fit.measure(dc);
        Test.assert(Fit.fits(2, "solar") && Fit.fits(2, "battery") && !Fit.fits(1, "battery"));
        Test.assert(Config.optionsFor(2, false).indexOf("solar") < 0);
        Data.setComp(2, "solar");
        Test.assert(Config.equal(Config.slots(), ["hr", "solar", "battery", "weather"]));
        Config.load();
        Test.assert(Config.equal(Config.slots(), ["hr", "solar", "battery", "weather"]));
    } finally {
        if (saved == null) { Storage.deleteValue("cfg"); } else { Storage.setValue("cfg", saved); }
        DEMO = oldDemo; Config.cfg = oldConfig; Data.cfg = oldData;
    }
    return true;
}

(:test)
function columnEveryOfferedOptionDraws(logger as Test.Logger) as Boolean {
    var old = Config.cfg;
    Config.cfg = {"slots" => ["none", "none", "none", "none"],
        "batt" => "days", "temp" => "C", "events" => true};
    Data.cfg = Config.cfg;
    Style.use(); Style.r.load();
    var dc = TestDc.layout(260);
    Fit.measure(dc);
    for (var i = 0; i < Style.r.slotCount(); i++) {
        for (var k = 0; k < Opt.KEYS.size(); k++) {
            var key = Opt.KEYS[k];
            if (!Fit.fits(i, key) || key.equals("none")) { continue; }
            Config.cfg["slots"][i] = key;
            for (var theme = 0; theme < 2; theme++) {
                for (var state = 0; state < 3; state++) {
                    var readings = state == 1 ? {} : Data.worstReadings();
                    if (state == 0) { readings[:hr] = 72; readings[:steps] = 6420; readings[:battD] = 12; }
                    var m = {:light => theme == 1, :hh => "08", :mm => "14", :suffix => null,
                        :wd => "WED", :day => 28, :rec => 74, :exe => 58, :lo => 55, :hi => 69,
                        :prov => false, :rprov => false, :stress => 105, :level => 28,
                        :r => readings, :s => null};
                    Style.r.draw(dc, m, null);
                    Test.assert(Style.r.placed.size() == 1 && Style.r.placed[0][0] == i);
                }
            }
            Config.cfg["slots"][i] = "none";
        }
    }
    Config.cfg = old; Data.cfg = old; return true;
}

(:test)
function columnFieldsFormatsAndWidths(logger as Test.Logger) as Boolean {
    var old = Config.cfg;
    Config.cfg = {"slots" => ["hr", "steps", "battery", "weather"], "temp" => "C", "batt" => "days"};
    Data.cfg = Config.cfg; Style.use(); Style.r.load();
    var c = Style.r;
    var dc = TestDc.layout(260);
    var m = {:light => true, :exe => 58, :stress => 1439, :level => 100,
        :r => {:bb => 100, :solar => 100, :steps => 999999, :imin => 99999, :hr => 244,
            :stepsGoal => 10000, :iminGoal => 150, :temp => -10, :lo => -90, :hi => 60}};
    for (var t = 0; t < 2; t++) {
        var keys = t == 0 ? FaceFields.MIDDLE : FaceFields.TOP;
        for (var i = 0; i < keys.size(); i++) {
            var value = FaceFields.value(keys[i], m);
            var width = dc.getTextWidthInPixels(value, c.valFont);
            logger.debug(keys[i] + " worst=" + value + " width=" + width);
            Test.assert(width <= 80);
            Config.cfg["top"] = keys[i];
            Test.assert(c.numColour(m, true) == (keys[i].equals("exertion") ? Theme.blue(true) : Theme.fg(true)));
        }
    }
    // Each supported Celsius/Fahrenheit pair, including two negative values.
    for (var u = 0; u < 2; u++) {
        Config.cfg["temp"] = u == 0 ? "C" : "F";
        for (var lo = -90; lo <= 60; lo++) {
            for (var hi = lo; hi <= 60; hi++) {
                m[:r][:lo] = lo; m[:r][:hi] = hi;
                Test.assert(dc.getTextWidthInPixels(FaceFields.value("weather", m), c.valFont) <= 80);
            }
        }
    }
    Test.assert(FaceFields.ratio(0, 100) == 0 && FaceFields.ratio(200, 100) == 100);
    Test.assert(FaceFields.ratio(10, 0) == null && FaceFields.ratio(null, 100) == null);
    Test.assert(FaceFields.ratio(-1, 100) == null);
    m[:r][:lo] = 10; m[:r][:hi] = 20; m[:r][:temp] = 15;
    Test.assert(FaceFields.level("weather", m) == 50);
    m[:r][:hi] = 10; Test.assert(FaceFields.level("weather", m) == null);
    m[:r] = {}; m[:exe] = null; m[:stress] = null; m[:level] = null;
    for (var i = 0; i < FaceFields.MIDDLE.size(); i++) {
        Test.assert(FaceFields.value(FaceFields.MIDDLE[i], m).equals("--"));
        Test.assert(FaceFields.level(FaceFields.MIDDLE[i], m) == null);
    }
    for (var i = 0; i < FaceFields.TOP.size(); i++) {
        Test.assert(FaceFields.value(FaceFields.TOP[i], m).equals(FaceFields.TOP[i].equals("none") ? "" : "--"));
    }
    Test.assert(c.zoneAt(200, 165) == Z_STRESS);
    Test.assert((FaceFields.choices(false).indexOf("solar") >= 0) == FaceFields.solarAvailable());
    Test.assert((FaceFields.choices(true).indexOf("solar") >= 0) == FaceFields.solarAvailable());
    logger.debug("middle choices=" + FaceFields.choices(false) + " top choices=" + FaceFields.choices(true));
    Config.cfg = old; Data.cfg = old;
    return true;
}

(:test)
function columnStaleAndCalibrating(logger as Test.Logger) as Boolean {
    var was = DEMO;
    var now = Time.now().value();
    DEMO = {"snap" => {"v" => 1, "r" => 74, "e" => 58, "age" => 27 * 3600}};
    Test.assert("STALE".equals(Data.snapshot(now)["status"]));
    DEMO["snap"]["age"] = 0;
    DEMO["snap"]["r"] = null;
    var s = Data.snapshot(now);
    Test.assert(s != null && Face.num(s, "r") == null && Face.num(s, "e") == 58);
    DEMO = was; return true;
}

(:test)
function middleRowAndTopNumberColours(logger as Test.Logger) as Boolean {
    var old = Config.cfg;
    Config.cfg = {"slots" => ["hr", "steps", "battery"], "temp" => "C", "batt" => "days",
        "middle" => "stress", "top" => "exertion"};
    Data.cfg = Config.cfg;
    var c = new ColumnStyle();
    var m = {:light => false, :exe => 58, :stress => 300, :level => 40};
    // Stress is the middle row's only hue. Blue means Exertion alone and green
    // is a status colour, so steps, intensity minutes and Body Battery are ink,
    // number and bar alike (the visual spec's watch palette).
    for (var i = 0; i < FaceFields.MIDDLE.size(); i++) {
        var key = FaceFields.MIDDLE[i];
        var dark = key.equals("stress") ? Theme.stress(false) : Theme.fg(false);
        var light = key.equals("stress") ? Theme.stress(true) : Theme.fg(true);
        Test.assert(FaceFields.colour(key, false) == dark);
        Test.assert(FaceFields.colour(key, true) == light);
        Config.cfg["middle"] = key;
        // The number and its bar share FaceFields.colour.
        Test.assert(FaceFields.colour(FaceFields.selected(false), false) == dark);
        Test.assert(FaceFields.colour(FaceFields.selected(false), true) == light);
    }
    // The top number: Exertion blue through numColour, every other choice ink.
    for (var i = 0; i < FaceFields.TOP.size(); i++) {
        var key = FaceFields.TOP[i];
        Config.cfg["top"] = key;
        var blue = key.equals("exertion");
        Test.assert(c.numColour(m, false) == (blue ? Theme.blue(false) : Theme.fg(false)));
        Test.assert(c.numColour(m, true) == (blue ? Theme.blue(true) : Theme.fg(true)));
    }
    // A missing Exertion reading is an ink dash even for the Exertion choice.
    m[:exe] = null;
    Config.cfg["top"] = "exertion";
    Test.assert(c.numColour(m, false) == Theme.fg(false) && c.numColour(m, true) == Theme.fg(true));
    Config.cfg = old; Data.cfg = old;
    return true;
}

(:test)
function topRightLinesUpAndMovesForAWideTopReading(logger as Test.Logger) as Boolean {
    var old = Config.cfg;
    Config.cfg = {"slots" => ["none", "none", "none", "steps"], "batt" => "days", "temp" => "C", "middle" => "stress", "top" => "exertion"};
    Data.cfg = Config.cfg;
    Style.use(); var c = Style.r; c.load();
    var dc = TestDc.layout(260);
    var m = {:light => false, :hh => "12", :mm => "34", :suffix => null, :exe => 26,
        :rec => 72, :lo => 50, :hi => 64, :prov => false, :wd => "WED", :day => 28,
        :stress => 105, :level => 28, :r => {:steps => 3800, :stepsGoal => 10000}, :s => null};
    c.draw(dc, m, null);
    Test.assert(c.slotLeft(3) == 152 && c.cell(3)[0] == 152 && c.slotLeft(0) == 152);
    var tops = [["steps", {:steps => 1000000}], ["imin", {:imin => 10000}], ["bb", {:bb => 100}],
        ["solar", {:solar => 100}], ["hr", {:hr => 244}]];
    for (var i = 0; i < tops.size(); i++) {
        Config.cfg["top"] = tops[i][0];
        m[:r] = tops[i][1];
        c.draw(dc, m, null);
        var text = FaceFields.value(tops[i][0], m);
        var half = (c.readingWidth(dc, text, c.valFont) + 1) / 2;
        var end = c.readingX(dc, text, c.valFont) + half;
        // Clear of the reading, no further than the room's start, and its tap cell moves with it.
        Test.assert(c.slotLeft(3) >= 152 && c.slotLeft(3) >= end + c.TOP_CLEAR && c.slotLeft(3) <= c.TOP_RIGHT_END - c.room(3) + 2); // scaled widths round
        Test.assert(c.cell(3)[0] == c.slotLeft(3) && c.cell(3)[0] + c.cell(3)[2] == c.TOP_RIGHT_END);
        // Moves only as far as needed.
        Test.assert(c.slotLeft(3) == 152 || c.slotLeft(3) == end + c.TOP_CLEAR);
    }
    // A day past 100k steps keeps to the slot's measured width.
    Test.assert(Opt.value("steps", {:steps => 123456})[1].equals("123k") && Opt.value("steps", {:steps => 1000000})[1].equals("999k"));
    Config.cfg["top"] = "steps"; m[:r] = {:steps => 1000000};
    c.draw(dc, m, null);
    Test.assert(c.slotLeft(3) > 152);
    Config.cfg["top"] = "exertion";
    c.draw(dc, m, null);
    Test.assert(c.slotLeft(3) == 152);
    Config.cfg = old; Data.cfg = old; return true;
}

(:test)
function topRightBarFollowsTheReadingsScale(logger as Test.Logger) as Boolean {
    var c = new ColumnStyle();
    var full = {:steps => 5000, :stepsGoal => 10000, :solar => 64, :bb => 80, :sleep => 91, :battP => 25, :hr => 70, :notif => 3};
    Test.assert(FaceFields.barPercent("steps", full) == 50 && c.barFill(50) == 40);
    Test.assert(FaceFields.barPercent("solar", full) == 64 && c.barFill(64) == 51);
    Test.assert(FaceFields.barPercent("bb", full) == 80 && FaceFields.barPercent("sleep", full) == 91);
    Test.assert(FaceFields.barPercent("battery", full) == 25 && c.barFill(25) == 20);
    // No scale, or no reading: the plain rule.
    Test.assert(FaceFields.barPercent("hr", full) == null && FaceFields.barPercent("notif", full) == null);
    Test.assert(FaceFields.barPercent("floors", full) == null && FaceFields.barPercent("sun", full) == null);
    Test.assert(FaceFields.barPercent("event", full) == null && FaceFields.barPercent("weather", full) == null);
    Test.assert(c.barFill(null) == null);
    var none = {};
    var keys = ["steps", "solar", "bb", "sleep", "battery"];
    for (var i = 0; i < keys.size(); i++) { Test.assert(FaceFields.barPercent(keys[i], none) == null); }
    Test.assert(FaceFields.barPercent("steps", {:steps => 5000}) == null);
    Test.assert(FaceFields.barPercent("steps", {:steps => 5000, :stepsGoal => 0}) == null);
    // Solar is full at 100 and stays full above it; steps past the goal are full; zero is an empty track.
    Test.assert(c.barFill(FaceFields.barPercent("solar", {:solar => 100})) == 80);
    Test.assert(c.barFill(FaceFields.barPercent("solar", {:solar => 140})) == 80);
    Test.assert(c.barFill(FaceFields.barPercent("steps", {:steps => 15000, :stepsGoal => 10000})) == 80);
    Test.assert(c.barFill(FaceFields.barPercent("solar", {:solar => 0})) == 0);
    return true;
}

(:test)
function topRightWeatherRangeMark(logger as Test.Logger) as Boolean {
    var r = {:lo => -4, :temp => 1, :hi => 10};
    Test.assert(FaceFields.rangeKnown(r));
    var mark = FaceFields.markPercent(r);
    Test.assert(mark > 35.7 && mark < 35.8);
    Test.assert(FaceFields.markPercent({:lo => -4, :temp => 20, :hi => 10}) == 100);
    Test.assert(FaceFields.markPercent({:lo => -4, :temp => -9, :hi => 10}) == 0);
    Test.assert(FaceFields.markPercent({:lo => -4, :temp => null, :hi => 10}) == null);
    Test.assert(!FaceFields.rangeKnown({:lo => null, :temp => 1, :hi => 10}));
    Test.assert(!FaceFields.rangeKnown({:lo => -4, :temp => 1, :hi => null}));
    Test.assert(!FaceFields.rangeKnown({:lo => 5, :temp => 5, :hi => 5}));
    var c = new ColumnStyle();
    Test.assert(c.markX(170, 220, 0) == 170 && c.markX(170, 220, 100) == 220 && c.markX(170, 220, 50) == 195);
    return true;
}

// The layout dc production draws on: the screen's width, scaled from the 260 px layout.
(:test)
module TestDc {
    function layout(height) {
        var width = System.getDeviceSettings().screenWidth;
        return Screen.canvas(Graphics.createBufferedBitmap({:width => width,
            :height => height == 1 ? 1 : width}).get().getDc());
    }
    // Sleep score is missing on some firmware.
    function offered(keys) {
        if (!Opt.sleepAvailable()) { keys.remove("sleep"); }
        return keys;
    }
}

// Records the rectangles and text a full draw paints, with the real fonts' widths.
(:test)
class PaintLog {
    var dc;
    var rects = [];
    var texts = [];
    var bitmaps = [];
    var clip = null;
    private var _colour = 0;
    private var _background = 0;
    function initialize(pixelDc) { dc = pixelDc; }
    function getWidth() { return 260; }
    function getTextWidthInPixels(text, font) { return dc.getTextWidthInPixels(text, font); }
    function setColor(fg, bg) { _colour = fg; _background = bg; }
    function setAntiAlias(on) {}
    function setClip(x, y, w, h) { clip = [x, y, w, h]; }
    function clear() {
        if (clip == null) { rects = []; }
        else { rects.add([_background, clip[0], clip[1], clip[2], clip[3]]); }
    }
    function drawBitmap(x, y, image) { bitmaps.add([x, y, image]); }
    function drawText(x, y, font, text, just) { texts.add([x, text, just, font]); }
    function fillRectangle(x, y, w, h) {
        if (clip != null) {
            var x1 = Ui.min(x + w, clip[0] + clip[2]);
            var y1 = Ui.min(y + h, clip[1] + clip[3]);
            x = Ui.max(x, clip[0]); y = Ui.max(y, clip[1]);
            w = x1 - x; h = y1 - y;
        }
        if (w > 0 && h > 0) { rects.add([_colour, x, y, w, h]); }
    }
    function colourAt(x, y, background) {
        for (var i = rects.size() - 1; i >= 0; i--) {
            var r = rects[i];
            if (x >= r[1] && x < r[1] + r[3] && y >= r[2] && y < r[2] + r[4]) { return r[0]; }
        }
        return background;
    }
    function fillRoundedRectangle(x, y, w, h, r) {}
    function painted(colour, x, y, w, h) {
        for (var i = 0; i < rects.size(); i++) {
            var r = rects[i];
            if (r[0] == colour && r[1] == x && r[2] == y && r[3] == w && r[4] == h) { return true; }
        }
        return false;
    }
    // Any rectangle in the bar's rows (y 66-79) over x 152-232.
    function barRects() {
        var out = [];
        for (var i = 0; i < rects.size(); i++) {
            if (rects[i][2] >= 66 && rects[i][2] < 80 && rects[i][1] >= 140) { out.add(rects[i]); }
        }
        return out;
    }
}

(:test)
function recoveryAndStressBarsPaintTheFullSpan(logger as Test.Logger) as Boolean {
    var old = Config.cfg;
    Config.cfg = {"slots" => ["none", "none", "none", "none"], "middle" => "stress"};
    Style.use(); var c = Style.r;
    var dc = TestDc.layout(260);
    try {
        for (var theme = 0; theme < 2; theme++) {
            var light = theme == 1;
            var ink = Theme.fg(light); var paper = Theme.bg(light);
            var recovery = Theme.rec(67, light); var stress = Theme.stress(light);
            var track = light ? 0xAAAAAA : 0x555555;
            var m = {:light => light, :hh => "12", :mm => "34", :wd => "WED", :day => 28,
                :rec => 67, :rprov => true, :stress => 210, :level => 72, :r => {}};
            var log = new PaintLog(dc); c.draw(log, m, null);
            Test.assert(log.painted(recovery, 152, 119, 92, 6));
            Test.assert(log.painted(paper, 229, 119, 3, 6) && log.painted(paper, 236, 119, 3, 6));
            Test.assert(log.colourAt(151, 119, paper) == paper && log.colourAt(244, 119, paper) == paper);
            Test.assert(log.colourAt(243, 124, paper) == recovery);
            Test.assert(log.painted(stress, 152, 160, 66, 6) && log.painted(track, 218, 160, 26, 6));
            var levels = [[0, 2], [28, 26], [100, 92]];
            for (var i = 0; i < levels.size(); i++) {
                var row = levels[i]; log = new PaintLog(dc);
                c.stressDraw(log, m, row[0]);
                Test.assert(log.painted(stress, 152, 160, row[1], 6));
                if (row[1] < 92) { Test.assert(log.painted(track, 152 + row[1], 160, 92 - row[1], 6)); }
                Test.assert(log.colourAt(244, 160, paper) == paper);
            }
            m[:rec] = null; m[:stress] = null; m[:level] = null;
            log = new PaintLog(dc); c.draw(log, m, null);
            for (var x = 151; x <= 244; x++) {
                var dash = x >= 152 && x <= 243 && (x - 152) % 11 < 6;
                Test.assert(log.colourAt(x, 124, paper) == (dash ? ink : paper));
                Test.assert(log.colourAt(x, 165, paper) == (dash ? track : paper));
            }
            Test.assert(log.painted(ink, 240, 119, 4, 6) && log.painted(track, 240, 160, 4, 6));
            Config.cfg["middle"] = "bb"; m[:r][:bb] = 72;
            log = new PaintLog(dc); c.draw(log, m, null);
            Test.assert(log.painted(ink, 152, 160, 58, 6) && log.painted(track, 210, 160, 22, 6));
            Test.assert(log.colourAt(232, 160, paper) == paper);
            Config.cfg["middle"] = "stress";
        }
    } finally { Config.cfg = old; }
    return true;
}

(:test)
function topRightBarIsPaintedFromTheReading(logger as Test.Logger) as Boolean {
    var old = Config.cfg;
    Config.cfg = {"slots" => ["none", "none", "none", "steps"], "batt" => "days", "temp" => "C", "middle" => "stress", "top" => "exertion"};
    Data.cfg = Config.cfg;
    Style.use(); var c = Style.r; c.load();
    var dc = TestDc.layout(260);
    for (var theme = 0; theme < 2; theme++) {
        var light = theme == 1;
        var ink = light ? 0x000000 : 0xFFFFFF; var track = light ? 0xAAAAAA : 0x555555;
        var m = {:light => light, :hh => "12", :mm => "34", :suffix => null, :exe => 26,
            :rec => 72, :lo => 50, :hi => 64, :prov => false, :wd => "WED", :day => 28,
            :stress => 105, :level => 28, :r => {:steps => 5000, :stepsGoal => 10000}, :s => null};
        var log = new PaintLog(dc);
        c.draw(log, m, null);
        // Half full: ink for 40 of the 80 px, then the track, six px tall at y 70.
        Test.assert(log.painted(ink, 152, 70, 40, 6) && log.painted(track, 192, 70, 40, 6));
        Test.assert(log.barRects().size() == 2);
        // A missing reading is the plain rule: ink, three px, no track.
        m[:r] = {};
        log = new PaintLog(dc); c.draw(log, m, null);
        Test.assert(log.painted(ink, 152, 72, 80, 3) && log.barRects().size() == 1);
        // A goal-less step count has no scale either.
        m[:r] = {:steps => 5000};
        log = new PaintLog(dc); c.draw(log, m, null);
        Test.assert(log.painted(ink, 152, 72, 80, 3) && log.barRects().size() == 1);
        // Heart rate has no scale.
        Config.cfg["slots"][3] = "hr"; m[:r] = {:hr => 70};
        log = new PaintLog(dc); c.draw(log, m, null);
        Test.assert(log.painted(ink, 152, 72, 80, 3) && log.barRects().size() == 1);
        // Weather: the low flush left and the high flush right in the word font, the track
        // between them and a 4 px mark at the temperature now.
        Config.cfg["slots"][3] = "weather"; m[:r] = {:temp => 1, :lo => -4, :hi => 10, :cond => 1};
        log = new PaintLog(dc); c.draw(log, m, null);
        var x0 = 152 + dc.getTextWidthInPixels("-4°", c.wordFont) + 4;
        var x1 = 232 - dc.getTextWidthInPixels("10°", c.wordFont) - 4;
        var at = c.markX(x0, x1, FaceFields.markPercent(m[:r]));
        Test.assert(log.painted(track, x0, 70, x1 - x0, 5) && log.painted(ink, at - 2, 66, 4, 13));
        Test.assert(log.barRects().size() == 2);
        var low = false; var high = false;
        for (var i = 0; i < log.texts.size(); i++) {
            var t = log.texts[i];
            if (t[1].equals("-4°") && t[0] == 152 && t[2] == Graphics.TEXT_JUSTIFY_LEFT) { low = true; }
            if (t[1].equals("10°") && t[0] == 232 && t[2] == Graphics.TEXT_JUSTIFY_RIGHT) { high = true; }
        }
        Test.assert(low && high);
        // The mark is held to the track's ends.
        m[:r][:temp] = 40;
        log = new PaintLog(dc); c.draw(log, m, null);
        Test.assert(log.painted(ink, c.markX(x0, x1, 100) - 2, 66, 4, 13));
        m[:r][:temp] = -40;
        log = new PaintLog(dc); c.draw(log, m, null);
        Test.assert(log.painted(ink, x0 - 2, 66, 4, 13));
        // No current temperature: the range without a mark.
        m[:r][:temp] = null;
        log = new PaintLog(dc); c.draw(log, m, null);
        Test.assert(log.painted(track, x0, 70, x1 - x0, 5) && log.barRects().size() == 1);
        // Without today's range it is the plain rule.
        m[:r] = {:temp => 1, :lo => null, :hi => 10};
        log = new PaintLog(dc); c.draw(log, m, null);
        Test.assert(log.painted(ink, 152, 72, 80, 3) && log.barRects().size() == 1);
        Config.cfg["slots"][3] = "steps";
    }
    Config.cfg = old; Data.cfg = old; return true;
}
