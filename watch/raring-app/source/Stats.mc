import Toybox.Lang;
import Toybox.Math;

// The baseline machinery every personal comparison shares (numbers, "Baselines"):
// a median and a scaled median absolute deviation over the last values, so
// one odd night doesn't drag it.
(:background)
module Stats {
    // The sorted copy's middle; null for no values.
    function median(values) {
        var n = values.size();
        if (n == 0) { return null; }
        var s = values.slice(0, null);
        s.sort(null);
        return n % 2 == 1 ? s[n / 2].toFloat() : (s[n / 2 - 1] + s[n / 2]) / 2.0;
    }

    // MAD * 1.4826, never below `floor`.
    function spread(values, mid, floor) {
        var dev = [];
        for (var i = 0; i < values.size(); i++) { dev.add((values[i] - mid).abs()); }
        var mad = median(dev);
        var s = mad == null ? 0.0 : mad * 1.4826;
        return s < floor ? floor : s;
    }

    function clamp(x, lo, hi) { return x < lo ? lo : x > hi ? hi : x; }
}
