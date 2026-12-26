import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Time;
import Toybox.Time.Gregorian;

// Nested in Pages: a module or class of its own would take room in the background.
module Pages {
    // The Week topic's four pages (design, "Week"): This week, Day by day,
    // Weekly scores and Last week. Each page's numbers are built apart from its
    // painting, on the 260 px layout. Foreground only.
    class WeekPages {
        // Closed weeks on Weekly scores, before the running one.
        static const SHOWN = 6;

        // This week's goal rows: ROW_Y + ROW_STEP * g is a name's baseline.
        static const ROW_Y = 111;
        static const ROW_STEP = 38;
        // Day by day's columns, Monday to Sunday.
        static const COL_X = 90;
        static const COL_STEP = 21.5;
        // Weekly scores' columns, oldest first.
        static const SCORE_X = 52;
        static const SCORE_STEP = 26;
        // The baselines of the two charts, and where one's taps end.
        static const SLEEP_BASE = 118;
        static const GOAL_BASE = 196;
        static const CHART_SPLIT = 124;

        static function pink() { return 0xFFAAFF; }

        static function title(dc, t) { Draw.centre(dc, 36, t, t.length() > 14 ? 17 : 19, pink()); }

        static function left(dc, x, y, t, px, colour) { Draw.text(dc, x, y, t, px, colour, Graphics.TEXT_JUSTIFY_LEFT); }

        static function right(dc, x, y, t, px, colour) { Draw.text(dc, x, y, t, px, colour, Graphics.TEXT_JUSTIFY_RIGHT); }

        static function middle(dc, x, y, t, px, colour) { Draw.text(dc, x, y, t, px, colour, Graphics.TEXT_JUSTIFY_CENTER); }

        static function info(d) { return Gregorian.utcInfo(new Time.Moment(d * Clock.DAY + 43200), Time.FORMAT_SHORT); }

        // "12 Oct".
        static function date(d) {
            var i = info(d);
            return i.day + " " + Calendar.monthName(i.month - 1);
        }

        // "Thu 22 Oct".
        static function dated(d) { return Calendar.weekdayName(d) + " " + date(d); }

        // "12 – 18 Oct", "28 Sep – 4 Oct".
        static function span(from, to) {
            var a = info(from);
            return (a.month == info(to).month ? a.day.toString() : date(from)) + " – " + date(to);
        }

        static function amount(g, done) {
            if (g == Goals.STRENGTH) { return done.toString() + (done == 1 ? " session" : " sessions"); }
            return done.toString() + " min";
        }

        // A count against its target; "+" when something wasn't read.
        static function of(done, target, unread) {
            return done.toString() + (unread > 0 && done < target ? "+" : "") + " of " + target;
        }

        // ------------------------------------------------------------ this week

        static function thisWeek(c) {
            var ws = Clock.weekStart(c[:d]);
            var last = ws + 6;
            var after = last - c[:d];
            var sick = Snap.sick();
            var head = sick ? "Goals paused" : after == 0 ? "Last day" : after == 1 ? "1 day left" : after + " days left";
            var sub = "Nothing to make up";
            if (!sick) {
                if (after < 2) {
                    sub = dated(last);
                } else {
                    var from = c[:d] + 1;
                    var a = info(from);
                    sub = (a.month == info(last).month ? Calendar.weekdayName(from) + " " + a.day : dated(from)) + " – " + dated(last);
                }
            }
            return {:head => head, :sub => sub, :rows => Plan.week(c), :read => Plan.Week.anyRecorded(ws)};
        }

        // `read` is false when no day of the week has been read: nothing is then
        // known to be done, and no zero is shown.
        static function word(row, read) {
            if (!row[:on]) { return "Off"; }
            var done = row[:done];
            if (done >= row[:target]) { return "Done"; }
            if (row[:paused]) { return "Paused"; }
            if (!read) { return "not read yet"; }
            if (row[:unread] > 0) { return of(done, row[:target], row[:unread]); }
            var more = row[:target] - done;
            return more + (row[:goal] == Goals.STRENGTH ? " left" : " min left");
        }

        static function drawThisWeek(dc, p) {
            title(dc, "This week");
            Draw.centre(dc, 64, p[:head], 28, Draw.ink);
            Draw.centre(dc, 84, p[:sub], 17, Draw.grey);
            var rows = p[:rows];
            for (var i = 0; i < rows.size(); i++) {
                var row = rows[i];
                var y = ROW_Y + ROW_STEP * i;
                var met = row[:on] && row[:done] >= row[:target];
                var value = word(row, p[:read]);
                var colour = met ? Draw.good : row[:on] ? Draw.ink : Draw.grey;
                left(dc, 34, y, row[:name], 20, row[:on] ? Draw.ink : Draw.grey);
                right(dc, 226, y, value, 19, colour);
                if (met) { Draw.tick(dc, 226 - Draw.width(dc, value, 19) - 19, y - 7, 13, colour); }
                if (p[:read] || !row[:on]) {
                    goalBar(dc, y + 6, row, met ? Draw.good : row[:paused] ? Draw.grey : Draw.ex);
                } else {
                    Draw.bar(dc, 34, y + 6, 192, 11, 0.0, Draw.ex);
                    hatch(dc, 34, y + 6, 226, 11);
                }
            }
            middle(dc, 99, 232, "By day ›", 17, pink());
            middle(dc, 162, 232, "Goals ›", 17, pink());
        }

        // Strength counts its sessions one by one; minutes fill one bar.
        static function goalBar(dc, y, row, colour) {
            if (row[:on] && row[:boxes]) {
                Draw.boxes(dc, 34, y, 192, 11, row[:done], row[:target], colour);
            } else {
                Draw.bar(dc, 34, y, 192, 11, row[:frac], colour);
            }
        }

        // What a tap on This week asks for: [:days], [:goals] or [:counted, goal].
        static function tapThisWeek(x, y) {
            if (y >= 218) { return x < 131 ? [:days] : [:goals]; }
            var g = (y - (ROW_Y - 19));
            if (g < 0 || g >= ROW_STEP * Goals.COUNT) { return null; }
            return [:counted, g / ROW_STEP];
        }

        // ------------------------------------------------------------ day by day

        // For each goal, its total and each day's [added, unread], null for a day
        // still to come or not read.
        static function days(c) {
            var ws = Clock.weekStart(c[:d]);
            var set = Goals.settings();
            var kept = new [7];
            var read = false;
            for (var i = 0; i < 7; i++) {
                var dd = ws + i <= c[:d] ? Store.day(ws + i) : null;
                if (Plan.Week.recorded(dd)) {
                    kept[i] = dd;
                    read = true;
                }
            }
            var rows = [];
            var zones = false;
            var strength = false;
            for (var g = 0; g < Goals.COUNT; g++) {
                var cells = new [7];
                var done = 0;
                var unread = 0;
                for (var i = 0; i < 7; i++) {
                    if (kept[i] == null) { continue; }
                    var cell = added(Goals.activities(kept[i]), g);
                    cells[i] = cell;
                    done += cell[0];
                    unread += cell[1];
                }
                if (unread > 0) {
                    if (g == Goals.STRENGTH) { strength = true; } else { zones = true; }
                }
                var total = set[g][0] != 1 ? "off" : !read ? "–" : of(done, set[g][1], unread);
                rows.add({:name => Goals.name(g), :total => total, :cells => cells});
            }
            var note = !read ? "Not read yet" : zones ? "? heart rate not read" : strength ? "? strength not confirmed" : null;
            return {:today => c[:d] - ws, :rows => rows, :note => note};
        }

        // [done, unread] that the activity rows add to goal `g`.
        static function added(rows, g) {
            var done = 0;
            var unread = 0;
            for (var i = 0; i < rows.size(); i++) {
                var v = Goals.credit(rows[i], g);
                if (v < 0) { unread++; } else { done += v; }
            }
            return [done, unread];
        }

        static function drawDays(dc, p) {
            title(dc, "Day by day");
            var today = p[:today];
            dc.setColor(Draw.grey, Graphics.COLOR_TRANSPARENT);
            dc.drawRoundedRectangle(COL_X + COL_STEP * today - 11, 51, 22, 151, 6);
            for (var i = 0; i < 7; i++) {
                middle(dc, COL_X + COL_STEP * i, 66, ["M", "T", "W", "T", "F", "S", "S"][i], 16, i > today ? Draw.grey : Draw.ink);
            }
            var rows = p[:rows];
            for (var g = 0; g < rows.size(); g++) {
                var y = 96 + 42 * g;
                left(dc, 24, y, rows[g][:name], 16, Draw.ink);
                left(dc, 26, y + 17, rows[g][:total], 14, Draw.grey);
                for (var i = 0; i < 7; i++) {
                    var cell = rows[g][:cells][i];
                    var x = COL_X + COL_STEP * i;
                    if (cell == null) {
                        if (i <= today) { middle(dc, x, y + 4, "–", 17, Draw.grey); }
                        continue;
                    }
                    if (cell[0] > 0) {
                        var t = cell[0] + (cell[1] > 0 ? "+" : "");
                        middle(dc, x, y + 4, t, t.length() > 2 ? 14 : 17, Draw.ex);
                    } else {
                        middle(dc, x, y + 4, cell[1] > 0 ? "?" : "·", 17, cell[1] > 0 ? Draw.caution : Draw.grey);
                    }
                }
                dc.setColor(Draw.track, Graphics.COLOR_TRANSPARENT);
                dc.drawLine(28, y + 24, 232, y + 24);
            }
            Draw.centre(dc, 216, "sessions · minutes · minutes", 14, Draw.grey);
            if (p[:note] != null) { Draw.centre(dc, 234, p[:note], 15, p[:note].find("?") == 0 ? Draw.caution : Draw.grey); }
        }

        // The day column a tap lands on, 0 Monday, or null.
        static function tapDays(x, y, today) {
            if (y < 50 || y > 204) { return null; }
            var i = ((x - COL_X + COL_STEP / 2) / COL_STEP).toNumber();
            return x >= COL_X - COL_STEP / 2 && i <= today ? i : null;
        }

        // ------------------------------------------------------------ weekly scores

        // The last SHOWN closed weeks and the running one, oldest first:
        // [Monday, Plan.Week.sleep, Plan.Week.goals].
        static function scores(c) {
            var ws = Clock.weekStart(c[:d]);
            var out = [];
            for (var i = SHOWN; i >= 0; i--) {
                var w = ws - 7 * i;
                out.add([w, Plan.Week.sleep(w, ws), Plan.Week.goals(w, ws)]);
            }
            return out;
        }

        static function goalLabel(score) {
            var why = score[0];
            return why == null ? score[1] + (score[2] ? "+" : "") : why == :sick ? "sick" : why == :off ? "off" : "–";
        }

        static function drawScores(dc, weeks) {
            title(dc, "Weekly scores");
            chart(dc, SLEEP_BASE, "Sleep need met %");
            chart(dc, GOAL_BASE, "Goals met %");
            var now = weeks.size() - 1;
            for (var i = 0; i <= now; i++) {
                var x = SCORE_X + SCORE_STEP * i;
                var sleep = weeks[i][1][0];
                bar(dc, x, SLEEP_BASE, sleep, sleep != null ? sleep.toString() : i == now || weeks[i][1][1] == 0 ? "–" : "few", i == now);
                var score = weeks[i][2];
                if (score[0] == :now) {
                    dc.setColor(Draw.grey, Graphics.COLOR_TRANSPARENT);
                    for (var n = -1; n <= 1; n++) { dc.fillCircle(x + 5 * n, GOAL_BASE - 7, 1); }
                } else {
                    bar(dc, x, GOAL_BASE, score[1], goalLabel(score), false);
                }
            }
            left(dc, 40, 212, date(weeks[0][0]), 14, Draw.grey);
            right(dc, SCORE_X + SCORE_STEP * (now - 1) + 9, 212, date(weeks[now - 1][0]), 14, Draw.grey);
            middle(dc, SCORE_X + SCORE_STEP * now, 212, "now", 14, Draw.ink);
            Draw.centre(dc, 232, "hollow: week so far", 14, Draw.grey);
        }

        static function chart(dc, base, label) {
            Draw.centre(dc, base - 57, label, 16, pink());
            dc.setColor(Draw.grey, Graphics.COLOR_TRANSPARENT);
            dc.drawLine(40, base, 222, base);
        }

        // One week's column: its bar, hollow while the week runs, and its words.
        static function bar(dc, x, base, pct, t, hollow) {
            var h = pct == null ? 0 : pct * 34 / 100;
            if (pct != null) {
                dc.setColor(hollow ? Draw.ink : Draw.ex, Graphics.COLOR_TRANSPARENT);
                if (hollow) {
                    dc.drawRoundedRectangle(x - 8, base - h, 16, h, 2);
                } else {
                    dc.fillRoundedRectangle(x - 9, base - h, 18, h, 2);
                }
            }
            middle(dc, x, base - h - 4, t, pct == null ? 14 : 15, pct == null ? Draw.grey : Draw.ink);
        }

        // [:sleepSums or :goalSums, column] for a tap on a week, or null.
        static function tapScores(x, y) {
            if (y < 50 || y > 218) { return null; }
            var i = ((x - SCORE_X + SCORE_STEP / 2) / SCORE_STEP).toNumber();
            if (x < SCORE_X - SCORE_STEP / 2 || i > SHOWN) { return null; }
            return [y < CHART_SPLIT ? :sleepSums : :goalSums, i];
        }

        // ------------------------------------------------------------ last week

        // What last week allowed against the targets it was run with. Without
        // saved targets it shows the amounts alone; with no day of it kept,
        // nothing is claimed.
        static function last(c) {
            var ws = Clock.weekStart(c[:d]);
            var from = ws - 7;
            var out = {:span => span(from, from + 6), :rows => [], :note => null};
            if (!Plan.Week.anyRecorded(from)) {
                out[:note] = "Not recorded";
                return out;
            }
            var set = Plan.Week.targets(from, ws);
            var sick = Goals.sick(from);
            for (var g = 0; g < Goals.COUNT; g++) {
                var p = Goals.progress(g, from);
                var row = {:name => Goals.name(g), :done => p[0], :target => null, :met => false, :unread => p[2] > 0};
                if (set == null) {
                    row[:text] = g == Goals.STRENGTH ? amount(g, p[0]) : p[0] + (p[2] > 0 ? "+" : "") + " min";
                } else if (set[g][0] != 1) {
                    row[:text] = "Off";
                } else {
                    row[:target] = set[g][1];
                    row[:met] = p[0] >= set[g][1];
                    row[:text] = of(p[0], set[g][1], p[2]);
                }
                out[:rows].add(row);
            }
            var unread = Plan.Week.unread(from, set);
            out[:note] = set == null ? "Goals not saved then" : sick ? "Sick week · nothing missed" :
                unread == 0 ? null : unread == 1 ? "1 workout not read" : unread + " workouts not read";
            return out;
        }

        static function drawLast(dc, p) {
            title(dc, "Last week");
            Draw.centre(dc, 62, p[:span], 19, Draw.grey);
            var rows = p[:rows];
            for (var i = 0; i < rows.size(); i++) {
                var row = rows[i];
                var y = 92 + 39 * i;
                var colour = row[:met] ? Draw.good : Draw.ink;
                left(dc, 34, y, row[:name], 21, Draw.ink);
                right(dc, 226, y, row[:text], 20, colour);
                if (row[:met]) { Draw.tick(dc, 226 - Draw.width(dc, row[:text], 20) - 20, y - 7, 14, colour); }
                if (row[:target] == null) { continue; }
                var frac = row[:done].toFloat() / row[:target];
                Draw.bar(dc, 34, y + 7, 192, 11, frac, row[:met] ? Draw.good : Draw.ex);
                if (row[:unread] && !row[:met]) { hatch(dc, 34 + (192 * frac).toNumber(), y + 7, 226, 11); }
            }
            if (p[:note] != null) { Draw.centre(dc, rows.size() == 0 ? 130 : 207, p[:note], rows.size() == 0 ? 21 : 18, Draw.grey); }
            Draw.centre(dc, 234, "Set this week ›", 20, pink());
        }

        // Slanted lines from x to `to`: the part of a goal that may have been done.
        static function hatch(dc, x, y, to, h) {
            dc.setColor(Draw.grey, Graphics.COLOR_TRANSPARENT);
            for (var at = x + 2; at + h <= to - 3; at += 7) { dc.drawLine(at, y + h - 1, at + h - 1, y); }
        }

        static function tapLast(x, y) { return y >= 214 ? [:goals] : null; }
    }
}
