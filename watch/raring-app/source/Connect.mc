import Toybox.Communications;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;

// One gate for the foreground app and its background service. A job holds gh
// until it ends; gr tracks the latest request, and gb the latest 429. A
// successful night read records gz [local day, seconds into the day].
(:background)
module Connect {
    // Nothing is asked before 04:00. From then a request is made when the
    // person opens the app (at most once a minute), and at every temporal
    // event (five minutes) for WINDOW seconds once they have walked MOVED
    // steps between two events, MOVES windows a morning. Otherwise every half
    // hour, from 06:00 even without steps, until noon. The morning is done
    // when last night's HRV is in.
    const MORNING = 4 * 3600;
    const OPENED = 60;
    const MOVING = 240;
    const MOVED = 20;
    const MOVES = 3;
    const WINDOW = 45 * 60;
    const RETRY = 1800;
    const FIRST_WAKE = 6 * 3600;
    const LATEST = 12 * 3600;
    // The gate: no job within GAP seconds of any request, a held gate is
    // taken as gone HOLD seconds after the later of its start and the last
    // request (a job that died), and no job for BACKOFF seconds after a 429.
    const GAP = 60;
    const HOLD = 120;
    const BACKOFF = 1800;
    // A test sets this to an object with invoke(url, params, options, callback).
    var transport = null;
    // A test sets this to move the clock requests are stamped with; null is the watch's own.
    var clock = null;

    function stamp() { return clock != null ? clock : Time.now().value(); }

    // Whether Garmin said 429 less than BACKOFF seconds before `now`.
    function backedOff(now) {
        var b = Store.get("gb");
        return b instanceof Number && now >= b && now - b < BACKOFF;
    }

    // Lets a job make its first request, and holds the gate for it until it
    // ends (free); false while another job holds it, within GAP seconds of
    // any request, or while Garmin asks to wait. Call it once per job, before
    // the job's first request and before it stores anything.
    function admit(now) {
        if (backedOff(now)) { return false; }
        var r = Store.get("gr");
        var last = r instanceof Number ? r : null;
        if (last != null && now >= last && now - last < GAP) { return false; }
        var h = Store.get("gh");
        if (h instanceof Number) {
            var since = last != null && last > h ? last : h;
            if (now >= since && now - since <= HOLD) { return false; }
        }
        Store.put("gh", now);
        return true;
    }

    // Whether Garmin has asked to wait, as of this moment: every continuation of a
    // chain of requests checks it, whatever the last reply said.
    function waiting() { return backedOff(stamp()); }

    function free() { Store.drop("gh"); }

    // A night read ended with a 200: the line Sync now shows, and any failure it kept is stale.
    function heard() {
        var t = stamp();
        var tz = Clock.offset(t);
        Store.put("gz", [Clock.day(t, tz), Clock.secondOf(t, tz)]);
        Store.drop("gw");
    }

    function hasNight(dd) {
        return dd != null && (dd["rh"] != null || dd["hv"] != null || dd["sl"] != null || dd["ss"] != null);
    }

    // Whether a day has its night's HRV: only then is the morning done.
    function hasHrv(dd) { return dd != null && dd["hv"] != null; }

    // True when the last request began this morning, from 04:00; one from
    // before then counts as none.
    function askedToday(now) {
        var last = Store.get("ga");
        return last instanceof Number && last <= now && last >= now - Clock.secondOf(now, Clock.offset(now)) + MORNING;
    }

    // How many windows of requests were opened this morning because the person walked.
    function moves(now) {
        var n = Store.get("gm");
        return askedToday(now) && n instanceof Number ? n : 0;
    }

    function request(url, params, options, call) {
        Store.put("gr", stamp());
        call.t0 = System.getTimer();
        var m = new Lang.Method(call, :onReply);
        try {
            if (transport != null) { transport.invoke(url, params, options, m); }
            else { Communications.makeWebRequest(url, params, options, m); }
        } catch (e instanceof Lang.Exception) {
            call.onReply(Communications.UNKNOWN_ERROR, null);
        }
    }

    // A positive reading as a whole number, else null: Garmin sends nothing,
    // zero or a placeholder for a night it has no reading for.
    function whole(v) {
        if (v instanceof Dictionary) { v = v["value"]; }
        if (!(v instanceof Number || v instanceof Float || v instanceof Long || v instanceof Double) || v <= 0) { return null; }
        return (v + 0.5).toNumber();
    }

    // Garmin's need in minutes: what a night's need can be, else unavailable.
    const NEED_LEAST = 60;
    const NEED_MOST = 1440;
    const AWAKE_MOST = 720;
    // A wake time is taken within this many seconds of its date.
    const WAKE_SPAN = 36 * 3600;
    function inRange(v, least, most) { return v != null && v >= least && v <= most ? v : null; }

    function number(v) {
        return v instanceof Number || v instanceof Long || v instanceof Float || v instanceof Double ? v : null;
    }

    function summaryNeed(v) {
        var n = inRange(number(v), NEED_LEAST, NEED_MOST);
        return n == null ? null : (n + 0.5).toNumber();
    }

    // When sleep ended, as local seconds into the day `d`, or null: the reply gives
    // local milliseconds since 1970, which the parser makes a Long or a Double.
    function wakeSeconds(ms, d) {
        if (number(ms) == null || ms <= 0) { return null; }
        var rel = ms.toDouble() / 1000.0 - d.toDouble() * Clock.DAY;
        return rel >= -WAKE_SPAN && rel <= WAKE_SPAN ? rel.toNumber() : null;
    }

    // The counter the bedtime's signature holds, moved when stored summaries changed.
    function bump() {
        var c = Store.get("sc");
        Store.put("sc", (c instanceof Number ? c : 0) + 1);
    }

    function minutes(seconds) {
        var s = whole(seconds);
        return s == null ? null : (s + 30) / 60;
    }
}
