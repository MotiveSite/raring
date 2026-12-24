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

    function overlaps(sec, fixed, drift) {
        if (fixed < 0) { return false; }
        var delta = (sec - fixed * 60 + Clock.DAY) % Clock.DAY;
        return delta <= 1800 || delta + drift >= Clock.DAY - 1800;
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
        var tz = Clock.offset(now);
        var evening = Bed.evening(now, tz);
        var seen = Store.get("bm");
        if (seen == evening || (seen instanceof Array && (seen[0] == evening || (now - seen[1]).abs() < 18 * 3600))) {
            skipped("already attempted"); return;
        }
        var cue = Snap.sick() ? null : Bed.cue(now, evening, tz);
        if (cue == null) { skipped("no timely bedtime"); return; }
        var bed = cue[0];
        var due = bed - lead * 60;
        if (now < due || now > due + 300) { skipped("outside window"); return; }
        var device = System.getDeviceSettings();
        if (Clock.offset(due) != tz || overlaps(Clock.secondOf(due, tz), prefs[1], now - due) ||
            (device has :doNotDisturb && device.doNotDisturb)) {
            skipped("quiet"); return;
        }
        var inWindow = cue[1] != null;
        var title = words(bed, cue[2], inWindow, tz, device.is24Hour);
        var body = (inWindow ? "Garmin window." : "Make room tonight.") + "\nScheduled wake.";
        var options = {:body => body, :data => [MARKER, evening, bed, cue[2]]};
        try {
            // A restart between submission and storage must not give a second buzz.
            Store.put("bm", [evening, now]);
            sender.showNotification(title, "Raring", options);
        } catch (e instanceof Lang.Exception) {
            Log.line("REMIND threw");
            return;
        }
        if (probe != null) { probe.invoke(now, bed, title, options, System.getSystemStats().usedMemory); }
        Log.line("REMIND sent");
    }

    function words(bed, wake, range, tz, h24) {
        return "Bed by " + Snap.wallTime(Clock.secondOf(bed, tz), h24) +
            (range ? "\nIn your window\nWake at " : "\nEarlier bedtime\nWake at ") +
            Snap.wallTime(Clock.secondOf(wake, tz), h24);
    }
}

module Remind {
    function enabled() { return settings()[0] != 0; }
}
