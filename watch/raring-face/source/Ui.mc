import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;

// Shared text and mask primitives. Edge's vector fonts are released whenever
// its renderer unloads; other styles load their own fonts.
module Ui {
    const C = 130;
    var f56 = null;
    var f36 = null;
    var f32 = null;
    var f28 = null;
    var f26 = null;
    var f21 = null;
    var f18 = null;

    function fonts(dc) as Void {
        if (f56 != null) { return; }
        f56 = Edge.font(56);
        f36 = Edge.font(36);
        f32 = Edge.font(32);
        f28 = Edge.font(28);
        f26 = Edge.font(26);
        f21 = Edge.font(21);
        f18 = Edge.font(18);
    }

    function dropFonts() as Void { f56 = null; f36 = null; f32 = null; f28 = null; f26 = null; f21 = null; f18 = null; }

    function em(font) {
        return font == f56 ? 56 : font == f36 ? 36 : font == f32 ? 32 : font == f28 ? 28 : font == f26 ? 26 : font == f21 ? 21 : 18;
    }

    // Whole leading words only; never shorten a word or add an ellipsis.
    function fitWords(dc, text, font, room) {
        if (text == null || room <= 0) { return ""; }
        var words = text.split(" ", null); var result = "";
        for (var i = 0; i < words.size(); i++) {
            if (words[i].length() == 0) { continue; }
            var next = result.length() == 0 ? words[i] : result + " " + words[i];
            if (dc.getTextWidthInPixels(next, font) > room) { break; }
            result = next;
        }
        return result;
    }

    // The Barlow bitmap glyphs may join without a deliberate gap.
    function dashes(dc, x, y, font, color) {
        var w = dc.getTextWidthInPixels("-", font);
        say(dc, "-", x, y, font, Graphics.TEXT_JUSTIFY_LEFT, color);
        say(dc, "-", x + w + 3, y, font, Graphics.TEXT_JUSTIFY_LEFT, color);
        return 2 * w + 3;
    }

    // The colour text and slot icons draw in.
    var ink = 0x000000;

    // Draws on baseline y; returns the width.
    function text(dc, s, x, y, font, just) {
        return say(dc, s, x, y, font, just, ink);
    }

    function say(dc, s, x, y, font, just, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, y - Graphics.getFontAscent(font), font, s, just);
        return dc.getTextWidthInPixels(s, font);
    }

    // Text centred on the face's middle by its measured width, so neither a
    // string's length nor its digit count moves its centre.
    function centre(dc, s, y, font) {
        var w = dc.getTextWidthInPixels(s, font);
        text(dc, s, Math.round(C - w / 2.0).toNumber(), y, font, Graphics.TEXT_JUSTIFY_LEFT);
    }

    function rect(dc, x, y, w, h, color) {
        if (w <= 0 || h <= 0) { return; }
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(x, y, w, h);
    }

    // The numerals' cap height, measured on the 260 px simulator's ink
    // (about 0.75 em); icons centre on half of it above the baseline.
    function cap(f) { return Math.round(em(f) * 0.75).toNumber(); }
    function capY(y, f) { return y - Math.round(em(f) * 0.375).toNumber(); }

    function min(a, b) { return a < b ? a : b; }
    function max(a, b) { return a > b ? a : b; }


}
