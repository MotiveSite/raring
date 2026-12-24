import Toybox.Lang;
import Toybox.Notifications;
import Toybox.System;
import Toybox.Time;

// Only the temporal service submits a cue. Old default-on settings are not opt-in.
(:background)
module Remind {
    var clock = null;
    var notifier = null;
    var probe = null;
    const MARKER = "bedtime";
    const SETTINGS = "sleepCue";

    function settings() {
        var state = Store.get(SETTINGS);
        return state instanceof Array && state.size() == 2 ? state : [0, -1];
    }

    function enabled() { return settings()[0] != 0; }

    function overlaps(at, fixed) {
        if (fixed < 0) { return false; }
        var sec = Clock.secondOf(at, Clock.offset(at));
        var delta = (sec - fixed * 60).abs();
        return delta <= 1800 || delta >= Clock.DAY - 1800;
    }

    function skipped(reason) {
        if (Log.changed("remind", reason)) { Log.line("REMIND " + reason); }
    }

    function check() {
        var prefs = settings();
        var lead = prefs[0];
        if (lead != 30 && lead != 60 && lead != 90) { skipped("off"); return; }
        var sender = notifier;
        if (sender == null) {
            if (!(Toybox has :Notifications) || !(Notifications has :showNotification)) { skipped("unavailable"); return; }
            sender = Notifications;
        }
        var now = clock == null ? Time.now().value() : clock;
        var snap = Snap.sleep();
        if (!Snap.liveBed(snap, now, Clock.offset(now)) || snap["bc"] == null || !"schedule".equals(snap["bf"]) || Snap.sick()) {
            skipped("no timely bedtime"); return;
        }
        var evening = snap["bv"];
        var seen = Store.get("bm");
        if (seen == evening || (seen instanceof Array && (seen[0] == evening || (now - seen[1]).abs() < 18 * 3600))) {
            skipped("already attempted"); return;
        }
        var bed = snap["bt"];
        var due = bed - lead * 60;
        if (now < due || now > due + 300) { skipped("outside window"); return; }
        if (snap["sc"] != Store.get("sc")) { skipped("plan changed"); return; }
        var schedule = Source.schedule();
        if (schedule == null || schedule[0] != snap["sr"] || schedule[1] != snap["bw"]) { skipped("schedule changed"); return; }
        var device = System.getDeviceSettings();
        if (overlaps(due, prefs[1]) || overlaps(now, prefs[1]) || (device has :doNotDisturb && device.doNotDisturb)) {
            skipped("quiet"); return;
        }
        if (snap["h24"] != device.is24Hour || snap["title"] == null) { return; }
        var options = {:body => snap["body"], :data => [MARKER, evening, bed, snap["bw"]]};
        try {
            // A restart between submission and storage must not give a second buzz.
            Store.put("bm", [evening, now]);
            sender.showNotification(snap["title"], "Raring", options);
        } catch (e instanceof Lang.Exception) {
            Log.line("REMIND threw");
            return;
        }
        if (probe != null) { probe.invoke(now, bed, snap["title"], options, System.getSystemStats().usedMemory); }
        Log.line("REMIND sent");
    }
}

module Remind {
    function words(snap, h24) {
        var cue = snap["bc"];
        var reason = "room".equals(cue) ? "More time to rest" : "window".equals(cue) ? "In your window" : "Earlier bedtime";
        var title = "Bed by " + Snap.clockTime(snap["bt"], h24) + "\n" + reason;
        if (snap["bw"] != null) { title += "\nWake at " + Snap.clockTime(snap["bw"], h24); }
        var body = "room".equals(cue) && snap["bd"] != null ? "Est. debt " + Snap.dur(snap["bd"]) + "." :
            "window".equals(cue) ? "Garmin window." : "Make room tonight.";
        return [title, body + "\nScheduled wake."];
    }

    function copy(s) {
        var h24 = System.getDeviceSettings().is24Hour;
        var text = words(s, h24);
        s["h24"] = h24;
        s["title"] = text[0];
        s["body"] = text[1];
    }
}
