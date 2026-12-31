import Toybox.Lang;
import Toybox.System;

// The one-time history import: what is left of it, what it is doing and when a failure may be tried again.
module PersonalAppHost {
    // The key revision whose import has finished. Later gaps are ordinary sync.
    const IMPORT_DONE = "historyImported";
    // Waits before a failed weight read is tried again while the app stays open.
    const RETRY = [60, 300, 900];
    var _weightTries = 0;

    // Dates of the 100-day window that have been read, with or without a weigh-in.
    function weightChecked(saved, today) {
        var n = 0;
        for (var d = today - Weight.DAYS + 1; d <= today; d++) {
            if (Weight.row(saved, d) != null) { n++; }
        }
        return n;
    }

    // Unread dates older than those an ordinary day's sync reads. History is read newest first.
    function weightLeft(saved, today) {
        for (var d = today - Weight.DAYS + 1; d < today - Weight.CHUNK; d++) {
            if (Weight.row(saved, d) == null) { return true; }
        }
        return false;
    }

    function importDone() {
        var revision = Weight.revision();
        return revision != null && Store.get(IMPORT_DONE) == revision;
    }

    function importLeft(now) {
        return PersonalForegroundReads.historyDue(now) ||
            weightLeft(Weight.load(Weight.revision()), PersonalReads.today(now));
    }

    function historyPending(now) { return connection() == :connected && !importDone() && importLeft(now); }

    function settleImport(now) {
        if (connection() == :connected && !importDone() && !importLeft(now)) {
            Store.put(IMPORT_DONE, Weight.revision());
        }
    }

    // History left from an earlier day doesn't hold up this morning's read.
    function olderImport(now) {
        var q = Store.get(PersonalForegroundReads.CURSOR);
        if (!(q instanceof Dictionary)) { q = Store.get(PersonalForegroundReads.IMPORTED); }
        return q instanceof Dictionary && q["end"] instanceof Number && q["end"] < PersonalReads.today(now);
    }

    // A running import, or one that will bring in last night, leaves no separate morning read to ask for.
    function holdsMorning(now) {
        return PersonalForegroundReads.historyDue(now) && (PersonalForegroundReads.stage != null || !olderImport(now));
    }

    // Garmin said no: asking again by itself would not change the answer. 429 is a wait, not a refusal.
    function refused(code) { return code instanceof Number && code >= 400 && code < 500 && code != 408 && code != 429; }

    // [code, time] of the night import's last failure, kept across opens until Garmin answers again.
    function nightFailure() {
        var q = Store.get(PersonalForegroundReads.CURSOR);
        var fail = q instanceof Dictionary && q["revision"] == Weight.revision() ? q["fail"] : null;
        return fail instanceof Array && fail.size() == 2 ? fail : null;
    }

    // A weight read of the import failed: try again while the app is open, at most RETRY.size() times.
    function weightFailed(code, now) {
        if (!historyPending(now)) { return; }
        var saved = Weight.load(Weight.revision());
        saved["why"] = code == null ? 0 : code;
        Store.put(Weight.HISTORY_KEY, saved);
        if (refused(code) || _weightTries >= RETRY.size()) { return; }
        var wait = RETRY[_weightTries];
        if (code == 429 && wait <= Connect.BACKOFF) { wait = Connect.BACKOFF + 1; }
        _weightTries++;
        PersonalForegroundReads.retryWeightAt(now + wait);
    }

    // Lifts the hour's hold a failed weight read leaves, and with it the pause on screen.
    function releaseWeight() {
        var saved = Weight.load(Weight.revision());
        saved.remove("why");
        saved.remove("back");
        // Only a failed recent read needs its own hold lifted; otherwise it isn't read twice.
        if (saved["failed"] == true) { saved.remove("tried"); }
        Store.put(Weight.HISTORY_KEY, saved);
    }

    function retryWeight(now) {
        if (!historyPending(now)) { return; }
        releaseWeight();
        Weight.visit(now);
    }

    // Each open starts over: a failure that was not a refusal is tried again at once.
    function resumeImport(now) {
        _weightTries = 0;
        settleImport(now);
        if (!historyPending(now)) { return; }
        var why = Weight.load(Weight.revision())["why"];
        if (why != null && !refused(why)) { releaseWeight(); }
    }

    // Today's entry, [label, fraction or null], while the import is unfinished.
    function todayImport(now) {
        if (!historyPending(now)) { return null; }
        var s = historyImport(now);
        var label = s[0].equals("Paused") ? "Import paused" :
            s[3].equals("Not reading now") ? "Import waiting" : "Keep app open";
        return [label + " ›", s[5]];
    }

    // The menu's line while something is left, else null.
    function historyLine(now) {
        if (!historyPending(now)) { return null; }
        var s = historyImport(now);
        // Short enough for the system menu's second line.
        return s[1] == null ? s[0] : s[0] + " · " + s[1];
    }

    // [heading, count or null, what is counted, note, second note, fraction checked or null, may retry]
    function historyImport(now) {
        var saved = Weight.load(Weight.revision());
        var today = PersonalReads.today(now);
        var due = PersonalForegroundReads.historyDue(now);
        if (importDone() || !due && !weightLeft(saved, today)) {
            return ["Import complete", null, Store.IMPORT_DAYS + " nights", Weight.DAYS + " days of weight",
                "You can close now", 1.0, false];
        }

        var stage = PersonalForegroundReads.stage;
        var q = Store.get(PersonalForegroundReads.CURSOR);
        var phase = !due ? 5 : stage != null ? stage[0] : q instanceof Dictionary ? q["phase"] : 0;
        var name = phase <= 1 ? "Nights" : phase == 2 ? "Heart rate" : phase == 5 ? "Weight" :
            phase == 6 ? "Recovery" : "Fitness";
        var counted = phase == 5 ? "weight days checked" : phase == 2 ? "heart rate days" :
            phase == 0 ? "nights checked" : name;
        var count = null;
        var part = null;
        var under = phase == 6 ? "Working it out" : phase == 3 || phase == 4 ? "Reading" : null;
        if (phase == 5) {
            var checked = weightChecked(saved, today);
            count = checked + " of " + Weight.DAYS;
            part = checked.toFloat() / Weight.DAYS;
            under = "days checked";
        } else if (phase == 0 || phase == 2) {
            var read = null;
            var days = null;
            if (stage != null) {
                read = stage[1];
                days = stage[2];
            } else if (q instanceof Dictionary) {
                read = q["next"] - q["first"];
                days = q["end"] - q["first"] + 1;
            }
            if (read != null && read >= 0 && read <= days) {
                count = read + " of " + days;
                part = read.toFloat() / days;
                under = phase == 0 ? "nights checked" : "days checked";
            }
        } else if (phase == 1) {
            under = "Adding HRV";
        }

        var running = stage != null || Weight.reading();
        var fail = due ? nightFailure() : null;
        var code = running ? null : due ? (fail == null ? null : fail[0] == null ? 0 : fail[0]) : saved["why"];
        var busy = !running && actions != null && actions has :historyBusy && actions.historyBusy();
        var phone = DEMO != null && DEMO.hasKey("phone") ? DEMO["phone"] : System.getDeviceSettings().phoneConnected;
        var why = !phone ? "No phone" : Connect.backedOff(now) || code == 429 ? "Garmin says wait" :
            code != null ? "Garmin read failed" : busy ? "Garmin is busy" : null;
        if (why != null) {
            var retry = phone && !Connect.backedOff(now) && (code != null || busy);
            return ["Paused", count, count == null ? name : counted, why, "Progress saved", part, retry];
        }
        if (!running) {
            var first = Menu.syncing || Weight.morningAt(now) != null;
            return ["Waiting", count, count == null ? name : counted, first ? "Today's data first" : "Not reading now",
                first ? "Keep Raring open" : "Progress saved", part, false];
        }
        return [name, count, under, "Keep Raring open", "Resumes on reopen", part, false];
    }
}
