import Toybox.Complications;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Test;

// Observe the display boundary; the full draw and partial layout still use
// the simulator's real bitmap fonts and display metrics.
(:test)
class PartialDrawLog {
    var area = 0;
    var calls = 0;
    var icons = 0;
    private var _w = 0;
    private var _h = 0;
    private var _dc;
    function initialize(dc) { _dc = dc; }
    function setClip(x, y, w, h) { _w = w; _h = h; }
    function setAntiAlias(on) { }
    function setColor(fg, bg) { }
    function clear() { area += _w * _h; calls++; }
    function drawBitmap(x, y, image) { icons++; calls++; }
    function drawText(x, y, font, text, just) { calls++; }
    function getTextWidthInPixels(text, font) { return _dc.getTextWidthInPixels(text, font); }
    function fillRectangle(x, y, w, h) { calls++; }
}

(:test)
function partialUpdatesOnlyChangedInk(logger as Test.Logger) as Boolean {
    var oldDemo = DEMO;
    DEMO = {"cfg" => {"slots" => ["hr", "steps", "battery"], "theme" => "dark"},
        "n" => {18 => 72, "sn" => 72}};
    Config.load();
    var dc = Graphics.createBufferedBitmap({:width => 260, :height => 260}).get().getDc();
    var m = Face.model(dc); Face.draw(dc, m, null); Face.preparePartial(dc, m);
    var same = new PartialDrawLog(dc);
    Face.partial(same, m);
    var hr = new PartialDrawLog(dc); DEMO["n"][18] = 73;
    Face.partial(hr, m);
    var stress = new PartialDrawLog(dc); DEMO["n"]["sn"] = 76;
    Face.partial(stress, m);
    logger.debug("unchanged calls=" + same.calls + " HR cleared=" + hr.area + " calls=" + hr.calls +
        " icons=" + hr.icons + " stress cleared=" + stress.area + " calls=" + stress.calls);
    DEMO = oldDemo; Config.load();
    Test.assert(same.calls == 0);
    Test.assert(hr.area <= 400 && hr.calls == 2 && hr.icons == 0);
    Test.assert(stress.area == 0 && stress.calls == 1 && m[:level] == 76);
    return true;
}

(:test)
function columnLaunchesDisplayedComplication(logger as Test.Logger) as Boolean {
    var old = Config.cfg;
    Config.cfg = Config.normalize({"middle" => "stress", "top" => "bb"});
    Style.use();
    var middle = Holds.target(Z_STRESS);
    var top = Holds.target(Z_TOP);
    var fresh = Holds.target(3);
    Config.cfg = old;
    Test.assert(middle[1] != null && middle[1].getType() == Complications.COMPLICATION_TYPE_STRESS);
    Test.assert(top[1] != null && top[1].getType() == Complications.COMPLICATION_TYPE_BODY_BATTERY);
    Test.assert(fresh[1] != null && fresh[1].getType() == Complications.COMPLICATION_TYPE_CURRENT_WEATHER);
    return true;
}

(:test)
function columnAppendsAConfigurableSlotWithoutMovingOldSlots(logger as Test.Logger) as Boolean {
    var old = Config.cfg;
    Config.cfg = Config.normalize({"slots" => ["weather", "hr", "none"]});
    Data.cfg = Config.cfg; Style.use(); Style.r.load();
    Fit.measure(Graphics.createBufferedBitmap({:width => 260, :height => 1}).get().getDc());
    var actual = Config.slots().slice(0, null);
    var zone = Style.r.zoneAt(195, 55);
    var options = zone < 0 ? [] : Config.optionsFor(zone, false);
    Config.cfg = old; Data.cfg = old;
    Test.assert(Config.equal(actual, ["weather", "hr", "none", "sleep"]));
    Test.assert(zone == 3 && options.indexOf("bb") >= 0 && options.indexOf("none") >= 0);
    return true;
}
