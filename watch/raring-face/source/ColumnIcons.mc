// Written by scripts/watch-icons.py from icons/column/*.svg.
import Toybox.WatchUi;
module ColumnIcons {
    function width(mask) {
        if (mask == Icons.HEART) { return 14; }
        if (mask == Icons.BB) { return 10; }
        if (mask == Icons.STEPS) { return 10; }
        if (mask == Icons.BATT) { return 22; }
        if (mask == Icons.SUN) { return 14; }
        if (mask == Icons.SUNRISE) { return 14; }
        if (mask == Icons.SUNSET) { return 14; }
        if (mask == Icons.SOLAR) { return 14; }
        if (mask == Icons.NOTIF) { return 14; }
        if (mask == Icons.CAL) { return 10; }
        if (mask == Icons.CLOUD) { return 16; }
        return Icons.width(mask);
    }
    // Centred in each slot's icon box, not the font ascent.
    function top(mask, slot) {
        if (mask == Icons.HEART) { return slot == 0 ? 177 : slot == 1 ? 203 : slot == 2 ? 228 : 47; }
        if (mask == Icons.BB) { return slot == 0 ? 177 : slot == 1 ? 203 : slot == 2 ? 228 : 47; }
        if (mask == Icons.STEPS) { return slot == 0 ? 176 : slot == 1 ? 202 : slot == 2 ? 227 : 46; }
        if (mask == Icons.BATT) { return slot == 0 ? 178 : slot == 1 ? 204 : slot == 2 ? 229 : 48; }
        if (mask == Icons.SUN) { return slot == 0 ? 177 : slot == 1 ? 203 : slot == 2 ? 228 : 47; }
        if (mask == Icons.SUNRISE) { return slot == 0 ? 177 : slot == 1 ? 203 : slot == 2 ? 228 : 47; }
        if (mask == Icons.SUNSET) { return slot == 0 ? 177 : slot == 1 ? 203 : slot == 2 ? 228 : 47; }
        if (mask == Icons.SOLAR) { return slot == 0 ? 177 : slot == 1 ? 203 : slot == 2 ? 228 : 47; }
        if (mask == Icons.NOTIF) { return slot == 0 ? 177 : slot == 1 ? 203 : slot == 2 ? 228 : 47; }
        if (mask == Icons.CAL) { return slot == 0 ? 178 : slot == 1 ? 204 : slot == 2 ? 229 : 48; }
        if (mask == Icons.CLOUD) { return slot == 0 ? 179 : slot == 1 ? 205 : slot == 2 ? 230 : 49; }
        return Icons.top(mask, slot == 0 ? 183 : slot == 1 ? 209 : slot == 2 ? 233 : 54);
    }
    function bitmap(mask, light) {
        if (mask == Icons.HEART) { return WatchUi.loadResource(light ? Rez.Drawables.Col_heart_k : Rez.Drawables.Col_heart_w); }
        if (mask == Icons.BB) { return WatchUi.loadResource(light ? Rez.Drawables.Col_bolt_k : Rez.Drawables.Col_bolt_w); }
        if (mask == Icons.STEPS) { return WatchUi.loadResource(light ? Rez.Drawables.Col_foot_k : Rez.Drawables.Col_foot_w); }
        if (mask == Icons.BATT) { return WatchUi.loadResource(light ? Rez.Drawables.Col_batt_k : Rez.Drawables.Col_batt_w); }
        if (mask == Icons.SUN) { return WatchUi.loadResource(light ? Rez.Drawables.Col_sun_k : Rez.Drawables.Col_sun_w); }
        if (mask == Icons.SUNRISE) { return WatchUi.loadResource(light ? Rez.Drawables.Col_sun_k : Rez.Drawables.Col_sun_w); }
        if (mask == Icons.SUNSET) { return WatchUi.loadResource(light ? Rez.Drawables.Col_sun_k : Rez.Drawables.Col_sun_w); }
        if (mask == Icons.SOLAR) { return WatchUi.loadResource(light ? Rez.Drawables.Col_sun_k : Rez.Drawables.Col_sun_w); }
        if (mask == Icons.NOTIF) { return WatchUi.loadResource(light ? Rez.Drawables.Col_bell_k : Rez.Drawables.Col_bell_w); }
        if (mask == Icons.CAL) { return WatchUi.loadResource(light ? Rez.Drawables.Col_cal_k : Rez.Drawables.Col_cal_w); }
        if (mask == Icons.CLOUD) { return WatchUi.loadResource(light ? Rez.Drawables.Col_cloud_k : Rez.Drawables.Col_cloud_w); }
        return Icons.bitmap(mask, light);
    }
}
