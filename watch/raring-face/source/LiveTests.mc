import Toybox.Application.Storage;
import Toybox.Complications;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Test;
import Toybox.Time;

(:test)
function faceMigrationKeepsSharedChoices(logger as Test.Logger) as Boolean {
    var c = Config.normalize({"style" => "edge", "edge" => ["hr", "bb", "weather", "alt"],
        "theme" => "light", "temp" => "F", "batt" => "pct", "events" => false, "stress" => false});
    Test.assert(c["v"] == 4 && c["style"] == null && c["edge"] == null && c["stress"] == null);
    Test.assert(c["theme"].equals("light") && c["temp"].equals("F") && c["batt"].equals("pct") && c["events"] == false);
    Test.assert(Config.equal(c["slots"], ["hr", "steps", "battery", "weather"]));
    Test.assert(c["middle"].equals("stress") && c["top"].equals("exertion"));
    c = Config.normalize({"style" => "column", "slots" => ["weather", "hr"], "fl" => ["battery"]});
    Test.assert(Config.equal(c["slots"], ["weather", "hr", "battery", "sleep"]) && c["fl"] == null);
    c = Config.normalize({"slots" => ["hr", "bogus", "bb"], "middle" => "bogus", "top" => "bb"});
    Test.assert(c["slots"][1].equals("none") && c["middle"].equals("stress") && c["top"].equals("bb"));
    Test.assert(Config.equal(Config.normalize({"pos" => ["hr"]})["slots"], ["hr", "steps", "battery", "weather"]));
    var saved = Storage.getValue("cfg"); var oldDemo = DEMO; DEMO = null;
    Storage.setValue("cfg", {"style" => "ci", "ci" => ["weather", "hr", "battery", "steps"],
        "theme" => "light", "events" => false});
    Config.load(); Config.load();
    var persisted = Storage.getValue("cfg") as Dictionary;
    Test.assert(persisted["v"] == 4 && persisted["style"] == null && persisted["ci"] == null);
    Test.assert(Config.equal(persisted["slots"], ["weather", "hr", "battery", "steps"]));
    Test.assert(Config.cfg["theme"].equals("light") && Config.cfg["events"] == false);
    Config.cfg["top"] = "bb"; Config.save(); Test.assert(Config.cfg["top"].equals("bb"));
    Config.load(); Test.assert(Config.cfg["top"].equals("bb"));
    if (saved == null) { Storage.deleteValue("cfg"); } else { Storage.setValue("cfg", saved); }
    DEMO = oldDemo; Config.load();
    return true;
}

(:test)
function faceSlotsAndSubscriptions(logger as Test.Logger) as Boolean {
    var old = Config.cfg;
    Config.cfg = Config.normalize({"slots" => ["none", "none", "none", "none"], "theme" => "dark"});
    Data.cfg = Config.cfg;
    Test.assert(Config.nativeTypes().size() == 1);
    Config.cfg["middle"] = "weather"; Config.cfg["top"] = "bb";
    var types = Config.nativeTypes();
    Test.assert(types.indexOf(Complications.COMPLICATION_TYPE_CURRENT_WEATHER) >= 0);
    Test.assert(types.indexOf(Complications.COMPLICATION_TYPE_BODY_BATTERY) >= 0);
    Test.assert(types.indexOf(Complications.COMPLICATION_TYPE_STRESS) < 0);
    Config.cfg["middle"] = "solar"; Config.cfg["top"] = "none";
    Test.assert(Config.nativeTypes().size() == 0);
    Config.cfg = old; Data.cfg = old;
    return true;
}

(:test)
function faceSwapsAndNeverErases(logger as Test.Logger) as Boolean {
    var saved = Storage.getValue("cfg"); var old = Config.cfg;
    Config.cfg = Config.normalize({"slots" => ["hr", "bb", "battery"], "theme" => "dark"});
    Data.cfg = Config.cfg; Style.use(); Style.r.load();
    var dc = Graphics.createBufferedBitmap({:width => 260, :height => 1}).get().getDc(); Fit.measure(dc);
    Test.assert(Config.swapFrom(0, "bb") == 1 && Config.canSet(0, "bb"));
    Config.setComp(0, "bb");
    Test.assert(Config.slots()[0].equals("bb") && Config.slots()[1].equals("hr"));
    Config.cfg = old; Data.cfg = old;
    if (saved == null) { Storage.deleteValue("cfg"); } else { Storage.setValue("cfg", saved); }
    return true;
}

(:test)
function faceWordsAndTimeFirst(logger as Test.Logger) as Boolean {
    var dc = Graphics.createBufferedBitmap({:width => 260, :height => 1}).get().getDc();
    Ui.fonts(dc);
    var width = dc.getTextWidthInPixels("Easy ride", Ui.f21);
    Test.assert(Ui.fitWords(dc, "Easy ride with the club", Ui.f21, width).equals("Easy ride"));
    Test.assert(Ui.fitWords(dc, "Unbroken", Ui.f21, 1).equals(""));
    var old = Config.cfg;
    Config.cfg = {"temp" => "C", "batt" => "days"}; Data.cfg = Config.cfg;
    Test.assert(Opt.value("event", {:event => "14:30"})[1].equals("14:30"));
    Test.assert(Opt.value("steps", {:steps => 18400})[1].equals("18.4k"));
    Test.assert(Opt.value("weather", {:temp => null, :cond => null})[1].equals("--"));
    Test.assert(Data.deg(-0.4).equals("0"));
    Config.cfg = old; Data.cfg = old; return true;
}

(:test)
function facePartialHoldsStayFixed(logger as Test.Logger) as Boolean {
    var oldDemo = DEMO;
    for (var i = 0; i < 4; i++) {
        var slots = ["bb", "steps", "battery", "weather"]; slots[i] = "hr";
        DEMO = {"cfg" => {"slots" => slots, "theme" => "dark", "middle" => "stress"},
            "n" => {18 => 72, 23 => 64, 2 => 8400, 8 => 0, 38 => 12, "sn" => 70},
            "snap" => {"v" => 1, "r" => 67, "e" => 68, "age" => 0}};
        Config.load(); Style.use();
        var dc = Graphics.createBufferedBitmap({:width => 260, :height => 1}).get().getDc();
        var m = Face.model(dc); Face.draw(dc, m, null); Face.preparePartial(dc, m);
        var before = Face.placed.slice(0, null);
        var oldZone = Face.zoneAt(Style.r.cell(i)[0] + 20, Style.r.cell(i)[1] + 12)[0];
        DEMO["n"][18] = 172;
        Face.partial(dc, m);
        Test.assert(m[:r][:hr] == 172 && Face.placed.size() == before.size());
        for (var p = 0; p < before.size(); p++) {
            for (var q = 0; q < 5; q++) { Test.assert(before[p][q] == Face.placed[p][q]); }
        }
        Test.assert(Face.zoneAt(Style.r.cell(i)[0] + 20, Style.r.cell(i)[1] + 12)[0].equals(oldZone));
    }
    DEMO = oldDemo; Config.load(); return true;
}

(:test)
function faceStressGetsATickEvenWhenHrKeepsChanging(logger as Test.Logger) as Boolean {
    var oldDemo = DEMO;
    DEMO = {"cfg" => {"slots" => ["hr", "bb", "weather"], "theme" => "dark", "middle" => "stress"},
        "n" => {18 => 72, 23 => 64, 8 => 0, 38 => 12, "sn" => 72},
        "snap" => {"v" => 1, "r" => 67, "e" => 68, "stress" => 210, "age" => 0}};
    Config.load(); Style.use();
    var dc = Graphics.createBufferedBitmap({:width => 260, :height => 1}).get().getDc();
    var m = Face.model(dc); Face.draw(dc, m, null); Face.preparePartial(dc, m);
    DEMO["n"][18] = 100; DEMO["n"]["sn"] = 90;
    Face.partial(dc, m);
    Test.assert(m[:r][:hr] == 100 && m[:level] == 72);
    DEMO["n"][18] = 101;
    Face.partial(dc, m);
    Test.assert(m[:r][:hr] == 100 && m[:level] == 90);
    Face.partial(dc, m);
    Test.assert(m[:r][:hr] == 101);
    Config.cfg["middle"] = "bb"; DEMO["n"]["sn"] = 40;
    Face.preparePartial(dc, m);
    Face.partial(dc, m);
    Test.assert(m[:level] == 90);
    DEMO = oldDemo; Config.load(); return true;
}

(:test)
function stressPartialMatchesFullBar(logger as Test.Logger) as Boolean {
    var old = Config.cfg;
    Config.cfg = {"middle" => "stress"};
    var c = new ColumnStyle();
    var dc = Graphics.createBufferedBitmap({:width => 260, :height => 1}).get().getDc();
    // From, to, and the span that needs repainting.
    var transitions = [[72, 76, 218, 4], [76, 72, 218, 4], [87, 100, 232, 12], [100, 87, 232, 12],
        [100, null, 152, 92], [null, 0, 152, 92], [null, 100, 152, 92]];
    try {
        for (var theme = 0; theme < 2; theme++) {
            var light = theme == 1; var m = {:light => light}; var paper = Theme.bg(light);
            for (var i = 0; i < transitions.size(); i++) {
                var t = transitions[i];
                var partial = new PaintLog(dc); c.stressDraw(partial, m, t[0]);
                var full = new PaintLog(dc); c.stressDraw(full, m, t[1]);
                Test.assert(c.stressPartial(partial, m, t[0], t[1]));
                var clip = partial.clip;
                Test.assert(clip[0] == t[2] && clip[1] == 160 && clip[2] == t[3] && clip[3] == 6);
                for (var x = 151; x <= 244; x++) {
                    for (var y = 159; y <= 166; y++) {
                        Test.assert(partial.colourAt(x, y, paper) == full.colourAt(x, y, paper));
                    }
                }
            }
            var unchanged = new PaintLog(dc);
            Test.assert(!c.stressPartial(unchanged, m, 1, 2) && unchanged.clip == null && unchanged.rects.size() == 0);
        }
    } finally { Config.cfg = old; }
    return true;
}

(:test)
function faceNewOptionsAndRecoveryProvisional(logger as Test.Logger) as Boolean {
    var old = Config.cfg;
    Config.cfg = {"slots" => ["notif", "floors", "imin"], "theme" => "dark", "batt" => "days", "temp" => "C", "stress" => true};
    Data.cfg = Config.cfg;
    var types = Config.nativeTypes();
    Test.assert(types.indexOf(17) >= 0 && types.indexOf(4) >= 0 && types.indexOf(5) >= 0);
    Test.assert(types.indexOf(3) < 0 && types.indexOf(21) < 0);
    Test.assert(Opt.isMore("rtime") && Opt.typeOf("rtime", null) == 21);
    Test.assert(Opt.value("notif", {:notif => 125})[1].equals("99+"));
    Test.assert(Opt.value("rtime", {:rtime => 61})[1].equals("2h"));
    Test.assert(Opt.value("press", {:press => null})[1].equals("--"));
    var oldDemo = DEMO;
    DEMO = {"cfg" => {"theme" => "dark"}, "n" => {},
        "snap" => {"v" => 1, "r" => 72, "rp" => true, "age" => 0}};
    Config.load();
    var dc = Graphics.createBufferedBitmap({:width => 260, :height => 1}).get().getDc();
    Test.assert(Face.model(dc)[:rprov]);
    DEMO["snap"]["r"] = null;
    Test.assert(!Face.model(dc)[:rprov]);
    DEMO = oldDemo; Config.cfg = old; Data.cfg = old; return true;
}

(:test)
function faceThemeAndUnits(logger as Test.Logger) as Boolean {
    var old = Config.cfg;
    Config.cfg = {"theme" => "light", "temp" => "C", "batt" => "days"}; Data.cfg = Config.cfg;
    Test.assert(Data.light({:rise => null, :set => null}));
    Config.cfg["theme"] = "dark";
    Test.assert(!Data.light({:rise => null, :set => null}));
    Test.assert(Data.deg(-0.4).equals("0"));
    Config.cfg["temp"] = "F";
    Test.assert(Data.deg(0).equals("32"));
    Test.assert(Data.n0(null).equals("--") && Opt.value("hr", {:hr => null})[1].equals("--"));
    Config.cfg = old; Data.cfg = old; return true;
}
