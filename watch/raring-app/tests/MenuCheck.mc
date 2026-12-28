import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.Timer;
import Toybox.WatchUi;

// The Start menu on a fēnix 9 simulator (scripts/watch-menu-check.py): the
// normal dashboard over synthetic Storage that needs no read, and the menu's
// own probe printed as it hears each event. Only the Personal API transport
// is replaced, so Sync now still uses the ordinary reader and gate.
(:background :glance)
class MenuCheck extends RaringApp {
    // The served night's resting heart rate and HRV differ from these.
    const NIGHT_RHR = 52;
    const NIGHT_HRV = 41;

    function getServiceDelegate() {
        Connect.transport = new PersonalServiceTransport();
        return [new RaringService()];
    }

    function getInitialView() {
        Store.keep = true;
        Connect.transport = new PersonalCheckTransport();
        PersonalFixture.replied = method(:replied);
        Menu.probe = method(:probe);
        seed(Time.now().value());
        PersonalAppHost.enter();
        var view = new MenuCheckView();
        return [view, new Pages.PageDelegate(view)];
    }

    private var _accountCheck;
    private var _unconnectedMenuShown = false;

    function probe(what) as Void {
        System.println("MENUCHECK " + (what == :shown ? "shown" : what == :sync ? "sync" : "sick"));
        if (what == :shown) {
            var m = Menu._menu;
            if (BUILD_ID.equals("menu-check-unconnected")) {
                if (_unconnectedMenuShown) { m.setFocus(m.findItemById(:garmin)); }
                _unconnectedMenuShown = true;
            }
            System.println("MENUCHECK order " + m.findItemById(:sync) + " " + m.findItemById(:sick) + " " +
                m.findItemById(:garmin));
            menuLines();
        } else if (what == :sync && PersonalAppHost.connection() == :unconnected) {
            _accountCheck = new Timer.Timer();
            _accountCheck.start(method(:checkAccount), 50, true);
        }
    }

    function menuLines() {
        var m = Menu._menu;
        if (m == null) { return; }
        var sync = m.getItem(m.findItemById(:sync));
        var account = m.getItem(m.findItemById(:garmin));
        System.println("MENUCHECK lines " + sync.getLabel() + ": " + sync.getSubLabel() +
            " | " + account.getLabel() + ": " + account.getSubLabel());
    }

    function replied(source, callback, code, body) {
        callback.invoke(code, body);
        if (!Menu.syncing) {
            menuLines();
            System.println("MENUCHECK sync done " + code);
        }
    }

    function checkAccount() as Void {
        if (WatchUi.getCurrentView()[0] instanceof PersonalAppHost.KeyView) {
            _accountCheck.stop();
            _accountCheck = null;
            System.println("MENUCHECK account opened");
        }
    }

    // Four closed rest days teach the ladder a rest rung of 15.9, so the aim
    // is 33-47 and the sick band 8-16. Today's night and the Personal import
    // are already in, so any read comes from Sync now.
    function seed(now) {
        var d = Clock.day(now, Clock.offset(now));
        for (var k = 1; k <= 4; k++) { Store.putDay(d - k, {"c" => 80000, "t" => 2.0}); }
        Store.putDay(d, {"c" => 50000, "t" => 6.0, "rh" => NIGHT_RHR, "hv" => NIGHT_HRV, "sl" => 420, "nd" => 480, "mu" => 1, "eu" => 1});
        if (!BUILD_ID.equals("menu-check-unconnected")) {
            Store.put(PersonalAppHost.KeyStorage.ACCEPTED, {"version" => 1, "revision" => 1, "key" => PersonalFixture.key()});
            Store.put(PersonalForegroundReads.IMPORTED, {"revision" => 1, "end" => d});
            Store.put("personalMorning", d);
            // A finished weight backfill: opening asks for nothing, so Sync now is the only reader.
            var rows = new [Weight.DAYS];
            for (var i = 0; i < rows.size(); i++) { rows[i] = []; }
            Weight.save(1, d, d - Weight.DAYS + 1, rows, now);
            Weight.asked(1, now);
        }
        Store.put("fx", now);
        Goals.confirm(d, Goals.settings());
        Snap.refresh(now, false);
    }
}

// The dashboard, printing what it was drawn from after each draw.
class MenuCheckView extends PageView {
    function initialize() { PageView.initialize(:dashboard); }

    function onUpdate(screen) {
        PageView.onUpdate(screen);
        var now = Nav.now();
        var s = SnapText.get();
        var dd = Store.day(Clock.day(now, Clock.offset(now)));
        System.println("MENUCHECK dash lo=" + show(s["lo"]) + " hi=" + show(s["hi"]) + " sk=" + show(s["sk"]) +
            " rh=" + show(dd["rh"]) + " hv=" + show(dd["hv"]));
    }

    private function show(v) { return v == null ? "-" : v.toString(); }
}
