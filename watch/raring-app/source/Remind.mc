import Toybox.Lang;
import Toybox.Notifications;
import Toybox.System;

// Only the temporal service submits a cue.
// What only the reminder runs in the service is paged, to keep it out of the heap the morning replies need.
(:background)
module Remind {
    (:debug) var notifier = null;
    (:debug) var probe = null;
    const MARKER = "bedtime";
    // [lead minutes, Garmin cue minute or -1]
    const SETTINGS = "bedtimeReminder";

    // With no saved choice the reminder is on at 60 minutes. Earlier builds saved a lead under "sleepCue" and
    // released ones only an on/off switch under "br"; either choice is kept.
    (:extendedCode)
    function settings() {
        var state = Store.get(SETTINGS);
        if (state == null) { state = Store.get("sleepCue"); }
        return state != null ? state : [Store.get("br") == 0 ? 0 : 60, -1];
    }

    (:extendedCode)
    function overlaps(sec, fixed, drift) {
        if (fixed < 0) { return false; }
        var delta = (sec - fixed * 60 + Clock.DAY) % Clock.DAY;
        return delta <= 1800 || delta + drift >= Clock.DAY - 1800;
    }

    (:extendedCode)
    function check(now) {
        var result = tryCue(now);
        if (result.equals("sent") || result.equals("threw") || Log.changed("remind", result)) {
            Log.line("REMIND " + result);
        }
    }

    (:extendedCode)
    function tryCue(now) {
        var prefs = settings();
        var lead = prefs[0];
        if (lead != 30 && lead != 60 && lead != 90) { return "off"; }
        if (!(Remind has :notifier && notifier != null) &&
            (!(Toybox has :Notifications) || !(Notifications has :showNotification))) { return "unavailable"; }
        var tz = Clock.offset(now);
        var evening = Bed.evening(now, tz);
        var seen = Store.get("bm");
        if (seen == evening || (seen instanceof Array && (seen[0] == evening || (now - seen[1]).abs() < 18 * 3600))) {
            return "already attempted";
        }
        var cue = Snap.sick() ? null : Bed.cue(now, evening, tz);
        if (cue == null) { return "no timely bedtime"; }
        var bed = cue[0];
        var due = bed - lead * 60;
        if (now < due || now > due + 300) { return "outside window"; }
        var device = System.getDeviceSettings();
        if (Clock.offset(due) != tz || overlaps(Clock.secondOf(due, tz), prefs[1], now - due) ||
            (device has :doNotDisturb && device.doNotDisturb)) {
            return "quiet";
        }
        var inWindow = cue[1] != null;
        var title = words(bed, cue[2], inWindow, tz, device.is24Hour);
        var body = (inWindow ? "Garmin window." : "Make room tonight.") + "\nScheduled wake.";
        var options = {:body => body, :data => [MARKER, evening, bed, cue[2]]};
        try {
            // A restart between submission and storage must not give a second buzz.
            Store.put("bm", [evening, now]);
            if (Remind has :notifier && notifier != null) { notifier.showNotification(title, "Raring", options); }
            else { Notifications.showNotification(title, "Raring", options); }
        } catch (e instanceof Lang.Exception) {
            return "threw";
        }
        if (Remind has :probe && probe != null) { probe.invoke(now, bed, title, options, System.getSystemStats().usedMemory); }
        return "sent";
    }

    (:extendedCode)
    function words(bed, wake, range, tz, h24) {
        return "Bed by " + Snap.wallTime(Clock.secondOf(bed, tz), h24) +
            (range ? "\nIn your window\nWake at " : "\nEarlier bedtime\nWake at ") +
            Snap.wallTime(Clock.secondOf(wake, tz), h24);
    }
}

module Remind {
    function enabled() { return settings()[0] != 0; }
}
