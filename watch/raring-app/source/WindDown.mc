import Toybox.Graphics;
import Toybox.Lang;

module WindDown {
    function plan(evening, c) {
        var now = c[:now];
        var s = Snap.sleep();
        if (!Snap.liveBed(s, now, c[:tz]) || s["bv"] != evening || s["sc"] != Store.get("sc")) { return null; }
        var bed = s["bt"];
        var left = bed - now;
        if (left > 90 * 60 || !(s["bw"] instanceof Number) || s["bw"] <= bed ||
            !"schedule".equals(s["bf"])) { return null; }
        var schedule = Source.schedule();
        if (schedule == null || schedule[0] != s["sr"] || schedule[1] != s["bw"]) { return null; }
        // No countdown redraws. Recheck at midnight or bedtime, whichever is first.
        var wall = Clock.secondOf(now, c[:tz]);
        var boundary = wall < Bed.CUTOFF ? Bed.CUTOFF - wall : Clock.DAY - wall;
        return {:bed => bed, :wake => s["bw"], :tick => left < boundary ? left : boundary};
    }

    function draw(dc, p) {
        var blue = Draw.light ? 0x0000AA : 0x55AAFF;
        dc.setAntiAlias(true);
        dc.setColor(blue, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(129, 73, 21);
        dc.setColor(Draw.paper, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(138, 66, 18);
        dc.setColor(blue, Graphics.COLOR_TRANSPARENT);
        dc.fillPolygon([[145, 50], [147, 57], [154, 59], [147, 61], [145, 68], [143, 61], [136, 59], [143, 57]]);
        dc.setAntiAlias(false);
        Draw.centre(dc, 38, "WIND DOWN", 16, Draw.grey);
        Draw.centre(dc, 115, "BED BY", 16, Draw.grey);
        Draw.centre(dc, 170, SleepStory.time(p[:bed]), 59, Draw.ink);
        Draw.centre(dc, 199, "Dim the lights, if you like", 17, blue);
        if (p[:wake] != null) { Draw.centre(dc, 221, "Wake " + SleepStory.time(p[:wake]), 16, Draw.grey); }
    }
}