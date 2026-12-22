import Toybox.Application.Storage;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

// The face's own menu: number, row, complications, theme and units.
// Choices save at once. UP / DOWN
// move, START selects, BACK goes up a level.
module Settings {
    var root = null;
    var units = null;

    function rootView() {
        root = new WatchUi.Menu2({:title => WatchUi.loadResource(Rez.Strings.AppName)});
        root.addItem(new WatchUi.MenuItem("Top number", "", :top, null));
        root.addItem(new WatchUi.MenuItem("Middle row", "", :middle, null));
        root.addItem(new WatchUi.MenuItem("Complications", "", :slots, null));
        if (!Screen.amoled()) { root.addItem(new WatchUi.MenuItem("Theme", "", :theme, null)); }
        root.addItem(new WatchUi.MenuItem("Units", "", :units, null));
        // Which build is on the wrist: the one line a sideloaded face can't
        // show any other way. Read-only.
        root.addItem(new WatchUi.MenuItem("Version", "", :version, null));
        refresh();
        return [root, new RootDelegate()];
    }

    function name(key) { return Opt.name(key); }

    function refresh() as Void {
        var c = Data.cfg;
        if (root != null) {
            var filled = [] as Array<String>;
            var s = Data.shown();
            var order = Config.offered();
            for (var i = 0; i < order.size(); i++) {
                var k = s[order[i]];
                if (!k.equals("none")) { filled.add(name(k).toLower()); }
            }
            var slots = "All empty";
            if (filled.size() > 2) { slots = filled.size() + " filled"; }
            else if (filled.size() > 0) {
                slots = filled[0].substring(0, 1).toUpper() + filled[0].substring(1, null);
                if (filled.size() == 2) { slots += ", " + filled[1]; }
            }
            var index = 0;
            root.getItem(index).setSubLabel(FaceFields.name(FaceFields.selected(true))); index++;
            root.getItem(index).setSubLabel(FaceFields.name(FaceFields.selected(false))); index++;
            root.getItem(index).setSubLabel(slots); index++;
            if (!Screen.amoled()) { root.getItem(index).setSubLabel(themeName(c["theme"])); index++; }
            root.getItem(index).setSubLabel(unitsSub()); index++;
            root.getItem(index).setSubLabel("Raring " + BUILD_ID);
        }
        if (units != null) {
            units.getItem(0).setSubLabel("°" + c["temp"]);
            units.getItem(1).setSubLabel(c["batt"].equals("pct") ? "Percent" : "Days left");
        }
        WatchUi.requestUpdate();
    }

    function themeName(t) { return t.equals("light") ? "Light" : t.equals("dark") ? "Dark" : "Sun · automatic"; }

    function unitsSub() { return "°" + Data.cfg["temp"] + " · battery in " + (Data.cfg["batt"].equals("pct") ? "%" : "days"); }

    // A list of options; the current one keeps a check.
    function choice(title, key, values, labels, subs) {
        var m = new WatchUi.CheckboxMenu({:title => title});
        var focus = 0;
        for (var i = 0; i < values.size(); i++) {
            var on = values[i].equals(Data.cfg[key]);
            if (on) { focus = i; }
            m.addItem(new WatchUi.CheckboxMenuItem(labels[i], subs[i], values[i], on, null));
        }
        m.setFocus(focus);
        WatchUi.pushView(m, new ChoiceDelegate(key, -1), WatchUi.SLIDE_LEFT);
    }

    function open(id) as Void {
        if (id == :top || id == :middle) {
            var top = id == :top; var keys = FaceFields.choices(top); var labels = []; var subs = [];
            for (var i = 0; i < keys.size(); i++) { labels.add(FaceFields.name(keys[i])); subs.add(null); }
            choice(top ? "Top number" : "Middle row", top ? "top" : "middle", keys, labels, subs);
        } else if (id == :slots) {
            var v = new SlotView();
            WatchUi.pushView(v, new SlotDelegate(v), WatchUi.SLIDE_LEFT);
        } else if (id == :theme) {
            var sun = Storage.getValue("sun");
            var auto = sun instanceof Array ? "Light " + Data.hm(sun[0]) + "–" + Data.hm(sun[1]) : "From sunrise and sunset";
            choice("Theme", "theme", ["auto", "light", "dark"], ["Sun · automatic", "Light", "Dark"], [auto, null, null]);
        } else if (id == :units) {
            units = new WatchUi.Menu2({:title => "Units"});
            units.addItem(new WatchUi.MenuItem("Temperature", "", :temp, null));
            units.addItem(new WatchUi.MenuItem("Watch battery", "", :batt, null));
            refresh();
            WatchUi.pushView(units, new RootDelegate(), WatchUi.SLIDE_LEFT);
        } else if (id == :temp) {
            choice("Temperature", "temp", ["C", "F"], ["Celsius", "Fahrenheit"], ["°C", "°F"]);
        } else if (id == :batt) {
            choice("Watch battery", "batt", ["days", "pct"], ["Days left", "Percent"],
                [null, Data.battPctFits() ? null : "No room for it"]);
        } else if (id == :version) {
            // Nothing to open; the line itself is the answer.
        }
    }

    // A place's options: only what fits there, beside the row's other choices.
    function options(pos) {
        var keys = Config.optionsFor(pos, false);
        var m = new WatchUi.CheckboxMenu({:title => Style.r.slotName(pos)});
        var focus = 0;
        for (var i = 0; i < keys.size(); i++) {
            var on = keys[i].equals(Config.slots()[pos]);
            if (on) { focus = i; }
            var from = Data.swapFrom(pos, keys[i]);
            var sub = from < 0 ? null : "Swap with " + Style.r.slotName(from);
            m.addItem(new WatchUi.CheckboxMenuItem(name(keys[i]), sub, keys[i], on, null));
        }
        // Empty is the last everyday choice, then the gateway to the More list.
        var more = Config.optionsFor(pos, true);
        if (more.size() > 0) {
            var selected = Config.slots()[pos]; var isMore = Opt.isMore(selected);
            m.addItem(new WatchUi.CheckboxMenuItem("More", isMore ? name(selected) : null, "more", isMore, null));
            if (isMore) { focus = keys.size(); }
        }
        m.setFocus(focus);
        WatchUi.pushView(m, new ChoiceDelegate("pos", pos), WatchUi.SLIDE_LEFT);
    }

    function more(pos) {
        var keys = Config.optionsFor(pos, true);
        var m = new WatchUi.CheckboxMenu({:title => "More"});
        for (var i = 0; i < keys.size(); i++) {
            var from = Config.swapFrom(pos, keys[i]);
            var sub = keys[i].equals("rtime") ? "Garmin, time to rest" : from < 0 ? null : "Swap with " + Style.r.slotName(from);
            m.addItem(new WatchUi.CheckboxMenuItem(name(keys[i]), sub, keys[i], keys[i].equals(Config.slots()[pos]), null));
        }
        WatchUi.pushView(m, new ChoiceDelegate("more", pos), WatchUi.SLIDE_LEFT);
    }
}

class RootDelegate extends WatchUi.Menu2InputDelegate {
    function initialize() { Menu2InputDelegate.initialize(); }
    function onSelect(item) { Settings.open(item.getId()); }
}

class ChoiceDelegate extends WatchUi.Menu2InputDelegate {
    private var _key;
    private var _pos;

    function initialize(key, pos) {
        Menu2InputDelegate.initialize();
        _key = key;
        _pos = pos;
    }

    function onSelect(item) {
        var v = item.getId();
        if (_key.equals("batt") && v.equals("pct") && !Data.battPctFits()) {
            if (item instanceof WatchUi.CheckboxMenuItem) { item.setChecked(false); }
            return;
        }
        if (_pos >= 0 && v.equals("more")) { Settings.more(_pos); return; }
        if (_pos >= 0) {
            Data.setComp(_pos, v);
        } else {
            Data.cfg[_key] = v;
            Data.save();
        }
        Settings.refresh();
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
        if (_key.equals("more")) { WatchUi.popView(WatchUi.SLIDE_RIGHT); }
    }

    // A checkbox list ends in Done; the choice already saved.
    function onDone() { WatchUi.popView(WatchUi.SLIDE_RIGHT); }
}

// Preview the slots top to bottom; the focused one is inverted and empty
// ones are dashed. The date and clock give way to the selection labels.
class SlotView extends WatchUi.View {
    var slot = null;

    function initialize() { View.initialize(); }

    function offered() {
        var off = Config.offered();
        if (slot == null || off.indexOf(slot) < 0) { slot = off.size() > 0 ? off[0] : null; }
        return off;
    }

    function move(d) {
        var off = offered();
        if (off.size() == 0) { return; }
        slot = off[(off.indexOf(slot) + d + off.size()) % off.size()];
        WatchUi.requestUpdate();
    }

    function onHide() { if (Style.r != null) { Style.r.unload(); } }

    function onUpdate(dc) {
        var canvas = Screen.canvas(dc);
        var m = Face.model(canvas);
        offered();
        Face.draw(canvas, m, slot == null ? -1 : slot);
        var stats = System.getSystemStats();
        System.println("slot view column used=" + stats.usedMemory + " free=" + stats.freeMemory);
        // The active renderer owns label placement in the slot view.
    }
}

class SlotDelegate extends WatchUi.BehaviorDelegate {
    private var _view;

    function initialize(view) {
        BehaviorDelegate.initialize();
        _view = view;
    }

    function onTap(evt) {
        var xy = evt.getCoordinates();
        var x = Ui.tap(xy[0]); var y = Ui.tap(xy[1]);
        var zone = Style.r.zoneAt(x, y);
        if (zone == Z_TOP || zone == Z_STRESS) {
            Settings.open(zone == Z_TOP ? :top : :middle); return true;
        }
        for (var i = 0; i < Style.r.slotCount(); i++) {
            var c = Style.r.cell(i);
            if (x >= c[0] && x < c[0] + c[2] && y >= c[1] && y < c[1] + c[3]) {
                _view.slot = i; Settings.options(i); return true;
            }
        }
        return false;
    }
    function onNextPage() { _view.move(1); return true; }
    function onPreviousPage() { _view.move(-1); return true; }
    function onSelect() {
        if (_view.slot != null) { Settings.options(_view.slot); }
        return true;
    }
}
