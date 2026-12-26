import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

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

    // Communications' negative codes, but for the three that are about the reply itself.
    function phone(code) { return code < 0 && code != -400 && code != -402 && code != -403; }

    function result(code) {
        if (code == 200) { return "Answered"; }
        if (phone(code)) { return "No phone"; }
        if (code == 429) { return "Told to wait"; }
        if (code == 401 || code == 403) { return "Refused"; }
        if (code == -402 || code == -403) { return "Too big"; }
        return "Failed " + code;
    }

    function time(t) { return t == null ? null : Calendar.hhmm(t); }

    // Why the day's Exertion has no number, null when it has one.
    function blank(dd) {
        if (Score.exertion(dd) != null) { return null; }
        if ((dd != null && dd["nw"] == 1) || Source.usualRestingHr() == null || Source.maxHr() == null) { return "no resting or max HR"; }
        return "no heart rate counted";
    }

    function lines(r, today) {
        var d = r[0];
        var out = [today == d ? "Today" : today - d == 1 ? "Yesterday" : Weight.date(d)];
        out.add(r[2] == 0 ? "Not asked" : "Asked " + r[2] + "×, first " + time(r[1]));
        if (r[2] > 0) {
            var last = r[11] == null ? "No answer yet" : result(r[11]) + " " + time(r[12]);
            out.add(last);
            var lost = r[2] - r[3];
            if (lost > 0) { out.add(lost + " unanswered"); }
            else if (r[13] != null && r[11] == 200) { out.add("Earlier: " + result(r[13])); }
        }
        out.add("Closed: " + r[4] + (r[5] == null ? "" : ", last " + time(r[5])));
        if (r[4] > 0) { out.add(r[6] + " of them asked"); }
        out.add("Sleep " + (r[7] == null ? "—" : time(r[7])) + " · HRV " + (r[8] == null ? "—" : time(r[8])));
        out.add("Recovery " + (r[9] == null ? "not ready" : time(r[9])));
        var why = blank(Store.readDay(Store.dayKey(d)));
        out.add("Exertion " + (why == null ? time(r[10]) == null ? "ready" : time(r[10]) : "blank"));
        if (why != null) { out.add(why); }
        return out;
    }
}

class MorningView extends WatchUi.View {
    // 0 is the newest morning.
    var page = 0;

    function initialize() { View.initialize(); }

    function onUpdate(screen) {
        var dc = Draw.begin(screen);
        Draw.crumb(dc, "This morning");
        var rows = MorningPage.rows();
        if (DEMO != null) { System.println("Raring demo draw light=" + Draw.light + " page=this-morning"); }
        if (rows.size() == 0) {
            Draw.centre(dc, 130, "Nothing yet", 22, Draw.grey);
            return;
        }
        if (page >= rows.size()) { page = rows.size() - 1; }
        var lines = MorningPage.lines(rows[rows.size() - 1 - page], PersonalReads.today(Nav.now()));
        for (var i = 0; i < lines.size(); i++) {
            Draw.centre(dc, 70 + 18 * i, lines[i], i == 0 ? 18 : 16, i == 0 ? Draw.grey : Draw.ink);
        }
    }

    function turn(by) {
        var n = MorningPage.rows().size();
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

    function onBack() as Boolean {
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
        return true;
    }
}
