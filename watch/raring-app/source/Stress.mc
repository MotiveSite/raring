import Toybox.Activity;
import Toybox.ActivityMonitor;
import Toybox.Lang;
import Toybox.SensorHistory;
import Toybox.Time;
using Pages.ForegroundTimers as Timer;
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
    const PREPARE = 300;
    const PLOT_WIDTH = 162;
    // Today so far draws one value for each SLOT seconds from DAY_START to midnight.
    const SLOT = 300;
    // Its three parts: each starts this long after DAY_START and ends at the next.
    function partStart(i) { return i * 4 * HOUR; }
    function partEnd(i) { return i == 2 ? Clock.DAY - DAY_START : (i + 1) * 4 * HOUR; }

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
        var slots;
        // Measured seconds from DAY_START: in Resting, Low, Medium and High, and in
        // each part of the day, in all and at medium or high.
        var bands = [0, 0, 0, 0];
        var partMeasured = [0, 0, 0];
        var partElevated = [0, 0, 0];
        // Whether a reading since DAY_START fell in each range, timed or not.
        var rangeRead = [false, false, false, false];
        var wide;
        var lastAt = null;
        var lastValue = null;
        var direction = null;
        var current;
        var recording = false;
        // The watch's history call failed, so an empty hour says nothing about it.
        var unread = false;
        var preview;
        private var _firstHour = false;
        private var _hourReady = false;
        private var _rows = [];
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
                slots = new [(Clock.DAY - Stress.DAY_START) / Stress.SLOT];
                if (dayFrom < _from && now > dayFrom) { _from = dayFrom; }
            }
        }

        function valid(now, offset) { return at <= now && tz == offset && day == Clock.day(now, offset); }

        function period() { return at - _from + Stress.CADENCE_MAX; }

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
            unread = iterator == null && Stress.supportsHistory();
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
            preview.unread = unread;
            preview.prefix(_rows, _order, _ordered);
        }

        function sample(t, raw) {
            if (!(t instanceof Number) || t > at) { return; }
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
            var sameHour = preview != null && _ordered && _order <= 0;
            if (sameHour && _index == 0) { hour = preview.hour; direction = preview.direction; }
            // Older ordered rows need the day's coverage only, not the hour's chart.
            var coverageOnly = _ordered && _order <= 0 && _index > 0 && _rows[_index - 1][0] < hour.from;
            var ending = _index + (coverageOnly ? SCAN : SLICE);
            while (_index < _rows.size() && _index < ending) {
                var r = _rows[_index];
                var t = r[0]; var v = r[1];
                if (v != null && t >= _from - Stress.CADENCE_MAX) {
                    if (!coverageOnly && !sameHour) { hour.point(t, v); }
                    if (wide && t >= dayFrom) {
                        rangeRead[rangeOf(v)] = true;
                        // A lone reading takes its slot; a line through the slot replaces it.
                        if (slots[(t - dayFrom) / Stress.SLOT] == null) { slots[(t - dayFrom) / Stress.SLOT] = v; }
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
            _rows = null;
            _recent = null;
            _prior = null;
            return true;
        }

        // The line between two adjacent readings, at the middle of each slot it crosses.
        private function fill(a, av, b, bv) {
            var i = a > dayFrom ? (a - dayFrom) / Stress.SLOT : 0;
            for (var mid = dayFrom + i * Stress.SLOT + Stress.SLOT / 2; mid <= b && mid <= at; mid += Stress.SLOT) {
                if (mid >= a && (slots[i] == null || slots[i] <= 50)) { slots[i] = av + (bv - av) * (mid - a) / (b - a); }
                i++;
            }
        }

        private function rangeOf(v) { return v <= 25 ? 0 : v <= 50 ? 1 : v <= 75 ? 2 : 3; }

        // Counts [from, to) at reading `v`. A slot with any medium or high time stays bright.
        private function credit(from, to, v) {
            if (from < dayFrom) { from = dayFrom; }
            if (to <= from) { return; }
            var i = rangeOf(v);
            bands[i] = bands[i] + to - from;
            if (i > 1) {
                for (var k = (from - dayFrom) / Stress.SLOT; k <= (to - 1 - dayFrom) / Stress.SLOT; k++) {
                    if (slots[k] == null || slots[k] <= 50) { slots[k] = v; }
                }
            }
            var part = (from - dayFrom) / Stress.partStart(1);
            if (part > 2) { part = 2; }
            var edge = dayFrom + Stress.partStart(part + 1);
            if (part < 2 && to > edge) {
                partMeasured[part + 1] = partMeasured[part + 1] + to - edge;
                if (i > 1) { partElevated[part + 1] = partElevated[part + 1] + to - edge; }
                to = edge;
            }
            partMeasured[part] = partMeasured[part] + to - from;
            if (i > 1) { partElevated[part] = partElevated[part] + to - from; }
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
            if (wide && b >= dayFrom) {
                // Half the time between two readings is at each one's value.
                var middle = a + span / 2;
                credit(a, middle, av);
                credit(middle, b, bv);
                fill(a, av, b, bv);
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
        enum { BEGIN, LIVE, HISTORY, SLICE, GLANCE }

        var result;
        var hour;
        // [time, value, recording] read as Last hour appeared, until a read begun since publishes.
        var glance;
        var pending = true;
        // The last read failed, so what is held is all there is until one succeeds.
        var failed = false;
        private var _page;
        private var _timer;
        private var _due;
        private var _read;
        private var _clock;
        // The next read counts from here: the last result's time, or the last failure's.
        private var _since;

        function start(now, tz, page) {
            var opened = _timer == null || !onStress();
            var appeared = page == :stress && (_timer == null || _page != :stress);
            _page = page;
            var reset = observe(now, tz);
            // Last hour's first frame has the watch's value and hour; only the day waits.
            var shown = hour == null ? result : hour;
            if ((appeared || reset && page == :stress) && (shown == null || shown.at < now)) {
                attempt(GLANCE, now, tz);
            }
            if (_timer == null) {
                if (!Stress.supportsLive() && !Stress.supportsHistory()) { pending = false; return; }
                _timer = new Timer.Timer();
                _due = null;
                // A preview goes with the unfinished read that made it.
                if (_read != null && now - _read.at > Stress.REFRESH) {
                    if (hour == _read.preview) { hour = null; }
                    _read = null;
                }
                if (_read != null) {
                    pending = true;
                    schedule(50);
                    return;
                }
            } else if (reset) {
                _timer.stop();
                schedule(50);
                return;
            } else if (_due == null) { return; }
            arm(now, opened);
        }

        // A Stress page reads each minute. Behind Dashboard or Today, a result
        // only has to be there when Stress opens.
        private function arm(now, opened) {
            var visible = onStress();
            var since = _since == null || opened && visible ? (result == null ? null : result.at) : _since;
            var due = since == null ? now : since + (visible ? Stress.REFRESH : Stress.PREPARE);
            // A preview left by a failed read has to say when it turns stale.
            if (_page == :stress && hour != null && hour.at + Stress.REFRESH > now && hour.at + Stress.REFRESH < due) {
                due = hour.at + Stress.REFRESH;
            }
            if (opened) { pending = due <= now; }
            // A day read from before 7 am has nothing of today: don't wait out the minute.
            if (dayVisible() && result != null && result.at <= result.dayFrom && now > result.dayFrom && _since == result.at) { due = now; }
            if (due <= now) {
                if (_due != null) { _timer.stop(); }
                schedule(50);
            } else if (due != _due) { rest(now, due - now); }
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
                glance = null;
                _since = null;
                pending = true;
                failed = false;
            }
            return changed;
        }

        private function begin(now, tz) {
            _read = new Read(now, tz, true);
            _read.recording = Stress.recording();
            _read.current = _read.recording ? null : attempt(LIVE, now, tz);
            // Garmin can revise older rows. Keep the last complete result on
            // screen while a fresh read rebuilds the whole visible window.
            var history = attempt(HISTORY, now, tz);
            if (history == null && (result != null || hour != null) && Stress.supportsHistory()) { return null; }
            _read.attach(history, result == null && hour == null);
            return false;
        }

        function readHistory(period) { return Stress.history(period); }
        function readLive() { return Stress.live(); }

        // The hour's own readings are few enough to be in the frame that opens Last hour.
        private function readHour(now, tz) {
            var read = new Read(now, tz, false);
            var history = readHistory(read.period());
            if (history == null) { return; }
            read.current = glance[1];
            read.recording = glance[2];
            read.attach(history, false);
            // A scan and a slice cover an hour; anything longer is left to the paced read.
            var done = false;
            for (var i = 0; i < 3 && !done; i++) { done = read.step(); }
            if (!done) { return; }
            hour = read;
            failed = false;
            // A read begun earlier would replace these with older readings.
            _read = null;
        }

        // A native API can fail independently of the other reading. Keep one handler:
        // Connect IQ includes the foreground exception table in the background image.
        private function attempt(read, now, tz) {
            try {
                if (read == BEGIN) { return begin(now, tz); }
                if (read == GLANCE) {
                    var recording = Stress.recording();
                    glance = [now, recording ? null : readLive(), recording];
                    var shown = hour == null ? result : hour;
                    if (Stress.supportsHistory() && (shown == null || now - shown.at >= Stress.REFRESH)) { readHour(now, tz); }
                    return true;
                }
                if (read == LIVE) { return readLive(); }
                if (read == HISTORY) { return readHistory(_read.period()); }
                return _read.step();
            } catch (e instanceof Lang.Exception) { return null; }
        }

        private function dayVisible() { return _page == :stressToday; }
        private function onStress() { return _page == :stress || dayVisible(); }

        function repaint() { WatchUi.requestUpdate(); }

        function step() as Void {
            if (_timer == null) { return; }
            var now = Nav.now();
            var tz = Clock.offset(now);
            observe(now, tz);
            var done = attempt(_read == null ? BEGIN : SLICE, now, tz);
            if (done == false) { schedule(50); return; }
            if (done != null && glance != null && _read.at >= glance[0]) { glance = null; }
            if (done == :hour) {
                hour = _read.preview;
                failed = false;
                schedule(50);
                if (_page == :stress) { repaint(); }
                return;
            }
            var redraw;
            if (done == true) {
                // Only this read's own preview, still fresh and still the same, needs no repaint.
                redraw = hour == null || hour != _read.preview || now - _read.at >= Stress.REFRESH || !_read.sameHour(hour);
                _read.preview = null;
                result = _read;
                hour = null;
                _since = result.at;
                failed = false;
            } else {
                failed = true;
                // Keep the chart a failed read leaves, and say so once it is stale.
                redraw = hour == null || now - hour.at >= Stress.REFRESH;
                _since = now;
            }
            _read = null;
            pending = false;
            _due = null;
            arm(now, false);
            if (dayVisible() || (_page == :stress && redraw)) { repaint(); }
        }
    }
}
