import Toybox.Lang;
import Toybox.UserProfile;

// The Bigger picture pages' numbers, and the two small records they keep:
// monthly means of resting heart rate and HRV, which outlive the days they
// come from, and the detail of Garmin's Fitness Age reply. Foreground only.
// It reopens Plan: a module of its own would take room in the background.
module Plan {
    const MEANS_KEY = "monthMeans";  // {"rh" => [[month, mean in tenths, days]], "hv" => the same, "m" => month last kept}
    const DETAIL_KEY = "fitnessDetail";  // {"d" => day, "actual", "best" (tenths), "parts" => [[key, value, target, potential, priority, stale]]}

    // A month's mean needs this many of its days.
    const MONTH_DAYS = 14;
    const KEEP_MONTHS = 12;
    const AGE_CURRENT = 7;
    // A half of VO2 max's six months, and a half of the eight weeks, compare with this many readings.
    const HALF_MONTHS = 2;
    const HALF_WEEKS = 3;

    // Garmin owner's manual, "VO2 Max. Standard Ratings" (Cooper Institute):
    // the lower bounds of Fair, Good, Excellent and Superior from 20 to 79.
    const MEN = [[41.7, 45.4, 51.1, 55.4], [40.5, 44.0, 48.3, 54.0], [38.5, 42.4, 46.4, 52.5],
        [35.6, 39.2, 43.4, 48.9], [32.3, 35.5, 39.5, 45.7], [29.4, 32.3, 36.7, 42.1]];
    const WOMEN = [[36.1, 39.5, 43.9, 49.6], [34.4, 37.8, 42.4, 47.4], [33.0, 36.3, 39.7, 45.3],
        [30.1, 33.0, 36.7, 41.1], [27.5, 30.0, 33.0, 37.8], [25.9, 28.1, 30.9, 36.7]];

    // The profile's [birth year, gender], for tests.
    var vo2Profile = null;

    // ------------------------------------------------------------ monthly means

    function means() {
        var saved = Store.get(MEANS_KEY);
        return saved instanceof Dictionary ? saved : {};
    }

    function meanRow(list, month) {
        for (var i = 0; list instanceof Array && i < list.size(); i++) { if (list[i][0] == month) { return list[i]; } }
        return null;
    }

    // Brings the monthly means up to the days the store holds. A month whose
    // first days have been dropped keeps its mean unless what is left has as
    // many readings.
    function keepMeans(today) {
        var floor = today - Store.KEEP_DAYS + 1;
        var month = Clock.month(today);
        var first = Clock.month(floor);
        var keys = ["rh", "hv"];
        // Per reading and month: the sum of the days' values and how many there are.
        var sums = [[], []];
        var counts = [[], []];
        for (var m = first; m <= month; m++) {
            for (var k = 0; k < 2; k++) {
                sums[k].add(0);
                counts[k].add(0);
            }
        }
        var days = Store.range(floor, today);
        for (var i = 0; i < days.size(); i++) {
            var dd = Store.day(days[i]);
            var m = Clock.month(days[i]) - first;
            for (var k = 0; k < 2; k++) {
                if (dd == null || !(dd[keys[k]] instanceof Number)) { continue; }
                sums[k][m] += dd[keys[k]];
                counts[k][m] += 1;
            }
        }
        var saved = means();
        var out = {"m" => month};
        var changed = saved["m"] != month;
        for (var k = 0; k < 2; k++) {
            var list = saved[keys[k]];
            var next = [];
            for (var m = month - KEEP_MONTHS + 1; m <= month; m++) {
                var old = meanRow(list, m);
                var made = old;
                if (m >= first) {
                    var n = counts[k][m - first];
                    var whole = Calendar.firstOf(m) >= floor;
                    if (n > 0 && (whole || old == null || n >= old[2])) {
                        made = [m, (sums[k][m - first] * 10 + n / 2) / n, n];
                    } else if (n == 0 && whole) {
                        made = null;
                    }
                }
                if (made != null) { next.add(made); }
                if (made == null ? old != null : old == null || old[1] != made[1] || old[2] != made[2]) { changed = true; }
            }
            out[keys[k]] = next;
        }
        if (!changed) { return; }
        saveIfRoom(MEANS_KEY, out);
    }

    // Once a month is enough to save the one just ended, while its days are all held.
    function keepMeansOnTurn(today) {
        if (means()["m"] != Clock.month(today)) { keepMeans(today); }
    }

    // The six months ending with `month`, whole numbers, null where too few days were read.
    function monthlyMean(key, month) {
        var list = means()[key];
        var out = [];
        for (var m = month - Pages.Reads.MONTHS + 1; m <= month; m++) {
            var r = meanRow(list, m);
            out.add(r == null || r[2] < MONTH_DAYS ? null : (r[1] + 5) / 10);
        }
        return out;
    }

    // ------------------------------------------------------------ fitness age detail

    // Keeps the rest of an accepted Fitness Age reply for day `d`.
    function takeAge(body, d) {
        if (body instanceof Array && body.size() == 1) { body = body[0]; }
        if (!(body instanceof Dictionary)) { return; }
        var saved = Store.get(DETAIL_KEY);
        if (saved instanceof Dictionary && saved["d"] > d) { return; }
        var actual = positive(body["chronologicalAge"]);
        var parts = [];
        var all = body["components"];
        var keys = ["vigorousDaysAvg", "vigorousMinutesAvg", "rhr", "bodyFat", "bmi"];
        for (var i = 0; all instanceof Dictionary && i < keys.size(); i++) {
            var part = all[keys[i]];
            if (!(part instanceof Dictionary)) { continue; }
            var value = positive(part["value"]);
            if (value == null) { continue; }
            var priority = part["priority"];
            parts.add([keys[i], value, positive(part["targetValue"]), tenths(part["potentialAge"]),
                priority instanceof Number ? priority : null, part["stale"] == true]);
        }
        Store.changed(DETAIL_KEY);
        saveIfRoom(DETAIL_KEY, {"d" => d, "actual" => actual == null ? null : actual.toNumber(),
            "best" => tenths(body["achievableFitnessAge"]), "parts" => parts});
    }

    function positive(v) {
        var n = Connect.number(v);
        return n != null && n > 0 && n < 1000 ? n.toFloat() : null;
    }

    function tenths(v) {
        var n = positive(v);
        return n == null ? null : (n * 10 + 0.5).toNumber();
    }

    // ------------------------------------------------------------ Fitness Age

    // {:v (tenths or null), :at (Garmin's date for it, null in the old monthly
    // series, which has :month), :change (tenths since the reading nearest 30
    // days before, within 7 days, or null), :detail}. No change once the figure
    // is older than the weekly read's interval. The detail counts only when it
    // came with the latest reading.
    function ageNow(today) {
        var saved = Store.get("fa");
        var points = saved instanceof Dictionary ? saved["days"] : null;
        if (!(points instanceof Array) || points.size() == 0) {
            // The old monthly series: the value in whole years, and no change.
            var old = fitnessAge(saved);
            return {:v => old[:v] == null ? null : old[:v] * 10, :at => null, :month => old[:month], :today => today, :change => null,
                :detail => null};
        }
        var latest = points[points.size() - 1];
        var target = latest[0] - Pages.Reads.AGE_SPAN;
        var nearest = 8;
        var change = null;
        for (var i = points.size() - 2; i >= 0; i--) {
            var distance = (points[i][0] - target).abs();
            if (distance < nearest) {
                nearest = distance;
                change = latest[1] - points[i][1];
            }
        }
        if (today - latest[0] > AGE_CURRENT) { change = null; }
        var detail = Store.get(DETAIL_KEY);
        return {:v => latest[1], :at => latest[0], :today => today, :change => change,
            :detail => detail instanceof Dictionary && detail["d"] == latest[0] ? detail : null};
    }

    // The part Garmin ranks first among those that would lower the age.
    function biggestStep(detail) {
        var out = null;
        var parts = detail == null ? [] : detail["parts"];
        for (var i = 0; i < parts.size(); i++) {
            var p = parts[i];
            if (p[2] != null && p[3] != null && p[4] != null && !p[5] && (out == null || p[4] < out[4])) { out = p; }
        }
        return out;
    }

    // ------------------------------------------------------------ VO2 max

    // [age, female], or why there is none: :profile. The age is Garmin's own
    // when a recent reply gave it, else both ages the birth year allows.
    function vo2Person(today) {
        var p = vo2Profile;
        if (p == null) {
            var user = UserProfile.getProfile();
            p = [user.birthYear, user.gender];
        }
        var female = p[1] == UserProfile.GENDER_FEMALE;
        if (!female && p[1] != UserProfile.GENDER_MALE) { return :profile; }
        var detail = Store.get(DETAIL_KEY);
        if (detail instanceof Dictionary && detail["actual"] != null && today - detail["d"] <= 30) {
            return [[detail["actual"]], female];
        }
        if (!(p[0] instanceof Number) || p[0] < 1900) { return :profile; }
        var years = Pages.WeekPages.info(today).year - p[0];
        return [[years, years - 1], female];
    }

    function vo2Table(years, female) {
        return years < 20 || years > 79 ? null : (female ? WOMEN : MEN)[years / 10 - 2];
    }

    // The bounds for this person, or why none apply: :profile, :range or :exact.
    function vo2Bounds(v, today) {
        var who = vo2Person(today);
        if (!(who instanceof Array)) { return who; }
        var out = vo2Table(who[0][0], who[1]);
        for (var i = 1; i < who[0].size(); i++) {
            var other = vo2Table(who[0][i], who[1]);
            // A birth year on the edge of a decade counts only if both ages rate the value alike.
            if (out == null || other == null || vo2Band(v, out) != vo2Band(v, other) || (vo2Band(v, out) < 4 && out[vo2Band(v, out)] != other[vo2Band(v, out)])) {
                return out == null && other == null ? :range : :exact;
            }
        }
        return out == null ? :range : out;
    }

    // 0 Poor to 4 Superior.
    function vo2Band(v, b) {
        var n = 0;
        while (n < 4 && v >= b[n]) { n++; }
        return n;
    }

    // Running VO2 max by month: {:points, :v, :at (its index), :first (index
    // of the first reading), :month (the latest of the six), :bounds}.
    function vo2(c) {
        var month = Clock.month(c[:d]);
        var out = monthSeries(monthly("vo", month), month);
        out[:bounds] = out[:v] == null ? null : vo2Bounds(out[:v], c[:d]);
        return out;
    }

    function monthSeries(points, month) {
        var first = null;
        var last = null;
        for (var i = 0; i < points.size(); i++) {
            if (points[i] == null) { continue; }
            if (first == null) { first = i; }
            last = i;
        }
        return {:points => points, :month => month, :first => first, :at => last, :v => last == null ? null : points[last]};
    }

    // The mean of the readings from `from` to `to`, null with fewer than `least`.
    function halfMean(points, from, to, least) {
        var sum = 0.0;
        var n = 0;
        for (var i = from; i < to; i++) {
            if (points[i] != null) {
                sum += points[i];
                n++;
            }
        }
        return n < least ? null : sum / n;
    }

    // ------------------------------------------------------------ eight weeks

    // Seven-night means ending today and at seven-day steps back, and the two
    // four-week means they compare.
    function eightWeeks(key, today) {
        var means = weekly(key, today);
        var points = [];
        for (var i = 0; i < means.size(); i++) { points.add(means[i] == null ? null : (means[i] + 0.5).toNumber()); }
        var before = halfMean(means, 0, 4, HALF_WEEKS);
        var after = halfMean(means, 4, 8, HALF_WEEKS);
        return {:points => points, :today => today,
            :before => before == null ? null : (before + 0.5).toNumber(), :after => after == null ? null : (after + 0.5).toNumber()};
    }

    // ------------------------------------------------------------ weight and body fat

    // {:points (Weight's, within `span` days), :change ([delta, days] or
    // null), :latest (the newest point of all 100 days), :read (the oldest day
    // asked of Garmin), :covered (the days back from today with no gap in what
    // was asked), :problem (why the data may be old, or null)}.
    function weightPage(c, metric, span) {
        var today = PersonalReads.today(c[:now]);
        var revision = Weight.revision();
        var saved = Weight.load(revision);
        var all = Weight.series(saved, today, metric);
        var points = [];
        for (var i = 0; i < all.size(); i++) { if (all[i][0] >= today - span) { points.add(all[i]); } }
        var problem = revision == null ? "Connect Garmin" : Store.get(PersonalReads.STOPPED) == revision ? "Garmin sync stopped" :
            Weight.fresh(saved, c[:now]) ? null : Weight.staleText(saved);
        var read = null;
        var keys = saved["days"].keys();
        for (var i = 0; i < keys.size(); i++) {
            var d = Weight.storedDay(keys[i]);
            if (d != null && d > today - Weight.DAYS && (read == null || d < read)) { read = d; }
        }
        var covered = 0;
        while (all.size() == 0 && covered < Weight.DAYS && Weight.row(saved, today - covered) != null) { covered++; }
        // A span of all the days kept or more has no earlier point to compare with.
        var change = problem != null || span >= Weight.DAYS ? null : Weight.change(saved, all, today, span);
        return {:points => points, :change => change, :latest => all.size() == 0 ? null : all[all.size() - 1],
            :read => read, :covered => covered, :problem => problem, :today => today, :span => span, :metric => metric,
            :pounds => Weight.pounds()};
    }

    // ------------------------------------------------------------ overview

    function biggerOverview(c) {
        var month = Clock.month(c[:d]);
        var rows = {:vo => monthSeries(monthly("vo", month), month),
            :rhr => monthSeries(monthlyMean("rh", month), month), :hrv => monthSeries(monthlyMean("hv", month), month),
            :age => ageNow(c[:d]), :weight => weightPage(c, Weight.WEIGHT, Weight.DAYS), :month => month};
        var first = null;
        var names = [:vo, :rhr, :hrv];
        for (var i = 0; i < names.size(); i++) {
            var f = rows[names[i]][:first];
            if (f != null && (first == null || f < first)) { first = f; }
        }
        rows[:first] = first;
        var today = PersonalReads.today(c[:now]);
        var w = rows[:weight];
        // The overview's weight change is over one month.
        rows[:weight][:change] = w[:problem] != null ? null :
            Weight.change(Weight.load(Weight.revision()), w[:points], today, 30);
        return rows;
    }
}
