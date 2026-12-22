import Toybox.Lang;
import Toybox.Math;

// Raring's own numbers, computed on the watch from the day summaries
// Exertion,
// the day's kind, the aim's ladder, Recovery and sleep debt. Every function
// takes what it needs as arguments, so the tests drive them with fixtures.
// A number whose inputs are missing is null: never zero, never a guess.
(:background)
module Score {
    // Exertion's scale: a very hard day (T = 720) reaches 95.
    const TMAX = 1018.0;
    // The aim's band is +-7 points around its centre.
    const HALF_BAND = 7;
    // While I'm sick the band is +-4 around a centre 4 under the rest rung.
    const SICK_HALF_BAND = 4;
    const SICK_BELOW = 4;
    // A closed day teaches the ladder when this much of it was read.
    const FULL_DAY = 0.7;
    const WORKOUT_DAY = 0.4;
    // A closed day worn for less than this is not enough data.
    const MIN_COVERAGE = 0.25;
    // Closed days the aim needs before it names a number at all.
    const AIM_DAYS = 3;
    const HISTORY = 60;
    const TREND_DAYS = 7;
    const LIGHT_EVERYDAY = 15;
    // A sick day and the days after it that don't teach the ladder.
    const SICK_DAYS = 3;

    function num(v) { return v instanceof Number || v instanceof Float ? v : 0; }

    // Exertion of a day summary, 0-100; null when no heart rate was read or
    // the watch gave no resting or maximum heart rate to weigh it by.
    function exertion(dd) {
        if (dd == null || num(dd["c"]) <= 0 || dd["nw"] == 1) { return null; }
        return effortScore(num(dd["t"]), num(dd["lf"]));
    }

    function effortScore(weighted, lifting) {
        var v = 100.0 * Math.ln(1.0 + weighted) / Math.ln(1.0 + TMAX) + lifting;
        return v > 100.0 ? 100.0 : v;
    }

    function closedExertion(dd) {
        return coverage(dd) < MIN_COVERAGE ? null : exertion(dd);
    }

    // Seconds of a closed day a heart-rate reading covered, as a share.
    function coverage(dd) { return dd == null ? 0.0 : num(dd["c"]) / 86400.0; }

    // 0 rest, 1 light, 2 shorter workout, 3 long or hard workout.
    function kind(dd) {
        var aw = num(dd["aw"]);
        var everyday = num(dd["t"]) - aw;
        if (aw >= 30 || num(dd["sd"]) >= 20) { return num(dd["am"]) >= 60 || num(dd["hm"]) >= 35 ? 3 : 2; }
        return aw >= 8 || everyday >= LIGHT_EVERYDAY ? 1 : 0;
    }

    // Whether a closed day moves the ladder: a full day, or a workout day
    // read 40% or more whose recorded workout is most of the total.
    function teaches(dd) {
        if (exertion(dd) == null) { return false; }
        var cov = coverage(dd);
        if (cov >= FULL_DAY) { return true; }
        return kind(dd) >= 2 && cov >= WORKOUT_DAY && num(dd["aw"]) * 2 >= num(dd["t"]);
    }

    // The four rungs [rest, light, shorter workout, long/hard] from the last
    // 28 days, else the last 60 (at least 3 days of a kind, 2 for long/hard);
    // a rung with none borrows from the starting ladder. Returns
    // [rungs, learning, days taught from].
    function ladder(today, load) {
        var by = new [4];
        var by28 = new [4];
        for (var k = 0; k < 4; k++) {
            by[k] = [];
            by28[k] = [];
        }
        var all = 0;
        var estimates = [];
        // Days since a day that carries `sk`; a sick day and the two after it teach nothing.
        var since = SICK_DAYS;
        for (var d = today - HISTORY - SICK_DAYS + 1; d < today; d++) {
            var dd = load.invoke(d);
            since = dd != null && dd["sk"] == 1 ? 0 : since + 1;
            if (dd == null || d < today - HISTORY || since < SICK_DAYS) { continue; }
            if (teaches(dd)) {
                all++;
                var k = kind(dd);
                var e = exertion(dd);
                by[k].add(e);
                if (d >= today - 28) { by28[k].add(e); }
            } else if (dd["est"] != null && closedExertion(dd) == null) {
                estimates.add([d, dd["est"]]);
            }
        }
        var learning = all < AIM_DAYS && estimates.size() > 0;
        if (learning) {
            for (var i = 0; i < estimates.size(); i++) {
                var t = estimates[i][1];
                var k = t >= LIGHT_EVERYDAY ? 1 : 0;
                var e = effortScore(t, 0);
                by[k].add(e);
                if (estimates[i][0] >= today - 28) { by28[k].add(e); }
                all++;
            }
        }
        var rung = new [4];
        var workouts = by[2].size() + by[3].size();
        for (var k = 0; k < 4; k++) {
            var need = k == 3 ? 2 : 3;
            if (by28[k].size() >= need) { rung[k] = Stats.median(by28[k]); }
            else if (by[k].size() >= need) { rung[k] = Stats.median(by[k]); }
        }
        // Workouts of either length stand in for a missing workout rung.
        if (rung[2] == null || rung[3] == null) {
            var pool = by[2].slice(0, null);
            pool.addAll(by[3]);
            if (pool.size() >= 3) {
                var m = Stats.median(pool);
                if (rung[2] == null) { rung[2] = m; learning = true; }
                if (rung[3] == null) { rung[3] = m; learning = true; }
            }
        }
        for (var k = 0; k < 4; k++) { if (rung[k] == null) { learning = true; } }
        return [borrow(rung), learning, all];
    }

    // Fills a missing rung from the starting ladder scaled by the nearest
    // known rungs' ratios (interpolated between two, the nearest alone
    // beside one); with none known, the starting ladder itself.
    function borrow(rung) {
        var out = new [4];
        for (var k = 0; k < 4; k++) {
            if (rung[k] != null) { out[k] = rung[k]; continue; }
            var below = -1;
            var above = -1;
            for (var j = k - 1; j >= 0 && below < 0; j--) { if (rung[j] != null) { below = j; } }
            for (var j = k + 1; j < 4 && above < 0; j++) { if (rung[j] != null) { above = j; } }
            var ratio = 1.0;
            if (below >= 0 && above >= 0) {
                var a = rung[below] / (20 + 15 * below).toFloat();
                var b = rung[above] / (20 + 15 * above).toFloat();
                ratio = a + (b - a) * (k - below) / (above - below);
            } else if (below >= 0) {
                ratio = rung[below] / (20 + 15 * below).toFloat();
            } else if (above >= 0) {
                ratio = rung[above] / (20 + 15 * above).toFloat();
            }
            out[k] = Stats.clamp((20 + 15 * k) * ratio, 0.0, 100.0);
        }
        return out;
    }

    // Today's aim, [low, high, provisional, sick], or null before AIM_DAYS
    // closed days could teach it: a personal aim isn't invented from no
    // history. The default intent is Build, the ladder's
    // position 2, scaled by Recovery. While `sick` it is the usual band
    // around the rest rung instead, whatever Recovery is.
    function aim(today, recovery, load, sick) {
        var l = ladder(today, load);
        if (l[2] < AIM_DAYS) { return null; }
        if (sick) { return edges(l[0][0] - SICK_BELOW, SICK_HALF_BAND, l[1], true); }
        // The position on the ladder scales with Recovery: 1.0 at 67 or more, 0.6 at 34, 0.25 at 0, straight
        // lines between; without Recovery 1.0.
        var p = 2.0 * (recovery == null || recovery >= 67 ? 1.0 : recovery >= 34 ? 0.6 + (recovery - 34) / 33.0 * 0.4 : 0.25 + recovery / 34.0 * 0.35);
        var i = p.toNumber();
        if (i > 2) { i = 2; }
        var centre = l[0][i] + (l[0][i + 1] - l[0][i]) * (p - i);
        return edges(centre, HALF_BAND, l[1], false);
    }

    // [low, high, provisional, sick] for a band around `centre`, kept within 0-100.
    function edges(centre, half, provisional, sick) {
        var lo = Math.round(centre - half).toNumber();
        var hi = Math.round(centre + half).toNumber();
        return [Stats.clamp(lo, 0, 100), Stats.clamp(hi, 0, 100), provisional, sick];
    }

    // ------------------------------------------------------------ Recovery

    const W_HRV = 0.55;
    const W_RHR = 0.15;
    const W_SLEEP = 0.20;
    // How many nights a personal baseline needs.
    const CALIBRATING = 14;
    // How far out each reading must be for Last night to suggest I'm sick.
    const UNWELL_SPREADS = 1.5;
    // The nights' summaries Recovery reads are the last HISTORY before today.

    // The weighted score R of one night against baseline medians and
    // spreads: [hrv median, spread, rhr median, spread] and the usual
    // sleep ratio is each night's own. Missing readings drop out and the
    // weights renormalise; null when HRV or sleep is missing.
    function raw(hrv, rhr, slept, need, base) {
        if (hrv == null || hrv <= 0 || slept == null || need == null || need <= 0) { return null; }
        var sum = W_HRV * Stats.clamp((Math.ln(hrv) - base[0]) / base[1], -3.0, 3.0);
        var w = W_HRV + W_SLEEP;
        var ratio = Stats.clamp(slept.toFloat() / need, 0.5, 1.1);
        sum += W_SLEEP * Stats.clamp((ratio - 1.0) / 0.1, -3.0, 3.0);
        if (rhr != null) {
            sum -= W_RHR * Stats.clamp((rhr - base[2]) / base[3], -3.0, 3.0);
            w += W_RHR;
        }
        return sum / w;
    }

    // Keep just HRV, resting HR, sleep and need per night, oldest first.
    // Holding all 60 Storage dictionaries doesn't fit in the service heap.
    function nights(d, load) {
        var out = new [HISTORY * 4];
        for (var i = 0; i < HISTORY; i++) {
            var n = load.invoke(d - HISTORY + i);
            if (n == null) { continue; }
            var k = i * 4;
            out[k] = n["hv"];
            out[k + 1] = n["rh"];
            out[k + 2] = n["sl"];
            out[k + 3] = n["nd"];
        }
        return out;
    }

    // The baseline of `nights` (hv, rh), the one Recovery and the sick
    // suggestion share: {:n nights with an HRV, :hrv and :rhr whether there
    // are CALIBRATING of each, :base [ln HRV median, its spread, resting
    // heart rate median, its spread]}. A part with too few nights is left at
    // its neutral value and its flag says so.
    function baseline(nights) {
        var lnH = [];
        var rh = [];
        for (var i = 0; i < nights.size(); i += 4) {
            var hrv = nights[i];
            var rhr = nights[i + 1];
            if (hrv instanceof Number && hrv > 0) { lnH.add(Math.ln(hrv)); }
            if (rhr instanceof Number) { rh.add(rhr); }
        }
        var base = [0.0, 1.0, 0.0, 1.0];
        var hrv = lnH.size() >= CALIBRATING;
        var rhr = rh.size() >= CALIBRATING;
        if (hrv) {
            base[0] = Stats.median(lnH);
            base[1] = Stats.spread(lnH, base[0], 0.03);
        }
        if (rhr) {
            base[2] = Stats.median(rh);
            base[3] = Stats.spread(rh, base[2], 1.0);
        }
        return {:n => lnH.size(), :hrv => hrv, :rhr => rhr, :base => base};
    }

    // Recovery 0-100 for last night's readings, or null with the reason as
    // the second element: ["calibrating", n], ["missing"].
    // `nights` holds four values per prior night, as returned by nights().
    function recovery(hrv, rhr, slept, need, nights) {
        if (hrv == null || slept == null || need == null) { return [null, "missing"]; }
        var b = baseline(nights);
        if (!b[:hrv]) { return [null, "calibrating", b[:n]]; }
        var base = b[:base];
        // The night's own resting heart rate only counts against a baseline.
        if (!b[:rhr]) { rhr = null; }
        var rs = [];
        for (var i = 0; i < nights.size(); i += 4) {
            var r = raw(nights[i], b[:rhr] ? nights[i + 1] : null, nights[i + 2], nights[i + 3], base);
            if (r != null) { rs.add(r); }
        }
        if (rs.size() < CALIBRATING) { return [null, "calibrating", rs.size()]; }
        var r = raw(hrv, rhr, slept, need, base);
        // c puts a typical morning at 65.
        var c = Math.ln(65.0 / 35.0) - Stats.median(rs);
        var score = Math.round(100.0 * (1.0 / (1.0 + Math.pow(2.718281828459045, -(r + c))))).toNumber();
        return [score, "ok", r, (Math.ln(hrv) - base[0]) / base[1]];
    }

    // The running sleep debt in minutes: 0.6 of yesterday's plus half of
    // last night's shortfall against the baseline need (a surplus repays),
    // between 0 and two hours. Null when either is missing.
    function sleepDebt(previous, need, slept) {
        if (need == null || slept == null) { return null; }
        var d = 0.6 * (previous == null ? 0 : previous) + 0.5 * (need - slept);
        return Stats.clamp(d, 0.0, 120.0);
    }

    // Recovery's words and band: 67-100 green, 34-66 amber, 0-33 red.
    function band(r) { return r >= 67 ? 2 : r >= 34 ? 1 : 0; }
}

// Foreground only.
module Score {
    // Whether last night's resting heart rate and HRV are both well out from
    // the usual: UNWELL_SPREADS or more on their worse side of the median
    // (resting heart rate up, HRV down), by Recovery's own baseline. False
    // while either part of the baseline is still short of nights.
    function unwell(hrv, rhr, nights) {
        if (hrv == null || hrv <= 0 || rhr == null) { return false; }
        var b = baseline(nights);
        if (!b[:hrv] || !b[:rhr]) { return false; }
        var base = b[:base];
        return (rhr - base[2]) / base[3] >= UNWELL_SPREADS && (Math.ln(hrv) - base[0]) / base[1] <= -UNWELL_SPREADS;
    }
}
