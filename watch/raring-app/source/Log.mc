import Toybox.Lang;
import Toybox.System;
import Toybox.Time;

// The app's own log: what it read, where from, how well covered it was, and
// what it computed (numbers, "Wear coverage"; RAR-93). System.println is a
// sideloaded app's only file output: the watch appends it to
// GARMIN/APPS/LOGS/<prg name>.TXT, and only when that file already exists.
// A line holds readings and scores, never a name, account or token.
//
// The file can only grow, so the app bounds what it prints: DAY_MAX bytes a
// day and TOTAL_MAX since the build was installed (a new build, which is a
// new drag onto the watch, starts the count again). Past either, the one line
// LOG full says so and nothing more is printed that day (or build).
(:background :glance)
module Log {
    const DAY_MAX = 12000;
    const TOTAL_MAX = 262144;
    const LINE_MAX = 220;
    // Tests and demo screenshots print nothing and count nothing.
    var off = false;
    // A test collects the lines here instead of printing them.
    (:debug)
    var capture = null;
    function line(text) {
        if (off) { return; }
        if (text.length() > LINE_MAX) { text = text.substring(0, LINE_MAX); }
        // [build, UTC day, bytes today, bytes in total, full line written]. Read
        // from storage on every line: the app and its background service are two
        // processes, and each must count what the other printed.
        var day = Time.now().value() / 86400;
        var b = Store.get("lg");
        if (!(b instanceof Array) || b.size() != 5 || !BUILD_ID.equals(b[0])) { b = [BUILD_ID, day, 0, 0, 0]; }
        if (b[1] != day) { b[1] = day; b[2] = 0; if (b[3] < TOTAL_MAX) { b[4] = 0; } }
        var n = text.length() + 1;
        if (b[4] == 1) { return; }
        if (b[2] + n > DAY_MAX || b[3] + n > TOTAL_MAX) {
            b[4] = 1;
            var full = "LOG full " + b[2] + " today, " + b[3] + " in all; no more until " + (b[3] + n > TOTAL_MAX ? "a new build" : "tomorrow");
            Store.put("lg", b);
            if (Log has :capture && capture != null) { capture.add(full); } else { System.println(full); }
            return;
        }
        b[2] += n;
        b[3] += n;
        Store.put("lg", b);
        if (Log has :capture && capture != null) { capture.add(text); } else { System.println(text); }
    }

    // True the first time `sig` is seen for `key` (and again after it
    // changes): a reading logged only when it changes, or once an hour, keeps
    // the file useful for the whole day instead of full by mid-morning.
    function changed(key, sig) {
        var seen = Store.get("ls");
        if (!(seen instanceof Dictionary)) { seen = {}; }
        if (sig.equals(seen[key])) { return false; }
        seen[key] = sig;
        Store.put("ls", seen);
        return true;
    }

    // A line for one reading: what it is, what it came to, and how good it is.
    // q is "meas", "est" or "na" (measured, estimated, unavailable).
    function obs(name, value, q, source, at, coverage) {
        line("OBS " + name + " v=" + (value == null ? "-" : value) + " q=" + q + " src=" + source +
            " at=" + (at == null ? "-" : at) + " cov=" + (coverage == null ? "-" : coverage));
    }
}
