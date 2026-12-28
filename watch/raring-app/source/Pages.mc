import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
using Pages.ForegroundTimers as Timer;
import Toybox.WatchUi;

// Paints the pages, the morning update and the weekly review. Plan builds
// what each says, so the watch shows the words the tests read. Raring Today
// is the app's home.
module Pages {
    // Pushes a page over the one showing; Back returns to it.
    function open(id) {
        var v = new PageView(id);
        v.pushed = true;
        Nav.open(v, new Pages.PageDelegate(v));
    }

    // An update is marked shown for its day so the next open skips it.
    function markUpdate(c, key) {
        if (c[:dd][key] == 1) { return; }
        var dd = Store.dayOrNew(c[:d]);
        if (dd[key] == 1) { return; }
        dd[key] = 1;
        Store.putDay(c[:d], dd);
    }

    // What each page says is built once and kept until the store changes or
    // the minute turns, so switching to a page seen a moment ago reads and
    // computes nothing. The days the store holds are let go every five
    // minutes, in case the background service has written to storage since.
    var _plans = {};
    var _planVersion = -1;
    var _planMinute = -1;

    // What page `id` says for the context `c`.
    function plan(id, c) {
        var minute = c[:now] / 60;
        if (minute / 5 != _planMinute / 5) { Store.flush(); }
        if (Store.version != _planVersion || minute != _planMinute) {
            _plans = {};
            _planVersion = Store.version;
            _planMinute = minute;
        }
        if (id == :sleep) { return Plan.sleep(c); }
        if (!_plans.hasKey(id)) {
            _plans[id] = build(id, c);
        }
        return _plans[id];
    }

    function build(id, c) {
        if (id == :dashboard) { return Plan.dashboard(c); }
        if (id == :made) { return Plan.made(c); }
        if (id == :sleepHistory) { return Pages.SleepStory.history(c); }
        if (id == :bigger) { return Plan.bigger(c); }
        return Plan.morning(c);
    }

    // Paints a page no topic draws; returns how many of its rows didn't fit below `top`.
    function draw(dc, id, c, top) {
        if (id == :made) { return made(dc, c, top); }
        return 0;
    }

    // What made Exertion: a row for each part, the points it added in a
    // column on the left, then the sport, its name and when and how long.
    // Three rows show; returns how many didn't fit below `top`.
    function made(dc, c, top) {
        var m = plan(:made, c);
        RecoveryPages.title(dc, "What made " + (m[:total] == null ? "--" : m[:total].toString()));
        var rows = m[:rows];
        var shown = rows.size() - top < 3 ? rows.size() - top : 3;
        for (var i = 0; i < shown; i++) {
            var r = rows[top + i];
            var y = 76 + 52 * i;
            var pts = r[:pts];
            Draw.text(dc, 72, y, pts == null ? "–" : "+" + pts.toString(), 22, Draw.ink, Graphics.TEXT_JUSTIFY_RIGHT);
            if (!r[:every]) { Draw.sport(dc, r[:kind], 88, y - 6, Draw.ink); }
            Draw.text(dc, 102, y, r[:name], 22, Draw.ink, Graphics.TEXT_JUSTIFY_LEFT);
            Draw.text(dc, 102, y + 22, r[:when], 18, Draw.ink, Graphics.TEXT_JUSTIFY_LEFT);
        }
        if (rows.size() > 3) { Draw.centre(dc, 236, (top + 1).toString() + "–" + (top + shown).toString() + " of " + rows.size().toString(), 18, Draw.ink); }
        return rows.size() - top - shown;
    }

    // The colour of a change: green better, amber worse, grey none.
    function mood(m) { return m > 0 ? Draw.good : m < 0 ? Draw.caution : Draw.ink; }

    // Running VO2 max over six months as bars, resting heart rate and HRV
    // as lines, and Garmin's fitness age beside its 30-day direction.
    function bigger(dc, c) {
        var b = plan(:bigger, c);
        var vo = b[:vo];
        Draw.centre(dc, 36, "VO2 MAX", 24, Draw.ink);
        Draw.text(dc, 95, 100, vo[:v] == null ? "--" : vo[:v].toString(), 58, vo[:v] == null ? Draw.ink : Draw.ink, Graphics.TEXT_JUSTIFY_RIGHT);
        var ch = vo[:change];
        if (ch != null) {
            var size = 22;
            while (size > 20 && Draw.width(dc, ch[0], size) > 36) { size--; }
            Draw.text(dc, 100, 88, ch[0], size, mood(ch[1]), Graphics.TEXT_JUSTIFY_LEFT);
        }
        var pts = vo[:points];
        var lo = null;
        var hi = null;
        for (var i = 0; i < pts.size(); i++) {
            if (pts[i] == null) { continue; }
            if (lo == null || pts[i] < lo) { lo = pts[i]; }
            if (hi == null || pts[i] > hi) { hi = pts[i]; }
        }
        for (var i = 0; i < pts.size(); i++) {
            var bx = 139 + 17 * i;
            if (pts[i] == null) {
                dc.setColor(Draw.track, Graphics.COLOR_TRANSPARENT);
                dc.fillRectangle(bx, 92, 12, 3);
            } else {
                var h = hi == lo ? 32 : 16 + 16 * (pts[i] - lo) / (hi - lo).toFloat();
                dc.setColor(i == vo[:at] ? (ch != null && ch[1] < 0 ? Draw.caution : Draw.good) : Draw.track, Graphics.COLOR_TRANSPARENT);
                dc.fillRectangle(bx, 95 - h, 12, h);
            }
            Draw.text(dc, bx + 6, 116, vo[:months][i], 20, Draw.ink, Graphics.TEXT_JUSTIFY_CENTER);
        }
        dc.setColor(Draw.track, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(26, 125, 208, 2);

        var rows = b[:rows];
        var centres = [58, 133];
        var widths = [74, 70];
        var values = [];
        var stacked = false;
        // If either run is too wide, give both changes their own line so the
        // readings, sparklines and spans still align across the two columns.
        for (var i = 0; i < rows.size(); i++) {
            var r = rows[i];
            var value = r[:v] == null ? "--" : r[:v].toString();
            values.add(value);
            ch = r[:change];
            if (ch != null && Draw.width(dc, value, 36) + 3 + Draw.width(dc, ch[0], 22) > widths[i]) {
                stacked = true;
            }
        }
        for (var i = 0; i < rows.size(); i++) {
            var r = rows[i];
            var cx = stacked && i == 1 ? 127 : centres[i];
            var value = values[i];
            var colour = r[:v] == null ? Draw.ink : Draw.ink;
            var size = 36;
            while (size > 28 && Draw.width(dc, value, size) > widths[i]) { size--; }
            ch = r[:change];
            Draw.text(dc, cx, 148, r[:name], 21, Draw.ink, Graphics.TEXT_JUSTIFY_CENTER);
            if (!stacked && ch != null) {
                Draw.runs(dc, 182, [[value, size, colour], 3, [ch[0], 22, mood(ch[1])]], cx);
            } else {
                Draw.text(dc, cx, 182, value, size, colour, Graphics.TEXT_JUSTIFY_CENTER);
                if (ch != null) { Draw.text(dc, cx, 201, ch[0], 22, mood(ch[1]), Graphics.TEXT_JUSTIFY_CENTER); }
            }
            if (r[:line]) {
                // Leave paper between the HRV endpoint and a wide age comparison.
                spark(dc, i == 0 ? 43 : 101, stacked ? 205 : 195, 42, stacked ? 9 : 13, r[:points], mood(ch[1]));
            }
            // The left span follows the curve below the sparkline.
            var spanY = stacked ? 233 : 228;
            var spanX = i == 0 ? (stacked ? 82 : 72) : cx;
            if (Draw.amoled) {
                var minX = 130 - Draw.room(spanY, 19) / 2 + Draw.width(dc, r[:span], 19) / 2;
                if (spanX < minX) { spanX = minX; }
            }
            Draw.text(dc, spanX, spanY, r[:span], 19, Draw.ink, Graphics.TEXT_JUSTIFY_CENTER);
        }
        fitAge(dc, b[:age]);
    }

    function fitAge(dc, age) {
        var cx = 202;
        var baseline = 182;
        Draw.text(dc, cx, 148, "FIT AGE", 21, Draw.ink, Graphics.TEXT_JUSTIFY_CENTER);
        var v = age[:v];
        var value = v == null ? "--" : v.toString();
        var ch = age[:change];
        var size = 36;
        var arrow = ch == null ? 0 : 16;
        var width = Draw.width(dc, value, size);
        while (size > 28 && cx + (width + arrow) / 2.0 > 130 + Draw.room(baseline, size) / 2) {
            size--;
            width = Draw.width(dc, value, size);
        }
        if (ch == null) {
            Draw.text(dc, cx, baseline, value, size, v == null ? Draw.ink : Draw.ink, Graphics.TEXT_JUSTIFY_CENTER);
            return;
        }
        var x = cx - (width + arrow) / 2;
        Draw.text(dc, x, baseline, value, size, Draw.ink, Graphics.TEXT_JUSTIFY_LEFT);
        var colour = mood(ch[1]);
        var ax = x + width + 3;
        var y = 170;
        // Better (a fall) points down on the screen.
        var end = y + 6 * ch[1];
        dc.setColor(colour, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(3);
        dc.drawLine(ax, y - 6 * ch[1], ax + 12, end);
        if (ch[1] == 0) {
            dc.drawLine(ax + 7, end - 5, ax + 12, end);
            dc.drawLine(ax + 7, end + 5, ax + 12, end);
        } else {
            dc.drawLine(ax + 12, end - 7 * ch[1], ax + 12, end);
            dc.drawLine(ax + 5, end, ax + 12, end);
        }
        dc.setPenWidth(1);
        Draw.text(dc, 229, 201, ch[0], 19, colour, Graphics.TEXT_JUSTIFY_RIGHT);
    }

    // A small line through the points that are there, ending in a dot in `colour`.
    function spark(dc, x, y, w, h, points, colour) {
        var lo = null;
        var hi = null;
        for (var i = 0; i < points.size(); i++) {
            if (points[i] == null) { continue; }
            if (lo == null || points[i] < lo) { lo = points[i]; }
            if (hi == null || points[i] > hi) { hi = points[i]; }
        }
        var px = null;
        var py = null;
        dc.setColor(Draw.ink, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(2);
        for (var i = 0; i < points.size(); i++) {
            if (points[i] == null) { continue; }
            var sx = x + w * i / (points.size() - 1).toFloat();
            var sy = hi == lo ? y + h / 2.0 : y + h - h * (points[i] - lo) / (hi - lo).toFloat();
            if (px != null) { dc.drawLine(px, py, sx, sy); }
            px = sx;
            py = sy;
        }
        dc.setPenWidth(1);
        dc.setColor(colour, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(px, py, 3);
    }

}

class PageView extends WatchUi.View {
    const CHECK_IN_Y = 218;
    var id;
    // Whether the page was pushed over another, so Back pops it. The first
    // page isn't: Back goes to Raring Today, and from there leaves the app.
    var pushed = false;
    private var _top = 0;
    private var _more = 0;
    private var _asked = false;
    private var _weightAction = null;
    private var _importEntry = false;
    private var _windEvening = null;
    private var _windBed = null;
    private var _windWake = null;
    var windTimer = null;
    private var _windAt = null;
    // Set once the schedule has borne out the Wind down plan now open.
    private var _windRead = false;
    var stressSession = null;
    // The page within the topic `id`, and the pages Back returns to, latest last.
    var side = 0;
    var trail = [];
    private var _topic = null;
    private var _topicId = null;

    function initialize(page) {
        View.initialize();
        id = page;
        // Demo shots of a list scrolled down or a particular sibling.
        if (DEMO != null && DEMO["top"] instanceof Number) { _top = DEMO["top"]; }
        if (DEMO != null && id == :sleep && DEMO["side"] == 1) { side = 1; }
        if (page == :today || page == :trends) {
            id = :dashboard;
            side = page == :today ? 1 : 2;
        }
    }

    function topic() {
        if (_topicId != id) {
            if (_topic != null) { _topic.hide(); }
            _topic = Pages.Topics.of(id);
            _topicId = id;
        }
        return _topic;
    }

    // The shown page's key.
    function key() {
        var keys = topic().pages(self);
        return keys[side < keys.size() ? side : 0];
    }

    function offers(to, page) { return Pages.Topics.of(to).pages(self).indexOf(page) >= 0; }

    // Shows topic `to` at the page keyed `page`, or its first.
    function show(to, page) {
        var at = Pages.Topics.of(to).pages(self).indexOf(page);
        move(to, at < 0 ? 0 : at);
    }

    private function move(to, page) {
        leaveWind();
        if (to != id) { stopStress(); }
        id = to;
        side = page;
        WatchUi.requestUpdate();
    }

    // As show, and Back returns here.
    function go(to, page) {
        trail.add([id, side]);
        show(to, page);
    }

    // The picker's names, when the topic has more than one page.
    function pageNames() {
        var t = topic();
        if (t == null) { return null; }
        var keys = t.pages(self);
        if (keys.size() < 2) { return null; }
        var names = [];
        for (var i = 0; i < keys.size(); i++) { names.add(t.title(keys[i])); }
        return names;
    }

    function openPages(names) {
        var menu = new WatchUi.Menu2({:title => topic().name()});
        for (var i = 0; i < names.size(); i++) {
            menu.addItem(new WatchUi.MenuItem(names[i], null, i, null));
        }
        menu.setFocus((side + 1) % names.size());
        Nav.open(menu, new Pages.SiblingPicker(self));
    }

    function selectSide(next) {
        if (windShown()) { return false; }
        var c = Nav.pageContext();
        if (inputBlocked(c)) { return true; }
        var names = pageNames();
        if (names == null || next < 0 || next >= names.size()) { return names != null; }
        move(id, next);
        return true;
    }

    function nextSide() { return selectSide(side + 1); }

    // Opening the app catches up on what the watch kept and, once, shows a
    // morning update that is due.
    function onShow() {
        if (!pushed) { Nav.catchUp(); }
        // A demo shot of the menu: the dashboard, then the menu over it, once.
        if (DEMO != null && DEMO["menu"] == true && !pushed && !_asked) {
            _asked = true;
            Menu.open();
            System.println("Raring demo draw page=menu");
            return;
        }
        var c = Nav.pageContext();
        if (reviewDue(c) || pushed) { return; }
        var route = Nav.takeRoute();
        if (route != null) {
            trail = [];
            show(route[0], route[1]);
        }
        if (id == :stress) { _asked = true; }
        var data = Nav.takeReminder(c);
        if (data != null) { openReminder(data); }
        if (_asked || DEMO != null) { return; }
        _asked = true;
        if (Nav.dueUpdate(c) == :morning) {
            Pages.markUpdate(c, "mu");
            go(:sleep, :recovery);
        }
    }

    function openReminder(data) {
        trail = [];
        show(:sleep, :tonight);
        _windEvening = data[1];
        _windBed = data[2];
        _windWake = data[3];
        _windRead = false;
        _asked = true;
    }

    function openWind(c) {
        var evening = Bed.evening(c[:now], c[:tz]);
        var p = Pages.WindDown.plan(evening, c);
        if (p == null) { return false; }
        _windEvening = evening;
        _windBed = p[:bed];
        _windWake = p[:wake];
        _windRead = true;
        return true;
    }

    function onHide() {
        stopWindTimer();
        stopStress();
    }

    function stopStress() {
        if (stressSession != null) { stressSession.stop(); }
    }

    function stress(c) {
        if (stressSession == null) {
            stressSession = new Stress.Session();
            if (DEMO != null && DEMO["stressFixture"] == true) { stressSession.result = Pages.Demo.stress(c); }
        }
        var page = id != :stress || side == 0 ? id : side == 1 ? :stressToday : :stressMovement;
        stressSession.start(c[:now], c[:tz], page);
        return stressSession;
    }

    private function stopWindTimer() {
        if (windTimer == null) { return; }
        windTimer.stop();
        windTimer = null;
        _windAt = null;
    }

    function windShown() { return _windEvening != null && _windRead; }

    function leaveWind() {
        _windEvening = null;
        stopWindTimer();
    }

    private function refreshWind(c) {
        if (_windEvening == null) { return null; }
        var p = Pages.WindDown.plan(_windEvening, c);
        if (p != null) { Pages.SleepStory._emptyAt = null; }
        // A reminder's plan stays unshown until the schedule bears it out.
        if (p == null && emptyReply(c)) { return _windRead ? {:bed => _windBed, :wake => _windWake} : null; }
        if (p == null || p[:bed] != _windBed || p[:wake] != _windWake) {
            leaveWind();
            return null;
        }
        _windRead = true;
        var at = c[:now] + p[:tick];
        if (_windAt != at) {
            stopWindTimer();
            windTimer = new Timer.Timer();
            _windAt = at;
            windTimer.start(method(:windBoundary), p[:tick] * 1000, false);
        }
        return p;
    }

    // Wind down survives a single empty schedule reply, as Tonight does.
    private function emptyReply(c) {
        var s = Source.schedule();
        if (s != null && s[1] != null) { return false; }
        return c[:now] < _windBed && Bed.evening(c[:now], c[:tz]) == _windEvening && !Snap.sick() && Pages.SleepStory.doubted(c[:now]);
    }

    function windBoundary() as Void {
        if (windTimer == null) { return; }
        windTimer = null;
        _windAt = null;
        WatchUi.requestUpdate();
    }

    // A week that closed while the app stayed open still gates the stats.
    // Replace the root page with the review, or pop back to the root for it.
    private function reviewDue(c) {
        if (DEMO != null || Snap.reviewOwed(c[:d]) == null) { return false; }
        leaveWind();
        if (pushed) {
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
        } else {
            var r = Nav.reviewScreen();
            WatchUi.switchToView(r[0], r[1], WatchUi.SLIDE_IMMEDIATE);
        }
        return true;
    }

    // A week that closed gates a topic page's input.
    private function inputBlocked(c) { return topic() != null && reviewDue(c); }

    // Up and Down walk the topics, each at its first page, or scroll a detail list.
    function turn(d) {
        var c = Nav.pageContext();
        if (inputBlocked(c)) { return true; }
        if (topic() == null) {
            var n = _top + d;
            if (n < 0 || (d > 0 && _more <= 0)) { return true; }
            _top = n;
            WatchUi.requestUpdate();
            return true;
        }
        var order = Pages.Topics.ORDER;
        trail = [];
        move(order[(order.indexOf(id) + d + order.size()) % order.size()], 0);
        return true;
    }

    // Back returns to where the page was opened from, else to the page before,
    // then to Raring Today, and from there leaves the app. A page pushed over
    // another, such as an update, goes back to what is under it.
    function back() {
        var c = Nav.pageContext();
        if (_windEvening != null && inputBlocked(c)) { return true; }
        if (trail.size() > 0) {
            var from = trail[trail.size() - 1];
            trail = trail.slice(0, -1);
            move(from[0], from[1]);
            return true;
        }
        if (side > 0 && !pushed && !windShown()) { return selectSide(side - 1); }
        if (!pushed && topic() != null) {
            if (id == :dashboard) { return false; }
            move(:dashboard, 0);
            return true;
        }
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
        return true;
    }

    // Start does the page's action, else opens the topic's page picker. On a
    // detail list it is done with it.
    function start() {
        var c = Nav.pageContext();
        if (inputBlocked(c)) { return true; }
        var t = topic();
        if (t == null) {
            WatchUi.popView(WatchUi.SLIDE_RIGHT);
        } else if (!t.start(self, c, key())) {
            var names = pageNames();
            if (names != null) { openPages(names); }
        }
        return true;
    }

    // A tap on the round screen is the page's to answer, else it does what Start does.
    function tap(x, y) {
        var dx = x - 130;
        var dy = y - 130;
        if (dx * dx + dy * dy > 130 * 130) { return false; }
        var c = Nav.pageContext();
        if (inputBlocked(c)) { return true; }
        if (_weightAction != null && x >= 73 && x <= 187 && y >= CHECK_IN_Y && y <= CHECK_IN_Y + 22) {
            Weight.openCheck();
            WatchUi.requestUpdate();
            return true;
        }
        if (_importEntry && x >= 60 && x <= 200 && y < 56) {
            PersonalAppHost.KeyView.open(PersonalAppHost.flow, PersonalAppHost.actions).followHistory();
            return true;
        }
        var t = topic();
        if (t != null && t.tap(self, c, x, y, key())) { return true; }
        return start();
    }

    // Puts what made Exertion, the menu or the Garmin account's page over this one.
    function push(which) {
        if (which == :made) {
            Pages.open(which);
        } else if (which == :menu) {
            Menu.open();
        } else {
            PersonalAppHost.openAccount(null);
        }
    }

    function onUpdate(screen) {
        var c = Nav.pageContext();
        if ((_windEvening != null || side != 0 && id != :dashboard) && reviewDue(c)) { return; }
        var wind = refreshWind(c);
        var dc = Draw.begin(screen);
        var t = topic();
        var home = id == :dashboard && side == 0;
        // Not on the first frame, which shows the scores without loading Weight's cache.
        Pages.RaringPages.entry = home && wind == null && Nav.boot == null ? PersonalAppHost.todayImport(c[:now]) : null;
        _importEntry = Pages.RaringPages.entry != null;
        if (wind != null) {
            Pages.WindDown.draw(dc, wind);
        } else if (t == null) {
            _more = Pages.draw(dc, id, c, _top);
        } else {
            t.draw(dc, self, c, key());
        }
        // Only prepare Stress once a page has painted. Raring Today leaves
        // startup catch-up alone; What added up also works during catch-up.
        if (id == :dashboard && (side == 1 || (home && Nav.boot == null && DEMO == null))) { stress(c); }
        else if (id != :stress) { stopStress(); }
        var names = wind == null ? pageNames() : null;
        if (t != null) {
            var order = Pages.Topics.ORDER;
            // Inside the Recovery arc where a page draws one.
            var arc = home || key() == :recovery;
            Draw.dots(dc, order.size(), order.indexOf(id), arc ? Pages.RaringPages.DOTS_R : 118);
        }
        if (names != null) { Draw.pageDots(dc, names.size(), side); }
        if (names != null || home) { Draw.startHint(dc); }
        else if (t == null && (_more > 0 || _top > 0)) { Draw.scroll(dc, _top, _top + _more + 1); }
        // The first dashboard frame and the collector do not load Weight's cache.
        _weightAction = home && Nav.boot == null ? Weight.dashboard(c[:now]) : null;
        if (_weightAction != null) {
            Draw.centre(dc, CHECK_IN_Y + 17, Weight.dashboardLabel(_weightAction) + " ›", 18, Draw.link);
            if (DEMO != null) { System.println("Raring demo dashboard weight " + Weight.dashboardLabel(_weightAction)); }
        }
        if (DEMO != null) {
            var stats = System.getSystemStats();
            var labels = {:dashboard => "dashboard", :sleep => "sleep", :week => "week", :bigger => "bigger",
                :made => "made", :stress => "stress"};
            var pageName = wind != null ? "winddown" : labels[id];
            if (id == :dashboard && side > 0) { pageName = side == 1 ? "today" : "trends"; }
            if (id == :sleep && side == 1) { pageName = "sleep-history"; }
            if (id == :stress && side > 0) { pageName = side == 1 ? "stress-today" : "stress-movement"; }
            System.println("Raring demo draw page=" + pageName + " memory=" + stats.usedMemory + "/" + stats.totalMemory);
        }
    }
}

module Pages {
class PageDelegate extends WatchUi.BehaviorDelegate {
    private var _view;
    function initialize(view) { BehaviorDelegate.initialize(); _view = view; }
    function onNextPage() { return _view.turn(1); }
    // Holding Up opens the page picker, also where Start has its own action.
    function onMenu() {
        var names = _view.pageNames();
        if (names == null) { return false; }
        _view.openPages(names);
        return true;
    }
    function onPreviousPage() { return _view.turn(-1); }
    function onSwipe(evt) {
        // Mapped page behaviors are consumed above; handle raw vertical
        // swipes on the loop without changing detail-list gestures.
        if (_view.id == :made) { return false; }
        var direction = evt.getDirection();
        if (direction == WatchUi.SWIPE_UP) { return onNextPage(); }
        if (direction == WatchUi.SWIPE_DOWN) { return onPreviousPage(); }
        if (direction == WatchUi.SWIPE_LEFT) { return _view.nextSide(); }
        if (direction == WatchUi.SWIPE_RIGHT) { return _view.back(); }
        return false;
    }
    // A tap reaches onSelect too; only the Start button acts.
    function onSelect() { return false; }
    function onKey(evt) { return evt.getKey() == WatchUi.KEY_ENTER && _view.start(); }
    function onTap(evt) {
        var c = evt.getCoordinates();
        return _view.tap(Draw.tap(c[0]), Draw.tap(c[1]));
    }
    function onBack() { return _view.back(); }
}

class SiblingPicker extends WatchUi.Menu2InputDelegate {
    private var _view;
    function initialize(view) { Menu2InputDelegate.initialize(); _view = view; }
    function onSelect(item) as Void {
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
        _view.selectSide(item.getId());
    }
}

// The weekly review (design, "Required weekly review"): last week's results
// first, then this week's goals to keep or change. Without a closed week (the
// first setup) it opens on the goals.
//
// The goals are set with GoalEditor.
class ReviewView extends WatchUi.View {
    var results;
    var editor;
    // The week this screen opened for; Save is for that week only.
    private var _week;

    function initialize() {
        View.initialize();
        start();
        // Demo shots: the goals list, a goal in focus, one being changed.
        if (DEMO != null && DEMO["focus"] instanceof Number) {
            results = false;
            for (var i = 0; i < DEMO["focus"]; i++) { editor.move(1); }
            editor.keys = true;
            if (DEMO["editing"] == true) { editor.pick(); }
        }
    }

    // From the start: the week of today, its goals as kept, and last week's
    // results first when there was a last week.
    private function start() {
        _week = Clock.weekStart(Nav.context()[:d]);
        editor = new GoalEditor();
        results = Goals.closedSettings() != null;
    }

    function move(d) {
        if (results) { return d > 0 ? pick() : true; }
        editor.move(d);
        WatchUi.requestUpdate();
        return true;
    }

    function pick() {
        if (results) {
            results = false;
            editor.keys = true;
        } else if (editor.pick() == :save) {
            return save();
        }
        WatchUi.requestUpdate();
        return true;
    }

    private function save() {
        var d = Nav.context()[:d];
        // A week that closed while this screen was open is reviewed first.
        if (Clock.weekStart(d) != _week) {
            start();
            WatchUi.requestUpdate();
            return true;
        }
        Goals.confirm(d, editor.set);
        Snap.refresh(Nav.now(), false);
        var p = Nav.entry(Nav.context());
        WatchUi.switchToView(p[0], p[1], WatchUi.SLIDE_LEFT);
        return true;
    }

    // Back undoes the edit in progress, then steps from the goals to the
    // results; from the review's first screen it leaves the app.
    function back() {
        if (!results && editor.back()) {
        } else if (!results && Goals.closedSettings() != null) {
            results = true;
        } else {
            return false;
        }
        WatchUi.requestUpdate();
        return true;
    }

    function tap(x, y) {
        if (results) {
            results = false;
            editor.keys = false;
        } else if (editor.tap(x, y) == :save) {
            return save();
        }
        WatchUi.requestUpdate();
        return true;
    }

    function onUpdate(screen) {
        var dc = Draw.begin(screen);
        if (results) {
            lastWeek(dc);
        } else {
            WeekPages.title(dc, Goals.closedSettings() == null ? "Set your week" : "This week");
            editor.draw(dc, "Save this week", "Keep this week");
        }
        if (DEMO != null) { System.println("Raring demo draw review at=" + editor.at + " results=" + results); }
    }

    // How many goals were met, then each goal against its target, as the Week
    // page's Last week draws it. A goal the watch couldn't read well enough, or
    // that a sick day paused, says so and isn't counted. A week with no day
    // read shows no counts, and with days missing the counts are floors.
    private function lastWeek(dc) {
        var r = Plan.review(Nav.context());
        var from = Clock.weekStart(Nav.context()[:d]) - 7;
        WeekPages.title(dc, "Last week");
        Draw.centre(dc, 57, WeekPages.span(from, from + 6), 18, Draw.ink);
        var paused = r[:paused].size();
        var days = Plan.Week.recordedDays(from);
        var missing = days > 0 ? 7 - days : 0;
        // A week with every goal paused counts none of them.
        var head = r[:scored] == 0 && paused > 0 ? "Week paused" : days == 0 ? null :
            r[:met] + (missing > 0 && r[:met] < r[:scored] ? "+" : "") + " of " + r[:scored] + " met";
        if (head != null) { Draw.centre(dc, 86, head, 28, Draw.ink); }
        var rows = [];
        if (days > 0) {
            rows.addAll(r[:rows]);
            rows.addAll(r[:unscored]);
            rows.addAll(r[:paused]);
        } else {
            Draw.centre(dc, 130, "Not recorded", 22, Draw.ink);
        }
        for (var i = 0; i < rows.size(); i++) {
            var row = rows[i];
            var y = 111 + 34 * i;
            var met = row[:status] == Goals.MET;
            var colour = met ? Draw.good : Draw.ink;
            var more = !met && (row[:status] == Goals.UNSCORED || missing > 0);
            var value = WeekPages.of(row[:done], row[:target], more);
            // The mark between "Zone 4–5" and "119+ of 120" needs more than the bar's width.
            WeekPages.left(dc, 28, y, row[:name], 20, Draw.ink);
            WeekPages.right(dc, 232, y, value, 20, colour);
            var mark = 232 - Draw.width(dc, value, 20) - 18;
            if (met) { Draw.tick(dc, mark, y - 7, 13, colour); }
            if (row[:status] == Goals.PAUSED) { pauseMark(dc, mark + 1, y); }
            var frac = row[:done].toFloat() / row[:target];
            Draw.bar(dc, 34, y + 8, 192, 7, frac, met ? Draw.good : Draw.ex);
            if (more) { WeekPages.hatch(dc, 34 + (192 * frac).toNumber(), y + 8, 226, 7); }
        }
        var unscored = r[:unscored].size();
        var note = paused > 0 ? paused + " paused · sick" :
            missing > 0 ? WeekPages.missing(missing) :
            unscored > 0 ? unscored + " not fully read" : null;
        if (paused > 0) {
            var x = 130 - (Draw.width(dc, note, 18) + 18) / 2;
            pauseMark(dc, x, 211);
            WeekPages.left(dc, x + 18, 211, note, 18, Draw.ink);
        } else if (note != null) {
            Draw.centre(dc, 211, note, 18, Draw.ink);
        }
        Draw.centre(dc, 233, "Set this week ›", 20, Draw.link);
    }

    // Two upright bars on baseline y: this goal is paused.
    private function pauseMark(dc, x, y) {
        dc.setColor(Draw.ink, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(x, y - 13, 4, 13);
        dc.fillRectangle(x + 7, y - 13, 4, 13);
    }
}

class ReviewDelegate extends WatchUi.BehaviorDelegate {
    private var _view;
    function initialize(view) { BehaviorDelegate.initialize(); _view = view; }
    function onNextPage() { return _view.move(1); }
    function onPreviousPage() { return _view.move(-1); }
    // A tap reaches onSelect too; taps are handled where they land.
    function onSelect() { return false; }
    function onKey(evt) { return evt.getKey() == WatchUi.KEY_ENTER && _view.pick(); }
    function onTap(evt) {
        var c = evt.getCoordinates();
        return _view.tap(Draw.tap(c[0]), Draw.tap(c[1]));
    }
    function onBack() { return _view.back(); }
}
}
