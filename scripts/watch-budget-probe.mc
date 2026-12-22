// Simulator-only harness; watch-budget-sweep.py adds this to a copied build.
// Real native getters still execute before their values are substituted.
import Toybox.Complications;
import Toybox.System;
import Toybox.Time;
import Toybox.WatchUi;

module BudgetProbe {
    const OLD = [72, null, 172, 171];
    const NEW = [172, 172, null, 172];
    const CASES = ["grow", "from-null", "to-null", "same-width"];
    var phase = BudgetCases.START;
    var ticks = 0;
    var active = false;
    var pending = false;

    function group() { return phase % BudgetCases.GROUPS; }
    function stressCase() { return group() >= 4 * BudgetCases.SLOTS; }
    function forceFallback() { return group() == 4 * BudgetCases.SLOTS + 1; }
    function position() { return stressCase() ? 0 : group() / 4; }
    function oldHr() { return stressCase() ? 172 : OLD[group() % 4]; }
    function targetHr() { return stressCase() ? 172 : NEW[group() % 4]; }
    function newHr() { return ticks % 2 == 1 ? targetHr() : oldHr(); }
    function oldLevel() { return forceFallback() ? 100 : 0; }
    function targetLevel() { return forceFallback() ? null : 100; }
    function newLevel() { return ticks % 2 == 1 ? targetLevel() : oldLevel(); }

    function configure() {
        pending = false;
        var pos = position();
        var slots = BudgetCases.STYLE.equals("edge") ? ["bb", "steps", "weather", "alt"] : ["bb", "steps", "battery"];
        slots[pos] = "hr";
        Data.cfg["style"] = BudgetCases.STYLE;
        Data.cfg[BudgetCases.STYLE] = slots;
        Style.use();
        Data.cfg["theme"] = phase < BudgetCases.GROUPS ? "dark" : "light";
        Data.cfg["stress"] = pos != 3;
        Data.cfg["temp"] = "C";
        Data.cfg["batt"] = "days";
        DEMO["snap"]["snt"] = Time.now().value();
        Data.subscribeNative();
    }

    function before(m) {
        if (pending) { return false; }
        if (ticks == 10) {
            pending = true;
            phase = phase + 1 >= BudgetCases.STOP ? BudgetCases.START : phase + 1;
            ticks = 0;
            // Test setup only: the old reading must first have a real full
            // layout, including its hold bounds and cached neighbour.
            WatchUi.requestUpdate();
            return false;
        }
        ticks++;
        active = true;
        // Alternate real pixels as well as model values, so a simulator
        // that suppresses identical frame transfers cannot flatter the cost.
        m[:r][:hr] = ticks % 2 == 1 ? oldHr() : targetHr();
        m[:level] = stressCase() && ticks % 2 == 0 ? targetLevel() : oldLevel();
        return true;
    }

    function after() {
        active = false;
        System.println("PROBE " + phase + " " + ticks);
    }

    function garmin(type, realValue) {
        if (type == Complications.COMPLICATION_TYPE_HEART_RATE) { return active ? newHr() : oldHr(); }
        // Exercise the production rolling/history fallback before forcing
        // the missing bar, rather than timing a cheap fixture-only getter.
        if (type == Complications.COMPLICATION_TYPE_STRESS && group() == 4 * BudgetCases.SLOTS + 1) { return null; }
        return realValue;
    }

    function stress(realValue) { return active ? newLevel() : oldLevel(); }
}
