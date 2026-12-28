import Toybox.Background;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.Timer;
import Toybox.WatchUi;

// Entry for scripts/watch-sleep-check.py only. All three simulator homes start
// empty and neither process can use the real Garmin transport.
(:background :glance :sleepPages)
class SleepCheck extends RaringApp {
    function getInitialView() {
        SleepFixture.prepare();
        Connect.transport = new PersonalCheckTransport();
        PersonalFixture.requested = new Lang.Method(SleepFixture, :requested);
        PersonalAppHost.enter();
        var initial = Nav.first();
        var page = initial[0];
        if (page instanceof PageView && page.id == :dashboard) {
            var view = new SleepCheckView();
            return [view, new Pages.PageDelegate(view)];
        }
        return initial;
    }

    function getServiceDelegate() {
        Connect.transport = new PersonalServiceTransport();
        return [new RaringService()];
    }
}

(:background :glance :sleepEvening)
class SleepEveningCheck extends RaringApp {
    function getInitialView() {
        SleepFixture.prepare();
        Background.registerForTemporalEvent(new Time.Moment(Time.now().value() + 15));
        return [new SleepIdleView(), new WatchUi.BehaviorDelegate()];
    }

    function getServiceDelegate() {
        Connect.transport = new PersonalServiceTransport();
        return [new SleepEveningService()];
    }
}

(:background :glance :sleepService)
class SleepServiceCheck extends RaringApp {
    function getInitialView() {
        SleepFixture.prepare();
        Background.registerForTemporalEvent(new Time.Moment(Time.now().value() + 15));
        return [new SleepIdleView(), new WatchUi.BehaviorDelegate()];
    }

    function getServiceDelegate() {
        Connect.transport = new PersonalServiceTransport();
        return [new SleepMorningService()];
    }
}

module SleepFixture {
    function prepare() {
        System.println("SLEEP ready");
        Store.keep = true;
        if (Store.get("seeded") == null) { seed(Time.now().value()); }
        setSchedule(Time.now().value());
    }

    function setSchedule(now) {
        var local = Clock.start(Clock.day(now, Clock.offset(now)), Clock.offset(now));
        Source.scheduleFeed = [local + 23 * 3600, local + Clock.DAY + 24300];
    }

    function requested(source, callback) {
        System.println("SLEEP held=" + Store.get("gh"));
        return true;
    }

    // The seeded summaries carry 40 min of debt through day -2. The morning
    // should settle yesterday and today to 50 min; evening starts from that result.
    function seed(now) {
        var d = Clock.day(now, Clock.offset(now));
        var cue = BUILD_ID.equals("sleep-cue");
        var evening = cue || BUILD_ID.equals("sleep-evening");
        for (var k = 59; k >= (evening ? 0 : 1); k--) {
            var dd = {"rh" => k == 0 ? 61 : 53, "hv" => k == 0 ? 47 : 42,
                "nd" => 510, "ss" => k == 0 ? 78 : 76,
                "sl" => k == 59 ? 400 : k == 1 ? 428 : k == 0 ? 440 : 448};
            // A watch signed in before the update already settled Recovery.
            if (k > 0) { dd["rc"] = 65; }
            if (evening || BUILD_ID.equals("sleep-morning") && k >= 2) {
                dd["nb"] = 480;
                dd["nx"] = 505;
                dd["be"] = 24300;
                dd["ab"] = 15;
                dd["sdb"] = k <= 1 ? 50.0 : 40.0;
                if (k == 0) {
                    dd["we"] = Clock.start(d, Clock.offset(now)) + 24300;
                    dd["pn"] = 505;
                    dd["pr"] = Bed.packRange(1320, 1360);
                    Collect.settle(d, dd, true);
                }
            } else if (k == 1 || k == 3) {
                dd["sdb"] = k == 1 ? 87.5 : 77.5;
            }
            Store.putDay(d - k, dd);
        }
        if (!BUILD_ID.equals("sleep-service")) {
            var today = Store.dayOrNew(d);
            today["mu"] = 1;
            if (evening) { today["eu"] = 1; }
            Store.putDay(d, today);
        }
        Store.put(PersonalAppHost.KeyStorage.ACCEPTED, {"version" => 1, "revision" => 1, "key" => PersonalFixture.key()});
        Store.put(PersonalForegroundReads.IMPORTED, {"revision" => 1, "end" => d});
        Store.put("fx", now);
        Goals.confirm(d, Goals.settings());
        setSchedule(now);
        if (evening) {
            // The cue run saves nothing, so the default sends it; the silent run has saved Off.
            if (!cue) {
                Store.put("sleepCue", [60, -1]);
                Store.put(Remind.SETTINGS, [0, -1]);
            }
            Store.put("bm", d - 1);
            Store.put("personalMorning", d);
            Store.put("sc", 2);
            Store.put("sleepPlan", {"bv" => d - 1, "bt" => now - 86400, "sc" => 1});
        }
        Store.put("seeded", 1);
    }
}

// A visible test view, with no Nav or foreground collection/requests.
class SleepIdleView extends WatchUi.View {
    function initialize() { View.initialize(); }
    function onUpdate(dc) { dc.clear(); System.println("SLEEP idle"); }
    function onHide() { System.println("SLEEP closed"); }
}

(:sleepPages)
class SleepCheckView extends PageView {
    private var _observe;
    private var _reported = false;

    function initialize() { PageView.initialize(:dashboard); }

    function onShow() {
        PageView.onShow();
        if (_observe == null && !_reported) {
            _observe = new Timer.Timer();
            _observe.start(method(:observe), 250, true);
        }
    }

    function onHide() {
        if (_observe != null) { _observe.stop(); _observe = null; }
        System.println("SLEEP closed");
    }

    function onUpdate(dc) {
        PageView.onUpdate(dc);
        if (id == :dashboard) { System.println("SLEEP dashboard"); }
        if (id == :sleep) {
            var page = Plan.sleep(Nav.context());
            var bed = page[:bed] == null ? null : Pages.SleepStory.time(page[:bed]);
            var wake = page[:wake] == null ? null : Pages.SleepStory.time(page[:wake]);
            System.println("SLEEP page " + bed + " | Wake " + wake + " | debt=" + page[:debt]);
        }
    }

    function observe() as Void {
        if (Nav.boot != null) { return; }
        var s = SnapText.get();
        {
            if (s == null) { return; }
            var d = s["d"];
            if (Store.get("personalMorning") != d || Store.get("gh") != null) { return; }
            var today = Store.day(d);
            var previous = Store.day(d - 1);
            System.println("SLEEP morning day=" + d + " sc=" + Store.get("sc") +
                " today=" + [today["rh"], today["hv"], today["sl"], today["nd"], today["ss"]] +
                " summaries=" + [today["nb"], today["nx"], today["be"], today["ab"]] +
                " debts=" + Store.day(d - 3)["sdb"].format("%.2f") + "," + previous["sdb"].format("%.2f"));
            s = Pages.SleepStory.refresh(Time.now().value(), Clock.offset(Time.now().value()));
            System.println("SLEEP snap bed=" + s["bt"] + " need=" + s["bn"] + " debt=" + s["bd"] + " wake=" + s["bw"] + " from=" + s["bf"]);
        }
        _reported = true;
        _observe.stop();
        _observe = null;
    }
}

(:background :sleepEvening)
class SleepEveningService extends RaringService {
    function initialize() { RaringService.initialize(); }

    function onTemporalEvent() as Void {
        var now = Time.now().value();
        var start = Clock.start(Clock.day(now, Clock.offset(now)), Clock.offset(now));
        Source.scheduleFeed = [start + 23 * 3600, start + Clock.DAY + 24300];
        System.println("SERVICE entry at=" + now + " used=" + System.getSystemStats().usedMemory);
        RaringService.onTemporalEvent();
    }

    function collectTemporal(now) {
        RaringService.collectTemporal(now);
        var prefs = Store.get("sleepCue");
        if ((prefs != null && (prefs[0] != 60 || prefs[1] != -1)) || Store.get("bm") != PersonalReads.today(now) - 1) {
            System.println("SLEEP FAIL evening service altered saved bedtime preferences or attempt");
            return;
        }
        var tz = Clock.offset(now);
        var wake = Clock.start(Clock.day(now, tz) + 1, tz) + 24300;
        var due = wake - (505 + 60) * 60;
        if (now >= due && now <= due + 300) { System.println("SLEEP evening slot at=" + now); }
    }
}

(:background :sleepService)
class SleepMorningService extends RaringService {
    private var _start;

    function initialize() { RaringService.initialize(); }

    function onTemporalEvent() as Void {
        _start = System.getTimer();
        System.println("SERVICE entry used=" + System.getSystemStats().usedMemory);
        RaringService.onTemporalEvent();
    }

    function onMorning(code, nights) as Void {
        var used = System.getSystemStats().usedMemory;
        var elapsed = System.getTimer() - _start;
        var d = PersonalReads.today(Time.now().value());
        var dd = Store.dayOrNew(d);
        var debt = dd["sdb"];
        System.println("SERVICE done " + [elapsed, used, code, nights, d,
            dd["rh"], dd["hv"], dd["sl"], dd["nd"], dd["ss"], dd["rc"],
            dd["nb"], dd["nx"], dd["be"], dd["ab"], debt == null ? null : debt.format("%.2f"),
            Store.get("personalMorning"), Store.get("sc")]);
        RaringService.onMorning(code, nights);
    }
}
