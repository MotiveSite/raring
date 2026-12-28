import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
using Pages.ForegroundTimers as Timer;
import Toybox.WatchUi;

// Which screen opens, and the catch-up that keeps the numbers current while
// the app is open. Foreground only.
module Nav {
    var boot = null;
    // Catch-up gave up, so a workout just saved may be missing.
    var failed = false;
    var _collection = null;
    var _retried = false;
    var tz = null;
    var _pendingReminder = null;
    var _openedReminder = null;

    // The page a face hold asks for, once: [topic, page key], else null.
    // Complications are Recovery 0, Exertion 1, Sleep 2 and Stress 3.
    function takeRoute() {
        var state = RaringApp.launchState;
        var id = state == null ? null : state[:launchedFromComplication];
        if (!(id instanceof Number) || id < 0 || id > 3) { return null; }
        RaringApp.launchState = null;
        return [[:sleep, :recovery], [:dashboard, :effort], [:sleep, :tonight], [:stress, :stress]][id];
    }

    function readReminder() {
        var state = RaringApp.launchState;
        RaringApp.launchState = null;
        var data = state == null ? null : state[:launchedFromNotification];
        if (data != null) {
            var valid = data instanceof Array && data.size() == 4 && Remind.MARKER.equals(data[0]) &&
                data[1] instanceof Number && data[1] != _openedReminder &&
                data[2] instanceof Number && data[3] instanceof Number && data[3] > data[2];
            _pendingReminder = valid ? data : null;
        }
    }

    function takeReminder(c) {
        readReminder();
        var data = _pendingReminder;
        _pendingReminder = null;
        if (data != null) {
            _openedReminder = data[1];
            Pages.SleepStory.refresh(c[:now], c[:tz]);
        }
        return data;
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

    // The service can replace today's summary while the foreground holds it,
    // so from 18:00 that one day is read from storage again.
    function pageContext() {
        var c = context();
        if (Clock.secondOf(c[:now], c[:tz]) >= 18 * 3600) { c[:dd] = Store.readDay(Store.dayKey(c[:d])); }
        return c;
    }

    // The first screen: a due weekly review before anything else, whatever
    // the route into the app (launcher, glance, face shortcut). Back leaves
    // the app from it; keeping the goals moves on to the dashboard.
    function first() {
        if (DEMO != null) {
            Pages.Demo.start();
            var open = DEMO["open"];
            if (open == :review) { return reviewScreen(); }
            if (open == :importHistory) {
                var view = new PersonalAppHost.KeyView(PersonalAppHost.flow, PersonalAppHost.actions);
                if (DEMO["import"] == :first) {
                    PersonalAppHost.flow.state = :saved;
                    view.followFirstImport();
                } else { view.followHistory(); }
                return [view, new PersonalAppHost.KeyDelegate(view)];
            }
            if (open == :weightTrend) {
                var view = new Weight.Chart();
                return [view, new Weight.ChartDelegate(view)];
            }
            if (open == :thisMorning) {
                var view = new Pages.MorningPage.MorningView();
                return [view, new Pages.MorningPage.MorningDelegate(view)];
            }
            if (open != null) { return page(open); }
        }
        var c = context();
        if (Snap.reviewOwed(c[:d]) != null) { return reviewScreen(); }
        return entry(c);
    }

    // Called after the setup/review gate, using the current snapshot and time.
    function entry(c) {
        var route = takeRoute();
        if (route != null) {
            var held = new PageView(route[0]);
            held.show(route[0], route[1]);
            return [held, new Pages.PageDelegate(held)];
        }
        var data = takeReminder(c);
        if (data == null) { return page(:dashboard); }
        var p = new PageView(:sleep);
        p.openReminder(data);
        return [p, new Pages.PageDelegate(p)];
    }

    // A page as the first screen, the dashboard when the app opens.
    function page(id) {
        var p = new PageView(id);
        return [p, new Pages.PageDelegate(p)];
    }

    function reviewScreen() {
        readReminder();
        var v = new Pages.ReviewView();
        return [v, new Pages.ReviewDelegate(v)];
    }

    // A timer does not run in parallel with input and paint. Give the next
    // slice its own interval after this one, even if this one ran long.
    function catchUp() {
        if (DEMO != null || boot != null) { return; }
        _collection = new ForegroundCollection();
        _retried = false;
        failed = false;
        boot = new Timer.Timer();
        schedule();
    }

    function schedule() { boot.start(new Lang.Method(Nav, :step), 50, false); }

    function stop() {
        boot.stop();
        boot = null;
        _collection = null;
    }

    function step() as Void {
        if (boot == null) { return; }
        var done;
        var t;
        try {
            t = now();
            done = _collection.step(t);
        } catch (e instanceof Lang.Exception) {
            Log.line("ERR catch-up " + e.getErrorMessage());
            if (!_retried && _collection.restartWalk()) {
                _retried = true;
                schedule();
            } else {
                stop();
                failed = true;
                if (after != null) {
                    after = null;
                    Menu.catchUpFailed();
                }
                PersonalForegroundReads.recheckMorning();
                WatchUi.requestUpdate();
            }
            return;
        }
        if (!done) { schedule(); return; }
        stop();
        Pages.SleepStory.refresh(t, Clock.offset(t));
        if (after != null) {
            var next = after;
            after = null;
            next.invoke(t);
        }
        PersonalAppHost.opening(t);
        PersonalForegroundReads.recheckMorning();
        WatchUi.requestUpdate();
    }

    // Pushes a screen and keeps the one underneath for Back.
    function open(view, delegate) {
        WatchUi.pushView(view, delegate, WatchUi.SLIDE_LEFT);
    }

    // The first open of a morning with something to say about last night shows
    // that update once. Mornings are before noon; the update is marked shown
    // when it opens, so the second open goes straight to Raring Today.
    function dueUpdate(c) {
        var dd = c[:dd];
        if (dd == null) { return null; }
        if (Clock.secondOf(c[:now], c[:tz]) < 12 * 3600 && dd["mu"] != 1 && Plan.morning(c) != null) { return :morning; }
        return null;
    }

    // The view can paint saved data while this catches up. On the foreground VM,
    // do not combine heart-rate, activity history and publication in one callback.
    class ForegroundCollection {
        const ACTIVITY_SLICE = 32;
        private var _phase = :measure;
        private var _walk;
        private var _measuredAt;
        private var _day;
        private var _offset;
        private var _rows;
        private var _row;

        function restartWalk() {
            if (_phase != :walk) { return false; }
            _walk = [null, [], 0, 0, 0, null];
            return true;
        }

        function step(now) {
            if (_phase == :measure) {
                var offset = Clock.offset(now);
                var day = Clock.day(now, offset);
                if (_day != day) {
                    var owed = Store.get(Collect.OWED_NIGHT);
                    if (owed != null && owed != day) {
                        Collect.night(owed);
                        return false;
                    }
                    // Journal the day before advancing pulse, including partial slices.
                    if (owed != day) { Store.save(Collect.OWED_NIGHT, day); }
                    _day = day;
                }
                if (Collect.measure(now, offset)) {
                    _measuredAt = now;
                    _offset = offset;
                    _phase = :walk;
                    restartWalk();
                }
            } else if (_phase == :walk) {
                var rows = Source.activitySlice(_measuredAt, _walk, ACTIVITY_SLICE);
                if (rows != false) {
                    _walk = null;
                    if (rows == null) {
                        Collect.ingest(null, _measuredAt, _offset);
                        _phase = :records;
                    } else {
                        _rows = rows;
                        _row = 0;
                        _phase = :ingest;
                    }
                }
            } else if (_phase == :ingest) {
                // Scan all eligible rows regardless of pulse progress. Already saved
                // starts are deduplicated, so a new launch can start the walk again.
                var end = _row + 4;
                while (_row < _rows.size() && _row < end) {
                    var read = Collect.ingest([_rows[_row]], _measuredAt, _offset);
                    _row++;
                    if (read > 0) { break; }
                }
                if (_row == _rows.size()) {
                    _rows = null;
                    _phase = :records;
                }
            } else {
                // Finish the measured night before starting another day, unless the
                // service already settled it between callbacks.
                if (_phase == :records && Store.get(Collect.OWED_NIGHT) == _day) { Collect.night(_day); }
                var offset = Clock.offset(now);
                // A publication and its inputs belong to the same local day.
                if (offset != _offset || Clock.day(now, offset) != _day) {
                    _phase = :measure;
                } else if (_phase == :records) {
                    Collect.vo2(_measuredAt, _day);
                    if (Store.get("sk") == 1) { Collect.markSick(_day); }
                    _phase = :publish;
                } else if (_phase == :publish) {
                    var saved = SnapText.saved();
                    if (saved != null && saved["t"] instanceof Number && saved["t"] > _measuredAt && saved["t"] <= now) {
                        _phase = :measure;
                        return false;
                    }
                    Snap.refresh(_measuredAt, false);
                    // Personal reads start in the next callback, not under publication.
                    _phase = :done;
                } else {
                    return true;
                }
            }
            return false;
        }
    }
}
