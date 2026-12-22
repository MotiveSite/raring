import Toybox.Lang;
import Toybox.System;

// Slot zone codes are the slot indices. Other zones are shared by all styles.
const Z_NONE = -1;
const Z_TIME = -2;
const Z_REC = -3;
const Z_EXE = -4;
const Z_STRESS = -5;
const Z_BATT = -6;
const Z_TOP = -7;

class StyleBase {
    var placed = [];
    var boxes = [];
    function id() as String { return "column"; }
    function load() as Void { }
    function unload() as Void { Live.reset(); }
    function slotCount() as Number { return 0; }
    function cell(i) as Array<Number> { return [0, 0, 0, 0]; }
    function slotName(i) as String { return "Slot"; }
    function shown() as Array<Number> { return []; }
    function font(i, key) { return Ui.f21; }
    function fontClass(i, key) as String { return "e21"; }
    function cap(font) as Number { return Ui.cap(font); }
    function room(i) as Number { return cell(i)[2] - 2; }
    function gap(i, key) as Number { return 4; }
    function rich(i) as Boolean { return false; }
    function draw(dc, m, focus) as Void { }
    function ambient(dc) as Void { }
    function labels(dc, m, slot, optionName) as Void { }
    function stressDraw(dc, m, level) as Void { }
    function zoneAt(x, y) as Number { return Z_NONE; }
}

module Style {
    var r = null;
    function use() as Void {
        if (r != null) { return; }
        Fit.reset();
        r = new ColumnStyle();
        System.println("style=" + r.id());
    }
}
