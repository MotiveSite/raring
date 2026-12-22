import Toybox.Background;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.System;
import Toybox.Time;
import Toybox.WatchUi;

// The glance: Recovery, and today's Exertion against its aim; or two lines
// of words around bedtime, when the day has nothing to say yet or the
// weekly review is owed. It reads only the summary the app keeps (Snap), so the glance
// process loads almost nothing. One press from the face, so it's the
// cheapest look.
(:glance)
class RaringGlance extends WatchUi.GlanceView {
    function initialize() {
        GlanceView.initialize();
        if (Background.getTemporalEventRegisteredTime() == null) { Background.registerForTemporalEvent(new Time.Duration(5 * 60)); }
        if ((Background has :registerForActivityCompletedEvent) && !Background.getActivityCompletedEventRegistered()) { Background.registerForActivityCompletedEvent(); }
    }

    function onUpdate(dc) {
        var g = Snap.glance(Snap.get(), Time.now().value());
        var w = dc.getWidth();
        var h = dc.getHeight();
        if (g[:words] != null) { words(dc, g, w, h); } else { reading(dc, g, w, h); }
        if (DEMO != null) {
            System.println("Raring demo draw glance " + w + "x" + h + " memory=" + System.getSystemStats().usedMemory + "/" + System.getSystemStats().totalMemory);
        }
    }

    // Two lines, each stepping down until it fits the glance's width.
    function words(dc, g, w, h) {
        var lines = g[:words];
        var big = fit(dc, lines[0], 24, 18, w);
        dc.setColor(0xFFFFFF, Graphics.COLOR_TRANSPARENT);
        dc.drawText(0, h / 2 - Graphics.getFontHeight(big) + 4, big, lines[0], Graphics.TEXT_JUSTIFY_LEFT);
        var debt = g[:debt];
        // The top glance's right corner falls under the round rim. Fit both
        // spans together, leaving room for the last glyphs of the debt.
        var small = debt == null ? fit(dc, lines[1], 19, 15, w) : fit(dc, lines[1] + debt, 19, 14, w * 9 / 10);
        dc.setColor(0xAAAAAA, Graphics.COLOR_TRANSPARENT);
        dc.drawText(0, h / 2 + 4, small, lines[1], Graphics.TEXT_JUSTIFY_LEFT);
        if (debt != null) {
            var level = g[:level];
            dc.setColor(level == 2 ? Edge.RED : level == 1 ? Edge.AMBER : 0xFFFFFF, Graphics.COLOR_TRANSPARENT);
            dc.drawText(dc.getTextWidthInPixels(lines[1], small), h / 2 + 4, small, debt, Graphics.TEXT_JUSTIFY_LEFT);
        }
    }

    // Laid out for a glance 199 px wide and 81 high, scaled to the one it is
    // given: Recovery's number and its word on the left; Exertion's number,
    // what is left to the aim and the bar with the aim's box on the right.
    function reading(dc, g, w, h) {
        var k = w / 199.0;
        var top = (h - 81 * k) / 2;
        var rec = g[:rec];
        put(dc, 0, top + 46 * k, rec == null ? "--" : rec.toString(), 40 * k, rec == null ? 0xAAAAAA : Edge.recColour(rec, false), Graphics.TEXT_JUSTIFY_LEFT, w);
        if (g[:word] != null) { put(dc, 0, top + 70 * k, g[:word], 14 * k, 0xAAAAAA, Graphics.TEXT_JUSTIFY_LEFT, w); }
        put(dc, 68 * k, top + 26 * k, g[:e].toString(), 22 * k, Edge.BLUE, Graphics.TEXT_JUSTIFY_LEFT, w);
        // The round rim cuts into the top right of the glance. Keep Sick
        // inside it, with room on the left for three digits of Exertion.
        var left = g[:left];
        var right = left.equals("Sick") ? 137 : 194;
        put(dc, right * k, top + 26 * k, left, 16 * k, 0xAAAAAA, Graphics.TEXT_JUSTIFY_RIGHT, w);
        var x = 68 * k;
        var bar = 126 * k;
        dc.setColor(0x555555, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(x, top + 36 * k, bar, 12 * k);
        dc.setColor(Edge.BLUE, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(x, top + 36 * k, bar * g[:e] / 100, 12 * k);
        if (g[:lo] != null) {
            dc.setColor(g[:prov] ? 0xAAAAAA : 0xFFFFFF, Graphics.COLOR_TRANSPARENT);
            dc.setPenWidth(2);
            dc.drawRectangle(x + bar * g[:lo] / 100, top + 31 * k, bar * (g[:hi] - g[:lo]) / 100, 22 * k);
            dc.setPenWidth(1);
        }
    }

    // Text by its baseline; a demo build reports any that runs past the glance.
    function put(dc, x, y, t, px, colour, just, w) {
        var f = font(px);
        dc.setColor(colour, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, y - Graphics.getFontAscent(f), f, t, just);
        var tw = dc.getTextWidthInPixels(t, f);
        if (DEMO != null && (just == Graphics.TEXT_JUSTIFY_RIGHT ? x - tw < 0 : x + tw > w)) { System.println("Raring clip glance: " + t); }
    }

    function fit(dc, t, px, least, w) {
        var f = font(px);
        while (px > least && dc.getTextWidthInPixels(t, f) > w) {
            px -= 1;
            f = font(px);
        }
        if (DEMO != null && dc.getTextWidthInPixels(t, f) > w) { System.println("Raring clip glance: " + t); }
        return f;
    }

    function font(px) {
        var f = Graphics has :getVectorFont ? Graphics.getVectorFont({:face => ["RobotoCondensedBold", "RobotoRegular"],
            :size => Math.round(px * 1.17).toNumber()}) : null;
        return f == null ? Graphics.FONT_GLANCE : f;
    }
}
