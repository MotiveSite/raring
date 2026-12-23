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
        var initial;
        if (BUILD_ID.equals("sleep-evening")) { initial = RaringApp.getInitialView(); }
        else {
            PersonalAppHost.enter();
            initial = Nav.first();
        }
        var page = initial[0];
        if (page instanceof PageView && page.id == :dashboard) {
            var view = new SleepCheckView();
            return [view, new PageDelegate(view)];
        }
        return initial;
    }

    function getServiceDelegate() {
        Connect.transport = new PersonalServiceTransport();
        return [new RaringService()];
    }
}

(:background :glance :sleepEvening)
class SleepEveningCheck extends SleepCheck {
    function getServiceDelegate() {
        Connect.transport = new PersonalServiceTransport();
        var service = new SleepEveningService();
        Remind.probe = new Lang.Method(service, :sent);
        return [service];
    }
}

(:background :glance :sleepService)
class SleepServiceCheck extends RaringApp {
    function getInitialView() {
        SleepFixture.prepare();
        Background.registerForTemporalEvent(new Time.Duration(300));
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
    }

    function requested(source, callback) {
        System.println("SLEEP held=" + Store.get("gh"));
        return true;
    }

    // The seeded summaries carry 40 min of debt through day -2. The morning
    // should settle yesterday and today to 50 min; evening starts from that result.
    function seed(now) {
        var d = Clock.day(now, Clock.offset(now));
        var evening = BUILD_ID.equals("sleep-evening");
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
                if (k == 0) { Collect.settle(d, dd, true); }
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
        Store.put(KeyStorage.ACCEPTED, {"version" => 1, "revision" => 1, "key" => PersonalFixture.key()});
        Store.put(PersonalReads.IMPORTED, {"revision" => 1, "end" => d});
        Store.put("fx", now);
        Goals.confirm(d, Goals.settings());
        if (evening) {
            Store.put("personalMorning", d);
            Store.put("sc", 2);
            Snap.refresh(now, false);
        }
        Store.put("seeded", 1);
    }
}

// A visible test view, with no Nav or foreground collection/requests.
(:sleepService)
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
            var rows = page[:rows];
            var line = "SLEEP page " + page[:bed];
            for (var i = 0; i < rows.size(); i++) {
                line += " | " + rows[i][0] + ": " + rows[i][1] + " (" + rows[i][2] + ")";
            }
            System.println(line);
        }
    }

    function observe() as Void {
        if (Nav.boot != null) { return; }
        var s = Snap.get();
        if (BUILD_ID.equals("sleep-evening")) {
            if (s == null || s["bt"] == null) { return; }
            if (Store.get("sc") == 2) {
                Connect.bump();
                System.println("SLEEP invalidated sc=" + Store.get("sc"));
            }
            var now = Time.now().value();
            if (now < s["bt"] - 3600) { return; }
            var reading = Snap.glance(s, now);
            var words = reading[:words];
            if (words == null || !"Need 8 h 50 · debt ".equals(words[1])) {
                System.println("SLEEP FAIL unexpected glance need");
            } else {
                // The simulator's C locale can lose punctuation on the console.
                System.println("SLEEP glance " + words[0] + " | debt=" + reading[:debt] + " level=" + reading[:level]);
            }
        } else {
            if (s == null) { return; }
            var d = s["d"];
            if (Store.get("personalMorning") != d || Store.get("gh") != null) { return; }
            var today = Store.day(d);
            var previous = Store.day(d - 1);
            System.println("SLEEP morning day=" + d + " sc=" + Store.get("sc") +
                " today=" + [today["rh"], today["hv"], today["sl"], today["nd"], today["ss"]] +
                " summaries=" + [today["nb"], today["nx"], today["be"], today["ab"]] +
                " debts=" + Store.day(d - 3)["sdb"].format("%.2f") + "," + previous["sdb"].format("%.2f"));
            System.println("SLEEP snap bed=" + s["bt"] + " need=" + s["bn"] + " debt=" + s["bd"] + " wake=" + s["bw"] + " from=" + s["bf"]);
        }
        _reported = true;
        _observe.stop();
        _observe = null;
    }
}

(:background :sleepEvening)
class SleepEveningService extends RaringService {
    private var _oldSc;

    function initialize() { RaringService.initialize(); }

    function onTemporalEvent() as Void {
        var s = Snap.saved();
        var bk = s == null ? null : s["bk"];
        _oldSc = bk == null ? null : bk["sc"];
        s = null;
        bk = null;
        System.println("SERVICE entry at=" + Time.now().value() + " used=" + System.getSystemStats().usedMemory);
        RaringService.onTemporalEvent();
    }

    function sent(at, bed, title, options, used) as Void {
        var bk = Snap.saved()["bk"];
        var sc = Store.get("sc");
        if (_oldSc == null || bk == null || _oldSc == sc || bk["sc"] != sc) {
            System.println("SLEEP FAIL reminder used an unchanged bedtime signature");
            return;
        }
        if (!"Bed 21:40 · Up 6:45".equals(title)) {
            System.println("SLEEP FAIL unexpected reminder title");
            return;
        }
        System.println("BED computed oldSc=" + _oldSc + " sc=" + sc);
        var data = options[:data];
        System.println("REMIND sent at=" + at + " bed=" + bed + " used=" + used + " marker=" + data[0] + " evening=" + data[1] +
            " body=" + options[:body]);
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
