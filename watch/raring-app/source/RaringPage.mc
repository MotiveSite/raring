import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;

module Pages {
// Raring Today, the app's home: the day's verdict, Recovery beside Exertion
// and its aim on two edge arcs, and tonight's bedtime. Foreground only.
module RaringPages {
    // Taps above SCORES_Y are the headline's, from FOOT_Y the bottom line's.
    const SCORES_Y = 92;
    const FOOT_Y = 192;
    // Page dots sit inside the Recovery arc.
    const DOTS_R = 100;
    const R = 111;
    const W = 10;
    // A typical morning's Recovery, marked on its arc.
    const TYPICAL = 65;

    // Clockwise degrees from 12 o'clock for a score on either side's arc.
    function recDeg(v) { return 215 + 110 * v / 100.0; }
    function exDeg(v) { return 145 - 110 * v / 100.0; }

    // Set by the page before drawing: [label, fraction or null] while history is being imported.
    var entry = null;

    function draw(dc, t) {
        var rec = t[:rec];
        var e = t[:e];
        arc(dc, 215, 325, Draw.track);
        if (rec != null && rec > 0) { arc(dc, 215, recDeg(rec), Draw.recColour(rec)); }
        tick(dc, recDeg(TYPICAL), Draw.ink);
        arc(dc, 35, 145, Draw.track);
        if (e != null && e > 0) { arc(dc, exDeg(e), 145, Draw.ex); }
        if (t[:lo] != null) {
            var colour = Draw.ink;
            Draw.drawArc(dc, Draw.arc(R + 4, exDeg(t[:hi]), exDeg(t[:lo]), colour, 3));
            tick(dc, exDeg(t[:lo]), colour);
            tick(dc, exDeg(t[:hi]), colour);
        }

        if (entry == null) {
            Draw.centre(dc, 36, "Raring", 20, Draw.ink);
        } else {
            // Short of the score arcs on both sides.
            if (entry[1] != null) {
                Draw.drawArc(dc, Draw.arc(118, -22, 22, Draw.track, 3));
                var to = -22 + Math.round(44 * entry[1]).toNumber();
                if (to > -22) { Draw.drawArc(dc, Draw.arc(118, -22, to, Draw.progress, 6)); }
            }
            var label = entry[0];
            // 280 px fonts are wide enough to crowd the arcs unless the arrow closes up.
            if (Draw.width(dc, label, 18) > 119) { label = label.substring(0, label.length() - 2) + "›"; }
            Draw.centre(dc, 44, label, 18, Draw.link);
        }
        var state = t[:state];
        // Low enough to clear the aim's marks on the right arc.
        Draw.centre(dc, t[:note] == null ? 76 : 72, t[:head], headSize(dc, t[:head]), state == null || state == 0 ? Draw.ink : state == 3 ? Draw.caution : Draw.good);
        if (t[:note] != null) { Draw.centre(dc, 93, t[:note], 18, Draw.ink); }
        Draw.text(dc, 90, 137, rec == null ? "--" : rec.toString(), 52, rec == null ? Draw.ink : Draw.recColour(rec), Graphics.TEXT_JUSTIFY_CENTER);
        Draw.text(dc, 180, 137, e == null ? "--" : e.toString(), 52, e == null ? Draw.ink : Draw.ex, Graphics.TEXT_JUSTIFY_CENTER);
        Draw.text(dc, 90, 161, "Recovery ›", 22, Draw.ink, Graphics.TEXT_JUSTIFY_CENTER);
        Draw.text(dc, 180, 161, "Effort ›", 22, Draw.ink, Graphics.TEXT_JUSTIFY_CENTER);
        if (t[:aim] != null) { Draw.centre(dc, 188, t[:aim], 22, Draw.ink); }
        var foot = t[:sick] ? "Week" : t[:bed] == null ? "Tonight" : "Bed " + Pages.SleepStory.shortTime(t[:bed]);
        Draw.centre(dc, 214, foot + " ›", 25, Draw.link);
    }

    // The headline steps down until it sits between the two arcs, not just on the screen.
    function headSize(dc, head) {
        var size = 25;
        while (size > 20 && Draw.width(dc, head, size) > 154) { size--; }
        return size;
    }

    // The score's arc is thick and the rest of its track thin: they differ by
    // shape where the screen washes colour out.
    function arc(dc, from, to, colour) { Draw.drawArc(dc, Draw.arc(R, from, to, colour, colour == Draw.track ? 3 : W)); }

    function tick(dc, deg, colour) {
        var a = Draw.pol(deg, R - 5);
        var b = Draw.pol(deg, R + 4);
        dc.setColor(colour, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(3);
        dc.drawLine(a[0], a[1], b[0], b[1]);
        dc.setPenWidth(1);
    }
}
}
