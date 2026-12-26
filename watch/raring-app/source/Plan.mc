import Toybox.Lang;

// What each screen says (design: wrist-week-2026-12-08), as plain data built
// from the day summaries and the goals. The views only paint it, so the
// tests read the same words the watch shows. A value the watch could not
// read is absent here, never zero, and a screen leaves its row out.
module Plan {
    // A day's context: the time, the local offset, the day number and its summary.
    function ctx(now, tz) {
        var d = Clock.day(now, tz);
        return {:now => now, :tz => tz, :d => d, :dd => Store.day(d)};
    }

    function dur(m) { return SnapText.dur(m); }

    // ------------------------------------------------------------ dashboard

    // A difference as text and whether it is better (1), worse (-1) or none (0):
    // "+4", "−2", "0". `upBetter` says which way is better.
    function change(diff, upBetter) {
        var mood = diff == 0 ? 0 : (diff > 0) == upBetter ? 1 : -1;
        return [(diff > 0 ? "+" : diff < 0 ? "−" : "") + diff.abs().toString(), mood];
    }

    // Last night's reading beside its usual: ["HRV", "48", its difference
    // from the usual and whether it is better], null for a night without one.
    // The difference is absent until there is a usual.
    function reading(label, v, u, upBetter) {
        if (!(v instanceof Number)) { return null; }
        return [label, v.toString(), u == null ? null : change(v - u, upBetter)];
    }

    // The first page: Exertion against the aim, Recovery with the readings
    // behind it, and what is left of each week goal that is on. Nothing here
    // is zero when it is unread: Exertion and Recovery are null, a line is
    // left out, and the Garmin account's state takes the readings' place.
    function dashboard(c) {
        var t = todayScores(c);
        var out = {:e => t[:e], :lo => t[:lo], :hi => t[:hi], :prov => t[:prov], :rec => t[:rec], :rows => [], :reads => []};
        // Under the Exertion number; grey while there is nothing to measure against.
        // While I'm sick: "Sick" and the usual band, or "Sick" alone, whatever Exertion is.
        out[:sick] = t[:sick];
        if (t[:sick]) {
            out[:left] = t[:lo] == null ? ["Sick"] : ["Sick", "usual", t[:lo].toString() + "–" + t[:hi].toString()];
            out[:quiet] = true;
        } else if (t[:lo] != null && (t[:e] == null || t[:prov])) {
            out[:left] = [t[:lo].toString() + "–" + t[:hi].toString(), t[:prov] ? "early aim" : "aim"];
            out[:quiet] = true;
        } else if (t[:lo] == null) {
            out[:left] = t[:e] == null ? null : ["Aim needs", "more days"];
            out[:quiet] = true;
        } else {
            out[:left] = SnapText.toAim(t[:e], t[:lo], t[:hi]);
            out[:quiet] = false;
        }
        out[:word] = t[:rec] == null ? null : SnapText.recWord(t[:rec]);
        var dd = c[:dd];
        var hv = dd == null ? null : dd["hv"];
        var rh = dd == null ? null : dd["rh"];
        if (hv instanceof Number || rh instanceof Number) {
            var u = usual(c[:d]);
            var hrv = reading("HRV", hv, u[2], true);
            var rhr = reading("RHR", rh, u[3], false);
            if (hrv != null) { out[:reads].add(hrv); }
            if (rhr != null) { out[:reads].add(rhr); }
        }
        var status = t[:rec] == null ? PersonalAppHost.status(c[:now]) : null;
        out[:status] = out[:reads].size() == 0 || PersonalAppHost.WAITING.equals(status) ? status : null;
        if (PersonalAppHost.WAITING.equals(status)) {
            out[:missing] = missingNight(dd);
            out[:checked] = nightChecked(c);
            if (out[:reads].size() == 0 && dd != null && dd["sl"] != null) { out[:sleep] = dur(dd["sl"]) + " asleep"; }
        }
        var w = week(c);
        out[:paused] = t[:sick];
        for (var i = 0; i < w.size(); i++) {
            var g = w[i];
            if (!g[:on]) { continue; }
            var left = g[:target] - g[:done];
            // Paused goals say nothing of what is to go; one already met still says Done.
            out[:rows].add({:name => g[:name], :done => g[:done], :target => g[:target], :frac => g[:frac], :boxes => g[:boxes],
                :met => left <= 0, :paused => g[:paused], :text => left <= 0 ? "Done" : g[:paused] ? null : g[:goal] == Goals.STRENGTH ? left.toString() + " left" : left.toString() + "m"});
        }
        return out;
    }

    // ------------------------------------------------------------ bigger picture

    const PICTURE_MONTHS = 6;
    const PICTURE_WEEKS = 8;
    // A seven-night mean needs this many of the nights.
    const MEAN_NIGHTS = 4;

    // The last PICTURE_MONTHS months, oldest first, null for a month without a reading.
    function monthly(key, month) {
        var list = Store.get(key);
        var out = [];
        for (var m = month - PICTURE_MONTHS + 1; m <= month; m++) {
            var v = null;
            for (var i = 0; list instanceof Array && i < list.size(); i++) { if (list[i][0] == m) { v = list[i][1]; } }
            out.add(v);
        }
        return out;
    }

    // The mean of a reading over the seven nights ending on day `end`, null
    // with fewer than MEAN_NIGHTS of them.
    function mean(key, end) {
        var sum = 0;
        var n = 0;
        for (var k = end - 6; k <= end; k++) {
            var dd = Store.day(k);
            if (dd != null && dd[key] instanceof Number) {
                sum += dd[key];
                n++;
            }
        }
        return n < MEAN_NIGHTS ? null : sum.toFloat() / n;
    }

    // The mean ending today, then at seven-day steps back: PICTURE_WEEKS of them, oldest first.
    function weekly(key, today) {
        var out = [];
        for (var j = PICTURE_WEEKS - 1; j >= 0; j--) { out.add(mean(key, today - 7 * j)); }
        return out;
    }

    function whole(v) { return v instanceof Float ? (v + 0.5).toNumber() : v; }

    // A reading's points, oldest first with nulls where there are none, as
    // the page tells them: the latest, its change since the first (nothing
    // from one point), where the latest is, and whether there are enough
    // points for a line.
    function trend(points, upBetter) {
        var first = null;
        var last = null;
        var n = 0;
        for (var i = 0; i < points.size(); i++) {
            if (points[i] == null) { continue; }
            if (first == null) { first = i; }
            last = i;
            n++;
        }
        if (last == null) { return {:v => null, :change => null, :at => null, :points => points, :line => false}; }
        return {:v => whole(points[last]), :at => last, :points => points, :line => n >= 3,
            :change => first == last ? null : change(whole(points[last]) - whole(points[first]), upBetter)};
    }

    // The old monthly series cannot establish exact dates. Keep its latest
    // value visible until a dated reading arrives, but do not infer a change.
    function fitnessAge(saved) {
        var out = {:v => null, :change => null};
        if (saved instanceof Array) {
            var month = null;
            for (var i = 0; i < saved.size(); i++) {
                var row = saved[i];
                if (row instanceof Array && row.size() == 2 && row[0] instanceof Number &&
                    row[1] instanceof Number && row[1] > 0 && (month == null || row[0] > month)) {
                    month = row[0];
                    out[:v] = row[1];
                }
            }
            return out;
        }
        var points = saved instanceof Dictionary ? saved["days"] : null;
        if (!(points instanceof Array) || points.size() == 0) { return out; }
        var latest = points[points.size() - 1];
        out[:v] = (latest[1] + 5) / 10;
        var target = latest[0] - Reads.AGE_SPAN;
        var nearest = 8;
        for (var i = points.size() - 2; i >= 0; i--) {
            var distance = (points[i][0] - target).abs();
            if (distance >= nearest) { continue; }
            nearest = distance;
            var diff = latest[1] - points[i][1];
            var years = (diff.abs() + 5) / 10;
            var ch = change(diff.abs() <= 5 ? 0 : diff < 0 ? -years : years, false);
            out[:change] = [ch[0] + " in 30d", ch[1]];
        }
        return out;
    }

    // Running VO2 max over six months, resting heart rate and HRV as
    // seven-night means over eight weeks, and Garmin's recent fitness age.
    function bigger(c) {
        var month = Clock.month(c[:d]);
        var vo = trend(monthly("vo", month), true);
        vo[:months] = [];
        for (var m = month - PICTURE_MONTHS + 1; m <= month; m++) { vo[:months].add(Calendar.monthName(m).substring(0, 1)); }
        var rhr = trend(weekly("rh", c[:d]), false);
        rhr[:name] = "RHR";
        rhr[:span] = PICTURE_WEEKS.toString() + " wk";
        var hrv = trend(weekly("hv", c[:d]), true);
        hrv[:name] = "HRV";
        hrv[:span] = PICTURE_WEEKS.toString() + " wk";
        return {:vo => vo, :rows => [rhr, hrv], :age => fitnessAge(Store.get("fa"))};
    }

    // ------------------------------------------------------------ today

    const AIM_WORDS = ["Aim still open", "In today's aim", "A bit extra", "Past today's aim"];
    // The same states while I'm sick, against the usual band.
    const SICK_WORDS = ["Below usual", "In usual band", "A bit extra", "Past usual"];

    function todayScores(c) {
        var dd = c[:dd];
        var e = Score.exertion(dd);
        var tg = dd == null ? null : dd["tg"];
        return {:e => e == null ? null : e.toNumber(), :lo => tg == null ? null : tg[0], :hi => tg == null ? null : tg[1],
            :prov => tg == null ? null : tg[2], :rec => dd == null ? null : dd["rc"], :sick => Snap.sick()};
    }

    // Exertion against the aim. The aim is absent until three closed days
    // taught it, and then says it is still being learned until every rung
    // of the ladder has its own days.
    function today(c) {
        var out = todayScores(c);
        var dd = c[:dd];
        var tg = dd == null ? null : dd["tg"];
        var e = out[:e];
        var lo = out[:lo];
        var hi = out[:hi];
        var sick = out[:sick];
        var aimLine = tg == null ? null : sick ? "Usual " + lo + "–" + hi : tg[2] ? "Early aim " + lo + "–" + hi + " so far" : "Aim " + lo + "–" + hi;
        if (e == null) {
            out[:head] = "Not read yet";
            out[:line] = aimLine == null ? "No heart rate today" : aimLine;
        } else if (tg == null) {
            out[:head] = sick ? "Sick" : "Learning your days";
            var left = Score.AIM_DAYS - Score.ladder(c[:d], new Lang.Method(Store, :day))[2];
            if (left < 1) { left = 1; }
            out[:line] = "Aim ready in " + left + (left == 1 ? " day" : " days");
        } else {
            var state = Edge.aimState(e, lo, hi);
            out[:state] = state;
            out[:head] = sick ? SICK_WORDS[state] : AIM_WORDS[state];
            out[:line] = aimLine;
        }
        return out;
    }

    // The day's saved workouts: [the one, or how many and how long in all;
    // their Zone 2 credit, or that their zones weren't read]. Either is
    // null when there is nothing to say. Both fit the narrow foot of Today.
    function workouts(dd) {
        if (dd == null || !(dd["as"] instanceof Array) || dd["as"].size() == 0) { return [null, null]; }
        var rows = dd["as"];
        var m = 0;
        var z2 = 0;
        var cardio = 0;
        var unread = 0;
        for (var i = 0; i < rows.size(); i++) {
            m += rows[i][1];
            if (rows[i][2] != Act.CARDIO) { continue; }
            cardio++;
            if (rows[i][3] < 0) { unread++; } else { z2 += rows[i][3]; }
        }
        var r = rows[0];
        var first = rows.size() > 1 ? rows.size() + " workouts · " + dur(m)
            : (r[2] == Act.STRENGTH ? "Strength " : r[2] == Act.CARDIO ? "Cardio " : "Workout ") + dur(r[1]);
        // "40+": at least that, with more in workouts whose zones weren't read.
        var zone = cardio == 0 ? null : unread == cardio ? "Zones not read" : "Zone 2 " + (unread > 0 ? z2 + "+ min" : dur(z2));
        return [first, zone];
    }

    // ------------------------------------------------------------ what made today

    // A saved workout's name, by Act's kinds.
    const KIND_NAMES = ["Workout", "Run", "Cycling", "Swim", "Rowing", "Strength", "Yoga", "Walk", "Hike"];

    // "20m", "1h05".
    function brief(m) { return m < 60 ? m.toString() + "m" : (m / 60).toString() + "h" + (m % 60).format("%02d"); }

    // The day's saved workouts, earliest first.
    function savedWorkouts(dd) {
        var out = [];
        var rows = dd != null && dd["as"] instanceof Array ? dd["as"] : [];
        for (var i = 0; i < rows.size(); i++) {
            var at = out.size();
            while (at > 0 && out[at - 1][0] > rows[i][0]) { at--; }
            var next = out.slice(0, at);
            next.add(rows[i]);
            next.addAll(out.slice(at, null));
            out = next;
        }
        return out;
    }

    // What made up today's Exertion: [{:name, :when, :kind, :pts, :share,
    // :every}] one for each saved workout in the order of time, then
    // Everyday when it earned any, and the Exertion they add up to (:total).
    //
    // Exertion is a log of the day's weighted minutes plus lifting points
    // (Score.effortScore). Each workout's share of the log part follows its
    // share of the weighted minutes, its lifting points are its own, and
    // Everyday has the weighted minutes outside workouts (steps credit
    // included). The shares are scaled to the Exertion shown, rounded down
    // and the points left over go to the largest remainders, so they add up
    // to it exactly. :share is what the bar draws; :pts what the row says.
    //
    // A workout saved before rows kept their own weighted minutes has only
    // the day's total to go by. A day with one such workout gives it all
    // the workout minutes the day kept, exactly. With two or more the total
    // can't be split honestly, so their rows say "–" (null :pts) and the
    // bar draws the total between them by minutes; Everyday still gets
    // only the minutes outside every workout, never what they earned. A
    // workout whose heart rate wasn't read at all earns nothing the watch
    // could see, so it says "–" too (strength still has its lifting).
    function made(c) {
        var dd = c[:dd];
        var rows = savedWorkouts(dd);
        var e = Score.exertion(dd);
        var total = e == null ? null : e.toNumber();
        var n = rows.size();
        var w = [];
        var lift = [];
        var known = 0.0;
        var open = [];
        var openMinutes = 0;
        for (var i = 0; i < n; i++) {
            var r = rows[i];
            w.add(r.size() > 6 ? r[6] : null);
            lift.add(r[2] == Act.STRENGTH ? Collect.lifting(r[1]) : 0.0);
            if (w[i] == null) {
                open.add(i);
                openMinutes += r[1];
            } else {
                known += w[i];
            }
        }
        var t = Score.num(dd == null ? null : dd["t"]);
        var aw = Score.num(dd == null ? null : dd["aw"]);
        var pool = aw > known ? aw - known : 0.0;
        for (var i = 0; i < open.size(); i++) {
            var r = rows[open[i]];
            w[open[i]] = open.size() == 1 ? pool : pool * r[1] / openMinutes;
        }
        // The weighted minutes the day's score was made from, and its log part.
        var all = t > aw ? t : aw;
        var log = all > 0 ? Score.effortScore(all, 0.0) : 0.0;
        var real = [];
        var sum = 0.0;
        for (var i = 0; i <= n; i++) {
            var minutes = i < n ? w[i] : all - aw;
            var p = (all > 0 ? log * minutes / all : 0.0) + (i < n ? lift[i] : 0.0);
            real.add(p);
            sum += p;
        }
        var share = [];
        var left = [];
        var floors = 0;
        for (var i = 0; i <= n; i++) {
            var p = total == null || sum <= 0 ? 0.0 : real[i] * e / sum;
            share.add(p.toNumber());
            left.add(p - p.toNumber());
            floors += share[i];
        }
        // The points the rounding down left, to the largest remainders.
        for (var more = total == null ? 0 : total - floors; more > 0; more--) {
            var best = -1;
            for (var i = 0; i <= n; i++) {
                if (left[i] >= 0 && (best < 0 || left[i] > left[best])) { best = i; }
            }
            if (best < 0) { break; }
            share[best] += 1;
            left[best] = -1.0;
        }
        var out = [];
        for (var i = 0; i < n; i++) {
            var r = rows[i];
            var kind = r.size() > 7 ? r[7] : r[2] == Act.STRENGTH ? Act.K_LIFT : Act.K_GENERIC;
            var unread = r[5] <= 0 && lift[i] == 0;
            var split = r.size() > 6 || open.size() == 1;
            out.add({:name => KIND_NAMES[kind], :kind => kind, :start => r[0],
                :when => Calendar.hhmm(Clock.secondOf(r[0], c[:tz])) + " · " + brief(r[1]),
                :share => share[i], :pts => total == null || unread || !split ? null : share[i], :every => false});
        }
        if (share[n] > 0) { out.add({:name => "Everyday", :when => "outside workouts", :share => share[n], :pts => share[n], :every => true}); }
        return {:total => total, :rows => out};
    }

    // The Today page: Exertion against its aim, the bar made of what went
    // into it, and how many workouts and whether everyday moving counted.
    function summary(c, parts) {
        var dd = c[:dd];
        var e = Score.exertion(dd);
        var tg = dd == null ? null : dd["tg"];
        var out = {:e => e == null ? null : e.toNumber(), :lo => tg == null ? null : tg[0], :hi => tg == null ? null : tg[1],
            :prov => tg == null ? false : tg[2] == true, :parts => parts[:rows], :sick => Snap.sick()};
        if (out[:sick]) {
            out[:aim] = tg == null ? "SICK" : "SICK · USUAL " + tg[0] + "–" + tg[1];
        } else if (e == null) {
            out[:aim] = "NOT READ YET";
        } else if (tg == null) {
            out[:aim] = "NO AIM YET";
        } else if (out[:prov]) {
            out[:aim] = "EARLY AIM";
        } else {
            var a = SnapText.toAim(out[:e], tg[0], tg[1]);
            out[:aim] = (a[1] == null ? a[0] : a[0] + " " + a[1] + (a[1].equals("past") ? " aim" : "")).toUpper();
        }
        var rows = parts[:rows];
        var workouts = rows.size();
        var every = workouts > 0 && rows[workouts - 1][:every];
        if (every) { workouts--; }
        out[:workouts] = workouts == 0 ? "No workouts yet" : workouts == 1 ? "1 workout" : workouts.toString() + " workouts";
        out[:every] = every ? (workouts == 0 ? "everyday moving" : "and everyday moving") : null;
        return out;
    }

    // ------------------------------------------------------------ week

    // One row per goal that is on, and the goals that are off. While I'm
    // sick every row says so (:sick) and each goal below target is :paused.
    function week(c) {
        var set = Goals.settings();
        var ws = Clock.weekStart(c[:d]);
        var rows = [];
        var sick = Snap.sick();
        for (var g = 0; g < Goals.COUNT; g++) {
            var p = Goals.progress(g, ws);
            var on = set[g][0] == 1;
            var t = set[g][1];
            rows.add({:goal => g, :name => Goals.name(g), :on => on, :done => p[0], :target => t,
                :text => on ? p[0].toString() + "/" + t.toString() + (g == Goals.STRENGTH ? "" : " min") : "Off",
                :frac => on && t > 0 ? Stats.clamp(p[0].toFloat() / t, 0.0, 1.0) : 0.0,
                :unread => p[2], :boxes => g == Goals.STRENGTH && t <= 7, :paused => sick && on && p[0] < t, :sick => sick});
        }
        return rows;
    }

    // ------------------------------------------------------------ trends

    // Each closed day's Exertion beside the following morning's Recovery.
    function trends(c) {
        var out = [];
        for (var i = Score.TREND_DAYS; i > 0; i--) {
            var d = c[:d] - i;
            var dd = Store.day(d);
            var e = Score.closedExertion(dd);
            var estimated = e == null && dd != null && dd["est"] != null;
            if (estimated) { e = Score.effortScore(dd["est"], 0); }
            var next = Store.day(d + 1);
            out.add({:day => d, :name => Calendar.weekdayName(d).substring(0, 1), :e => e == null ? null : e.toNumber(),
                :est => estimated, :rec => next == null ? null : next["rc"]});
        }
        return out;
    }

    // ------------------------------------------------------------ morning

    const USUAL_NIGHTS = 5;

    function missingNight(dd) {
        var sleep = dd == null || dd["sl"] == null;
        var hrv = !Connect.hasHrv(dd);
        if (sleep && hrv) { return "Sleep + HRV due"; }
        if (sleep) { return "Sleep due"; }
        if (hrv) { return "HRV due"; }
        return "Sleep need due";
    }

    // What the last ask for the night came to: a time only for one that was answered.
    function nightChecked(c) {
        var now = c[:now];
        if (PersonalForegroundReads.checking(now)) { return "Checking…"; }
        var wait = Store.get("gb");
        if (Connect.backedOff(now)) {
            var at = wait + Connect.BACKOFF;
            return "Garmin: wait to " + SnapText.hm(at);
        }
        var row = MorningPage.row(c[:d]);
        if (row == null || row[11] == null) { return "Not checked yet"; }
        return (row[11] == 200 ? "Not in at" : MorningPage.result(row[11])) + " " + Snap.wallTime(row[12], true);
    }

    function usualMedian(values) {
        return values.size() < USUAL_NIGHTS ? null : Stats.median(values).toNumber();
    }

    // Today's comparisons only use prior nights, independently per metric.
    function usual(d) {
        var u = Store.get(Store.USUAL);
        if (u instanceof Array && u.size() == 4 && u[0] instanceof Number && u[0] == d && u[1] == true &&
            (u[2] == null || u[2] instanceof Number) && (u[3] == null || u[3] instanceof Number)) { return u; }
        var hrv = [];
        var rhr = [];
        for (var k = d - Score.HISTORY; k < d; k++) {
            var dd = Store.readDay(Store.dayKey(k));
            if (dd == null) { continue; }
            if (dd["hv"] instanceof Number) { hrv.add(dd["hv"]); }
            if (dd["rh"] instanceof Number) { rhr.add(dd["rh"]); }
        }
        u = [d, true, usualMedian(hrv), usualMedian(rhr)];
        // A full store costs the next launch a scan, not this launch its page.
        // Filling the derived entry doesn't change the data a page was built from.
        try {
            Store.save(Store.USUAL, u);
        } catch (e instanceof Lang.StorageFullException) {}
        return u;
    }

    // Last night, as rows [label, value, usual, kind], with a colour level
    // on the debt row. Recovery goes first when supported. Null when there
    // is nothing reliable to say, and then there is no update.
    function morning(c) {
        var dd = c[:dd];
        if (dd == null) { return null; }
        var rows = [];
        if (dd["rc"] != null) { rows.add(["Recovery", dd["rc"].toString(), null, :recovery]); }
        if (dd["rh"] != null || dd["hv"] != null) {
            var u = usual(c[:d]);
            if (dd["rh"] != null) { rows.add(["Resting HR", dd["rh"].toString() + " bpm", usualText(u[3], " bpm"), :plain]); }
            if (dd["hv"] != null) { rows.add(["HRV", dd["hv"].toString() + " ms", usualText(u[2], " ms"), :plain]); }
        }
        var debt = SnapText.wholeMinutes(Collect.debt(dd));
        if (debt != null) {
            rows.add(["Est. sleep debt", dur(debt), SleepStory.direction(SleepStory.change(c[:d])), :debt, SnapText.debtLevel(debt)]);
        }
        // Both readings well out from the usual: offer the switch, never turn it on.
        if (rows.size() > 0 && !Snap.sick() && Score.unwell(dd["hv"], dd["rh"], Score.nights(c[:d], new Lang.Method(Store, :day)))) {
            rows.add(["Unwell? Menu › I'm sick", null, null, :suggest]);
        }
        return rows.size() == 0 ? null : rows;
    }

    function usualText(u, unit) {
        return u == null ? null : "usual " + u.toString() + unit;
    }

    // ------------------------------------------------------------ sleep

    function sleep(c) {
        var now = c[:now];
        var tz = c[:tz];
        var schedule = Source.schedule();
        var s = SleepStory.refreshWithSchedule(now, tz, schedule);
        var live = SnapText.liveBed(s, now, tz);
        var d = c[:d];
        var debt = SleepStory.debt(d);
        if (debt == null && Clock.secondOf(c[:now], c[:tz]) < Bed.CUTOFF) { d--; debt = SleepStory.debt(d); }
        var wake = schedule == null ? null : schedule[1];
        var datedWake = wake != null && wake > now && Clock.day(wake, Clock.offset(wake)) == Bed.evening(now, tz) + 1;
        return {:bed => live ? s["bt"] : null, :start => live ? s["bs"] : null,
            :wake => live ? s["bw"] : null, :scheduled => live && "schedule".equals(s["bf"]),
            :debt => debt, :change => debt == null ? null : SleepStory.direction(SleepStory.change(d)),
            :noSchedule => !live && debt != null && !datedWake,
            :expired => !live && s["bt"] != null,
            :limited => s["limited"] == true, :status => PersonalAppHost.status(c[:now])};
    }

    // ------------------------------------------------------------ evening

    function evening(c) { return today(c); }

    // ------------------------------------------------------------ review

    // The week review: last week's results (none on a first setup) and what
    // could not be scored.
    function review(c) {
        var ws = Clock.weekStart(c[:d]);
        var closed = Goals.closedSettings();
        var out = {:first => closed == null, :rows => [], :unscored => [], :paused => [], :met => 0, :scored => 0};
        if (closed != null) {
            var r = Goals.result(ws - 7, closed);
            out[:met] = r[1];
            out[:scored] = r[2];
            for (var i = 0; i < r[0].size(); i++) {
                var row = r[0][i];
                // An unscored count is a floor: "80+" with more in workouts not read.
                var line = {:name => Goals.name(row[0]), :status => row[3],
                    :text => row[1].toString() + (row[3] == Goals.UNSCORED ? "+" : "") + " of " + row[2].toString() + (row[0] == Goals.STRENGTH ? "" : " min")};
                if (row[3] == Goals.UNSCORED) { out[:unscored].add(line); } else if (row[3] == Goals.PAUSED) { out[:paused].add(line); } else { out[:rows].add(line); }
            }
        }
        return out;
    }
}
