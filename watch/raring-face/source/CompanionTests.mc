import Toybox.Application.Storage;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Complications;
import Toybox.Test;
import Toybox.Time;

(:test)
class TopCapture {
    var dc;
    var width;
    var rows = [];
    function initialize(pixelDc, screenWidth) { dc = pixelDc; width = screenWidth; }
    function getWidth() { return width; }
    function getTextWidthInPixels(text, font) { return dc.getTextWidthInPixels(text, font); }
    function drawText(x, y, font, text, just) {
        if (text.length() > 0) { rows.add([x, y, font, text, just]); }
    }
    function setColor(fg, bg) {}
    function setAntiAlias(on) {}
    function clear() {}
    function fillRectangle(x, y, w, h) {}
}

(:test)
function fenixTopReadingsClearTheStatusArea(logger as Test.Logger) as Boolean {
    var old = Config.cfg;
    Config.cfg = {"slots" => ["none", "none", "none", "none"], "middle" => "bb"};
    Data.cfg = Config.cfg;
    var c = new ColumnStyle();
    var dc = Graphics.createBufferedBitmap({:width => 260, :height => 1}).get().getDc();
    var capture = new TopCapture(dc, 260);
    var m = {:light => false, :hh => "12", :mm => "34", :suffix => "pm", :exe => 100,
        :rec => 72, :lo => 50, :hi => 64, :prov => false, :wd => "WED", :day => 28, :raringStatus => null,
        :r => {:bb => 100, :solar => 100, :steps => 1000000, :imin => 10000, :hr => 244}};
    var worst = ["100", "100%", "999k+", "244", "100%", "9999+"];
    for (var i = 0; i < worst.size(); i++) {
        Config.cfg["top"] = FaceFields.TOP[i];
        capture.rows = [];
        c.draw(capture, m, null);
        var row = capture.rows[11]; // four clock digits, the date's six turned glyphs ("WED 28"), PM, then the top value
        Test.assert(worst[i].equals(row[3]));
        // Conservative fixture for top-centre system pixels (not measured on hardware).
        var inkTop = row[1] + 7; // Digit font atlases begin their ink at offset 7 or 8.
        var half = (dc.getTextWidthInPixels(row[3], row[2]) + 1) / 2;
        Test.assert(inkTop >= 34 && row[0] - half >= 110 && row[0] + half <= 162);
        // A reading that clears the hour sits centred on the Exertion column.
        Test.assert(half > 20 || row[0] == 130);
        Test.assert(c.zoneAt(row[0], inkTop + 10) == Z_TOP);
        Test.assert(c.zoneAt(130, 30) == Z_NONE && c.zoneAt(130, 70) == Z_EXE);
        Test.assert(c.zoneAt(130, 100) == Z_EXE && c.zoneAt(200, 95) == Z_REC);
    }
    Config.cfg = old; Data.cfg = old;
    return true;
}

(:test)
function summaryPromptsFitInTheRecoveryRow(logger as Test.Logger) as Boolean {
    var old = Config.cfg;
    Config.cfg = {"slots" => ["none", "none", "none", "none"], "middle" => "bb", "top" => "exertion"};
    Data.cfg = Config.cfg;
    var c = new ColumnStyle();
    var dc = Graphics.createBufferedBitmap({:width => 260, :height => 1}).get().getDc();
    var m = {:light => false, :hh => "15", :mm => "24", :wd => "WED", :day => 4,
        :r => {:bb => 71}};
    try {
        var widths = [260, 454];
        for (var w = 0; w < widths.size(); w++) {
            var capture = new TopCapture(dc, widths[w]);
            for (var i = 0; i < 2; i++) {
                m[:raringStatus] = i == 0 ? :setup : :refresh;
                capture.rows = [];
                c.draw(capture, m, null);
                var expected = ["OPEN RARING", i == 0 ? "TO SET UP" : "TO REFRESH"];
                var line = 0;
                for (var j = 0; j < capture.rows.size(); j++) {
                    var row = capture.rows[j];
                    if (row[0] < 170 || row[2] != c.wordFont) { continue; }
                    Test.assert(line < expected.size() && expected[line].equals(row[3]));
                    Test.assert(row[0] + dc.getTextWidthInPixels(row[3], row[2]) <= 244);
                    Test.assert(row[1] + Graphics.getFontAscent(row[2]) == (line == 0 ? 96 : 112));
                    line++;
                }
                Test.assert(line == expected.size());
            }
        }
        return true;
    } finally { Config.cfg = old; Data.cfg = old; }
}

(:test)
function faceNeverReadsTheOldPhoneMailbox(logger as Test.Logger) as Boolean {
    var old = Storage.getValue("phone");
    var now = Time.now().value();
    Storage.setValue("phone", {"v" => 1, "t" => now, "e" => 91, "r" => 82, "lo" => 70, "hi" => 90});
    var s = Data.snapshot(now);
    if (old == null) { Storage.deleteValue("phone"); } else { Storage.setValue("phone", old); }
    Test.assert(Face.num(s, "e") == null && Face.num(s, "r") == null && Face.num(s, "lo") == null);
    return true;
}

(:test)
function faceShowsTheAppsPublishedScores(logger as Test.Logger) as Boolean {
    var old = DEMO;
    // A little after local midnight, so both expiration and the local day can
    // be exercised independently of the simulator clock.
    var now = Time.today().value() + 1800;
    DEMO = {"now" => now, "publications" => ["1|" + now + "|72|green|—|—",
        "1|" + now + "|45|50|64|—|—|—|—|—|—|—|true"]};
    Data.load();
    var dc = Graphics.createBufferedBitmap({:width => 260, :height => 1}).get().getDc();
    var m = Face.model(dc);
    DEMO = old;
    Test.assert(m[:rec] == 72 && m[:exe] == 45 && m[:lo] == 50 && m[:hi] == 64 && m[:prov]);
    return true;
}

(:test)
function faceDoesNotMixPublicationsFromDifferentRevisions(logger as Test.Logger) as Boolean {
    var old = DEMO;
    var now = Time.today().value() + 1800;
    DEMO = {"publications" => ["1|" + (now - 1) + "|72|green|—|—",
        "1|" + now + "|45|50|64|—|—|—|—|—|—|—|true"]};
    var s = Data.snapshot(now);
    DEMO = old;
    Test.assert(Face.num(s, "r") == null && Face.num(s, "e") == 45);
    return true;
}

(:test)
function faceSaysWaitingOnlyWhenTheAppWaitsWithoutRecovery(logger as Test.Logger) as Boolean {
    var old = DEMO;
    var now = Time.today().value() + 7 * 3600;
    var exe = "1|" + now + "|45|50|64|—|—|—|—|—|—|—|true";
    DEMO = {"publications" => ["1|" + now + "|—|—|X:45,50,64,1|W", exe]};
    var waiting = Data.snapshot(now);
    DEMO["publications"] = ["1|" + now + "|—|—|X:45,50,64,1|—", exe];
    var not = Data.snapshot(now);
    DEMO = old;
    Test.assert(waiting["w"] == true && Face.num(waiting, "r") == null && not["w"] == false);
    Test.assert("WAITING".equals(Face.status(waiting, null, 7)));
    // Before 04:00, with Recovery, or without the app's flag, the dashes stand alone.
    Test.assert(Face.status(waiting, null, 3) == null && Face.status(waiting, 72, 7) == null);
    Test.assert(Face.status(not, null, 7) == null);
    // A refresh prompt takes precedence over waiting.
    Test.assert(Face.status({"status" => :refresh, "w" => true}, null, 7) == :refresh);
    return true;
}

(:test)
function faceDistinguishesStaleMissingAndIncompatiblePublications(logger as Test.Logger) as Boolean {
    var old = DEMO;
    var now = Time.today().value() + 7200;
    var stale = now - 3600;
    DEMO = {"publications" => [null, null]};
    var missing = Data.snapshot(now);
    DEMO["publications"] = ["2|" + now + "|72|green|—|—", null];
    var incompatible = Data.snapshot(now);
    DEMO["publications"] = ["1|" + stale + "|72|green|—|—", null];
    var expired = Data.snapshot(now);
    var yesterday = Time.today().value() - 1;
    DEMO["publications"] = ["1|" + yesterday + "|72|green|—|—", null];
    var midnight = Data.snapshot(yesterday + 60);
    DEMO["publications"] = ["1|" + now + "|—|—|—|—",
        "1|" + now + "|0|—|—|—|—|—|—|—|—|—|—"];
    var fresh = Data.snapshot(now);
    DEMO = old;
    Test.assert(missing != null && "NO DATA".equals(missing["status"]));
    Test.assert("UPDATE".equals(incompatible["status"]) && Face.num(incompatible, "r") == null);
    Test.assert("STALE".equals(expired["status"]) && Face.num(expired, "r") == null);
    Test.assert("STALE".equals(midnight["status"]) && Face.num(midnight, "r") == null);
    Test.assert(fresh["status"] == null && Face.num(fresh, "r") == null && Face.num(fresh, "e") == 0);
    return true;
}

(:test)
function freshLegacyHalfSurvivesBadSibling(logger as Test.Logger) as Boolean {
    var old = DEMO;
    var now = 1800000000;
    var rec = "1|1800000000|72|green|—|—";
    var exe = "1|1800000000|45|50|64|—|—|—|—|—|—|—|true";
    DEMO = {"now" => now, "midnight" => now - 7200};
    try {
        Data.load();
        var dc = Graphics.createBufferedBitmap({:width => 260, :height => 1}).get().getDc();
        var badRec = ["1|1799998199|82|green|—|—", "2|1800000000|82|green|—|—",
            "1|1800000000|101|green|—|—", "1|1800000001|82|green|—|—",
            "1|1800000000|82|green|bad|—", "1|1800000000|82|green|X:45,50,64,2|—", "1|1800000000|82|green|X:|—"];
        for (var i = 0; i < badRec.size(); i++) {
            DEMO["publications"] = [badRec[i], exe];
            var m = Face.model(dc);
            Test.assertMessage(m[:raringStatus] == null && m[:rec] == null && m[:exe] == 45 && m[:lo] == 50,
                "Exertion survives Recovery fixture " + i);
        }
        var badExe = ["1|1799998199|55|50|64|—|—|—|—|—|—|—|true", "1|1800000000|45",
            "1|1800000000|45x|50|64|—|—|—|—|—|—|—|true", "1|1800000000|45|50|64|R:101|—|—|—|—|—|—|true",
            "1|1800000000|45|70|64|—|—|—|—|—|—|—|true", "1|1800000000|45|50|64|—|—|—|—|—|—|—|yes",
            "1|1800000000|45|50|64|R:|—|—|—|—|—|—|true"];
        for (var i = 0; i < badExe.size(); i++) {
            DEMO["publications"] = [rec, badExe[i]];
            var m = Face.model(dc);
            Test.assertMessage(m[:raringStatus] == null && m[:rec] == 72 && m[:exe] == null && m[:lo] == null,
                "Recovery survives Exertion fixture " + i);
        }
        return true;
    } finally { DEMO = old; }
}

(:test)
function faceChoosesNewestCompleteSummaryWithoutFillingAbsences(logger as Test.Logger) as Boolean {
    var old = DEMO;
    var now = 1800000000;
    var rec = "1|1800000000|0|red|X:—,—,—,—|—";
    var exe = "1|1800000000|0|20|40|R:72|—|—|—|—|—|—|false";
    var legacy = "1|1800000000|45|50|64|—|—|—|—|—|—|—|true";
    DEMO = {"now" => now, "midnight" => now - 7200};
    try {
        Data.load();
        var dc = Graphics.createBufferedBitmap({:width => 260, :height => 1}).get().getDc();
        var cases = [
            [[rec, exe], [now, 0, null, null, null, false]], // complete tie goes to index 0
            [[rec, legacy], [now, 0, null, null, null, false]],
            [["1|1800000000|91|green|—|—", exe], [now, 72, 0, 20, 40, false]],
            [[rec, "1|1799999999|45|50|64|R:82|—|—|—|—|—|—|true"], [now, 0, null, null, null, false]],
            [["1|1799999999|91|green|X:12,20,40,0|—", exe], [now, 72, 0, 20, 40, false]],
            [[rec, "1|1800000001|0|—|—|R:—|—|—|—|—|—|—|—"], [now + 1, null, 0, null, null, false]],
            [[rec, "1|1800000001|45|50|64|—|—|—|—|—|—|—|true"], [now + 1, null, 45, 50, 64, true]],
            [["1|1800000001|—|—|X:—,0,0,0|—", exe], [now + 1, null, null, 0, 0, false]],
        ];
        DEMO["now"] = now + 1;
        for (var i = 0; i < cases.size(); i++) {
            DEMO["publications"] = cases[i][0];
            var m = Face.model(dc);
            var want = cases[i][1];
            Test.assertMessage(m[:raringStatus] == null && m[:s]["t"] == want[0] && m[:rec] == want[1] &&
                m[:exe] == want[2] && m[:lo] == want[3] && m[:hi] == want[4] && m[:prov] == want[5],
                "selected summary fixture " + i);
        }
        return true;
    } finally { DEMO = old; }
}

(:test)
function faceEnforcesAgeDayAndFutureBoundaries(logger as Test.Logger) as Boolean {
    var old = DEMO;
    var stamp = 1800000000;
    DEMO = {"midnight" => stamp, "publications" => ["1|1800000000|72|green|X:45,40,64,1|—", null]};
    try {
        var s = Data.snapshot(stamp);
        Test.assert(s["t"] == stamp && s["r"] == 72);
        s = Data.snapshot(stamp + 1800);
        Test.assert(s["t"] == stamp && s["e"] == 45);
        Test.assert("STALE".equals(Data.snapshot(stamp + 1801)["status"]));
        DEMO["midnight"] = stamp + 1;
        Test.assert("STALE".equals(Data.snapshot(stamp + 1)["status"]));
        DEMO["midnight"] = stamp - 7200;
        Test.assert("UPDATE".equals(Data.snapshot(stamp - 1)["status"]));
        DEMO["publications"][1] = "2|1800000000|45|40|64|—|—|—|—|—|—|—|true";
        Test.assert("STALE".equals(Data.snapshot(stamp + 1801)["status"]));
        DEMO["publications"][0] = null;
        Test.assert("UPDATE".equals(Data.snapshot(stamp + 1801)["status"]));
        return true;
    } finally { DEMO = old; }
}

(:test)
function faceRetriesStuckPublishersOnTheDiscoveryThrottle(logger as Test.Logger) as Boolean {
    var old = DEMO;
    var oldAt = Data._discoverAt;
    var oldIds = Data._ids;
    var now = 1800000000;
    DEMO = {"now" => now, "midnight" => now - 7200, "n" => {Complications.COMPLICATION_TYPE_HEART_RATE => 71},
        "publications" => ["1|1799998199|72|green|—|—", "1|1799998199|45|50|64|—|—|—|—|—|—|—|true"]};
    var view = new RaringFaceView();
    try {
        view.onShow();
        // Keep IDs present while the data they return stops advancing.
        Data._ids = [new Complications.Id(Complications.COMPLICATION_TYPE_HEART_RATE),
            new Complications.Id(Complications.COMPLICATION_TYPE_STEPS)];
        Data._discoverAt = now - 599;
        var dc = Graphics.createBufferedBitmap({:width => 260, :height => 1}).get().getDc();
        var m = Face.model(dc);
        Test.assert(m[:raringStatus] == :refresh && m[:r][:hr] == 71 && Data._discoverAt == now - 599);
        DEMO["now"] = now + 1;
        m = Face.model(dc);
        Test.assert(m[:raringStatus] == :refresh && Data._discoverAt == now + 1);
        view.onHide();
        DEMO["now"] = now + 60;
        view.onShow();
        m = Face.model(dc);
        Test.assert(m[:raringStatus] == :refresh && m[:r][:hr] == 71 && Data._discoverAt == now + 1);
        DEMO["publications"][0] = "1|1800000060|72|green|X:45,40,64,1|—";
        m = Face.model(dc);
        Test.assert(m[:rec] == 72 && m[:exe] == 45 && m[:lo] == 40 && m[:hi] == 64 && m[:prov]);
        Test.assert(m[:raringStatus] == null && Data._discoverAt == now + 1);
        return true;
    } finally {
        view.onHide();
        Data._discoverAt = oldAt;
        Data._ids = oldIds;
        DEMO = old;
    }
}
