import Toybox.Lang;
import Toybox.Notifications;
import Toybox.System;
import Toybox.Time;

// Only the temporal service sends. br is the switch (absent means on), and
// bm is the evening of the last successful send, not its calendar day.
(:background)
module Remind {
    var clock = null;
    var notifier = null;
    // Check builds can observe a successful call: (call time, bedtime, title, options, used memory).
    var probe = null;

    function enabled() { return Store.get("br") != 0; }

    const MARKER = "bedtime";

    (:multilineBedtimeReminder)
    function compactDuration(minutes) {
        var m = Snap.wholeMinutes(minutes);
        if (m < 60) { return m + "m"; }
        return (m / 60) + "h" + (m % 60 == 0 ? "" : " " + (m % 60) + "m");
    }

    function words(snap) {
        var wake = Snap.hm(snap["bw"]);
        var usual = snap["bf"].equals("usual");
        var body = "Need " + Snap.dur(snap["bn"]) + " tonight";
        if (snap["bd"] != null) { body += "\nSleep debt " + Snap.dur(snap["bd"]); }
        body += (usual ? "\nUsual wake " : "\nWake ") + wake;
        var title = Remind has :multilineTitle ? Remind.multilineTitle(snap, wake, usual) : Lang.format("Bed $1$ · Up $2$", [Snap.hm(snap["bt"]), wake]);
        return [title, body];
    }

    (:multilineBedtimeReminder)
    function multilineTitle(snap, wake, usual) {
        var title = "Bed by " + Snap.hm(snap["bt"]) + (usual ? "\nUsual wake " : "\nScheduled wake ") + wake +
            "\nNeed " + compactDuration(snap["bn"]);
        if (snap["bd"] != null) { title += "\nSleep debt " + compactDuration(snap["bd"]); }
        return title;
    }

    function skipped(reason) {
        // Don't fill the bounded log with the same reason every five minutes.
        if (Log.changed("remind", reason)) { Log.line("REMIND " + reason); }
    }

    function check() {
        if (!enabled()) { skipped("off"); return; }
        var sender = notifier;
        if (sender == null) {
            if (!(Toybox has :Notifications) || !(Notifications has :showNotification)) { skipped("unavailable"); return; }
            sender = Notifications;
        }
        var snap = Snap.saved();
        if (snap == null || snap["bt"] == null) { skipped("no bedtime"); return; }
        var evening = snap["bv"];
        if (Store.get("bm") == evening) { skipped("already sent"); return; }
        var bed = snap["bt"];
        var text = words(snap);
        var options = {:body => text[1], :data => [MARKER, evening]};
        // Collection and formatting may have crossed the end of the window.
        var now = clock == null ? Time.now().value() : clock;
        if (now < bed - 3600 || now > bed - 3300) { skipped("outside window"); return; }
        try {
            sender.showNotification(text[0], "Raring", options);
        } catch (e instanceof Lang.Exception) {
            Log.line("REMIND threw");
            return;
        }
        Store.put("bm", evening);
        if (probe != null) { probe.invoke(now, bed, text[0], options, System.getSystemStats().usedMemory); }
        Log.line("REMIND sent");
    }
}
