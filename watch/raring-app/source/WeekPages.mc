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
        static const ROW_Y = 112;
        static const ROW_STEP = 38;
        // Day by day's rows, Monday to Sunday, and its goal columns.
        static const DAY_Y = 87;
        static const DAY_STEP = 21;
        static const GOAL_X = 102;
        static const GOAL_STEP = 44;
        // Weekly scores' columns, oldest first.
        static const SCORE_X = 34;
        static const SCORE_STEP = 32;
        // The baselines of the two charts, and where one's taps end.
        static const SLEEP_BASE = 120;
        static const GOAL_BASE = 192;
        static const CHART_SPLIT = 124;

        static function title(dc, t) { Draw.centre(dc, 36, t, 20, Draw.ink); }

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

        // A count against its target; "+" when it is short and something wasn't read.
        static function of(done, target, atLeast) {
            return done.toString() + (atLeast && done < target ? "+" : "") + " of " + target;
        }

        static function missing(days) { return days + (days == 1 ? " day" : " days") + " not recorded"; }

        // ------------------------------------------------------------ this week

        static function thisWeek(c) {
            var ws = Clock.weekStart(c[:d]);
            var last = ws + 6;
            var after = last - c[:d];
            var sick = Snap.sick();
            var head = sick ? "Goals paused" : after == 0 ? "Last day" : after == 1 ? "1 day left" : after + " days left";
            var sub = "Nothing to make up";
            var gap = Plan.Week.missingDays(ws, c[:d]);
            if (!sick) {
                if (gap > 0) {
                    sub = missing(gap);
                } else if (after < 2) {
                    sub = dated(last);
                } else {
                    var from = c[:d] + 1;
                    var a = info(from);
                    sub = (a.month == info(last).month ? Calendar.weekdayName(from) + " " + a.day : dated(from)) + " – " + dated(last);
                }
            }
            return {:head => head, :sub => sub, :rows => Plan.week(c), :read => Plan.Week.anyRecorded(ws),
                :due => Snap.reviewOwed(c[:d]) != null};
        }

        // `read` is false when no day of the week has been read: nothing is then
        // known to be done, and no zero is shown.
        static function word(row, read) {
            if (!row[:on]) { return "Off"; }
            var done = row[:done];
            if (done >= row[:target]) { return "Done"; }
            if (row[:paused]) { return "Paused"; }
            if (!read) { return "not read"; }
            if (row[:unread] > 0) { return of(done, row[:target], true); }
            var more = row[:target] - done;
            return more + (row[:goal] == Goals.STRENGTH ? " left" : " min left");
        }

        static function drawThisWeek(dc, p) {
            title(dc, "This week");
            Draw.centre(dc, 66, p[:head], 28, Draw.ink);
            Draw.centre(dc, 88, p[:sub], 20, Draw.ink);
            var rows = p[:rows];
            for (var i = 0; i < rows.size(); i++) {
                var row = rows[i];
                var y = ROW_Y + ROW_STEP * i;
                var met = row[:on] && row[:done] >= row[:target];
                var value = word(row, p[:read]);
                var colour = met ? Draw.good : Draw.ink;
                // "Zone 4–5 ›" beside "120 min left" needs more than the bar's width.
                left(dc, 26, y, row[:name] + " ›", 22, Draw.ink);
                right(dc, 234, y, value, 22, colour);
                if (met) { Draw.tick(dc, 234 - Draw.width(dc, value, 22) - 19, y - 7, 13, colour); }
                if (p[:read] || !row[:on]) {
                    goalBar(dc, y + 8, row, met ? Draw.good : row[:paused] ? Draw.ink : Draw.ex);
                } else {
                    Draw.bar(dc, 34, y + 8, 192, 10, 0.0, Draw.ex);
                    hatch(dc, 34, y + 8, 226, 10);
                }
            }
            middle(dc, 97, 228, "By day ›", 20, Draw.link);
            middle(dc, p[:due] ? 172 : 165, 228, p[:due] ? "Review ›" : "Goals ›", 20, Draw.link);
        }

        // Strength counts its sessions one by one; minutes fill one bar.
        static function goalBar(dc, y, row, colour) {
            if (row[:on] && row[:boxes]) {
                Draw.boxes(dc, 34, y, 192, 10, row[:done], row[:target], colour);
            } else {
                Draw.bar(dc, 34, y, 192, 10, row[:frac], colour);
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

        // For each goal, each day's [added, unread], null for a day still to come
        // or not read.
        static function days(c) {
            var ws = Clock.weekStart(c[:d]);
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
                var unread = 0;
                for (var i = 0; i < 7; i++) {
                    if (kept[i] == null) { continue; }
                    var cell = added(Goals.activities(kept[i]), g);
                    cells[i] = cell;
                    unread += cell[1];
                }
                if (unread > 0) {
                    if (g == Goals.STRENGTH) { strength = true; } else { zones = true; }
                }
                rows.add({:cells => cells});
            }
            var note = !read ? "Not read yet" : zones ? "? = no heart rate" : strength ? "? = not confirmed" : null;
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
            dc.setColor(Draw.ink, Graphics.COLOR_TRANSPARENT);
            dc.drawRoundedRectangle(44, DAY_Y + DAY_STEP * today - 17, 176, 20, 8);
            var names = ["Str", "Z2", "Z4–5"];
            var rows = p[:rows];
            for (var g = 0; g < rows.size(); g++) { middle(dc, GOAL_X + GOAL_STEP * g, 64, names[g], 20, Draw.ink); }
            var days = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];
            for (var i = 0; i < 7; i++) {
                var y = DAY_Y + DAY_STEP * i;
                left(dc, 52, y, days[i], 18, Draw.ink);
                if (i > today) { continue; }
                middle(dc, 215, y, "›", 18, Draw.link);
                for (var g = 0; g < rows.size(); g++) {
                    var cell = rows[g][:cells][i];
                    var x = GOAL_X + GOAL_STEP * g;
                    if (cell == null) {
                        middle(dc, x, y, "–", 18, Draw.ink);
                    } else if (cell[0] > 0) {
                        middle(dc, x, y, cell[0] + (cell[1] > 0 ? "+" : ""), 18, Draw.ink);
                    } else {
                        middle(dc, x, y, cell[1] > 0 ? "?" : "·", 18, cell[1] > 0 ? Draw.caution : Draw.ink);
                    }
                }
            }
            if (p[:note] != null) { Draw.centre(dc, 234, p[:note], 18, p[:note].find("?") == 0 ? Draw.caution : Draw.ink); }
        }

        // The day row a tap lands on, 0 Monday, or null.
        static function tapDays(x, y, today) {
            var i = y - (DAY_Y - 17);
            if (x < 44 || x > 220 || i < 0 || i / DAY_STEP > today || i / DAY_STEP > 6) { return null; }
            return i / DAY_STEP;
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
            chart(dc, SLEEP_BASE, 62, "Sleep need met %");
            chart(dc, GOAL_BASE, 139, "Goals met %");
            var now = weeks.size() - 1;
            for (var i = 0; i <= now; i++) {
                var x = SCORE_X + SCORE_STEP * i;
                var sleep = weeks[i][1][0];
                bar(dc, x, SLEEP_BASE, sleep, sleep != null ? sleep.toString() : i == now || weeks[i][1][1] == 0 ? "–" : "few", i == now);
                var score = weeks[i][2];
                if (score[0] == :now) {
                    dc.setColor(Draw.ink, Graphics.COLOR_TRANSPARENT);
                    for (var n = -1; n <= 1; n++) { dc.fillCircle(x + 5 * n, GOAL_BASE - 7, 1); }
                } else {
                    bar(dc, x, GOAL_BASE, score[1], goalLabel(score), false);
                }
            }
            Draw.centre(dc, 218, date(weeks[0][0]) + " – now", 20, Draw.ink);
        }

        static function chart(dc, base, at, label) {
            Draw.centre(dc, at, label + " ›", 18, Draw.ink);
            dc.setColor(Draw.ink, Graphics.COLOR_TRANSPARENT);
            dc.drawLine(SCORE_X - 7, base, SCORE_X + SCORE_STEP * SHOWN + 7, base);
        }

        // One week's column: its bar, hollow while the week runs, and its words.
        static function bar(dc, x, base, pct, t, hollow) {
            var h = pct == null ? 0 : pct * 30 / 100;
            if (pct != null) {
                dc.setColor(hollow ? Draw.ink : Draw.ex, Graphics.COLOR_TRANSPARENT);
                if (hollow) {
                    dc.drawRoundedRectangle(x - 8, base - h, 16, h, 2);
                } else {
                    dc.fillRoundedRectangle(x - 9, base - h, 18, h, 2);
                }
            }
            middle(dc, x, base - h - 4, t, 18, Draw.ink);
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
        // saved targets it shows the amounts alone; with no day of it read,
        // nothing is claimed, and with days missing the amounts are floors.
        static function last(c) {
            var ws = Clock.weekStart(c[:d]);
            var from = ws - 7;
            var out = {:span => span(from, from + 6), :rows => [], :note => null, :foot => null};
            var days = Plan.Week.recordedDays(from);
            var sick = Goals.sick(from);
            var paused = "Sick · nothing missed";
            if (days == 0) {
                out[:note] = "Not recorded";
                if (sick) { out[:foot] = paused; }
                return out;
            }
            var set = Plan.Week.targets(from, ws);
            for (var g = 0; g < Goals.COUNT; g++) {
                var p = Goals.progress(g, from);
                var more = p[2] > 0 || days < 7;
                var row = {:goal => g, :name => Goals.name(g), :done => p[0], :target => null, :met => false, :unread => more};
                if (set == null) {
                    row[:text] = g == Goals.STRENGTH ? (more ? p[0] + "+ sessions" : amount(g, p[0])) : p[0] + (more ? "+" : "") + " min";
                } else if (set[g][0] != 1) {
                    row[:text] = "Off";
                } else {
                    row[:target] = set[g][1];
                    row[:met] = p[0] >= set[g][1];
                    row[:text] = of(p[0], set[g][1], more);
                }
                out[:rows].add(row);
            }
            var unread = Plan.Week.unread(from, set);
            out[:note] = set == null ? "Goals not saved then" : sick ? paused :
                days < 7 ? missing(7 - days) : unread == 0 ? null : unread == 1 ? "1 workout not read" : unread + " workouts not read";
            return out;
        }

        static function drawLast(dc, p) {
            title(dc, "Last week");
            Draw.centre(dc, 62, p[:span], 20, Draw.ink);
            var rows = p[:rows];
            for (var i = 0; i < rows.size(); i++) {
                var row = rows[i];
                var y = 92 + 39 * i;
                var colour = row[:met] ? Draw.good : Draw.ink;
                var end = 226 - Draw.width(dc, row[:text], 22);
                var mark = end - 20;
                // Day by day's short name where "Zone 4–5" would run into the tick or value.
                var short = row[:goal] == Goals.ZONE45 && 34 + Draw.width(dc, row[:name], 22) + 4 > (row[:met] ? mark : end);
                left(dc, 34, y, short ? "Z4–5" : row[:name], 22, Draw.ink);
                right(dc, 226, y, row[:text], 22, colour);
                if (row[:met]) { Draw.tick(dc, mark, y - 7, 14, colour); }
                if (row[:target] == null) { continue; }
                var frac = row[:done].toFloat() / row[:target];
                Draw.bar(dc, 34, y + 9, 192, 10, frac, row[:met] ? Draw.good : Draw.ex);
                if (row[:unread] && !row[:met]) { hatch(dc, 34 + (192 * frac).toNumber(), y + 9, 226, 10); }
            }
            if (p[:note] != null) { Draw.centre(dc, rows.size() == 0 ? 130 : 207, p[:note], rows.size() == 0 ? 22 : 20, Draw.ink); }
            if (p[:foot] != null) { Draw.centre(dc, 160, p[:foot], 20, Draw.ink); }
            Draw.centre(dc, 234, "Set this week ›", 22, Draw.link);
        }

        // Slanted lines from x to `to`: the part of a goal that may have been done.
        static function hatch(dc, x, y, to, h) {
            dc.setColor(Draw.ink, Graphics.COLOR_TRANSPARENT);
            for (var at = x + 2; at + h <= to - 3; at += 7) { dc.drawLine(at, y + h - 1, at + h - 1, y); }
        }

        static function tapLast(x, y) { return y >= 214 ? [:goals] : null; }
    }
}
