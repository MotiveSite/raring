import Toybox.Communications;
import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

// The dashboard Start menu.
// Foreground only (Connect is (:background)
// and the service has 64 KiB, so Sync now and its words live here).
//
// Sync now catches up what the watch kept, in slices on Nav's timer,
// and then asks Garmin for the last two nights at once, with their sleep summaries.
// Its line reports the nights' request only. It asks only when
// pressed and goes through the same gate as every other request
// (Connect.admit): never beside another job, within a minute of any request,
// or within 30 minutes of a 429. It leaves morning bookkeeping alone.
//
// Stored: sk 1 while I'm sick is on; gw [kind, day] for the last failed
// Sync now, kind 1 a phone code and 2 anything else, so the line survives
// closing the app; gz, set by Connect.heard, is when a night read last ended
// with a 200.
module Menu {
    // A test sets this to a Method(what) that hears :shown, :sync and :sick
    // when the menu opens and an item is chosen. Null in the app.
    var probe = null;
    // A Sync now is running: the catch-up, then Garmin's reply.
    var syncing = false;
    var _sync = null;
    var _menu = null;
    // The menu, with every line as it stands at `now`.
    function build(now) {
        var m = new RaringMenu();
        m.addItem(new WatchUi.MenuItem("Sync now", line(now), :sync, null));
        m.addItem(new WatchUi.MenuItem("This morning", null, :morning, null));
        if (Weight.dashboard(now) != null) {
            m.addItem(new WatchUi.MenuItem("Check weight", null, :weightCheck, null));
        }
        m.addItem(new WatchUi.ToggleMenuItem("I'm sick", {:enabled => "On", :disabled => "Off"}, :sick, Store.get("sk") == 1, null));
        var c = Plan.ctx(now, Clock.offset(now));
        if (Pages.WindDown.plan(Bed.evening(now, c[:tz]), c) != null) {
            m.addItem(new WatchUi.MenuItem("Wind down", null, :wind, null));
        }
        m.addItem(new WatchUi.MenuItem("Bedtime reminder", cueLabel(), :remind, null));
        m.addItem(new WatchUi.MenuItem("Garmin account", account(now), :garmin, null));
        var history = PersonalAppHost.historyLine(now);
        if (history != null) { m.addItem(new WatchUi.MenuItem("History import", history, :history, null)); }
        m.addItem(new WatchUi.MenuItem("Weight", null, :weight, null));
        m.addItem(new WatchUi.MenuItem("About", null, :about, null));
        return m;
    }

    function open() {
        _menu = build(Nav.now());
        var d = new MenuDelegate();
        if (DEMO != null) {
            var weightDemo = DEMO["weightFixture"];
            var focus = DEMO["import"] != null ? :history : DEMO["windDown"] == true ? :wind : weightDemo == :nudge || weightDemo == :nudgeStale ? :sync :
                weightDemo != null ? :weight : :garmin;
            var at = _menu.findItemById(focus);
            if (at >= 0) { _menu.setFocus(at); }
            WatchUi.pushView(_menu, d, WatchUi.SLIDE_IMMEDIATE);
        } else {
            Nav.open(_menu, d);
        }
        refresh();
        if (probe != null) { probe.invoke(:shown); }
    }

    // Back from the menu.
    function shut() {
        _menu = null;
    }

    // The current request, connection, gate refusal, or today's last result.
    function line(now) {
        if (syncing) {
            if (_sync.hold != null) { return "Syncing…"; }
            return Connect.backedOff(now) ? "Queued · Garmin wait" : "Sync queued";
        }
        var connection = PersonalAppHost.connection();
        if (connection == :unconnected) { return "Connect Garmin"; }
        if (connection == :stopped) { return "Sync stopped"; }
        if (Connect.backedOff(now)) { return "Garmin asked to wait"; }
        if (PersonalForegroundReads.checking(now)) { return "Checking…"; }
        var tz = Clock.offset(now);
        var today = Clock.day(now, tz);
        var w = Store.get("gw");
        if (w instanceof Array && w[1] == today) { return w[0] == 1 ? "Waiting for phone" : "Couldn't sync"; }
        // A read Sync now didn't start, the one opening makes, says how it ended too.
        var row = Pages.MorningPage.row(today);
        if (row != null && row[11] != null && row[11] != 200) { return Pages.MorningPage.result(row[11]) + " " + Calendar.hhmm(row[12]); }
        var z = Store.get("gz");
        if (z instanceof Array && z[0] == today) {
            return (PersonalAppHost.WAITING.equals(PersonalAppHost.status(now)) ? "Not in " : "Last ") + Calendar.hhmm(z[1]);
        }
        return "Ask Garmin now";
    }

    function account(now) {
        var connection = PersonalAppHost.connection();
        return connection == :connected ? "Connected" : connection == :stopped ? "Sync stopped" : "Not connected";
    }

    // Starts Sync now: :signin when Garmin can't be asked yet, :wait when the
    // gate turns it away, else :syncing, and `done` is invoked with the reply's
    // code when it ends (null if discarded).
    function sync(now, done) {
        var connection = PersonalAppHost.connection();
        if (connection == :unconnected) { return :signin; }
        if (connection == :stopped) { return :wait; }
        if (_sync != null && _sync.hold == null) { return :syncing; }
        // A read already out shows as "Checking…" and then as its result.
        if (PersonalForegroundReads.checking(now)) { return :checking; }
        if (!Connect.admit(now)) {
            if (_sync != null) { return :syncing; }
            if (Connect.backedOff(now)) { return :wait; }
            _sync = new MenuSync(null, done);
            _sync.revision = Weight.revision();
            syncing = true;
            PersonalForegroundReads.wakeSync(Weight.gateAt(now));
            return :syncing;
        }
        _sync = new MenuSync(now, done);
        catchUp(now);
        return :syncing;
    }

    function resumeQueued() as Number or Null {
        if (_sync == null || _sync.hold != null) { return null; }
        if (_sync.revision != Weight.revision() || PersonalAppHost.connection() != :connected) {
            _sync.ended(null, 0);
            return null;
        }
        var now = Connect.stamp();
        if (!Connect.admit(now)) { return Weight.gateAt(now); }
        catchUp(now);
        refresh();
        return null;
    }

    // The app is going: a Sync now that hasn't asked yet hands the gate back.
    function leave() {
        if (_sync != null && _sync.hold != null && Store.get("gh") == _sync.hold) { Connect.free(); }
    }

    function catchUp(now) {
        _sync.hold = now;
        syncing = true;
        // If the opening catch-up is still running, use it instead of starting another.
        Nav.after = new Lang.Method(Menu, :ask);
        Nav.catchUp();
    }

    // Read both nights after catch-up, even if last night is already in.
    function ask(now) as Void {
        var sync = _sync;
        var held = Store.get("gh") == sync.hold;
        if (held && PersonalForegroundReads.sync(now, new Lang.Method(sync, :ended), true, true)) { return; }
        if (held) { Connect.free(); }
        sync.ended(Connect.backedOff(now) ? 429 : Communications.UNKNOWN_ERROR, 0);
    }

    // Catch-up failed before the queued Sync now asked Garmin.
    function catchUpFailed() {
        if (Store.get("gh") == _sync.hold) { Connect.free(); }
        ended(_sync, :catchUp);
    }

    // A discarded reply only settles the UI for the Sync now that started it.
    function ended(sync, code) {
        if (sync != _sync) { return; }
        _sync = null;
        syncing = false;
        if (code != null && code != 200) {
            var t = Connect.stamp();
            var phone = code instanceof Number && code < 0 && code != Communications.NETWORK_RESPONSE_TOO_LARGE && code != Communications.NETWORK_RESPONSE_OUT_OF_MEMORY;
            Store.put("gw", [phone ? 1 : 2, Clock.day(t, Clock.offset(t))]);
        }
        PersonalForegroundReads.keepAsking(Connect.stamp());
        if (sync.done != null) { sync.done.invoke(code); }
    }

    // The lines of an open menu follow what changed; only the top view draws.
    function refresh() as Void {
        if (_menu != null) {
            var now = Nav.now();
            var i = _menu.findItemById(:sync);
            if (i >= 0) { _menu.getItem(i).setSubLabel(line(now)); }
            i = _menu.findItemById(:history);
            if (i >= 0) {
                var history = PersonalAppHost.historyLine(now);
                if (history == null) { _menu.deleteItem(i); }
                else { _menu.getItem(i).setSubLabel(history); }
            }
            i = _menu.findItemById(:garmin);
            if (i >= 0) { _menu.getItem(i).setSubLabel(account(now)); }
            i = _menu.findItemById(:weightCheck);
            if (i >= 0 && Weight.dashboard(now) == null) { _menu.deleteItem(i); }
            i = _menu.findItemById(:remind);
            if (i >= 0) { _menu.getItem(i).setSubLabel(cueLabel()); }
        }
        WatchUi.requestUpdate();
    }

    function changed(code) as Void { refresh(); }

    function cueLabel() {
        var lead = Remind.settings()[0];
        // A watch that can never remind says so even when the reminder is off.
        if (lead == 0 && Pages.SleepCueMenu.offersSchedule()) { return "Off"; }
        var why = Pages.SleepCueMenu.missing();
        return why == null ? lead + " min before bed" : why;
    }

    function choose(item) {
        var id = item.getId();
        if (id == :sync) {
            if (probe != null) { probe.invoke(:sync); }
            var r = sync(Nav.now(), new Lang.Method(Menu, :changed));
            if (r == :signin) { garmin(); } else { refresh(); }
        } else if (id == :sick) {
            if (probe != null) { probe.invoke(:sick); }
            setSick(item.isEnabled());
        } else if (id == :wind) {
            var v = new PageView(:sleep);
            v.pushed = true;
            v.show(:sleep, :tonight);
            v.openWind(Nav.context());
            Nav.open(v, new Pages.PageDelegate(v));
        } else if (id == :remind) {
            Pages.SleepCueMenu.open(0, null);
        } else if (id == :garmin) {
            return garmin();
        } else if (id == :history) {
            PersonalAppHost.KeyView.open(PersonalAppHost.flow, PersonalAppHost.actions).followHistory();
        } else if (id == :weightCheck) {
            Weight.openCheck();
        } else if (id == :weight) {
            Weight.open();
        } else if (id == :morning) {
            var page = new Pages.MorningPage.MorningView();
            Nav.open(page, new Pages.MorningPage.MorningDelegate(page));
        } else if (id == :about) {
            Nav.open(new AboutView(), new AboutDelegate());
        }
        return null;
    }

    // Switches I'm sick on or off. Today's summary is marked either way (it
    // was on for some of today), and the aim and the glance follow at once.
    function setSick(on) {
        var now = Nav.now();
        Collect.markSick(Clock.day(now, Clock.offset(now)));
        if (on) { Store.put("sk", 1); } else { Store.drop("sk"); }
        Snap.refresh(now, false);
    }

    function garmin() { return PersonalAppHost.openAccount(_menu); }

    class MenuSync {
        var hold;
        var done;
        var revision;

        function initialize(now, callback) { hold = now; done = callback; }
        function ended(code, nights) as Void { Menu.ended(self, code); }
    }

class RaringMenu extends WatchUi.Menu2 {
    var setupComplete = false;

    function initialize() { Menu2.initialize({:title => "Raring"}); }

    function onShow() {
        if (DEMO != null && DEMO["weightFixture"] != null) { System.println("Raring demo weight menu"); }
        // The account's pop must finish before this menu can leave the stack.
        if (setupComplete) {
            setupComplete = false;
            Menu.shut();
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
        }
    }
}

class AboutView extends WatchUi.View {
    function initialize() { View.initialize(); }

    function onUpdate(screen) {
        var dc = Draw.begin(screen);
        Draw.crumb(dc, "About");
        Draw.centre(dc, 110, "Raring", 30, Draw.ink);
        Draw.centre(dc, 146, WatchUi.loadResource(Rez.Strings.StoreVersion), 20, Draw.ink);
    }
}

class AboutDelegate extends WatchUi.BehaviorDelegate {
    function initialize() { BehaviorDelegate.initialize(); }
    function onBack() as Boolean {
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
        return true;
    }
}

class MenuDelegate extends WatchUi.Menu2InputDelegate {
    function initialize() { Menu2InputDelegate.initialize(); }
    function onSelect(item) as Void { Menu.choose(item); }
    function onBack() as Void {
        Menu.shut();
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
    }
}
}
