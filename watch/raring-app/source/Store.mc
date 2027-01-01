import Toybox.Application.Storage;
import Toybox.Lang;

// What the app keeps (RAR-93): one small summary per local day, the goals,
// the review state and the collector's cursor, all in Application.Storage on
// the watch. Nothing is sent anywhere. Days older than KEEP_DAYS are
// dropped as new ones are written, so the store stays bounded by days, not
// by how long the app has run.
//
// A test sets `fake` to a Dictionary and the store reads and writes that
// instead.
//
// Storage is slow on the watch (a read of a day's dictionary takes
// milliseconds) and a page needs dozens of days, so the app, which sets
// `keep`, holds the days it has read until they are written, dropped or
// flushed. The background service and the glance don't keep: their memory is
// small, and they read few days.
(:background :glance)
module Store {
    // One more than the import reads, so that today's Recovery has Score.HISTORY nights before it.
    const KEEP_DAYS = 61;
    const IMPORT_DAYS = 60;
    const USUAL = "usual";
    var fake = null;
    var keep = false;
    // Cache tests count reads that reached storage.
    (:debug)
    var reads = 0;
    // Writes and drops invalidate the cached page plans.
    var version = 0;
    var _days = null;

    function get(key) {
        if (Store has :reads) { reads++; }
        return fake != null ? fake[key] : Storage.getValue(key);
    }

    function put(key, value) {
        changed(key);
        save(key, value);
    }

    function save(key, value) {
        if (fake != null) { fake[key] = value; } else { Storage.setValue(key, value); }
    }

    function drop(key) {
        changed(key);
        if (fake != null) { fake.remove(key); } else { Storage.deleteValue(key); }
    }

    function changed(key) {
        version++;
        if (_days != null) { _days.remove(key); }
    }

    // Forgets the days held, for the next read to take from storage.
    function flush() {
        version++;
        _days = null;
    }

    function dayKey(d) { return "d" + d; }

    // The summary of a local day, or null before anything was kept for it.
    // A caller that changes it stores it again with putDay.
    function day(d) {
        var k = dayKey(d);
        if (_days != null && _days.hasKey(k)) { return _days[k]; }
        return readDay(k);
    }

    // A persisted usual can be invalidated by the service while the
    // foreground still holds old days. Rebuild it from storage, not _days.
    function readDay(k) {
        var v = get(k);
        var out = v instanceof Dictionary ? v : null;
        if (keep) {
            if (_days == null) { _days = {}; }
            _days[k] = out;
        }
        return out;
    }

    // A writer starts from storage, not a day the UI read before a service write.
    function dayOrNew(d) {
        var v = readDay(dayKey(d));
        return v != null ? v : {};
    }

    // [local day, valid, HRV median, RHR median]. Null is a valid result
    // for either metric. Discard before writing, so an interrupted write
    // can at worst leave a miss, not a comparison based on old history.
    function invalidateUsual(d) {
        var u = get(USUAL);
        if (u instanceof Array && u.size() == 4 && u[0] instanceof Number && u[1] == true &&
            d < u[0] && d >= u[0] - Score.HISTORY) { drop(USUAL); }
    }

    function putDay(d, summary) {
        invalidateUsual(d);
        put(dayKey(d), summary);
        var idx = days();
        if (idx.indexOf(d) < 0) {
            idx.add(d);
            idx.sort(null);
            while (idx.size() > 0 && idx[idx.size() - 1] - idx[0] >= KEEP_DAYS) {
                invalidateUsual(idx[0]);
                drop(dayKey(idx[0]));
                idx = idx.slice(1, null);
            }
            put("idx", idx);
        }
    }

    // The days with a summary, oldest first.
    function days() {
        var idx = get("idx");
        return idx instanceof Array ? idx : [];
    }
}

// Not in the service.
(:glance)
module Store {
    // Only a day number inside the stored range can have data.
    function range(from, to) {
        var out = [];
        var idx = days();
        for (var i = 0; i < idx.size(); i++) {
            if (idx[i] >= from && idx[i] <= to) { out.add(idx[i]); }
        }
        return out;
    }
}
