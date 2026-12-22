import Toybox.ActivityMonitor;
import Toybox.Application;
import Toybox.Background;
import Toybox.Lang;
import Toybox.SensorHistory;
import Toybox.System;
import Toybox.Time;
import Toybox.Time.Gregorian;
import Toybox.Timer;
import Toybox.UserProfile;
import Toybox.WatchUi;

// Reports what this watch exposes to a Connect IQ watch app (complications
// are read by the probeface watch face; apps may not subscribe to them). Each line goes to the screen
// and to System.println, which a sideloaded app writes to
// GARMIN/APPS/LOGS/<PRG name>.TXT when that file exists. One step runs per
// timer tick, and history scans run in chunks, to stay under the watchdog's
// per-call limit.
class Probe {
    var lines as Array<String> = [];
    var done as Boolean = false;
    private var _step as Number = 0;
    private var _scan as SensorScan? = null;
    private var _timer as Timer.Timer = new Timer.Timer();
    private var _started as Number = 0;
    private var _charging as Boolean = false;

    function initialize() {
    }

    function start() as Void {
        _timer.stop();
        lines = [];
        done = false;
        _step = 0;
        _scan = null;
        _started = System.getTimer();
        System.println("== Raring probe " + BUILD_ID);
        var now = Time.now();
        add("at " + moment(now));
        System.println("PROBE_AT " + now.value());
        _timer.start(method(:tick), 50, false);
    }

    function stop() as Void {
        _timer.stop();
    }

    function tick() as Void {
        var more = true;
        try {
            more = runStep();
        } catch (e instanceof Lang.Exception) {
            add("ERR step " + _step + ": " + e.getErrorMessage());
            _scan = null;
            _step++;
        }
        if (more) {
            _timer.start(method(:tick), 50, false);
        } else {
            add("probe took " + (System.getTimer() - _started) + " ms");
            add("== end; watching charging");
            done = true;
            _charging = System.getSystemStats().charging;
            _timer.start(method(:watchCharging), 2000, true);
        }
        WatchUi.requestUpdate();
    }

    // Runs one step (or one chunk of a scan); false when all are done.
    private function runStep() as Boolean {
        switch (_step) {
            case 0: device(); break;
            case 1: memory(); break;
            case 2: profile(); break;
            case 3: zones(); break;
            case 4: activity(); break;
            case 5: history(); break;
            case 6: workoutEvidence(); break;
            case 7: return scan("HR", :getHeartRateHistory);
            case 8: return scan("Stress", :getStressHistory);
            case 9: return scan("BodyBatt", :getBodyBatteryHistory);
            case 10: memory(); break;
            case 11: charging(); break;
            default: return false;
        }
        _step++;
        return true;
    }

    private function device() as Void {
        var s = System.getDeviceSettings();
        add("part " + s.partNumber);
        add("fw " + join(s.firmwareVersion, ".") + " API " + join(s.monkeyVersion, "."));
        add("screen " + s.screenWidth + "x" + s.screenHeight);
        add("phone " + (s.phoneConnected ? "connected" : "not connected"));
    }

    private function memory() as Void {
        var s = System.getSystemStats();
        add("mem free " + s.freeMemory / 1024 + "K of " + s.totalMemory / 1024 + "K");
        add("battery " + s.battery.format("%.0f") + "% solar " + s.solarIntensity);
    }

    private function profile() as Void {
        var p = UserProfile.getProfile();
        add("sleep " + clock(p.sleepTime) + " wake " + clock(p.wakeTime));
        add("next sleep " + moment(p.upcomingSleepTime));
        add("next wake " + moment(p.upcomingWakeTime));
        add("RHR " + p.restingHeartRate + " avg7 " + p.averageRestingHeartRate);
        add("VO2 run " + p.vo2maxRunning + " bike " + p.vo2maxCycling);
    }

    private function zones() as Void {
        add("HR sport " + UserProfile.getCurrentSport());
        var sports = [UserProfile.HR_ZONE_SPORT_GENERIC, UserProfile.HR_ZONE_SPORT_RUNNING, UserProfile.HR_ZONE_SPORT_BIKING];
        var names = ["gen", "run", "bike"];
        for (var i = 0; i < sports.size(); i++) {
            add("Z " + names[i] + " " + join(UserProfile.getHeartRateZones(sports[i]), "/"));
        }
    }

    private function activity() as Void {
        var a = ActivityMonitor.getInfo();
        add("IM day " + minutes(a.activeMinutesDay));
        add("IM week " + minutes(a.activeMinutesWeek));
        add("IM goal " + a.activeMinutesWeekGoal);
        add("recovery " + a.timeToRecovery + " h");
        add("stress now " + a.stressScore + " resp " + a.respirationRate);
    }

    private function history() as Void {
        var days = ActivityMonitor.getHistory();
        add("days " + days.size());
        if (days.size() == 0) {
            return;
        }
        var oldest = days[days.size() - 1].startOfDay;
        add("oldest " + moment(oldest));
        // Newest first, total intensity minutes (vigorous counts twice).
        var totals = [] as Array<Number or String>;
        for (var i = 0; i < days.size(); i++) {
            var m = days[i].activeMinutes;
            totals.add(m == null ? "-" : m.total);
        }
        wrap("IM/day ", totals);
    }

    private function workoutEvidence() as Void {
        var completions = Application.Storage.getValue(COMPLETIONS_KEY);
        if (completions instanceof Array) {
            for (var i = 0; i < completions.size(); i++) {
                System.println("COMPLETE " + join(completions[i], " "));
            }
        }
        var snapshot = Application.Storage.getValue(SAVED_KEY);
        if (snapshot instanceof Dictionary) {
            System.println("BG_AT " + snapshot["at"]);
            if (snapshot["error"] == true) {
                System.println("BG_SAVED read error");
            } else {
                logSaved("BG_SAVED", snapshot["rows"] as Array<Array<Number?>>?);
            }
        } else {
            System.println("BG_SAVED not yet sampled");
        }
        var rows = savedActivities();
        add(rows == null ? "saved activities: no API" : "saved activities: " + rows.size());
        logSaved("SAVED", rows);
    }

    private function logSaved(label as String, rows as Array<Array<Number?>>?) as Void {
        if (rows == null || rows.size() == 0) {
            System.println(label + (rows == null ? " no API" : " empty"));
            return;
        }
        for (var i = 0; i < rows.size(); i++) {
            System.println(label + " " + join(rows[i], " "));
        }
    }

    // Charging now, then the background service's samples as transitions.
    private function charging() as Void {
        var s = System.getSystemStats();
        add("charging " + (s.charging ? "yes " : "no ") + s.battery.format("%.0f") + "%");
        var bg = Background.getTemporalEventRegisteredTime();
        add("bg every " + (bg instanceof Time.Duration ? bg.value() / 60 + " min" : bg));
        var stored = Application.Storage.getValue(CHARGE_KEY);
        if (!(stored instanceof Array) || stored.size() == 0) {
            add("bg samples none yet");
            return;
        }
        var samples = stored as Array<Array<Number> >;
        add("bg samples " + samples.size());
        var prev = -1;
        for (var i = 0; i < samples.size(); i++) {
            var x = samples[i];
            if (x[1] != prev) {
                add((x[1] == 1 ? "bg chg on " : "bg chg off ") + moment(new Time.Moment(x[0])) + " " + x[2] + "%");
                prev = x[1];
            }
        }
        var last = samples[samples.size() - 1];
        add("bg last " + moment(new Time.Moment(last[0])) + " " + last[2] + "%");
    }

    // While the app stays open, logs each change in the charging flag.
    function watchCharging() as Void {
        var now = System.getSystemStats().charging;
        if (now != _charging) {
            _charging = now;
            var t = System.getClockTime();
            add("live chg " + (now ? "on " : "off ") + t.hour.format("%02d") + ":" + t.min.format("%02d") + ":" + t.sec.format("%02d"));
            WatchUi.requestUpdate();
        }
    }

    // Starts or continues a SensorHistory scan; false once it has reported.
    private function scan(name as String, getter as Symbol) as Boolean {
        if (_scan == null) {
            if (!(Toybox has :SensorHistory) || !(SensorHistory has getter)) {
                add(name + ": no API");
                _step++;
                return true;
            }
            var get = new Lang.Method(SensorHistory, getter);
            _scan = new SensorScan(name, get.invoke({:order => SensorHistory.ORDER_OLDEST_FIRST}));
        }
        var s = _scan as SensorScan;
        // Logging each HR sample on hardware takes longer than counting it.
        if (!s.advance(getter == :getHeartRateHistory ? 40 : 400)) {
            return true;
        }
        var report = s.report();
        for (var i = 0; i < report.size(); i++) {
            add(report[i]);
        }
        _scan = null;
        _step++;
        return true;
    }

    private function add(line as String) as Void {
        lines.add(line);
        System.println(line);
    }

    // Splits a long list over lines short enough for a round screen.
    private function wrap(prefix as String, items as Array) as Void {
        var line = prefix;
        for (var i = 0; i < items.size(); i++) {
            var item = items[i].toString();
            if (line.length() + item.length() > 24 && line.length() > prefix.length()) {
                add(line);
                line = "  ";
            }
            line += item + (i < items.size() - 1 ? "," : "");
        }
        if (line.length() > 2 || items.size() == 0) {
            add(items.size() == 0 ? prefix + "none" : line);
        }
    }
}

// Counts samples and the gaps between them as one SensorHistory iterator
// is walked. Some histories ignore ORDER_OLDEST_FIRST, so gaps are taken
// in either direction.
class SensorScan {
    private var _name as String;
    private var _it as SensorHistory.SensorHistoryIterator;
    private var _count as Number = 0;
    private var _nulls as Number = 0;
    private var _prev as Number? = null;
    private var _oldest as Number? = null;
    private var _newest as Number? = null;
    private var _minGap as Number? = null;
    private var _maxGap as Number = 0;
    // Gap in seconds to how often it occurs; capped so odd gaps can't
    // exhaust memory.
    private var _gaps as Dictionary<Number, Number> = {};
    private var _ms as Number = 0;

    function initialize(name as String, it as SensorHistory.SensorHistoryIterator) {
        _name = name;
        _it = it;
    }

    // Reads up to `limit` samples; true when the iterator is exhausted.
    function advance(limit as Number) as Boolean {
        var t0 = System.getTimer();
        for (var i = 0; i < limit; i++) {
            var s = _it.next();
            if (s == null) {
                _ms += System.getTimer() - t0;
                return true;
            }
            _count++;
            if (s.data == null) {
                _nulls++;
            }
            var t = s.when.value();
            if (_name.equals("HR")) {
                System.println("HR_POINT " + t + " " + s.data);
            }
            if (_oldest == null || t < _oldest) {
                _oldest = t;
            }
            if (_newest == null || t > _newest) {
                _newest = t;
            }
            if (_prev != null) {
                var gap = (t - _prev).abs();
                if (_minGap == null || gap < _minGap) {
                    _minGap = gap;
                }
                if (gap > _maxGap) {
                    _maxGap = gap;
                }
                var seen = _gaps[gap];
                if (seen != null) {
                    _gaps[gap] = seen + 1;
                } else if (_gaps.size() < 40) {
                    _gaps[gap] = 1;
                }
            }
            _prev = t;
        }
        _ms += System.getTimer() - t0;
        return false;
    }

    function report() as Array<String> {
        if (_count == 0) {
            return [_name + ": no samples"];
        }
        var span = (_newest as Number) - (_oldest as Number);
        var mode = 0;
        var modeCount = 0;
        var keys = _gaps.keys();
        for (var i = 0; i < keys.size(); i++) {
            var n = _gaps[keys[i]] as Number;
            if (n > modeCount) {
                mode = keys[i];
                modeCount = n;
            }
        }
        return [
            _name + " " + _count + " smp " + (span / 3600.0).format("%.1f") + " h",
            _name + " from " + moment(new Time.Moment(_oldest as Number)),
            _name + " gap " + mode + "s x" + modeCount,
            _name + " gap " + _minGap + "-" + _maxGap + "s",
            _name + " null " + _nulls + ", " + _ms + " ms",
            _name + " " + _it.getMin() + "-" + _it.getMax(),
        ];
    }
}

function moment(m as Time.Moment?) as String {
    if (m == null) {
        return "-";
    }
    var i = Gregorian.info(m, Time.FORMAT_SHORT);
    return Lang.format("$1$-$2$ $3$:$4$", [
        (i.month as Number).format("%02d"),
        i.day.format("%02d"),
        i.hour.format("%02d"),
        i.min.format("%02d"),
    ]);
}

// A time of day stored as a duration since midnight.
function clock(d as Time.Duration?) as String {
    if (d == null) {
        return "-";
    }
    var s = d.value();
    return (s / 3600).format("%02d") + ":" + (s % 3600 / 60).format("%02d");
}

function minutes(m as ActivityMonitor.ActiveMinutes?) as String {
    if (m == null) {
        return "-";
    }
    return "m" + m.moderate + " v" + m.vigorous + " t" + m.total;
}

function join(items as Array?, sep as String) as String {
    if (items == null) {
        return "-";
    }
    var out = "";
    for (var i = 0; i < items.size(); i++) {
        out += (i > 0 ? sep : "") + (items[i] == null ? "-" : items[i]);
    }
    return out;
}
