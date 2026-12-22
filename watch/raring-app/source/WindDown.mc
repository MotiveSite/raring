import Toybox.Graphics;
import Toybox.Lang;

// A foreground presentation of the current evening's Sleep page.
module WindDown {
    function plan(evening, c) {
        var now = c[:now];
        if (Clock.day(now - Bed.CUTOFF, c[:tz]) != evening) { return null; }
        var s = Snap.get();
        if (s == null || s["bv"] != evening) { return null; }
        var bed = s["bt"];
        var wake = s["bw"];
        var source = s["bf"];
        if (!(bed instanceof Number) || !(wake instanceof Number) || wake <= bed ||
            !(source instanceof String) || !(source.equals("usual") || source.equals("schedule"))) { return null; }
        var left = bed - now;
        if (left <= 0 || left > 3600) { return null; }
        var tick = (left - 1) % 60 + 1;
        // Don't carry the presentation across a local day or evening boundary
        // while waiting for a bedtime that falls between whole minutes.
        var wall = Clock.secondOf(now, c[:tz]);
        if (wall < Bed.CUTOFF && tick > Bed.CUTOFF - wall) { tick = Bed.CUTOFF - wall; }
        if (tick > Clock.DAY - wall) { tick = Clock.DAY - wall; }
        return {:bed => bed, :wake => wake, :usual => source.equals("usual"),
            :minutes => (left + 59) / 60, :segments => (left + 299) / 300, :tick => tick};
    }

    function draw(dc, p) {
        var blue = Draw.light ? 0x0000AA : 0x55AAFF;
        dc.setAntiAlias(true);
        dc.setColor(blue, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(131, 28, 12);
        dc.setColor(Draw.paper, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(137, 23, 10);
        dc.setColor(blue, Graphics.COLOR_TRANSPARENT);
        dc.fillPolygon([[137, 17], [138, 22], [142, 23], [138, 24],
            [137, 28], [136, 24], [132, 23], [136, 22]]);
        dc.setAntiAlias(false);
        Draw.centre(dc, 66, "BED BY", 23, Draw.grey);
        Draw.centre(dc, 126, Snap.hm(p[:bed]), 72, Draw.ink);
        Draw.centre(dc, 166, p[:minutes] + " min left", 33, blue);
        for (var i = 0; i < 12; i++) {
            dc.setColor(i < 12 - p[:segments] ? Draw.track : blue, Graphics.COLOR_TRANSPARENT);
            dc.fillRoundedRectangle(42 + i * 15, 179, 12, 7, 2);
        }
        var wake = (p[:usual] ? "Usual wake " : "Scheduled wake ") + Snap.hm(p[:wake]);
        Draw.centre(dc, 215, wake, 23, Draw.ink);
    }
}
