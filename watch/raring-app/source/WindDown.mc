import Toybox.Lang;

// Nested only to stay out of the global table the service loads, so left unindented.
module Pages {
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
        Pages.RecoveryPages.moon(dc, 130, 58, 23);
        Draw.centre(dc, 108, "Bed by", 22, Draw.ink);
        Pages.RecoveryPages.bigTime(dc, 164, p[:bed], 62);
        if (p[:wake] != null) { Draw.centre(dc, 195, "Wake " + Pages.SleepStory.time(p[:wake]), 25, Draw.ink); }
        Draw.centre(dc, 224, "Put the phone down", 20, Draw.ink);
    }
}
}
