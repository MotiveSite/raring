import Toybox.Lang;
import Toybox.Math;
import Toybox.WatchUi;

// The face draws each icon as a resource bitmap. Its id (IconBitmaps.mc)
// indexes its metrics there. scripts/watch-icons.py renders the bitmaps and
// metrics from the vector sources in watch/raring-face/icons/.
module Icons {
    function width(icon) { return IconBitmaps.WIDTH[icon]; }

    // Place the icon by its actual ink rows, not its nominal mask origin.
    // The vertical centre is the neighbouring digits' cap centre.
    function top(icon, capY as Number) as Number {
        var centre = capY;
        // Simulator-only comparison with the old y-centred mask placement.
        if (DEMO != null && DEMO["iconBefore"] == true) { centre += 3; }
        return Math.round(centre - IconBitmaps.ROWS[icon] / 2.0).toNumber();
    }

    // An icon as a resource bitmap in white, or black on the light face.
    // Kept as references: the pool may drop and reload a static resource,
    // but a buffered bitmap's recycled memory shows another bitmap.
    var loaded = {};

    function bitmap(icon, light) {
        var key = 2 * icon + (light ? 1 : 0);
        if (!loaded.hasKey(key)) { loaded[key] = WatchUi.loadResource((light ? IconBitmaps.BLACK : IconBitmaps.WHITE)[icon]); }
        return loaded[key];
    }
}
