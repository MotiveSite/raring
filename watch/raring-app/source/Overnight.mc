import Toybox.Lang;

// Raring's overnight estimate of resting heart rate: the lowest 30 minutes of
// two-minute heart-rate bins inside Garmin's sleep window. The collector bins
// the watch's own heart rate into a ring of a day of bins ("hb", a ByteArray:
// slot b % 720 holds bin b, 0 for none; "hz" is the newest bin). Only
// collector passes bin; an activity's walk finds the ring closed.
(:background)
module Overnight {
    const BIN = 120;
    const BINS = 720;
    const SPAN = 15;
    const COVER = 12;

    var _ring = null;
    var _top = 0;
    // The bin the pass is summing, its heart rates and how many.
    var _bin = 0;
    var _sum = 0;
    var _n = 0;

    function open() {
        _ring = Store.get("hb");
        _top = Store.get("hz");
        if (!(_ring instanceof ByteArray && _ring.size() == BINS && _top instanceof Number)) {
            _ring = new [BINS]b;
            _top = 0;
        }
    }

    // Puts a summed bin into `ring`, whose newest bin is `top`: its mean to the
    // whole bpm, and for a bin an earlier pass holds, the mean of that value and
    // this one. Returns the newest bin.
    function fold(ring, top, bin, sum, n) {
        if (n > 0 && bin > top - BINS) {
            for (var i = top + 1; i <= bin && i <= top + BINS; i++) { ring[i % BINS] = 0; }
            if (bin > top) { top = bin; }
            var v = ring[bin % BINS];
            ring[bin % BINS] = ((v == 0 ? 2 * sum : v * n + sum) + n) / (2 * n);
        }
        return top;
    }

    function close() {
        _top = fold(_ring, _top, _bin, _sum, _n);
        _sum = 0;
        _n = 0;
        Store.save("hb", _ring);
        Store.save("hz", _top);
        _ring = null;
    }

    // The lowest mean, rounded half up, over the 15 consecutive bins of
    // `ring` (its newest bin `top`) that lie wholly inside [ws, we) and hold
    // at least 12 values; null when none does or the ring doesn't hold every
    // bin of the window.
    function low(ring, top, ws, we) {
        if (ws / BIN <= top - BINS || (we + BIN - 1) / BIN - 1 > top) { return null; }
        var best = null;
        for (var s = (ws + BIN - 1) / BIN; s <= we / BIN - SPAN; s++) {
            var sum = 0;
            var n = 0;
            for (var b = s; b < s + SPAN; b++) {
                if (ring[b % BINS] > 0) { sum += ring[b % BINS]; n++; }
            }
            // Times 5460, the least common multiple of 12 to 15, a mean is a whole number.
            if (n >= COVER && (best == null || sum * 5460 / n < best)) { best = sum * 5460 / n; }
        }
        return best == null ? null : (best + 2730) / 5460;
    }

    // The estimate for Garmin's sleep window, from the ring in storage.
    function fromRing(ws, we) {
        open();
        var rh = ws instanceof Number && we instanceof Number ? low(_ring, _top, ws, we) : null;
        _ring = null;
        return rh;
    }
}

// Not in the service.
module Overnight {
    function add(when, hr) {
        if (_ring == null || hr == null || hr < Zones.HR_MIN || hr > Zones.HR_MAX) { return; }
        var b = when / BIN;
        if (b != _bin) {
            roll();
            _bin = b;
        }
        _sum += hr;
        _n++;
    }

    function roll() {
        _top = fold(_ring, _top, _bin, _sum, _n);
        _sum = 0;
        _n = 0;
    }

    // Bins the pairs from `from` up to `to` of `values`, Garmin's [ms, bpm|null], that lie inside [ws, we)
    // into the ring in `held`: [ring, its newest bin, the bin being summed, its sum, its count]. They
    // fall into the same bins and take the same rule (`low`) as the watch's own heart rate, so the two
    // sources cannot disagree about the same readings. The state stays in `held` between calls, which
    // lets a long night be binned a few hundred pairs to a callback. The call that reaches the end of
    // `values` folds the bin in hand.
    function binValues(held, values, ws, we, from, to) {
        _ring = held[0];
        _top = held[1];
        _bin = held[2];
        _sum = held[3];
        _n = held[4];
        var end = to < values.size() ? to : values.size();
        for (var i = from; i < end; i++) {
            var pair = values[i];
            var ms = pair instanceof Array && pair.size() == 2 ? pair[0] : null;
            if (!(ms instanceof Number || ms instanceof Long)) { continue; }
            // Readings outside the window don't count, and one after it would move the ring's newest bin past it.
            var when = (ms / 1000).toNumber();
            if (when >= ws && when < we && pair[1] instanceof Number) { add(when, pair[1]); }
        }
        if (end == values.size()) { roll(); }
        held[2] = _bin;
        held[3] = _sum;
        held[4] = _n;
        _ring = null;
        _sum = 0;
        _n = 0;
    }
}
