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
    // When the newest reading in the window was taken.
    var last = 0;
    private var _t = null;
    private var _hr = null;

    // `rest` and `max` null leave the weights out (no effort is claimed);
    // `bounds` null leaves the zone seconds out.
    function initialize(f, t, r, m, b) {
        from = f;
        to = t;
        rest = r;
        max = m;
        bounds = b;
    }

    // One sample; false once it is at or past the window's end, and the
    // pending hold has been closed.
    function add(when, hr) {
        if (when < from) { return true; }
        if (when >= to) {
            finish();
            return false;
        }
        if (_t != null) {
            close(when);
            var gap = when - _t;
            if (gap > widest) { widest = gap; }
        }
        samples++;
        last = when;
        _t = when;
        _hr = hr;
        Overnight.add(when, hr);
        return true;
    }

    // Closes any open sample's hold at the window's end.
    function finish() {
        if (_t != null) { close(to); }
        _t = null;
    }

    // Reads the iterator until the window ends or `limit` samples are in.
    // Returns where the pass got to: `to` when the window is done, else the
    // time of the first sample left for the next pass (this window is then
    // closed there, so no second is counted twice).
    function consume(it, limit) {
        if (it == null) { return from; }
        var s = it.next();
        while (s != null) {
            var when = s.when.value();
            if (samples >= limit && when >= from && when < to) {
                close(when);
                _t = null;
                to = when;
                return when;
            }
            if (!add(when, s.data)) { return to; }
            s = it.next();
        }
        finish();
        return to;
    }

    private function close(at) {
        var s = at - _t;
        if (s > Zones.HOLD) { s = Zones.HOLD; }
        if (s <= 0 || _hr == null || _hr < Zones.HR_MIN || _hr > Zones.HR_MAX) { return; }
        covered += s;
        if (rest != null && max != null && max > rest) {
            var x = (_hr - rest).toFloat() / (max - rest);
            // Weighted minutes per minute at a share of heart-rate reserve.
            weighted += s / 60.0 * (x >= 0.9 ? 5.0 : x >= 0.8 ? 4.0 : x >= 0.7 ? 3.0 : x >= 0.6 ? 2.0 : x >= 0.5 ? 1.0 : x >= 0.3 ? 0.25 : 0.0);
            if (x < 0.3) { low += s; }
            if (x >= 0.7) { hard += s; }
        }
        if (bounds != null) {
            if (_hr > bounds[1] && _hr <= bounds[2]) { z2 += s; }
            if (_hr > bounds[3]) { z45 += s; }
        }
    }
}
