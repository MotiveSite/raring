import Toybox.Graphics;
import Toybox.Lang;

module WindDown {
    function plan(evening, c) {
        var now = c[:now];
        var tz = c[:tz];
        if (Bed.evening(now, tz) != evening || Snap.sick()) { return null; }
        var cue = Bed.cue(now, evening, tz);
        if (cue == null) { return null; }
        var left = cue[0] - now;
        if (left <= 0 || left > 90 * 60) { return null; }
        // No countdown redraws. Recheck at midnight or bedtime, whichever is first.
        var wall = Clock.secondOf(now, c[:tz]);
        var boundary = wall < Bed.CUTOFF ? Bed.CUTOFF - wall : Clock.DAY - wall;
        return {:bed => cue[0], :wake => cue[2], :tick => left < boundary ? left : boundary};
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