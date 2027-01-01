import Toybox.Lang;

// Heart-rate effort (numbers, "Exertion" 1): each sample holds its value for
// the time to the next sample, at most HOLD seconds, so a stretch with no
// samples earns nothing and counts as a gap, never as zero effort. The hold
// is weighted by its share of heart-rate reserve, and zone seconds come from
// the profile's bpm thresholds. Everything here is a function of the
// samples handed in, so the tests and the watch run the same code.
(:background)
module Zones {
    // The longest a sample speaks for; the phone caps its own at 120 s too.
    const HOLD = 120;
    // Heart rates outside this are a sensor glitch, a gap.
    const HR_MIN = 30;
    const HR_MAX = 240;
}

// One pass over a window of heart-rate samples, oldest first.
(:background)
class Tally {
    var from;
    var to;
    var rest;
    var max;
    // [min zone 1, max zone 1, ... max zone 5] in bpm, or null.
    var bounds;
    var weighted = 0.0;
    // Seconds of the window a reading spoke for, and of those, the seconds
    // under 30% of reserve, at 70% or more, in zone 2 and in zones 4-5.
    var covered = 0;
    var low = 0;
    var hard = 0;
    var z2 = 0;
    var z45 = 0;
    var samples = 0;
    var widest = 0;
    // The newest reading counted: when it was taken and what it read. A collector pass is handed
    // the one saved with its cursor.
    var last = 0;
    var value = null;
    // No reading can still arrive for this window: it is a day the collector is leaving behind.
    var over = false;

    // `rest` and `max` null leave the weights out (no effort is claimed);
    // `bounds` null leaves the zone seconds out.
    function initialize(f, t, r, m, b) {
        from = f;
        to = t;
        rest = r;
        max = m;
        bounds = b;
    }

    // Reads the iterator until the window ends or `limit` samples are in, once
    // for each Tally.
    // Returns where the pass got to: `to` when the window is done, else the
    // time of the first sample left for the next pass (this window is then
    // closed there, so no second is counted twice).
    function consume(it, limit) {
        if (it == null) { return from; }
        var f = from;
        var end = to;
        var base = rest;
        var span = base != null && max != null && max > base ? max - base : null;
        var zone = bounds;
        var n = 0;
        var at = null as Lang.Number or Null;
        var held = value;
        var w = weighted;
        var seen = 0;
        var lo = 0;
        var hd = 0;
        var two = 0;
        var top = 0;
        var wide = 0;
        var ring = Overnight._ring;
        var newest = Overnight._top;
        var bin = Overnight._bin;
        var sum = Overnight._sum;
        var bins = Overnight._n;
        var s = it.next();
        // The history is oldest first, so what lies before the window is passed over once. A collector
        // pass (its ring is open) follows one that counted up to `f`: what is left of the last reading's
        // hold is still to count, once a later reading in the window shows the history got past it or
        // the window is over. A workout counts its own readings only.
        // The longest the reading held at `at` still speaks for.
        var left = last + Zones.HOLD - f;
        while (s != null) {
            var t = s.when.value();
            if (t >= f) { break; }
            left = t + Zones.HOLD - f;
            held = s.data;
            s = it.next();
        }
        if (ring != null && left > 0 && (over || s != null && s.when.value() < end)) { at = f; }
        while (true) {
            var when = end;
            var stop = true;
            if (s != null) {
                var t = s.when.value();
                if (t < end) {
                    when = t;
                    stop = n >= limit;
                    if (stop) { end = t; }
                }
            }
            if (at != null) {
                var sec = when - at;
                if (!stop && sec > wide) { wide = sec; }
                if (sec > left) { sec = left; }
                if (sec > 0 && held != null && held >= Zones.HR_MIN && held <= Zones.HR_MAX) {
                    seen += sec;
                    if (span != null) {
                        var x = (held - base).toFloat() / span;
                        // Weighted minutes per minute at a share of heart-rate reserve.
                        w += sec / 60.0 * (x >= 0.9 ? 5.0 : x >= 0.8 ? 4.0 : x >= 0.7 ? 3.0 : x >= 0.6 ? 2.0 : x >= 0.5 ? 1.0 : x >= 0.3 ? 0.25 : 0.0);
                        if (x < 0.3) { lo += sec; }
                        if (x >= 0.7) { hd += sec; }
                    }
                    if (zone != null) {
                        if (held > zone[1] && held <= zone[2]) { two += sec; }
                        if (held > zone[3]) { top += sec; }
                    }
                }
            }
            if (stop) { break; }
            n++;
            at = when;
            left = Zones.HOLD;
            held = s.data;
            if (ring != null && held != null && held >= Zones.HR_MIN && held <= Zones.HR_MAX) {
                var k = when / Overnight.BIN;
                if (k != bin) {
                    newest = Overnight.fold(ring, newest, bin, sum, bins);
                    bin = k;
                    sum = 0;
                    bins = 0;
                }
                sum += held;
                bins++;
            }
            s = it.next();
        }
        Overnight._top = newest;
        Overnight._bin = bin;
        Overnight._sum = sum;
        Overnight._n = bins;
        to = end;
        samples = n;
        if (at != null) {
            last = at + left - Zones.HOLD;
            value = held;
        }
        weighted = w;
        covered = seen;
        low = lo;
        hard = hd;
        z2 = two;
        z45 = top;
        widest = wide;
        return end;
    }
}
