import Toybox.Activity;
import Toybox.ActivityMonitor;
import Toybox.Lang;
import Toybox.SensorHistory;
import Toybox.Time;
using ForegroundTimers as Timer;
import Toybox.WatchUi;

// Garmin's rolling value and its timestamped history are separate. Keep the
// foreground classes here rather than adding entries to the shared global table.
module Stress {
    const HOUR = 3600;
    const DAY_START = 7 * HOUR;
    const CADENCE_MIN = 150;
    const CADENCE_MAX = 210;
    const DIRECTION_WINDOW = 12 * 60;
    const REFRESH = 60;
    const PLOT_WIDTH = 162;

    function value(v) {
        if (!(v instanceof Number || v instanceof Float) || !(v >= 0 && v <= 100)) { return null; }
        return v.toNumber();
    }

    function band(v) { return v <= 25 ? "Resting" : v <= 50 ? "Low" : v <= 75 ? "Medium" : "High"; }
    function supportsHistory() { return (Toybox has :SensorHistory) && (SensorHistory has :getStressHistory); }
    function supportsLive() { return ActivityMonitor.Info has :stressScore; }
    function recording() {
        var a = Activity.getActivityInfo();
        return a != null && (a has :timerState) && a.timerState != null && a.timerState != Activity.TIMER_STATE_OFF;
    }
    function live() {
        var info = ActivityMonitor.getInfo();
        return (info has :stressScore) ? value(info.stressScore) : null;
    }
    function history(seconds) {
        return supportsHistory() ? SensorHistory.getStressHistory({:period => new Time.Duration(seconds),
            :order => SensorHistory.ORDER_NEWEST_FIRST}) : null;
    }

    function workouts(c, from, to) {
        var out = [];
        if (from >= to) { return out; }
        // Rows belong to their start day. The collector cannot save a workout
        // longer than its activity lookback; keep the owning day for the label.
        var first = Clock.day(from - Collect.ACTIVITY_AGE, c[:tz]);
        for (var d = c[:d]; d >= first; d--) {
            var dd = d == c[:d] ? c[:dd] : Store.day(d);
            var rows = dd == null ? null : dd["as"];
            if (!(rows instanceof Array)) { continue; }
            for (var i = 0; i < rows.size(); i++) {
                var r = rows[i];
                var end = r[0] + r[1] * 60;
                if (r[0] < to && end > from) { out.add([r[0], end, d]); }
            }
        }
        return out;
    }

    class Plot {
        var from;
        var until;
        var low = new [Stress.PLOT_WIDTH + 1];
        var high = new [Stress.PLOT_WIDTH + 1];
        var connected = new [Stress.PLOT_WIDTH + 1];
        var samples = 0;

        function initialize(start, end) {
            from = start;
            until = end;
        }

        function x(at) { return from == until ? 0 : (at - from) * Stress.PLOT_WIDTH / (until - from); }

        private function mark(i, v) {
            if (low[i] == null || v < low[i]) { low[i] = v; }
            if (high[i] == null || v > high[i]) { high[i] = v; }
        }

        function point(at, v) {
            if (v == null || at < from || at > until) { return; }
            mark(x(at), v);
            samples++;
        }

        // Only interpolate between adjacent readings at the supported cadence.
        function interval(a, av, b, bv) {
            if (b < from || a > until) { return; }
            var first = x(a < from ? from : a);
            var last = x(b > until ? until : b);
            var width = last - first;
            if (width == 0) { return; }
            var va = a < from ? av + (bv - av) * (from - a) / (b - a) : av;
            var vb = b > until ? av + (bv - av) * (until - a) / (b - a) : bv;
            for (var i = first; i <= last; i++) {
                mark(i, va + (vb - va) * (i - first) / width);
                if (i > first) { connected[i] = true; }
            }
        }
    }

    class Read {
        const LIMIT = 520;
        const SLICE = 24;
        const SCAN = 64;
        var at;
        var tz;
        var day;
        var dayFrom;
        var hour;
        var movement;
        var wide;
        var covered = 0;
        var elevated = 0;
        var lastAt = null;
        var lastValue = null;
        var direction = null;
        var current;
        var recording = false;
        var preview;
        private var _firstHour = false;
        private var _hourReady = false;
        var _rows = [];
        private var _previous;
        private var _seam;
        private var _pastSeam = false;
        private var _extra = 0;
        private var _keep = 0;
        var _olderAt;
        var _olderValue;
        var _headCovered = 0;
        var _headElevated = 0;
        private var _order = 0;
        private var _ordered = true;
        private var _iterator;
        private var _inputDone = false;
        private var _index = 0;
        var _seen = 0;
        private var _recent = [];
        private var _prior = [];
        private var _recentCover = 0;
        private var _priorCover = 0;
        private var _trendAt = null;
        private var _trendEnd = null;
        private var _joined = false;
        private var _from;

        function initialize(now, offset, details) {
            at = now;
            tz = offset;
            wide = details;
            day = Clock.day(now, tz);
            var midnight = Clock.start(day, tz);
            dayFrom = midnight + Stress.DAY_START;
            hour = new Plot(now - Stress.HOUR, now);
            _from = hour.from;
            if (details) {
                movement = new Plot(Stats.clamp(now - 2 * Stress.HOUR, midnight, now), now);
                if (movement.from < _from) { _from = movement.from; }
                if (dayFrom < _from && now > dayFrom) { _from = dayFrom; }
            }
        }

        function valid(now, offset) { return at <= now && tz == offset && day == Clock.day(now, offset); }

        function reuse(previous) {
            if (previous == null || !previous.valid(at, tz) || previous._rows == null || previous._rows.size() == 0 ||
                    previous._seen >= LIMIT || previous._rows[0][0] < _from - Stress.CADENCE_MAX) { return; }
            _previous = previous;
            _seam = previous._rows[0][0];
        }

        function period() { return at - (_seam == null ? _from : _seam) + Stress.CADENCE_MAX; }

        function sameHour(other) {
            var a = hour;
            var b = other.hour;
            if (a == b) { return true; }
            if (direction != other.direction || a.samples != b.samples) { return false; }
            if (current == null && a.samples > 0 && (lastAt != other.lastAt || lastValue != other.lastValue)) { return false; }
            for (var i = 0; i <= Stress.PLOT_WIDTH; i++) {
                if (a.low[i] != b.low[i] || a.high[i] != b.high[i] || a.connected[i] != b.connected[i]) { return false; }
            }
            return true;
        }

        function attach(iterator, firstHour) {
            _iterator = iterator;
            _firstHour = firstHour;
        }

        function prefix(rows, order, ordered) {
            _rows = rows.slice(0, null);
            _order = order;
            _ordered = ordered;
            endInput();
        }

        private function prepareHour() {
            _firstHour = false;
            preview = new Read(at, tz, false);
            preview.current = current;
            preview.recording = recording;
            preview.prefix(_rows, _order, _ordered);
        }

        function sample(t, raw) {
            if (!(t instanceof Number) || t > at) { return; }
            if (_seam != null) {
                if (t < _seam) { _extra++; _pastSeam = true; return; }
                if (_pastSeam) { _ordered = false; }
            }
            if (t < _from - Stress.CADENCE_MAX) { return; }
            var v = Stress.value(raw);
            var count = _rows.size();
            if (count > 0) {
                var prev = _rows[count - 1];
                if (t == prev[0]) {
                    // An ambiguous duplicate is a break, not a second reading.
                    if (v != prev[1]) { prev[1] = null; }
                    return;
                }
                var order = t > prev[0] ? 1 : -1;
                if (_order != 0 && order != _order) { _ordered = false; }
                _order = order;
            }
            _rows.add([t, v]);
        }

        function endInput() { _iterator = null; _inputDone = true; }

        private function joinPrevious() {
            var previous = _previous;
            _previous = null;
            // Re-read the shared sample so a changed or ambiguous boundary also
            // replaces its interval. Restart if the ordered overlap is missing or
            // if the full reader's sample cap could have changed the old totals.
            var seen = previous._seen + _seen - _extra - 1;
            if (!_ordered || _order > 0 || _rows.size() == 0 || _rows[_rows.size() - 1][0] != _seam ||
                    _seen >= LIMIT || seen >= LIMIT) { return false; }
            _seen = seen;
            _rows.addAll(previous._rows.slice(1, null));
            covered = previous.covered - previous._headCovered;
            elevated = previous.elevated - previous._headElevated;
            if (previous._olderAt != null && previous._olderAt >= _from - Stress.CADENCE_MAX) {
                _olderAt = previous._olderAt;
                _olderValue = previous._olderValue;
                lastAt = _olderAt;
                lastValue = _olderValue;
            }
            return true;
        }

        function step() {
            if (preview != null && !_hourReady) {
                if (!preview.step()) { return false; }
                _hourReady = true;
                return :hour;
            }
            if (!_inputDone) {
                for (var i = 0; i < SCAN; i++) {
                    var s = _iterator == null || _seen == LIMIT ? null : _iterator.next();
                    if (s == null) {
                        if (_firstHour) { prepareHour(); }
                        endInput();
                        break;
                    }
                    _seen++;
                    if (s.when == null) { continue; }
                    var t = s.when.value();
                    // Pause the newest-first cursor at the hour's boundary. The
                    // preceding sample may still connect across the plot edge.
                    var firstHour = _firstHour && _ordered && _order <= 0 && t < hour.from - Stress.CADENCE_MAX;
                    if (firstHour) { prepareHour(); }
                    sample(t, s.data);
                    if (firstHour) { break; }
                }
                return false;
            }
            if (_previous != null && !joinPrevious()) { return :restart; }
            var sameHour = preview != null && _ordered && _order <= 0;
            if (sameHour && _index == 0) { hour = preview.hour; direction = preview.direction; }
            var keepFrom = wide && movement.from < hour.from ? movement.from : hour.from;
            // Older ordered rows need coverage only, not chart interpolation.
            var coverageOnly = _ordered && _order <= 0 && _index > 0 && _rows[_index - 1][0] < keepFrom;
            var ending = _index + (coverageOnly ? SCAN : SLICE);
            while (_index < _rows.size() && _index < ending) {
                var r = _rows[_index];
                var t = r[0]; var v = r[1];
                // Keep the rolling plots' inputs plus the two sides of the
                // latest interval; the older day is represented by its totals.
                if (_index < 2 || t >= keepFrom - Stress.CADENCE_MAX) { _keep++; }
                else if (v != null && (_olderAt == null || t > _olderAt)) { _olderAt = t; _olderValue = v; }
                if (v != null && t >= _from - Stress.CADENCE_MAX) {
                    if (!coverageOnly) {
                        if (!sameHour) { hour.point(t, v); }
                        if (wide) { movement.point(t, v); }
                    }
                    if (lastAt == null || t > lastAt) { lastAt = t; lastValue = v; }
                    if (_ordered && _index > 0 && _rows[_index - 1][1] != null) {
                        var prev = _rows[_index - 1];
                        if (prev[0] < t) { interval(prev[0], prev[1], t, v); }
                        else { interval(t, v, prev[0], prev[1]); }
                    }
                }
                _index++;
            }
            if (_index < _rows.size()) { return false; }
            if (_joined && _prior.size() >= 3 && _recent.size() >= 3 && _priorCover >= 540 && _recentCover >= 540 &&
                    lastAt != null && lastAt == _trendEnd && at - lastAt <= Stress.CADENCE_MAX) {
                var change = Stats.median(_recent) - Stats.median(_prior);
                direction = change >= 8 ? :rising : change <= -8 ? :easing : :steady;
            }
            _rows = wide && _ordered && _order <= 0 ? _rows.slice(0, _keep) : null;
            _recent = null;
            _prior = null;
            return true;
        }

        private function overlap(a, b, lo, hi) {
            var start = a > lo ? a : lo;
            var end = b < hi ? b : hi;
            return end > start ? end - start : 0;
        }

        private function trendSample(t, v) {
            if (t == _trendAt) { return; }
            _trendAt = t;
            if (_trendEnd == null || t > _trendEnd) { _trendEnd = t; }
            if (t >= at - Stress.DIRECTION_WINDOW) { _recent.add(v); }
            else if (t >= at - 2 * Stress.DIRECTION_WINDOW) { _prior.add(v); }
        }

        private function interval(a, av, b, bv) {
            var span = b - a;
            if (span < Stress.CADENCE_MIN || span > Stress.CADENCE_MAX) { return; }
            if (wide) {
                // An interval crossing 51 cannot be assigned to either side.
                if ((_seam == null || b >= _seam) && (av >= 51) == (bv >= 51)) {
                    var seconds = overlap(a, b, dayFrom, at);
                    covered += seconds;
                    if (av >= 51) { elevated += seconds; }
                    if (b == _rows[0][0]) {
                        _headCovered = seconds;
                        _headElevated = av >= 51 ? seconds : 0;
                    }
                }
                if (b >= movement.from) { movement.interval(a, av, b, bv); }
            }
            if (b < hour.from || (preview != null && _ordered && _order <= 0)) { return; }
            hour.interval(a, av, b, bv);
            if (_order > 0) { trendSample(a, av); trendSample(b, bv); }
            else { trendSample(b, bv); trendSample(a, av); }
            var boundary = at - Stress.DIRECTION_WINDOW;
            _priorCover += overlap(a, b, boundary - Stress.DIRECTION_WINDOW, boundary);
            _recentCover += overlap(a, b, boundary, at);
            if (a < boundary && b >= boundary) { _joined = true; }
        }
    }

    class Session {
        enum { BEGIN, LIVE, HISTORY, SLICE }

        var result;
        var hour;
        var pending = true;
        private var _page;
        private var _timer;
        private var _due;
        private var _read;
        private var _clock;
        private var _full = false;

        function start(now, tz, page) {
            _page = page;
            var reset = observe(now, tz);
            if (_timer != null) {
                if (reset || (_due != null && now >= _due)) { _timer.stop(); schedule(50); }
                return;
            }
            if (!Stress.supportsLive() && !Stress.supportsHistory()) { pending = false; return; }
            _timer = new Timer.Timer();
            if (_read != null && now - _read.at > Stress.REFRESH) { _read = null; }
            var wait = result == null ? 0 : Stress.REFRESH - (now - result.at);
            pending = _read != null || wait <= 0;
            if (pending) { schedule(50); } else { rest(now, wait); }
        }

        function stop() {
            if (_timer == null) { return; }
            _timer.stop();
            _timer = null;
        }

        private function schedule(ms) {
            _due = null;
            _timer.start(method(:step), ms, false);
        }

        private function rest(now, seconds) {
            schedule(seconds * 1000);
            _due = now + seconds;
        }

        private function observe(now, tz) {
            if (_clock == null) { _clock = [now, tz]; return false; }
            var changed = now < _clock[0] || tz != _clock[1] || Clock.day(now, tz) != Clock.day(_clock[0], tz);
            _clock[0] = now;
            _clock[1] = tz;
            if (changed) {
                // Neither a completed result nor any remaining iterator slice belongs to this clock.
                _read = null;
                result = null;
                hour = null;
                _full = false;
                pending = true;
            }
            return changed;
        }

        private function begin(now, tz) {
            _read = new Read(now, tz, true);
            _read.recording = Stress.recording();
            _read.current = _read.recording ? null : attempt(LIVE, now, tz);
            if (!_full) { _read.reuse(result); }
            var history = attempt(HISTORY, now, tz);
            if (history == null && result != null && Stress.supportsHistory()) { return null; }
            _read.attach(history, result == null && hour == null);
            return false;
        }

        // A native API can fail independently of the other reading. Keep one handler:
        // Connect IQ includes the foreground exception table in the background image.
        private function attempt(read, now, tz) {
            try {
                if (read == BEGIN) { return begin(now, tz); }
                if (read == LIVE) { return Stress.live(); }
                if (read == HISTORY) { return Stress.history(_read.period()); }
                return _read.step();
            } catch (e instanceof Lang.Exception) { return null; }
        }

        private function dayVisible() { return _page == :stressToday || _page == :stressMovement; }

        function step() as Void {
            if (_timer == null) { return; }
            var now = Nav.now();
            var tz = Clock.offset(now);
            observe(now, tz);
            var done = attempt(_read == null ? BEGIN : SLICE, now, tz);
            if (done == false) { schedule(50); return; }
            if (done == :hour) {
                hour = _read.preview;
                schedule(50);
                if (_page == :stress) { WatchUi.requestUpdate(); }
                return;
            }
            var redraw = hour == null;
            if (done == true) {
                if (hour != null) { redraw = !_read.sameHour(hour); }
                _read.preview = null;
                result = _read;
                hour = null;
            }
            _read = null;
            _full = done == :restart;
            pending = _full;
            if (_full) { schedule(50); }
            else {
                rest(now, Stress.REFRESH);
                if (dayVisible() || (_page == :stress && redraw)) { WatchUi.requestUpdate(); }
            }
        }
    }
}
