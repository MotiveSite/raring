import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

// Nested only to stay out of the global table the service loads, so left unindented.
module Pages {
// "This morning": what PersonalReads.note kept, in plain words.
module MorningPage {
    const KEY = "tm";

    function rows() {
        var list = Store.get(KEY);
        return list instanceof Array ? list : [];
    }

    function row(d) {
        var list = rows();
        for (var i = list.size() - 1; i >= 0; i--) {
            if (list[i][0] == d) { return list[i]; }
        }
        return null;
    }

    // Communications' BLE_* codes say the watch-to-phone link failed, except -102: the request was too
    // large to send.
    function phone(code) { return code < 0 && code > -200 && code != -102; }

    function result(code) {
        if (code == 200) { return "Answered"; }
        if (phone(code)) { return "No phone"; }
        if (code == 429) { return "Told to wait"; }
        if (code == 401 || code == 403) { return "Refused"; }
        if (code == -402 || code == -403) { return "Too big"; }
        return "Failed " + code;
    }

    function time(t) { return t == null ? null : Calendar.hhmm(t); }

    // PersonalMorning's stored stage numbers, in order.
    const STAGES = ["token", "sleep", "HRV", "prior sleep", "prior HRV", "weight"];

    // A stored reply time, or "unknown" for a request that got no reply.
    function heard(t) { return t == null ? "unknown" : time(Clock.secondOf(t, Clock.offset(t))); }

    // The closed app's first and latest failed requests before the app read that morning, or null.
    function failures(r) {
        if (r.size() < 17 || r[15] == null) { return null; }
        var first = r[15];
        var latest = r[16];
        var out = ["First failed " + heard(first[2]), STAGES[first[0]] + " " + first[1]];
        if (latest[0] != first[0] || latest[1] != first[1] || latest[2] != first[2]) {
            out.add("Latest failed " + heard(latest[2]));
            out.add(STAGES[latest[0]] + " " + latest[1]);
        }
        return out;
    }

    // Why the day's Exertion has no number, null when it has one.
    function blank(dd) {
        if (Score.exertion(dd) != null) { return null; }
        if ((dd != null && dd["nw"] == 1) || Source.usualRestingHr() == null || Source.maxHr() == null) { return "no resting or max HR"; }
        return "no heart rate";
    }

    function lines(r, today) {
        var d = r[0];
        var out = [today == d ? "Today" : today - d == 1 ? "Yesterday" : Weight.date(d)];
        out.add(r[2] == 0 ? "Not asked" : "Asked " + r[2] + "×, first " + time(r[1]));
        if (r[2] > 0) {
            var last = r[11] == null ? "No answer yet" : result(r[11]) + " " + time(r[12]);
            out.add(last);
            var lost = r[2] - r[3];
            // Opening the app answers last, so an earlier failure stays beside anything unanswered.
            var earlier = r[13] != null && r[11] == 200 ? result(r[13]) : null;
            if (lost > 0) { out.add(lost + " unanswered" + (earlier == null ? "" : " · " + earlier)); }
            else if (earlier != null) { out.add("Earlier: " + earlier); }
        }
        out.add("Closed: " + r[4] + (r[5] == null ? "" : ", last " + time(r[5])));
        // Shares the line: the page holds no more rows.
        var closed = r.size() > 14 ? r[14] : null;
        if (closed != null && closed[0] != null) {
            var failed = closed[2] == null || closed[2] == closed[0] ? "" : " · " + closed[2];
            out.add(r[6] + " asked · " + closed[0] + " " + time(closed[1]) + failed);
        }
        else if (r[4] > 0) { out.add(r[6] + " of them asked"); }
        out.add("Sleep " + (r[7] == null ? "—" : time(r[7])) + " · HRV " + (r[8] == null ? "—" : time(r[8])));
        out.add("Recovery " + (r[9] == null ? "not ready" : time(r[9])));
        var why = blank(Store.readDay(Store.dayKey(d)));
        out.add("Exertion " + (why == null ? time(r[10]) == null ? "ready" : time(r[10]) : "blank"));
        if (why != null) { out.add(why); }
        return out;
    }

    // The answer for one morning: {:head, :why, :asked, :at, :sleep, :hrv}.
    // Today's reasons are the Recovery page's own.
    function summary(r, today) {
        var d = r[0];
        var dd = Store.readDay(Store.dayKey(d));
        var sleep = r[7] != null || (dd != null && dd["sl"] != null);
        var hrv = r[8] != null || Plan.hasHrv(dd);
        var ready = r[9] != null || (dd != null && dd["rc"] != null);
        var out = {:head => ready ? "Recovery ready" : d == today ? "No Recovery yet" : "No Recovery",
            :why => null, :asked => null, :at => time(r[9]),
            :sleep => r[7] != null ? time(r[7]) : sleep ? "in" : "not in",
            :hrv => r[8] != null ? time(r[8]) : hrv ? "in" : "not in"};
        if (ready) { return out; }
        if (d == today) {
            out[:why] = Pages.RecoveryPages.readiness(Nav.context())[:why];
            out[:asked] = r[2] == 0 ? "Not asked yet" : r[11] == null ? "No answer yet" :
                (r[11] == 200 ? "Last answer" : result(r[11])) + " " + time(r[12]);
        } else {
            out[:why] = !sleep && !hrv ? "No sleep or HRV" : !sleep ? "No sleep data" : !hrv ? "No HRV data" : "Not scored";
        }
        return out;
    }

class MorningView extends WatchUi.View {
    // 0 is the newest morning.
    var page = 0;
    // The requests and times behind the answer.
    var details = false;
    // The closed app's failed requests, behind the details.
    var failed = false;

    function initialize() { View.initialize(); }

    function shown() {
        var rows = Pages.MorningPage.rows();
        return rows[rows.size() - 1 - page];
    }

    function more() { return details && !failed && Pages.MorningPage.failures(shown()) != null; }

    function onUpdate(screen) {
        var dc = Draw.begin(screen);
        var rows = Pages.MorningPage.rows();
        if (DEMO != null) { System.println("Raring demo draw page=this-morning"); }
        if (rows.size() == 0) {
            Pages.RecoveryPages.title(dc, "This morning");
            Draw.centre(dc, 130, "Nothing yet", 22, Draw.ink);
            return;
        }
        if (page >= rows.size()) { page = rows.size() - 1; }
        var today = PersonalReads.today(Nav.now());
        var r = rows[rows.size() - 1 - page];
        var lines = Pages.MorningPage.lines(r, today);
        // The day heads the page.
        Pages.RecoveryPages.title(dc, lines[0].equals("Today") ? "This morning" : lines[0]);
        if (rows.size() > 1) { Draw.scroll(dc, page, rows.size()); }
        // A new morning's row can take this page's place while its failures are open.
        var fails = failed ? Pages.MorningPage.failures(r) : null;
        failed = fails != null;
        if (failed) {
            Draw.centre(dc, 70, "Closed app", 22, Draw.ink);
            for (var i = 0; i < fails.size(); i++) { Draw.centre(dc, 108 + 30 * i + 8 * (i / 2), fails[i], 22, Draw.ink); }
            return;
        }
        if (details) {
            if (more()) { Draw.startHint(dc); }
            var y = 64;
            for (var i = 1; i < lines.size(); i++) {
                if (lines[i].find("Closed:") == 0 || lines[i].find("Sleep ") == 0) { y += 4; }
                Draw.centre(dc, y, lines[i], 18, Draw.ink);
                y += 19;
            }
            return;
        }
        var s = Pages.MorningPage.summary(r, today);
        if (s[:why] == null) {
            Draw.centre(dc, 80, s[:head], 28, Draw.ink);
            Draw.centre(dc, 133, s[:at], 48, Draw.ink);
        } else {
            Draw.centre(dc, 79, s[:head], 28, Draw.ink);
            Draw.centre(dc, 106, s[:why], 22, Draw.ink);
            Draw.centre(dc, 130, s[:asked], 20, Draw.ink);
        }
        Draw.pair(dc, 46, 164, "Sleep data", s[:sleep], 20, Draw.ink);
        Draw.pair(dc, 46, 190, "HRV data", s[:hrv], 20, Draw.ink);
        Draw.centre(dc, 226, "Details ›", 20, Draw.link);
        Draw.startHint(dc);
    }

    function open() {
        if (Pages.MorningPage.rows().size() > 0) {
            failed = failed || more();
            details = true;
        }
        WatchUi.requestUpdate();
        return true;
    }

    function back() {
        if (failed) { failed = false; }
        else if (details) { details = false; }
        else { return false; }
        WatchUi.requestUpdate();
        return true;
    }

    function tap(x, y) { return (more() || !details && y >= 204) && open(); }

    function turn(by) {
        var n = Pages.MorningPage.rows().size();
        failed = false;
        if (n > 0) { page = (page + by + n) % n; }
        WatchUi.requestUpdate();
    }
}

class MorningDelegate extends WatchUi.BehaviorDelegate {
    private var _view;

    function initialize(view) {
        BehaviorDelegate.initialize();
        _view = view;
    }

    function onNextPage() as Boolean { _view.turn(1); return true; }
    function onPreviousPage() as Boolean { _view.turn(-1); return true; }

    function onSelect() as Boolean { return false; }
    function onKey(evt) as Boolean { return evt.getKey() == WatchUi.KEY_ENTER && _view.open(); }

    function onTap(evt) as Boolean {
        var c = evt.getCoordinates();
        return _view.tap(Draw.tap(c[0]), Draw.tap(c[1]));
    }

    function onBack() as Boolean {
        if (!_view.back()) { WatchUi.popView(WatchUi.SLIDE_RIGHT); }
        return true;
    }
}
}
}
