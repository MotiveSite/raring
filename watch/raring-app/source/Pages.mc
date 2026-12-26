import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
using ForegroundTimers as Timer;
import Toybox.WatchUi;

// Paints the pages, the morning update and the weekly review. Plan builds
// what each says, so the watch shows the words the tests read. The dashboard
// is the first page and the app's home.
module Pages {
    const LOOP = [:dashboard, :today, :stress, :sleep, :week, :trends, :bigger];
    // Up and Down step through the kinds the dots show. This evening is the
    // only conditional stop and never changes the order of the others.
    function loop(c) {
        if (!Nav.eveningAvailable(c)) { return LOOP; }
        var eveningOrder = LOOP.slice(0, null);
        eveningOrder.add(:evening);
        return eveningOrder;
    }

    // Pushes a page over the one showing; Back returns to it.
    function open(id) {
        var v = new PageView(id);
        v.pushed = true;
        Nav.open(v, new PageDelegate(v));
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
        if (id == :today) { return Plan.summary(c, plan(:made, c)); }
        if (id == :made) { return Plan.made(c); }
        if (id == :sleepHistory) { return SleepStory.history(c); }
        if (id == :evening) { return Plan.evening(c); }
        if (id == :week) { return Plan.week(c); }
        if (id == :trends) { return Plan.trends(c); }
        if (id == :bigger) { return Plan.bigger(c); }
        return Plan.morning(c);
    }

    // Paints page `id`; returns how many of its rows didn't fit below `top`.
    function draw(dc, id, c, top) {
        if (id == :dashboard) { dashboard(dc, c); }
        else if (id == :today) { today(dc, c); }
        else if (id == :sleep) { SleepStory.tonight(dc, c); }
        else if (id == :sleepHistory) { SleepStory.timing(dc, c); }
        else if (id == :evening) { evening(dc, c); }
        else if (id == :week) { week(dc, c); }
        else if (id == :trends) { trends(dc, c); }
        else if (id == :bigger) { bigger(dc, c); }
        else if (id == :morning) { return morning(dc, c, top); }
        else if (id == :made) { return made(dc, c, top); }
        return 0;
    }

    // Today: Exertion large, where it stands against the aim, and the bar
    // with the aim over it, its fill made of what went into it.
    function today(dc, c) {
        var t = plan(:today, c);
        Draw.centre(dc, 40, "TODAY", 22, Draw.grey);
        var e = t[:e];
        Draw.centre(dc, 104, e == null ? "--" : e.toString(), 64, e == null ? Draw.grey : Draw.ex);
        Draw.centre(dc, 133, t[:aim], 24, t[:sick] ? Draw.grey : Draw.ink);
        var x = 36;
        var y = 150;
        var w = 188;
        var h = 14;
        dc.setColor(Draw.track, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(x, y, w, h);
        // One piece for each part, a 2 px gap after all but the last.
        var parts = t[:parts];
        var from = 0;
        var pieces = 0;
        for (var i = 0; i < parts.size(); i++) {
            if (parts[i][:share] <= 0) { continue; }
            var to = from + parts[i][:share];
            var left = x + w * from / 100;
            var right = x + w * to / 100 - (to < e ? 2 : 0);
            dc.setColor(Draw.shade(pieces), Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(left, y, right > left ? right - left : 1, h);
            pieces++;
            from = to;
        }
        if (t[:lo] != null) {
            dc.setColor(t[:prov] ? Draw.grey : Draw.ink, Graphics.COLOR_TRANSPARENT);
            dc.setPenWidth(2);
            dc.drawRectangle(x + w * t[:lo] / 100, y - 5, w * (t[:hi] - t[:lo]) / 100, h + 10);
            dc.setPenWidth(1);
        }
        var every = t[:every];
        if (plan(:sleep, c)[:bed] != null) {
            Draw.centre(dc, 186, t[:workouts], 22, Draw.ink);
            Draw.centre(dc, 205, every, 16, Draw.grey);
            Draw.centre(dc, 226, "Plan tonight ›", 17, Draw.ink);
            return;
        }
        Draw.centre(dc, 194, t[:workouts], 26, Draw.ink);
        if (every == null) { return; }
        if (Draw.width(dc, every, 22) <= Draw.room(217, 22)) {
            Draw.centre(dc, 217, every, 22, Draw.grey);
        } else {
            var lines = Draw.split(every);
            for (var i = 0; i < lines.size(); i++) { Draw.centre(dc, 217 + 21 * i, lines[i], 22, Draw.grey); }
        }
    }

    // What made Exertion: a row for each part, the points it added in a
    // column on the left, then the sport, its name and when and how long.
    // Three rows show; returns how many didn't fit below `top`.
    function made(dc, c, top) {
        var m = plan(:made, c);
        Draw.centre(dc, 44, "WHAT MADE " + (m[:total] == null ? "--" : m[:total].toString()), 14, Draw.grey);
        var rows = m[:rows];
        var shown = rows.size() - top < 3 ? rows.size() - top : 3;
        for (var i = 0; i < shown; i++) {
            var r = rows[top + i];
            var y = 82 + 50 * i;
            var pts = r[:pts];
            Draw.text(dc, 72, y, pts == null ? "–" : "+" + pts.toString(), 18, pts == null ? Draw.grey : Draw.ex, Graphics.TEXT_JUSTIFY_RIGHT);
            if (!r[:every]) { Draw.sport(dc, r[:kind], 88, y - 6, Draw.ink); }
            Draw.text(dc, 102, y, r[:name], 18, Draw.ink, Graphics.TEXT_JUSTIFY_LEFT);
            Draw.text(dc, 102, y + 20, r[:when], 14, Draw.grey, Graphics.TEXT_JUSTIFY_LEFT);
        }
        if (rows.size() > 3) { Draw.centre(dc, 236, (top + 1).toString() + "–" + (top + shown).toString() + " of " + rows.size().toString(), 14, Draw.grey); }
        return rows.size() - top - shown;
    }

    // The evening update: effort against the aim, beside Recovery when
    // there is one, then the bedtime and the day's Zone 2 credit.
    function evening(dc, c) {
        var t = plan(:evening, c);
        Draw.crumb(dc, "This evening");
        Draw.centre(dc, 78, t[:head], 30, t.hasKey(:state) && !t[:sick] ? Draw.aimColour(t[:state], t[:prov]) : Draw.ink);
        var e = t[:e] == null ? "--" : t[:e].toString();
        var eColour = t[:e] == null ? Draw.grey : Draw.ex;
        if (t[:rec] != null) {
            hero(dc, 80, 138, t[:rec].toString(), 58, Draw.recColour(t[:rec]), "Recovery");
            hero(dc, 180, 138, e, 58, eColour, "Exertion");
        } else {
            hero(dc, 130, 138, e, 64, eColour, "Exertion");
        }
        Draw.centre(dc, 184, t[:line], 20, Draw.grey);
        var more = Plan.workouts(c[:dd]);
        Draw.centre(dc, 208, more[0], 20, Draw.ink);
        Draw.centre(dc, 230, more[1], 18, Draw.grey);
    }

    // A large reading with its name in capitals under it.
    function hero(dc, cx, y, v, px, colour, name) {
        Draw.text(dc, cx, y, v, px, colour, Graphics.TEXT_JUSTIFY_CENTER);
        Draw.text(dc, cx, y + 22, name.toUpper(), 18, Draw.grey, Graphics.TEXT_JUSTIFY_CENTER);
    }

    // Each goal on its own line: name, count against target, and its bar;
    // a goal met turns green.
    function week(dc, c) {
        var w = plan(:week, c);
        Draw.crumb(dc, w[0][:sick] ? "Goals paused" : "This week");
        var unread = false;
        var x = Draw.inset(86 + 48 * (w.size() - 1) + 12, 24);
        var green = Draw.good;
        for (var i = 0; i < w.size(); i++) {
            var g = w[i];
            var y = 86 + 48 * i;
            var met = g[:on] && g[:done] >= g[:target];
            var value = g[:text];
            var px = 24;
            while (px > 18 && Draw.width(dc, g[:name], px) + 10 + Draw.width(dc, value, px) > 260 - 2 * x) { px -= 1; }
            Draw.text(dc, x, y, g[:name], px, g[:on] ? Draw.ink : Draw.grey, Graphics.TEXT_JUSTIFY_LEFT);
            // Words this size take no hue: the bar carries met (green).
            Draw.text(dc, 260 - x, y, value, px, g[:on] ? Draw.ink : Draw.grey, Graphics.TEXT_JUSTIFY_RIGHT);
            if (!g[:on]) { continue; }
            // A paused goal's bar is grey: nothing is to be caught up.
            var colour = met ? green : g[:paused] ? Draw.grey : Draw.ex;
            if (g[:boxes]) { Draw.boxes(dc, x, y + 8, 260 - 2 * x, 7, g[:done], g[:target], colour); }
            else { Draw.bar(dc, x, y + 8, 260 - 2 * x, 7, g[:frac], colour); }
            if (g[:unread] > 0) { unread = true; }
        }
        // Each goal counts unread workouts its own way, so one workout can
        // be unread for two goals: no number.
        if (unread) { Draw.centre(dc, 226, "Workouts not read", 18, Draw.grey); }
    }

    // Each closed day's Exertion, with next morning's Recovery on the same scale.
    function trends(dc, c) {
        var days = plan(:trends, c);
        var step = 32;
        var first = 130 - 3 * step;
        var base = 111;
        var h = 48;
        Draw.centre(dc, 47, "LAST 7 DAYS", 23, Draw.ink);
        dc.setColor(Draw.track, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(first - 12, base, 6 * step + 24, 2);
        var estimates = false;
        for (var i = 0; i < days.size(); i++) {
            var cx = first + i * step;
            var day = days[i];
            var e = day[:e];
            var bh = e == null ? 3 : h * e / 100.0;
            if (bh < 3) { bh = 3; }
            dc.setColor(e == null ? Draw.track : Draw.ex, Graphics.COLOR_TRANSPARENT);
            if (day[:est]) {
                estimates = true;
                dc.drawRectangle(cx - 9, base - bh, 18, bh);
            } else {
                dc.fillRectangle(cx - 9, base - bh, 18, bh);
            }
        }
        // Paint the line first so it does not cross over the dots.
        var px = null;
        var py = null;
        dc.setColor(Draw.ink, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(2);
        for (var i = 0; i < days.size(); i++) {
            var r = days[i][:rec];
            if (r == null) { continue; }
            var cx = first + i * step;
            var y = base - h * r / 100.0;
            if (px != null) { dc.drawLine(px, py, cx, y); }
            px = cx;
            py = y;
        }
        dc.setPenWidth(1);
        for (var i = 0; i < days.size(); i++) {
            var cx = first + i * step;
            var day = days[i];
            var r = day[:rec];
            var colour = r == null ? Draw.grey : Draw.recColour(r);
            if (r != null) {
                dc.setColor(colour, Graphics.COLOR_TRANSPARENT);
                dc.fillCircle(cx, base - h * r / 100.0, 5);
            }
            Draw.text(dc, cx, 136, day[:name], 21, i == days.size() - 1 ? Draw.ink : Draw.grey, Graphics.TEXT_JUSTIFY_CENTER);
            trendNumber(dc, cx, 160, step - 2, day[:e], day[:e] == null ? Draw.grey : Draw.ex);
            trendNumber(dc, cx, 182, step - 2, r, colour);
        }
        var legendSize = 20;
        if (Draw.amoled) {
            while (legendSize > 16 && Draw.width(dc, "EXERTION", legendSize) + 10
                + Draw.width(dc, "RECOVERY", legendSize) > Draw.room(205, legendSize)) { legendSize--; }
        }
        Draw.runs(dc, 205, [["EXERTION", legendSize, Draw.ex], 10, ["RECOVERY", legendSize, Draw.good]], 130);
        if (estimates) { Draw.centre(dc, 229, "Outline = est.", 19, Draw.grey); }
    }

    function trendNumber(dc, x, y, width, value, colour) {
        var text = value == null ? "–" : value.toString();
        var size = 24;
        var floor = value == 100 ? 18 : 22;
        while (size > floor && Draw.width(dc, text, size) > width) { size--; }
        Draw.text(dc, x, y, text, size, colour, Graphics.TEXT_JUSTIFY_CENTER);
    }

    // The colour of a change: green better, amber worse, grey none.
    function mood(m) { return m > 0 ? Draw.good : m < 0 ? Draw.caution : Draw.grey; }

    const DASHBOARD_SPLIT_X = 98;
    const DASHBOARD_RULE_Y = 124;

    // The dashboard, with the same layout as Raring Face: Exertion's column
    // with the aim over it on the left; Recovery with last night's readings
    // on the right; under a rule, what is left of each week goal.
    function dashboard(dc, c) {
        var t = plan(:dashboard, c);
        var top = 40;
        var bottom = 220;
        var x = 81;
        var w = 10;
        dc.setColor(Draw.track, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(x, top, w, bottom - top);
        var e = t[:e];
        if (e != null && e > 0) {
            var fy = bottom - (bottom - top) * e / 100.0;
            dc.setColor(Draw.ex, Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(x, fy, w, bottom - fy);
        }
        if (t[:lo] != null) {
            var yh = bottom - (bottom - top) * t[:hi] / 100.0;
            var yl = bottom - (bottom - top) * t[:lo] / 100.0;
            dc.setColor(t[:prov] == true ? Draw.grey : Draw.ink, Graphics.COLOR_TRANSPARENT);
            dc.setPenWidth(2);
            dc.drawRectangle(x - 4, yh, w + 8, yl - yh);
            dc.setPenWidth(1);
        }
        var score = e == null ? "--" : e.toString();
        var scoreSize = 42;
        // Keep the three-digit score clear of the page dots with the wider AMOLED font.
        if (Draw.amoled && e == 100) {
            while (scoreSize > Draw.LEAST && Draw.width(dc, score, scoreSize) > 66 - Draw.inset(120, scoreSize)) {
                scoreSize--;
            }
        }
        Draw.text(dc, 66, 120, score, scoreSize, e == null ? Draw.grey : Draw.ex, Graphics.TEXT_JUSTIFY_RIGHT);
        var left = t[:left];
        if (t[:sick]) {
            // "Sick" in ink, then the usual band under it in grey, over three lines.
            Draw.text(dc, 66, 156, left[0], 20, Draw.ink, Graphics.TEXT_JUSTIFY_RIGHT);
            for (var i = 1; i < left.size(); i++) { Draw.text(dc, 66, 156 + 18 * i, left[i], 14, Draw.grey, Graphics.TEXT_JUSTIFY_RIGHT); }
        } else if (left != null) {
            var quiet = t[:quiet];
            var learning = left[1] != null && left[1].equals("learning");
            // The wider learning line stays above the last dot and beside the aim box.
            Draw.text(dc, learning ? 70 : 66, learning ? 142 : 158, left[0], learning ? 22 : quiet ? 18 : 20, quiet ? Draw.grey : Draw.ink, Graphics.TEXT_JUSTIFY_RIGHT);
            var labelSize = learning ? 18 : 14;
            if (learning) {
                while (labelSize > Draw.LEAST && Draw.width(dc, left[1], labelSize) > 74 - (130 - Draw.room(163, labelSize) / 2)) {
                    labelSize--;
                }
            }
            Draw.text(dc, learning ? 74 : 66, learning ? 163 : 176, left[1], labelSize, Draw.grey, Graphics.TEXT_JUSTIFY_RIGHT);
        }
        dashboardNight(dc, t);
        dc.setColor(Draw.track, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(DASHBOARD_SPLIT_X, DASHBOARD_RULE_Y, 136, 2);
        var rows = t[:rows];
        var paused = t[:paused];
        if (rows.size() == 0) {
            Draw.text(dc, 166, 168, paused ? "Goals paused" : "Weekly goals off", 18, Draw.grey, Graphics.TEXT_JUSTIFY_CENTER);
            return;
        }
        var leftEdge = DASHBOARD_SPLIT_X;
        var rightEdge = 222;
        var y0 = 176 - 15 * (rows.size() - 1);
        var step = 30;
        if (paused) {
            // "Goals paused" takes a line between the rule and the rows, which close up under it.
            Draw.text(dc, leftEdge, 140, "Goals paused", 16, Draw.grey, Graphics.TEXT_JUSTIFY_LEFT);
            step = 25;
            y0 = 209 - step * (rows.size() - 1);
        }
        var barHeight = paused ? 3 : 5;
        for (var i = 0; i < rows.size(); i++) {
            var r = rows[i];
            var y = y0 + step * i;
            // Keep the bars aligned. A long amount can use space beyond its
            // bar, up to the curve at its baseline (the amounts have no descenders).
            var amountX = rightEdge;
            var size = paused ? 20 : 22;
            var amount = r[:text];
            while (amount != null && size > 16) {
                var need = leftEdge + Draw.width(dc, r[:name], size) + 8 + Draw.width(dc, amount, size);
                if (need <= rightEdge) { break; }
                if (size == 20) {
                    var limit = 130 + Draw.room(y, 0) / 2;
                    if (!Draw.amoled || need <= limit) {
                        amountX = need < limit ? need : limit;
                        break;
                    }
                }
                size--;
            }
            Draw.text(dc, leftEdge, y, r[:name], size, Draw.ink, Graphics.TEXT_JUSTIFY_LEFT);
            Draw.text(dc, amountX, y, amount, size, r[:met] ? Draw.good : Draw.grey, Graphics.TEXT_JUSTIFY_RIGHT);
            var colour = r[:met] ? Draw.good : r[:paused] ? Draw.grey : Draw.ex;
            // Leave a gap below descenders and above the next label.
            if (r[:boxes]) { Draw.boxes(dc, leftEdge, y + 6, rightEdge - leftEdge, barHeight, r[:done], r[:target], colour); }
            else { Draw.bar(dc, leftEdge, y + 6, rightEdge - leftEdge, barHeight, r[:frac], colour); }
        }
    }

    function dashboardNight(dc, t) {
        var left = DASHBOARD_SPLIT_X;
        var rec = t[:rec];
        var word = t[:word];
        var score = rec == null ? "--" : rec.toString();
        var x = left + 8;
        var wordSize = 21;
        var wordY = 69;
        var gap = 4;
        var scoreSize = 46;
        var scoreWidth = Draw.width(dc, score, scoreSize);
        if (word != null) {
            // Leave room for the Start arc. A wider system font may need a
            // smaller score even at the smallest status-label size.
            while (true) {
                var right = 130 + Draw.room(wordY, wordSize) / 2 - 6;
                var start = right - scoreWidth - gap - Draw.width(dc, word, wordSize);
                if (start >= left || scoreSize == 40) {
                    if (start < x) { x = start < left ? left : start; }
                    break;
                }
                if (wordSize > 18) { wordSize--; }
                else { scoreSize--; scoreWidth = Draw.width(dc, score, scoreSize); }
            }
        }
        Draw.text(dc, x, rec == null ? 60 : wordY, score, scoreSize, rec == null ? Draw.grey : Draw.recColour(rec), Graphics.TEXT_JUSTIFY_LEFT);
        Draw.text(dc, x + scoreWidth + gap, wordY, word, wordSize, Draw.ink, Graphics.TEXT_JUSTIFY_LEFT);

        var reads = t[:reads];
        var firstY = 90;
        if (reads.size() == 0 && t[:missing] != null) {
            Draw.text(dc, x, 87, t[:missing], 16, Draw.ink, Graphics.TEXT_JUSTIFY_LEFT);
            Draw.text(dc, x, 110, t[:sleep] == null ? t[:checked] : t[:sleep], 15, Draw.grey, Graphics.TEXT_JUSTIFY_LEFT);
            return;
        }
        if (t[:status] != null && t[:missing] == null) {
            var lines = Draw.split(t[:status]);
            for (var i = 0; i < lines.size(); i++) { Draw.text(dc, x, firstY + 26 * i, lines[i], 18, Draw.ink, Graphics.TEXT_JUSTIFY_LEFT); }
            return;
        }
        // Right-align both readings against the widest one, then start both
        // changes at the same x. Measure the width from the first row's curve.
        if (reads.size() == 0) { return; }
        var detailSize = 21;
        var readSize = 25;
        var valueEnd = left;
        while (true) {
            var labelWidth = 0;
            var valueWidth = 0;
            var changeWidth = 0;
            for (var i = 0; i < reads.size(); i++) {
                var r = reads[i];
                var lw = Draw.width(dc, r[0], detailSize);
                var vw = Draw.width(dc, r[1], readSize);
                var cw = r[2] == null ? 0 : Draw.width(dc, r[2][0], detailSize);
                if (lw > labelWidth) { labelWidth = lw; }
                if (vw > valueWidth) { valueWidth = vw; }
                if (cw > changeWidth) { changeWidth = cw; }
            }
            valueEnd = left + labelWidth + 8 + valueWidth;
            if (detailSize == 18 || valueEnd + 8 + changeWidth <= 130 + Draw.room(firstY, readSize) / 2) { break; }
            detailSize--;
            readSize--;
        }
        for (var i = 0; i < reads.size(); i++) {
            var y = firstY + 26 * i;
            var r = reads[i];
            Draw.text(dc, left, y, r[0], detailSize, Draw.grey, Graphics.TEXT_JUSTIFY_LEFT);
            Draw.text(dc, valueEnd, y, r[1], readSize, Draw.ink, Graphics.TEXT_JUSTIFY_RIGHT);
            if (r[2] != null) { Draw.text(dc, valueEnd + 8, y, r[2][0], detailSize, mood(r[2][1]), Graphics.TEXT_JUSTIFY_LEFT); }
        }
        if (reads.size() == 1 && t[:missing] != null) { Draw.text(dc, x, 115, t[:missing], 16, Draw.grey, Graphics.TEXT_JUSTIFY_LEFT); }
    }

    // Running VO2 max over six months as bars, resting heart rate and HRV
    // as lines, and Garmin's fitness age beside its 30-day direction.
    function bigger(dc, c) {
        var b = plan(:bigger, c);
        var vo = b[:vo];
        Draw.centre(dc, 36, "VO2 MAX", 24, Draw.ink);
        Draw.text(dc, 95, 100, vo[:v] == null ? "--" : vo[:v].toString(), 58, vo[:v] == null ? Draw.grey : Draw.ink, Graphics.TEXT_JUSTIFY_RIGHT);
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
            var colour = r[:v] == null ? Draw.grey : Draw.ink;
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
            Draw.text(dc, cx, baseline, value, size, v == null ? Draw.grey : Draw.ink, Graphics.TEXT_JUSTIFY_CENTER);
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
        dc.setColor(Draw.grey, Graphics.COLOR_TRANSPARENT);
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

    // Last night: Recovery large when there is one, then each reading the
    // watch had, beside its usual. Rows past the screen scroll.
    function morning(dc, c, top) {
        Draw.crumb(dc, "Last night");
        var rows = plan(:morning, c);
        var lines = [];
        var y = 84;
        if (PersonalAppHost.WAITING.equals(PersonalAppHost.status(c[:now]))) {
            lines.add([Plan.missingNight(c[:dd]), null, Draw.ink]);
            lines.add([Plan.nightChecked(c), null, Draw.grey]);
            lines.add(["Sync in Garmin Connect", null, Draw.grey]);
        }
        for (var i = 0; rows != null && i < rows.size(); i++) {
            var r = rows[i];
            if (r[3] == :recovery) {
                hero(dc, 130, 104, r[1], 50, Draw.recColour(c[:dd]["rc"]), "Recovery");
                y = 150;
                continue;
            }
            if (r[3] == :suggest) {
                lines.add([r[0], null, Draw.caution]);
                continue;
            }
            lines.add([r[0], r[1], r[3] == :debt ? Draw.debtColour(r[4]) : Draw.ink]);
            if (r[2] != null) {
                if (r[3] == :debt) { lines.add([r[2], null, Draw.grey]); }
                else { lines.add(["usual", r[2].substring(6, null), Draw.grey]); }
            }
        }
        var fit = (216 - y) / 22 + 1;
        var shown = lines.size() - top < fit ? lines.size() - top : fit;
        var x = Draw.inset(y + 22 * (shown - 1) + 4, 20);
        for (var i = 0; i < shown; i++) {
            var l = lines[top + i];
            // The suggestion stands alone, centred, in amber.
            if (l[1] == null) { Draw.centre(dc, y + 22 * i, l[0], 20, l[2]); } else { Draw.pair(dc, x, y + 22 * i, l[0], l[1], 20, l[2]); }
        }
        return lines.size() - top - shown;
    }
}

class PageView extends WatchUi.View {
    const CHECK_IN_Y = 223;
    var id;
    // Whether the page was pushed over another, so Back pops it. The first
    // page isn't: Back goes to the dashboard, and from there leaves the app.
    var pushed = false;
    private var _top = 0;
    private var _more = 0;
    private var _asked = false;
    private var _weightAction = null;
    private var _windEvening = null;
    private var _windBed = null;
    private var _windWake = null;
    var windTimer = null;
    private var _windAt = null;
    // Set once the schedule has borne out the Wind down plan now open.
    private var _windRead = false;
    var stressSession = null;
    const SLEEP_PAGES = ["Tonight", "7 nights"];
    const STRESS_PAGES = ["Now", "Details", "Movement"];
    var side = 0;
    private var _fromToday = false;

    function initialize(page) {
        View.initialize();
        id = page;
        // Demo shots of a list scrolled down or a particular sibling.
        if (DEMO != null && DEMO["top"] instanceof Number) { _top = DEMO["top"]; }
        if (DEMO != null && id == :sleep && DEMO["side"] == 1) { side = 1; }
    }

    function pageNames() {
        if (id == :sleep) { return SLEEP_PAGES; }
        if (id == :stress && (side != 0 || Stress.hasPages())) { return STRESS_PAGES; }
        return null;
    }

    function openPages(names) {
        var menu = new WatchUi.Menu2({:title => id == :sleep ? "Sleep" : "Stress"});
        for (var i = 0; i < names.size(); i++) {
            menu.addItem(new WatchUi.MenuItem(names[i], null, i, null));
        }
        menu.setFocus((side + 1) % names.size());
        Nav.open(menu, new SiblingPicker(self));
    }

    function selectSide(next) {
        if (windShown()) { return false; }
        var c = Nav.pageContext();
        if (inputBlocked(c, Pages.loop(c))) { return true; }
        var names = pageNames();
        if (names == null || next < 0 || next >= names.size()) { return names != null; }
        leaveWind();
        side = next;
        WatchUi.requestUpdate();
        return true;
    }

    function nextSide() { return selectSide(side + 1); }

    private function openSleepFromToday() {
        id = :sleep;
        side = 0;
        _fromToday = true;
        WatchUi.requestUpdate();
    }

    // Opening the app catches up on what the watch kept and, once, shows a
    // morning or evening update that is due.
    function onShow() {
        if (!pushed) { Nav.catchUp(); }
        // A demo shot of the menu: the dashboard, then the menu over it, once.
        if (DEMO != null && DEMO["menu"] == true && !pushed && !_asked) {
            _asked = true;
            Menu.open();
            System.println("Raring demo draw light=" + Draw.light + " page=menu");
            return;
        }
        var c = Nav.pageContext();
        if (reviewDue(c) || pushed) { return; }
        if (Nav.takeStressLaunch()) {
            leaveWind();
            id = :stress;
            side = 0;
            _fromToday = false;
            WatchUi.requestUpdate();
        }
        if (id == :stress) { _asked = true; }
        var data = Nav.takeReminder(c);
        if (data != null) { openReminder(data); }
        if (_asked || (DEMO != null && DEMO["autoEvening"] != true)) { return; }
        _asked = true;
        var due = Nav.dueUpdate(c);
        if (due == :evening) {
            id = :evening;
            WatchUi.requestUpdate();
        } else if (due == :morning && DEMO == null) {
            Pages.markUpdate(c, "mu");
            Pages.open(:morning);
        }
    }

    function openReminder(data) {
        id = :sleep;
        side = 0;
        _fromToday = false;
        _windEvening = data[1];
        _windBed = data[2];
        _windWake = data[3];
        _windRead = false;
        _asked = true;
    }

    function openWind(c) {
        var evening = Bed.evening(c[:now], c[:tz]);
        var p = WindDown.plan(evening, c);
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

    private function stopStress() {
        if (stressSession != null) { stressSession.stop(); }
    }

    private function stress(c) {
        if (stressSession == null) {
            stressSession = new Stress.Session();
            if (DEMO != null && DEMO["stressFixture"] == true) { stressSession.result = Demo.stress(c); }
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

    private function windShown() { return _windEvening != null && _windRead; }

    private function leaveWind() {
        _windEvening = null;
        stopWindTimer();
    }

    private function refreshWind(c) {
        if (_windEvening == null) { return null; }
        var p = WindDown.plan(_windEvening, c);
        if (p != null) { SleepStory._emptyAt = null; }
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
        return c[:now] < _windBed && Bed.evening(c[:now], c[:tz]) == _windEvening && !Snap.sick() && SleepStory.doubted(c[:now]);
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

    private function expireEvening(loop) {
        if (id != :evening || loop.indexOf(id) >= 0) { return false; }
        id = :dashboard;
        return true;
    }

    // An input that returns from an expired evening is handled there; it
    // doesn't also act on the newly visible Dashboard.
    private function inputBlocked(c, loop) {
        if ((id == :evening || loop.indexOf(id) >= 0) && reviewDue(c)) { return true; }
        if (!expireEvening(loop)) { return false; }
        WatchUi.requestUpdate();
        return true;
    }

    // Up and Down loop through the available pages or scroll a detail list.
    function turn(d) {
        var c = Nav.pageContext();
        var loop = Pages.loop(c);
        if (inputBlocked(c, loop)) { return true; }
        var i = loop.indexOf(id);
        if (i < 0) {
            var n = _top + d;
            if (n < 0 || (d > 0 && _more <= 0)) { return true; }
            _top = n;
        } else {
            leaveWind();
            id = loop[(i + d + loop.size()) % loop.size()];
            side = 0;
            _fromToday = false;
        }
        WatchUi.requestUpdate();
        return true;
    }

    // Back goes to the dashboard; from the dashboard it leaves the app. A
    // page pushed over another, such as an update, goes back to what is under it.
    function back() {
        if (id == :dashboard) { return false; }
        var c = Nav.pageContext();
        var loop = Pages.loop(c);
        if ((id == :evening || _windEvening != null) && inputBlocked(c, loop)) { return true; }
        if (side > 0) { return selectSide(side - 1); }
        if (_fromToday) {
            leaveWind();
            _fromToday = false;
            id = :today;
            WatchUi.requestUpdate();
            return true;
        }
        if (!pushed && loop.indexOf(id) >= 0) { return home(); }
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
        return true;
    }

    private function home() {
        leaveWind();
        stopStress();
        id = :dashboard;
        side = 0;
        _fromToday = false;
        WatchUi.requestUpdate();
        return true;
    }

    // Start on the dashboard opens the menu. Start on Today opens what made its
    // Exertion. Start opens the picker on multipage kinds and edits goals on Week.
    // On an update or the Exertion list Start is done with it.
    function start() {
        var c = Nav.pageContext();
        var loop = Pages.loop(c);
        if (inputBlocked(c, loop)) { return true; }
        if (id == :evening) { return home(); }
        if (id == :dashboard) {
            push(:menu);
        } else if (id == :week) {
            var v = new ReviewView(false);
            Nav.open(v, new ReviewDelegate(v));
        } else if (id == :sleep) {
            var shown = windShown();
            leaveWind();
            if (shown) { WatchUi.requestUpdate(); }
            else { openPages(SLEEP_PAGES); }
        } else if (id == :today) {
            if (Pages.plan(:made, c)[:rows].size() > 0) { push(:made); }
            else if (Pages.plan(:sleep, c)[:bed] != null) { openSleepFromToday(); }
        } else if (id == :stress) {
            var names = pageNames();
            if (names != null) { openPages(names); }
        } else if (loop.indexOf(id) < 0) {
            WatchUi.popView(WatchUi.SLIDE_RIGHT);
        }
        return true;
    }

    // A tap does what Start does, except on the dashboard, where it opens
    // the page of the reading it lands on: Exertion's column, number and
    // what is left to the aim open Today; Recovery and its readings open
    // Last night (or the Garmin account's page when they aren't there to
    // open); the goals open Week.
    function tap(x, y) {
        if ((id == :sleep && !windShown()) || id == :stress) {
            var names = pageNames();
            if (names == null || y < 211 || y > 234 || x < 55 || x > 205) { return false; }
            var last = names.size() - 1;
            if (side == 0 || (side < last && x >= 112)) { return selectSide(side + 1); }
            return selectSide(side - 1);
        }
        if (id == :today && x >= 63 && x <= 197 && y >= 212 && y <= 237) {
            var c = Nav.pageContext();
            if (inputBlocked(c, Pages.loop(c))) { return true; }
            if (Pages.plan(:sleep, c)[:bed] != null) { openSleepFromToday(); return true; }
        }
        if (id != :dashboard) { return start(); }
        var c = Nav.context();
        if (reviewDue(c)) { return true; }
        var dx = x - 130;
        var dy = y - 130;
        if (dx * dx + dy * dy > 130 * 130) { return false; }
        if (_weightAction != null && x >= 73 && x <= 187 && y >= CHECK_IN_Y && y <= CHECK_IN_Y + 22) {
            Weight.openCheck();
            WatchUi.requestUpdate();
            return true;
        }
        if (x < Pages.DASHBOARD_SPLIT_X) {
            id = :today;
            WatchUi.requestUpdate();
        } else if (y < Pages.DASHBOARD_RULE_Y) {
            if (Pages.plan(:morning, c) != null || PersonalAppHost.WAITING.equals(PersonalAppHost.status(c[:now]))) {
                push(:morning);
            } else if (PersonalAppHost.status(c[:now]) != null) {
                push(:garmin);
            }
        } else {
            id = :week;
            WatchUi.requestUpdate();
        }
        return true;
    }

    // Puts what made Exertion, the Last night page, the menu or the Garmin
    // account's page over this one.
    function push(which) {
        if (which == :morning || which == :made) {
            Pages.open(which);
        } else if (which == :menu) {
            Menu.open();
        } else {
            PersonalAppHost.openAccount(null);
        }
    }

    function onUpdate(screen) {
        var c = Nav.pageContext();
        if ((id == :evening || _windEvening != null || side != 0) && reviewDue(c)) { return; }
        var loop = Pages.loop(c);
        expireEvening(loop);
        if (id == :evening) { Pages.markUpdate(c, "eu"); }
        var wind = refreshWind(c);
        var dc = Draw.begin(screen);
        if (wind != null) {
            WindDown.draw(dc, wind);
        } else if (id == :stress) {
            var s = stress(c);
            if (side == 1) { Stress.today(dc, s, c); }
            else if (side == 2) { Stress.movement(dc, s, c); }
            else { Stress.now(dc, s, c); }
        } else {
            _more = Pages.draw(dc, id == :sleep && side == 1 ? :sleepHistory : id, c, _top);
            // Only prepare Stress once a page has painted. Dashboard leaves
            // startup catch-up alone; Today also works during catch-up.
            if (id == :today || (id == :dashboard && Nav.boot == null && DEMO == null)) { stress(c); }
            else { stopStress(); }
        }
        var at = loop.indexOf(id);
        if (at >= 0) { Draw.dots(dc, loop.size(), at); }
        var tabs = wind == null ? pageNames() : null;
        if (tabs != null) {
            Draw.pageTabs(dc, tabs, side);
            Draw.startHint(dc);
        } else if (id == :week || id == :dashboard) { Draw.startHint(dc); }
        else if (id != :stress && (_more > 0 || _top > 0)) { Draw.scroll(dc, _top, _top + _more + 1); }
        // The first dashboard frame and the collector do not load Weight's cache.
        _weightAction = id == :dashboard && Nav.boot == null ? Weight.dashboard(c[:now]) : null;
        if (_weightAction != null) {
            Draw.ring(dc, 73, CHECK_IN_Y, 114, 22);
            Draw.centre(dc, CHECK_IN_Y + 16, Weight.dashboardLabel(_weightAction), 15, Draw.ink);
            if (DEMO != null) { System.println("Raring demo dashboard weight " + Weight.dashboardLabel(_weightAction)); }
        }
        if (DEMO != null) {
            var stats = System.getSystemStats();
            var names = {:dashboard => "dashboard", :today => "today", :sleep => "sleep", :week => "week", :trends => "trends", :bigger => "bigger",
                :morning => "morning", :evening => "evening", :made => "made", :stress => "stress"};
            var pageName = wind != null ? "winddown" : names[id];
            if (id == :sleep && side == 1) { pageName = "sleep-history"; }
            if (id == :stress && side > 0) { pageName = side == 1 ? "stress-today" : "stress-movement"; }
            System.println("Raring demo draw light=" + Draw.light + " page=" + pageName + " memory=" + stats.usedMemory + "/" + stats.totalMemory);
        }
    }
}

class PageDelegate extends WatchUi.BehaviorDelegate {
    private var _view;
    function initialize(view) { BehaviorDelegate.initialize(); _view = view; }
    function onNextPage() { return _view.turn(1); }
    function onPreviousPage() { return _view.turn(-1); }
    function onSwipe(evt) {
        // Mapped page behaviors are consumed above; handle raw vertical
        // swipes on the loop without changing detail-list gestures.
        if (_view.id == :morning || _view.id == :made) { return false; }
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
// first setup) it opens on the goals. The goals list is also the editor Start
// opens from the Week page, where saving returns to that page.
//
// On the goals, Up and Down move between them and Start edits the one in
// focus: Up and Down then change it and Start confirms. The last row keeps
// or saves the week. A tap edits the goal it lands on, or saves.
class ReviewView extends WatchUi.View {
    var at = 0;
    var results;
    private var _review;
    private var _original;
    private var _set;
    private var _editing = false;
    // The goals as they were when the edit in progress began.
    private var _before = null;
    // The width of the pill on screen, 0 while none is: a tap saves only
    // inside it.
    private var _pill = 0;
    // The week this screen opened for; Save is for that week only.
    private var _week;

    // The goal rows' baselines are ROW_Y + ROW_STEP * g; each row's band
    // runs from 27 px above its baseline to 9 below. The pill is PILL_Y to
    // PILL_Y + 36.
    const ROW_X = 34;
    const ROW_Y = 92;
    const ROW_STEP = 42;
    const PILL_Y = 194;

    function initialize(review) {
        View.initialize();
        _review = review;
        start();
        // Demo shots: the goals list, a row in focus, one being changed.
        if (DEMO != null && DEMO["focus"] instanceof Number) {
            results = false;
            at = DEMO["focus"];
            edit(DEMO["editing"] == true);
        }
    }

    // From the start: the week of today, its goals as kept, and for the
    // review last week's results first when there was a last week.
    private function start() {
        _week = Clock.weekStart(Nav.context()[:d]);
        _original = Goals.settings();
        _set = _original;
        results = _review && Goals.closedSettings() != null;
        at = 0;
        _editing = false;
        _pill = 0;
    }

    function move(d) {
        if (results) { return d > 0 ? pick() : true; }
        if (_editing) {
            _set = Goals.step(at, _set, -d);
        } else {
            at = (at + d + Goals.COUNT + 1) % (Goals.COUNT + 1);
        }
        WatchUi.requestUpdate();
        return true;
    }

    function pick() {
        if (results) {
            results = false;
            _pill = 0;
        } else if (at == Goals.COUNT) {
            return save();
        } else {
            edit(!_editing);
        }
        WatchUi.requestUpdate();
        return true;
    }

    private function edit(on) {
        _before = on ? _set : null;
        _editing = on;
        if (on) { _pill = 0; }
    }

    private function save() {
        var d = Nav.context()[:d];
        // A week that closed while this screen, or the Week page under the
        // editor, was open is reviewed first. The review starts over on it;
        // the editor goes back to the Week page, which returns to the
        // dashboard, which opens the review.
        if (Clock.weekStart(d) != _week || (!_review && Snap.reviewOwed(d) != null)) {
            if (!_review) {
                WatchUi.popView(WatchUi.SLIDE_RIGHT);
                return true;
            }
            start();
            WatchUi.requestUpdate();
            return true;
        }
        Goals.confirm(d, _set);
        Snap.refresh(Nav.now(), false);
        if (!_review) {
            WatchUi.popView(WatchUi.SLIDE_RIGHT);
            return true;
        }
        var p = Nav.entry(Nav.context());
        WatchUi.switchToView(p[0], p[1], WatchUi.SLIDE_LEFT);
        return true;
    }

    // Back undoes the edit in progress, then steps from the goals to the
    // results; from the review's first screen it leaves the app, and from
    // the editor it returns to the Week page unsaved.
    function back() {
        if (_editing) {
            _set = _before;
            edit(false);
        } else if (_review && !results && Goals.closedSettings() != null) {
            results = true;
            _pill = 0;
        } else {
            return false;
        }
        WatchUi.requestUpdate();
        return true;
    }

    // A tap on a goal edits it, or confirms it if it's the one being
    // edited; a tap on the pill saves. Rows split the gaps between them.
    function tap(x, y) {
        if (results) { return pick(); }
        var top = ROW_Y - 27 - (ROW_STEP - 36) / 2;
        if (y >= top && y < top + ROW_STEP * Goals.COUNT && x >= ROW_X - 10 && x <= 270 - ROW_X) {
            var row = (y - top) / ROW_STEP;
            var confirm = _editing && at == row;
            // Another goal while one is being changed drops that change, as Back does.
            if (_editing && !confirm) { _set = _before; edit(false); }
            at = row;
            edit(!confirm);
            WatchUi.requestUpdate();
        } else if (!_editing && onPill(x, y)) {
            at = Goals.COUNT;
            return save();
        }
        return true;
    }

    // Inside the pill on screen, its round ends included.
    private function onPill(x, y) {
        if (_pill == 0 || y < PILL_Y || y > PILL_Y + 36) { return false; }
        var dx = (x - 130).abs() - (_pill / 2 - 18);
        var dy = y - (PILL_Y + 18);
        return dx <= 0 || dx * dx + dy * dy <= 18 * 18;
    }

    private function changed() {
        for (var g = 0; g < Goals.COUNT; g++) {
            if (_set[g][0] != _original[g][0] || (_set[g][0] == 1 && _set[g][1] != _original[g][1])) { return true; }
        }
        return false;
    }

    function onUpdate(screen) {
        var dc = Draw.begin(screen);
        if (results) { lastWeek(dc); } else { goals(dc); }
        if (DEMO != null) { System.println("Raring demo draw light=" + Draw.light + " review at=" + at + " results=" + results); }
    }

    // How many goals were met, then each goal's count against its target;
    // goals the watch couldn't read well enough are named, not scored.
    private function lastWeek(dc) {
        var r = Plan.review(Nav.context());
        Draw.crumb(dc, "Last week");
        var all = r[:scored] > 0 && r[:met] == r[:scored];
        var green = Draw.good;
        var paused = r[:paused].size();
        // A week with every goal paused counts none of them.
        var head = r[:scored] == 0 && paused > 0 ? "Week paused" : r[:met] + " of " + r[:scored] + " met";
        Draw.centre(dc, 88, head, 34, all ? green : Draw.ink);
        // Goals the watch couldn't fully read, or that a sick day paused, are
        // listed in grey, uncounted.
        var unscored = r[:unscored].size();
        if (paused > 0) { Draw.centre(dc, 108, paused + " paused · sick", 18, Draw.grey); }
        else if (unscored > 0) { Draw.centre(dc, 108, unscored + " not fully read", 18, Draw.grey); }
        var rows = r[:rows];
        var y = 128;
        var x = Draw.inset(180, 22);
        for (var i = 0; i < rows.size(); i++) {
            // A closed week's goal is met (green) or short (amber), on a mark
            // before it: words this size take no hue.
            dc.setColor(rows[i][:status] == Goals.MET ? green : Draw.caution, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(x + 5, y - 7, 5);
            line(dc, x, y, 18, rows[i][:name], rows[i][:text], Draw.ink, Draw.ink);
            y += 25;
        }
        var greyed = r[:unscored].slice(0, null);
        greyed.addAll(r[:paused]);
        for (var i = 0; i < greyed.size(); i++) {
            line(dc, x, y, 18, greyed[i][:name], greyed[i][:text], Draw.grey, Draw.grey);
            y += 25;
        }
        pill(dc, "Next", true);
    }

    // A name `indent` px in from x and its value ending as far from the
    // right, stepping down together until they leave a gap.
    private function line(dc, x, y, indent, name, value, nameColour, valueColour) {
        var px = 22;
        while (px > 18 && Draw.width(dc, name, px) + 10 + Draw.width(dc, value, px) > 260 - 2 * x - indent) { px -= 1; }
        Draw.text(dc, x + indent, y, name, px, nameColour, Graphics.TEXT_JUSTIFY_LEFT);
        Draw.text(dc, 260 - x, y, value, px, valueColour, Graphics.TEXT_JUSTIFY_RIGHT);
    }

    // The goals as rows, the one in focus ringed and, while it's being
    // changed, filled; the last row keeps or saves them.
    private function goals(dc) {
        Draw.crumb(dc, !_review ? "Edit goals" : Goals.closedSettings() == null ? "Set your week" : "This week");
        var x = ROW_X;
        for (var g = 0; g < Goals.COUNT; g++) {
            var y = ROW_Y + ROW_STEP * g;
            var on = _set[g][0] == 1;
            var focus = g == at;
            var editing = focus && _editing;
            if (editing) {
                dc.setColor(Draw.ink, Graphics.COLOR_TRANSPARENT);
                dc.fillRoundedRectangle(x - 10, y - 27, 260 - 2 * x + 20, 36, 12);
            } else if (focus) {
                Draw.ring(dc, x - 10, y - 27, 260 - 2 * x + 20, 36);
            }
            var fg = editing ? Draw.paper : focus ? Draw.ink : Draw.grey;
            Draw.text(dc, x, y, Goals.name(g), 24, fg, Graphics.TEXT_JUSTIFY_LEFT);
            var v = on ? _set[g][1].toString() + (g == Goals.STRENGTH ? "" : " min") : "Off";
            Draw.text(dc, 260 - x, y, v, 24, editing ? Draw.paper : on ? Draw.ink : Draw.grey, Graphics.TEXT_JUSTIFY_RIGHT);
        }
        if (_editing) {
            _pill = 0;
            Draw.centre(dc, 214, "Up or Down to change", 18, Draw.grey);
            return;
        }
        pill(dc, !_review ? "Save" : changed() ? "Save this week" : "Keep this week", at == Goals.COUNT);
    }

    // The screen's one action at the bottom: filled when in focus.
    private function pill(dc, label, focus) {
        var w = Draw.width(dc, label, 22) + 36;
        _pill = w;
        dc.setColor(focus ? Draw.ink : Draw.grey, Graphics.COLOR_TRANSPARENT);
        if (focus) {
            dc.fillRoundedRectangle(130 - w / 2, PILL_Y, w, 36, 18);
        } else {
            dc.setPenWidth(3);
            dc.drawRoundedRectangle(130 - w / 2, PILL_Y, w, 36, 18);
            dc.setPenWidth(1);
        }
        Draw.centre(dc, PILL_Y + 25, label, 22, focus ? Draw.paper : Draw.grey);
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
