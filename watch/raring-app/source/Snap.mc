import Toybox.Complications;
import Toybox.Lang;
import Toybox.Time;

// The app's summary of today (RAR-93): what the glance shows and what the
// Raring face reads. It is rebuilt after every collector pass and whenever the
// app opens, from the day summaries alone, so it never depends on a phone.
//
// The face finds the app's protected complications by label and reads each as
// "1|<time>|" and its fields joined by "|", "—" for a value the app does not
// have, so a missing number is never a zero. Id 0 keeps Recovery, its band and
// "W" while a connected app waits for the required night inputs; id 1 keeps Exertion,
// the aim's edges and its provisional flag. The X: and
// R: extensions in unused v1 fields let either carry the whole summary.
// Id 2 is the sleep placeholder.
(:background :glance)
module Snap {
    const VERSION = "1";
    const NONE = "—";

    // Rebuilds and publishes the summary. `now` is a UTC second. A morning
    // network callback in the service leaves bedtime to the collector.
    function refresh(now, skipBed) {
        var tz = Clock.offset(now);
        var d = Clock.day(now, tz);
        var dd = Store.day(d);
        var e = Score.exertion(dd);
        var rec = dd == null ? null : dd["rc"];
        // The face reads a whole number or nothing; any other Recovery is published as missing.
        if (!(rec instanceof Number)) { rec = null; }
        var ill = sick();
        var tg = aim(d, dd, e, rec, ill);
        // Minutes of Zone 2 left this week, or null when the goal is off or its
        // week could still grow from activities the watch could not read.
        var set = Goals.settings();
        var left = null;
        if (set[Goals.ZONE2][0] == 1) {
            left = set[Goals.ZONE2][1] - Goals.progress(Goals.ZONE2, Clock.weekStart(d))[0];
            if (left < 0) { left = 0; }
        }
        var owed = Goals.owed(d) != null;
        var s = {"t" => now, "d" => d,
            "e" => e == null ? null : e.toNumber(),
            "lo" => tg == null ? null : tg[0], "hi" => tg == null ? null : tg[1], "pv" => tg == null ? null : tg[2],
            "r" => rec, "z" => left, "rv" => owed, "sk" => ill,
            "w" => PersonalReads.record() != null && !PersonalReads.stopped() && !Connect.hasRecoveryInputs(dd)};
        bedtime(s, now, tz, skipBed);
        Store.put("sn", s);
        publish(s);
        return s;
    }

    function bedtime(s, now, tz, skipBed) {
        var old = Store.get("sn");
        var input = skipBed ? null : Bed.inputs(now, tz);
        if (skipBed || (old != null && sameBedInputs(old["bk"], input))) {
            if (old != null) {
                var keys = ["bt", "bn", "bd", "bw", "bf", "bv", "bk"];
                for (var i = 0; i < keys.size(); i++) {
                    var key = keys[i];
                    if (old.hasKey(key)) { s[key] = old[key]; }
                }
            }
            return;
        }

        var bed = Bed.fromInputs(input, new Lang.Method(Clock, :offset));
        s["bk"] = input;
        s["bv"] = input["evening"];
        if (bed == null) { return; }
        s["bt"] = bed[:bed];
        s["bn"] = bed[:need];
        s["bd"] = wholeMinutes(bed[:debt]);
        s["bw"] = bed[:wake];
        // Storage cannot persist symbols.
        s["bf"] = bed[:wakeFrom] == :usual ? "usual" : "schedule";
    }

    function sameBedInputs(old, input) {
        if (!(old instanceof Dictionary)) { return false; }
        var keys = input.keys();
        for (var i = 0; i < keys.size(); i++) {
            var k = keys[i];
            if (old[k] != input[k]) { return false; }
        }
        return true;
    }

    function wholeMinutes(min) { return min == null ? null : (min + 0.5).toNumber(); }

    // "45 min", "1 h 05".
    function dur(min) {
        var m = wholeMinutes(min);
        return m < 60 ? m.toString() + " min" : (m / 60).toString() + " h " + (m % 60).format("%02d");
    }

    // "6:45", "22:10" from UTC seconds.
    function hm(t) {
        var s = Clock.secondOf(t, Clock.offset(t));
        return (s / 3600).toString() + ":" + (s % 3600 / 60).format("%02d");
    }

    // Whether I'm sick is on.
    function sick() { return Store.get("sk") == 1; }

    // The day's aim: kept once the day's Exertion reaches its low edge, so
    // choosing rest never lowers the aim under effort already spent. A kept
    // aim made under the other state of I'm sick is replaced at once; one
    // stored before the switch existed has no fourth element and is not sick.
    function aim(d, dd, e, rec, sick) {
        var kept = dd == null ? null : dd["tg"];
        var keptSick = kept instanceof Array && kept.size() > 3 && kept[3] == true;
        if (kept instanceof Array && e != null && e >= kept[0] && keptSick == sick) { return kept; }
        var a = Score.aim(d, rec, new Lang.Method(Store, :day), sick);
        if (a != null && dd != null && (kept == null || kept[0] != a[0] || kept[1] != a[1] || kept[2] != a[2] || keptSick != sick)) {
            dd["tg"] = a;
            Store.putDay(d, dd);
        }
        return a;
    }

    function publish(s) {
        if (!(Toybox has :Complications) || !(Complications has :updateComplication)) { return; }
        var outcomes = new [3];
        for (var id = 0; id < outcomes.size(); id++) {
            outcomes[id] = "returned";
            try {
                var value;
                if (id == 0) { value = recoveryValue(s); }
                else if (id == 1) { value = exertionValue(s); }
                else { value = fields(s["t"], new [4]); }
                Complications.updateComplication(id, {:value => value});
            } catch (e instanceof Lang.Exception) {
                outcomes[id] = "threw";
            }
        }
        // Diagnose attempts, not delivery. Logging must not interrupt the sends.
        if (Log.off) { return; }
        var hour = s["t"] / 3600;
        for (var id = 0; id < outcomes.size(); id++) {
            if (Log.changed("pub" + id, outcomes[id] + hour)) {
                Log.line("PUBLISH " + id + " " + outcomes[id]);
            }
        }
    }

    function recoveryValue(s) {
        var r = s["r"];
        var pv = s["pv"];
        var extra = "X:" + member(s["e"]) + "," + member(s["lo"]) + "," + member(s["hi"]) + "," +
            (pv == null ? NONE : pv ? "1" : "0");
        return fields(s["t"], [r, r == null ? null : ["red", "amber", "green"][Score.band(r)], extra, s["w"] == true ? "W" : null]);
    }

    // Exertion, the aim (the usual band while I'm sick) and its provisional
    // flag, with a Recovery extension. The Sick flag is not published.
    function exertionValue(s) {
        return fields(s["t"], [s["e"], s["lo"], s["hi"], "R:" + member(s["r"]), null, null, null, null, null, null, s["pv"]]);
    }

    function member(v) { return v == null ? NONE : v; }

    function fields(t, values) {
        var out = VERSION + "|" + t;
        for (var i = 0; i < values.size(); i++) { out += "|" + member(values[i]); }
        return out;
    }

    // The stored summary, or null before one was made.
    function get() {
        if (DEMO != null && DEMO["snap"] instanceof Dictionary) {
            var d = DEMO["snap"];
            d["d"] = Clock.day(DEMO["now"], Clock.offset(DEMO["now"]));
            return d;
        }
        var s = Store.get("sn");
        return s instanceof Dictionary ? s : null;
    }
}

// The glance and pages; not in the service.
(:glance)
module Snap {
    function debtLevel(min) { return min >= 60 ? 2 : min >= 30 ? 1 : 0; }

    // The face's words for Recovery's bands.
    function recWord(r) { return r >= 67 ? "READY" : r >= 34 ? "STEADY" : "LOW"; }

    // What is left to the aim, as [number or words, unit]: "43" "to aim"
    // below it, "In aim" inside it, "8" "past" above it.
    function toAim(e, lo, hi) {
        if (e < lo) { return [(lo - e).toString(), "to aim"]; }
        if (e <= hi) { return ["In aim", null]; }
        return [(e - hi).toString(), "past"];
    }

    // The weekly review comes first, then bedtime around its hour, even
    // when midnight has turned the day. Otherwise a summary from
    // another day, or without Exertion, says nothing about today: two lines
    // of words ask to open the app. Otherwise Recovery with its word, and
    // Exertion with what is left to its aim; while the aim is still being
    // learned it says so, and with no aim yet it has no box to draw. While
    // I'm sick it says "Sick" instead, with the usual band as the box,
    // learned or not, and in words "Usual 14–22" when the day has no Exertion yet.
    function glance(s, now) {
        if (s != null && s["rv"] == true) { return {:words => ["Weekly review", "Keep or edit your week"]}; }
        var bed = s == null ? null : s["bt"];
        if (bed != null && now >= bed - 3600 && now < bed + 3600) {
            var need = "Need " + dur(s["bn"]);
            var debt = s["bd"];
            var title = "Bed by " + hm(bed);
            if (debt == null || debt == 0) { return {:words => [title, need]}; }
            return {:words => [title, need + " · debt "], :debt => dur(debt), :level => debtLevel(debt)};
        }
        var today = s != null && s["d"] == Clock.day(now, Clock.offset(now));
        var sick = s != null && s["sk"] == true;
        if (!today || s["e"] == null) {
            if (!sick) { return {:words => ["Raring", "Open for today"]}; }
            return {:words => ["Sick", today && s["lo"] != null ? "Usual " + s["lo"] + "–" + s["hi"] : "Open for today"]};
        }
        var rec = s["r"];
        var lo = s["lo"];
        var prov = s["pv"] == true;
        var left = "Learning";
        if (sick) {
            left = "Sick";
        } else if (lo != null && !prov) {
            var a = toAim(s["e"], lo, s["hi"]);
            left = a[1] == null ? a[0] : a[0] + " " + a[1];
        }
        return {:rec => rec, :word => rec == null ? null : recWord(rec), :e => s["e"], :lo => lo, :hi => s["hi"], :prov => prov, :left => left};
    }
}
