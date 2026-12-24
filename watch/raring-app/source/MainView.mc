import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.Timer;
import Toybox.WatchUi;

// Which screen opens, and the catch-up that keeps the numbers current while
// the app is open. Foreground only.
module Nav {
    var boot = null;
    var _collection = null;
    var tz = null;
    var _pendingReminder = null;
    var _openedReminder = null;

    function validateReminder(c) {
        var data = RaringApp.notificationData;
        if (data != null) {
            RaringApp.notificationData = null;
            var valid = data instanceof Array && data.size() == 2 &&
                data[0] instanceof String && data[0].equals(Remind.MARKER) &&
                data[1] instanceof Number && data[1] != _openedReminder;
            _pendingReminder = valid ? data[1] : null;
        }
        if (_pendingReminder != null && WindDown.plan(_pendingReminder, c) == null) { _pendingReminder = null; }
    }

    function takeReminder(c) {
        validateReminder(c);
        var evening = _pendingReminder;
        _pendingReminder = null;
        if (evening != null) { _openedReminder = evening; }
        return evening;
    }
    // What to do with the time when the catch-up ends, in place of the opening
    // reads: Sync now's request. Null when nothing waits for it.
    var after = null;

    // A test sets this to move the clock.
    var clock = null;

    // The clock, fixed in demo shots.
    function now() {
        if (clock != null) { return clock; }
        return DEMO != null && DEMO["now"] instanceof Number ? DEMO["now"] : Time.now().value();
    }

    function context() {
        var t = now();
        return Plan.ctx(t, Clock.offset(t));
    }

    // The service can replace today's summary while the foreground holds it.
    // Read that one day from storage before routing or marking This evening.
    function pageContext() {
        var c = context();
        if (eveningTime(c)) { c[:dd] = Store.readDay(Store.dayKey(c[:d])); }
        return c;
    }

    // The first screen: a due weekly review before anything else, whatever
    // the route into the app (launcher, glance, face shortcut). Back leaves
    // the app from it; keeping the goals moves on to the dashboard.
    function first() {
        if (DEMO != null) {
            Demo.start();
            var open = DEMO["open"];
            if (open == :review) { return reviewScreen(); }
            if (open != null) { return page(open); }
        }
        var c = context();
        if (Goals.owed(c[:d]) != null) { return reviewScreen(); }
        return entry(c);
    }

    // Called after the setup/review gate, using the current snapshot and time.
    function entry(c) {
        var evening = takeReminder(c);
        if (evening == null) { return page(:dashboard); }
        var p = new PageView(:sleep);
        p.openWind(evening);
        return [p, new PageDelegate(p)];
    }

    // A page as the first screen, the dashboard when the app opens.
    function page(id) {
        var p = new PageView(id);
        return [p, new PageDelegate(p)];
    }

    function reviewScreen() {
        validateReminder(context());
        var v = new ReviewView(true);
        return [v, new ReviewDelegate(v)];
    }

    // A timer does not run in parallel with input and paint. Give the next
    // slice its own interval after this one, even if this one ran long.
    function catchUp() {
        if (DEMO != null || boot != null) { return; }
        _collection = new ForegroundCollection();
        boot = new Timer.Timer();
        schedule();
    }

    function schedule() { boot.start(new Lang.Method(Nav, :step), 50, false); }

    function step() as Void {
        if (boot == null) { return; }
        var done = true;
        try {
            done = _collection.step(now());
        } catch (e instanceof Lang.Exception) {
            Log.line("ERR catch-up " + e.getErrorMessage());
        }
        if (!done) { schedule(); return; }
        boot.stop();
        boot = null;
        _collection = null;
        var t = now();
        if (after != null) {
            var next = after;
            after = null;
            next.invoke(t);
        }
        PersonalAppHost.opening(t);
        WatchUi.requestUpdate();
    }

    // Pushes a screen and keeps the one underneath for Back.
    function open(view, delegate) {
        WatchUi.pushView(view, delegate, WatchUi.SLIDE_LEFT);
    }

    function eveningTime(c) { return Clock.secondOf(c[:now], c[:tz]) >= 18 * 3600; }

    function eveningAvailable(c) {
        return eveningTime(c) && Score.exertion(c[:dd]) != null;
    }

    // The first open of a morning with something to say about last night,
    // or of an evening, shows that update once. Mornings are before noon and
    // evenings from 18:00 local; the update is marked shown when it opens, so
    // the second open of the day goes straight to the dashboard.
    function dueUpdate(c) {
        var dd = c[:dd];
        if (dd == null) { return null; }
        if (Clock.secondOf(c[:now], c[:tz]) < 12 * 3600 && dd["mu"] != 1 && Plan.morning(c) != null) { return :morning; }
        if (dd["eu"] != 1 && eveningAvailable(c)) { return :evening; }
        return null;
    }
}

// The view can paint saved data while this catches up. On the foreground VM,
// do not combine heart-rate, activity history and publication in one callback.
class ForegroundCollection {
    const ACTIVITY_SLICE = 32;
    private var _phase = :measure;
    private var _walk = [null, [], 0, 0, 0, null];
    private var _walkAt;
    private var _rows;
    private var _row = 0;
    private var _activityBudget = 0;

    function step(now) {
        var tz = Clock.offset(now);
        if (_phase == :measure) {
            // Keep the collector's per-pass allowance without rescanning history every pass.
            _activityBudget += Collect.ACTIVITIES_PER_RUN;
            if (Collect.measure(now, tz)) {
                _walkAt = now;
                _phase = :walk;
            }
        } else if (_phase == :walk) {
            var rows = Source.activitySlice(_walkAt, _walk, ACTIVITY_SLICE);
            if (rows != false) {
                _walk = null;
                if (rows == null) {
                    Collect.ingest(null, now, tz);
                    _phase = :records;
                } else {
                    _rows = rows;
                    _phase = :ingest;
                }
            }
        } else if (_phase == :ingest) {
            // Skip a few known rows, but do at most one workout's HR walk per callback.
            var end = _row + 4;
            while (_row < _rows.size() && _row < end) {
                var read = Collect.ingest([_rows[_row]], now, tz);
                _row++;
                if (read > 0) { _activityBudget -= read; break; }
            }
            if (_row == _rows.size() || _activityBudget == 0) { _phase = :records; }
        } else if (_phase == :records) {
            Collect.vo2(now, tz);
            Collect.night(now, tz);
            if (Store.get("sk") == 1) { Collect.markSick(now); }
            _phase = :publish;
        } else if (_phase == :publish) {
            Snap.refresh(now, false);
            // Personal reads start in the next callback, not under publication.
            _phase = :done;
        } else {
            return true;
        }
        return false;
    }
}
