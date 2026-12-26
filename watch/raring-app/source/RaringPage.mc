import Toybox.Graphics;
import Toybox.Lang;

// Raring Today, the app's home: the day's verdict, Recovery beside Exertion
// and its aim on two edge arcs, and tonight's bedtime. Foreground only.
module RaringPage {
    // Taps above SCORES_Y are the headline's, from FOOT_Y the bottom line's.
    const SCORES_Y = 92;
    const FOOT_Y = 192;
    // Page dots sit inside the Recovery arc.
    const DOTS_R = 101;
    const R = 115;
    const W = 11;
    // A typical morning's Recovery, marked on its arc.
    const TYPICAL = 65;

    // Clockwise degrees from 12 o'clock for a score on either side's arc.
    function recDeg(v) { return 215 + 110 * v / 100.0; }
    function exDeg(v) { return 145 - 110 * v / 100.0; }

    function draw(dc, t) {
        var rec = t[:rec];
        var e = t[:e];
        arc(dc, 215, 325, Draw.track);
        if (rec != null && rec > 0) { arc(dc, 215, recDeg(rec), Draw.recColour(rec)); }
        tick(dc, recDeg(TYPICAL), Draw.ink);
        arc(dc, 35, 145, Draw.track);
        if (e != null && e > 0) { arc(dc, exDeg(e), 145, Draw.ex); }
        if (t[:lo] != null) {
            var colour = t[:prov] == true ? Draw.grey : Draw.ink;
            Draw.drawArc(dc, Draw.arc(R + 5, exDeg(t[:hi]), exDeg(t[:lo]), colour, 3));
            tick(dc, exDeg(t[:lo]), colour);
            tick(dc, exDeg(t[:hi]), colour);
        }

        Draw.centre(dc, 36, "Raring", 19, Draw.light ? 0xAA00AA : 0xFFAAFF);
        var state = t[:state];
        Draw.centre(dc, 68, t[:head], headSize(dc, t[:head]), state == null || state == 0 ? Draw.ink : state == 3 ? Draw.caution : Draw.good);
        if (t[:note] != null) { Draw.centre(dc, 87, t[:note], 15, Draw.grey); }
        Draw.text(dc, 79, 136, rec == null ? "--" : rec.toString(), 52, rec == null ? Draw.grey : Draw.recColour(rec), Graphics.TEXT_JUSTIFY_CENTER);
        Draw.text(dc, 181, 136, e == null ? "--" : e.toString(), 52, e == null ? Draw.grey : Draw.ex, Graphics.TEXT_JUSTIFY_CENTER);
        Draw.text(dc, 79, 156, "Recovery", 17, Draw.grey, Graphics.TEXT_JUSTIFY_CENTER);
        Draw.text(dc, 181, 156, "Effort", 17, Draw.grey, Graphics.TEXT_JUSTIFY_CENTER);
        dc.setColor(Draw.track, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(129, 98, 2, 58);
        if (t[:aim] != null) { Draw.centre(dc, 184, t[:aim], 22, t[:prov] == true ? Draw.grey : Draw.ink); }
        var foot = t[:sick] ? "Week" : t[:bed] == null ? "Tonight" : "Bed by " + SleepStory.time(t[:bed]);
        Draw.centre(dc, 213, foot + " ›", 20, Draw.light ? 0xAA00AA : 0xFFAAFF);
    }

    // The headline steps down until it sits between the two arcs, not just on the screen.
    function headSize(dc, head) {
        var size = 24;
        while (size > 19 && Draw.width(dc, head, size) > 156) { size--; }
        return size;
    }

    function arc(dc, from, to, colour) { Draw.drawArc(dc, Draw.arc(R, from, to, colour, W)); }

    function tick(dc, deg, colour) {
        var a = Draw.pol(deg, R - 8);
        var b = Draw.pol(deg, R + 6);
        dc.setColor(colour, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(3);
        dc.drawLine(a[0], a[1], b[0], b[1]);
        dc.setPenWidth(1);
    }
}
