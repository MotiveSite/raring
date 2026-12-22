import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;

// The edge scales, shared by the face and the watch app
// Recovery on the left edge,
// Exertion on the right, two separate 90° sectors that both fill upwards on
// 0–100. The prototype's 280 px geometry scaled to the 260 px panel
// (×13/14). Angles run clockwise from 12 o'clock, as in the prototype.
module Edge {
    const C = 130;
    // Centre radius of fills and tracks; a fill is 12 px, a track 6.
    const R = 116;
    const FILL = 12;
    const TRACK = 6;
    // The light face's black rims, which carry a fill's shape unlit.
    const RIM = 2;
    // Target posts: 3 px wide, radially from R - 10 to R + 8.
    const POST_IN = 10;
    const POST_OUT = 8;
    const POST_W = 3;
    // One reading point along the scale, in px at R.
    const PX = 1.822;

    // Shared palette for the reflective fēnix 9 Pro Solar display.
    const RED = 0xFF0000;
    const AMBER = 0xFF5500;
    const GREEN = 0x00FF00;
    const BLUE = 0x0055FF;
    const STRESS = 0xFF00FF;
    // The light face's darker shades of the same hues, from the 64-colour
    // palette: they read on white where the bright ones wash out. Amber is
    // the same value on both faces: 3.2:1 on white carries a fill and the
    // 28 px numbers, where 3:1 is the floor for large text.
    const RED_ON_WHITE = 0xAA0000;
    const AMBER_ON_WHITE = AMBER;
    const GREEN_ON_WHITE = 0x00AA00;
    const BLUE_ON_WHITE = 0x0000FF;
    const STRESS_ON_WHITE = 0xAA00AA;

    // Today's aim zone behind Exertion's fill: a dim grey until reached, then a darker (dark
    // face) or paler (light face) shade of the aim's green or amber, so the
    // posts and the fill stay apart from it.
    const ZONE = 0x555555;
    const ZONE_ON_WHITE = 0xAAAAAA;
    const GREEN_TINT = 0x00AA00;
    const GREEN_TINT_ON_WHITE = 0xAAFFAA;
    const AMBER_TINT = 0xAA5500;
    const AMBER_TINT_ON_WHITE = 0xFFAA55;

    (:glance)
    function recColour(v, light) {
        if (light) { return v >= 67 ? GREEN_ON_WHITE : v >= 34 ? AMBER_ON_WHITE : RED_ON_WHITE; }
        return v >= 67 ? GREEN : v >= 34 ? AMBER : RED;
    }

    // Exertion's fill and number, and stress's bar and time: hues apart from
    // all three Recovery colours and from each other.
    function blue(light) { return light ? BLUE_ON_WHITE : BLUE; }
    function stress(light) { return light ? STRESS_ON_WHITE : STRESS; }

    // The watch's own Roboto Condensed Bold; size is the em size (a vector
    // font's size is its line height, 1.17 em for Roboto).
    function font(px) {
        var f = Graphics.getVectorFont({:face => "RobotoCondensedBold", :size => Math.round(px * 1.17).toNumber()});
        return f == null ? Graphics.FONT_XTINY : f;
    }

    // Left runs from 225° (7:30) up to 315°; right from 135° (4:30) up to 45°.
    function deg(left, p) { return left ? 225.0 + 0.9 * p : 135.0 - 0.9 * p; }

    function pt(d, r) {
        var a = Math.toRadians(d);
        return [C + r * Math.sin(a), C - r * Math.cos(a)];
    }

    // The ring piece from reading p0 to p1 between radii r0 and r1, drawn as
    // convex quads no wider than 3°.
    function band(dc, left, p0, p1, r0, r1, color) {
        if (p1 <= p0) { return; }
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        var d0 = deg(left, p0);
        var d1 = deg(left, p1);
        var n = Math.ceil((d1 - d0).abs() / 3.0).toNumber();
        var a = pt(d0, r0);
        var b = pt(d0, r1);
        for (var i = 1; i <= n; i++) {
            var d = d0 + (d1 - d0) * i / n;
            var c = pt(d, r1);
            var e = pt(d, r0);
            dc.fillPolygon([a, b, c, e]);
            a = e;
            b = c;
        }
    }

    // A radial bar at reading p from r0 to r1, w px wide.
    function spoke(dc, left, p, r0, r1, w, color) {
        var d = deg(left, p);
        var a = Math.toRadians(d);
        var tx = Math.cos(a) * w / 2.0;
        var ty = Math.sin(a) * w / 2.0;
        var i = pt(d, r0);
        var o = pt(d, r1);
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.fillPolygon([[i[0] - tx, i[1] - ty], [o[0] - tx, o[1] - ty], [o[0] + tx, o[1] + ty], [i[0] + tx, i[1] + ty]]);
    }

    // One side's scale: v (0–100, or null for no reading: a dashed track and
    // never a zero), its colour; lo/hi today's band as white posts (Exertion
    // only, null on Recovery; the app's rest day has hi alone, a ceiling);
    // prov breaks the posts; land is a pulled session's landing, or null.
    function scale(dc, left, v, color, lo, hi, prov, land, fg, bg, track, light) {
        var t0 = R - TRACK / 2;
        var t1 = R + TRACK / 2;
        if (v == null) {
            // 6 px dashes, 5 px apart.
            for (var p = 0.0; p < 100; p += 11 / PX) { band(dc, left, p, min(100, p + 6 / PX), t0, t1, track); }
        } else {
            band(dc, left, 0, 100, t0, t1, track);
        }
        var e = v == null ? 0 : min(100, v);
        var f0 = R - FILL / 2;
        var f1 = R + FILL / 2;
        if (e > 0) {
            if (light) { band(dc, left, -RIM / PX, e + RIM / PX, f0 - RIM, f1 + RIM, 0x000000); }
            band(dc, left, 0, e, f0, f1, color);
        }
        if (hi == null || (lo != null && lo >= hi)) { return; }
        // Past the high post the fill is striped, 3 px every 7, from 6 px
        // beyond the post: blue shows beside it, and the colour never changes.
        if (e > hi) {
            for (var p = hi + 6 / PX; p < e - 0.3; p += 7 / PX) {
                band(dc, left, p, min(e, p + 3 / PX), f0 - 1, f1 + 1, 0x000000);
            }
        }
        // A pulled session's landing: dots along the track that skip the
        // posts, then an ink square in a clear ring.
        if (land != null && v != null && land > e) {
            var to = min(100, land);
            for (var p = e + 7 / PX; p < to - 3 / PX; p += 6 / PX) {
                if ((lo == null || (p - lo).abs() * PX > 5) && (p - hi).abs() * PX > 5) { dot(dc, left, p, 1, color); }
            }
            dot(dc, left, to, 3, bg);
            dot(dc, left, to, 2, fg);
        }
        if (lo != null) { post(dc, left, lo, e, prov, fg, bg); }
        post(dc, left, hi, e, prov, fg, bg);
    }

    // Exertion against today's aim, by the numbers spec's rule in whole points:
    // 0 below it (or no aim), 1 reached, 2 a bit extra (up to one aim-width
    // past the top), 3 well past. A ceiling with no lower edge (the app's
    // rest day) is no target and has no width: under it is 0, past it 3.
    // The app's glance calls it, and the glance process loads only
    // annotated code.
    (:glance)
    function aimState(v, lo, hi) {
        if (v == null || hi == null) { return 0; }
        if (v > hi) { return lo != null && v <= hi + (hi - lo) ? 2 : 3; }
        return lo != null && v >= lo ? 1 : 0;
    }

    // The aim's colour for its posts, brackets, words and Exertion's number:
    // green reached or a bit extra, amber well past, ink below it.
    function aimColour(state, light, fg) {
        if (state == 1 || state == 2) { return light ? GREEN_ON_WHITE : GREEN; }
        if (state == 3) { return light ? AMBER_ON_WHITE : AMBER; }
        return fg;
    }

    function aimTint(state, light) {
        if (state == 1 || state == 2) { return light ? GREEN_TINT_ON_WHITE : GREEN_TINT; }
        if (state == 3) { return light ? AMBER_TINT_ON_WHITE : AMBER_TINT; }
        return light ? ZONE_ON_WHITE : ZONE;
    }

    // The scale's end in Exertion points, as the phone's bar: the aim's top,
    // or Exertion or a landing when further, sits RUN px before the sector's
    // end. Null without an aim, which keeps 0–100.
    const RUN = 12;
    function exTop(v, hi, land) {
        if (v == null || hi == null || hi <= 0) { return null; }
        var top = hi;
        if (v > top) { top = v; }
        if (land != null && land > top) { top = land; }
        return top;
    }

    // Exertion's aim is a zone
    // between its posts, 4 px of it showing each side of the fill, coloured
    // by the aim's state; past the top the fill is striped, as before. A
    // learning aim (prov) keeps its dashed posts and stays ink.
    function exertion(dc, v, color, lo, hi, prov, land, fg, bg, track, light) {
        var top = exTop(v, hi, land);
        if (top == null || lo == null || lo >= hi) { scale(dc, false, v, color, lo, hi, prov, land, fg, bg, track, light); return; }
        var f = (100 - RUN / PX) / top;
        var e = v * f;
        var h = hi * f;
        var l = lo * f;
        var state = prov ? 0 : aimState(v, lo, hi);
        var ink = aimColour(state, light, fg);
        band(dc, false, 0, 100, R - TRACK / 2, R + TRACK / 2, track);
        band(dc, false, l, h, R - FILL / 2 - 4, R + FILL / 2 + 4, aimTint(state, light));
        var f0 = R - FILL / 2;
        var f1 = R + FILL / 2;
        if (e > 0) {
            if (light) { band(dc, false, -RIM / PX, e + RIM / PX, f0 - RIM, f1 + RIM, 0x000000); }
            band(dc, false, 0, e, f0, f1, color);
        }
        if (e > h) {
            for (var p = h + 6 / PX; p < e - 0.3; p += 7 / PX) {
                band(dc, false, p, min(e, p + 3 / PX), f0 - 1, f1 + 1, 0x000000);
            }
        }
        if (land != null && land * f > e) {
            var to = land * f;
            for (var p = e + 7 / PX; p < to - 3 / PX; p += 6 / PX) {
                if ((p - l).abs() * PX > 5 && (p - h).abs() * PX > 5) { dot(dc, false, p, 1, color); }
            }
            dot(dc, false, to, 3, bg);
            dot(dc, false, to, 2, fg);
        }
        post(dc, false, l, e, prov, ink, bg);
        post(dc, false, h, e, prov, ink, bg);
    }

    // Break the final 18 px of a provisional Recovery fill without changing its colour.
    function brokenTip(dc, value, light, bg) {
        if (value == null || value <= 0) { return; }
        var end = min(100, value);
        var start = max(0, end - 18 / PX);
        for (var p = start + 4 / PX; p < end; p += 7 / PX) {
            band(dc, true, p, min(end, p + 3 / PX), R - FILL / 2 - (light ? RIM : 0),
                R + FILL / 2 + (light ? RIM : 0), bg);
        }
    }

    function dot(dc, left, p, half, color) {
        var c = pt(deg(left, p), R);
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        var x = Math.round(c[0]).toNumber();
        var y = Math.round(c[1]).toNumber();
        dc.fillRectangle(x - half, y - half, 2 * half, 2 * half);
    }

    // A target post. Over the track a 1 px background gap each side keeps it
    // clear of the track; over the fill the post sits on it directly, so no
    // detached sliver of colour shows beside it. A provisional band's posts
    // break into 4-3-4-3-4 px dashes.
    function post(dc, left, p, e, prov, fg, bg) {
        var r0 = R - POST_IN;
        var r1 = R + POST_OUT;
        if (p > e) { spoke(dc, left, p, r0, r1, POST_W + 2, bg); }
        if (!prov) {
            spoke(dc, left, p, r0, r1, POST_W, fg);
            return;
        }
        for (var r = r0; r < r1; r += 7) { spoke(dc, left, p, r, min(r1, r + 4), POST_W, fg); }
    }

    function min(a, b) { return a < b ? a : b; }
    function max(a, b) { return a > b ? a : b; }
}
