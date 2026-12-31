import Toybox.Lang;
import Toybox.Test;
import Toybox.UserProfile;

// Today in these tests: 15 January 2027, so December is whole and January has begun.
(:debug)
function biggerToday() { return Clock.day(T0, TZ); }

(:debug)
function biggerNights(from, to, rhr) {
    for (var d = from; d <= to; d++) { Store.putDay(d, {"rh" => rhr}); }
}

(:debug)
function biggerReply(d, actual) {
    return {"fitnessAge" => 41.45, "chronologicalAge" => actual, "achievableFitnessAge" => 38.2, "lastUpdated" => Clock.iso(d),
        "components" => {"bodyFat" => {"value" => 21.5, "targetValue" => 18.0, "potentialAge" => 39.1, "priority" => 2, "stale" => false},
            "vigorousDaysAvg" => {"value" => 2.3, "targetValue" => 3, "potentialAge" => 40.2, "priority" => 1, "stale" => false},
            "rhr" => {"value" => 52, "stale" => false}}};
}

// A page's words as painted from the store.
(:debug)
function biggerPage(topic, c, key) {
    var dc = new WeekDc();
    topic.draw(dc, null, c, key);
    var out = [];
    for (var i = 0; i < dc.text.size(); i++) { out.add(dc.text[i][1]); }
    return out;
}

(:test)
function biggerMonthsNeedEnoughDaysAndOutliveThem(logger as Test.Logger) as Boolean {
    fresh();
    var d = biggerToday();
    var month = Clock.month(d);
    var dec = Calendar.firstOf(month - 1);
    var jan = Calendar.firstOf(month);
    // November's first half is long gone; its stored mean rests on more days than are left.
    Store.put(Plan.MEANS_KEY, {"m" => month - 1, "rh" => [[month - 2, 480, 25]], "hv" => []});
    Store.putDay(jan - 40, {"rh" => 70});
    biggerNights(dec, dec + 9, 50);
    biggerNights(dec + 10, dec + 19, 51);
    biggerNights(jan, jan + 12, 60);
    Plan.keepMeans(d);
    var rhr = Plan.monthlyMean("rh", month);
    // Thirteen days of January are too few; HRV, never read, has no month at all.
    Test.assert(rhr.size() == 6 && rhr[3] == 48 && rhr[4] == 51 && rhr[5] == null);
    var hrv = Plan.monthlyMean("hv", month);
    for (var i = 0; i < 6; i++) { Test.assert(hrv[i] == null); }
    Store.putDay(jan + 13, {"rh" => 60});
    Plan.keepMeans(d);
    Test.assert(Plan.monthlyMean("rh", month)[5] == 60);
    // A reading taken back from a month still held whole takes it below the floor.
    for (var k = dec; k < dec + 10; k++) { Store.putDay(k, {}); }
    Plan.keepMeans(d);
    Test.assert(Plan.monthlyMean("rh", month)[4] == null && Plan.monthlyMean("rh", month)[3] == 48);
    return true;
}

(:test)
function biggerMeansAreKeptWhenTheMonthTurns(logger as Test.Logger) as Boolean {
    fresh();
    var d = biggerToday();
    var month = Clock.month(d);
    biggerNights(Calendar.firstOf(month - 1), Calendar.firstOf(month) - 1, 55);
    Plan.keepMeansOnTurn(d);
    Test.assert(Plan.monthlyMean("rh", month)[4] == 55);
    // The same month again reads nothing: the page does that.
    biggerNights(Calendar.firstOf(month), d, 65);
    Plan.keepMeansOnTurn(d);
    Test.assert(Plan.monthlyMean("rh", month)[5] == null);
    return true;
}

(:test)
function biggerKeepsTheDetailOfTheNewestFitnessAge(logger as Test.Logger) as Boolean {
    fresh();
    var d = biggerToday();
    PersonalForegroundReads.saveAge(T0, biggerReply(d, 47));
    var a = Plan.ageNow(d);
    Test.assert(a[:v] == 415 && a[:change] == null && a[:detail]["actual"] == 47 && a[:detail]["best"] == 382);
    Test.assert(a[:detail]["parts"].size() == 3 && Plan.biggestStep(a[:detail])[0].equals("vigorousDaysAvg"));
    // The history import's older reply doesn't replace it.
    Plan.takeAge(biggerReply(d - 30, 46), d - 30);
    Test.assert(Plan.ageNow(d)[:detail]["actual"] == 47);
    Pages.Reads.putAge(d - 30, 420);
    Test.assert(Plan.ageNow(d)[:change] == -5);
    // A newer age without its detail shows none of the old one.
    Pages.Reads.putAge(d + 7, 410);
    Test.assert(Plan.ageNow(d + 7)[:detail] == null);
    return true;
}

(:test)
function biggerRefusedFitnessReplyKeepsNothing(logger as Test.Logger) as Boolean {
    fresh();
    var body = biggerReply(biggerToday(), 47);
    body["invalidReason"] = "synthetic";
    PersonalForegroundReads.saveAge(T0, body);
    Test.assert(Store.get(Plan.DETAIL_KEY) == null && Plan.ageNow(biggerToday())[:v] == null);
    return true;
}

(:test)
function biggerVo2LevelNeedsAgeAndSex(logger as Test.Logger) as Boolean {
    fresh();
    var d = biggerToday();
    Plan.vo2Profile = [1980, UserProfile.GENDER_MALE];
    var b = Plan.vo2Bounds(46, d);
    Test.assert(b instanceof Array && Plan.vo2Band(46, b) == 2 && b[2] == 46.4);
    Plan.vo2Profile = [1980, UserProfile.GENDER_FEMALE];
    Test.assert(Plan.vo2Band(46, Plan.vo2Bounds(46, d)) == 4);
    Plan.vo2Profile = [1980, null];
    Test.assert(Plan.vo2Bounds(46, d) == :profile);
    Plan.vo2Profile = [null, UserProfile.GENDER_MALE];
    Test.assert(Plan.vo2Bounds(46, d) == :profile);
    Plan.vo2Profile = [1942, UserProfile.GENDER_MALE];
    Test.assert(Plan.vo2Bounds(46, d) == :range);
    // 49 or 50 by the birth year: the decades rate 46 differently, until Garmin says which.
    Plan.vo2Profile = [1977, UserProfile.GENDER_MALE];
    Test.assert(Plan.vo2Bounds(46, d) == :exact);
    Plan.takeAge(biggerReply(d, 49), d);
    Test.assert(Plan.vo2Bounds(46, d)[2] == 46.4);
    Plan.vo2Profile = null;
    return true;
}

(:test)
function biggerWeeksCompareOnlyWithEnoughWeeks(logger as Test.Logger) as Boolean {
    fresh();
    var d = biggerToday();
    biggerNights(d - 27, d, 52);
    biggerNights(d - 41, d - 28, 55);
    var p = Plan.eightWeeks("rh", d);
    Test.assert(p[:points][0] == null && p[:points][7] == 52 && p[:after] == 52 && p[:before] == null);
    biggerNights(d - 48, d - 42, 55);
    p = Plan.eightWeeks("rh", d);
    Test.assert(p[:before] == 55 && p[:after] == 52);
    return true;
}

(:test)
function biggerWeightShowsNoChangeBeyondWhatIsKept(logger as Test.Logger) as Boolean {
    fresh();
    Nav.clock = T0;
    var d = biggerToday();
    Pages.Demo.weight(T0, d, null);
    var c = Nav.context();
    var month = Plan.weightPage(c, Weight.WEIGHT, 30);
    Test.assert(month[:problem] == null && month[:change] != null && month[:latest] != null);
    var half = Plan.weightPage(c, Weight.WEIGHT, 180);
    Test.assert(half[:change] == null && half[:read] == d - 43);
    // Old data keeps its readings and claims no change.
    Nav.clock = T0 + 2 * Clock.DAY;
    var old = Plan.weightPage(Nav.context(), Weight.WEIGHT, 30);
    Test.assert(old[:problem].equals("Not checked today") && old[:change] == null && old[:latest] != null);
    var topic = new Pages.BiggerTopic();
    Test.assert(biggerPage(topic, Nav.context(), :weight).indexOf("Only 100 days are kept") < 0);
    Nav.clock = T0;
    Test.assert(biggerPage(topic, Nav.context(), :weight).indexOf("Only 100 days are kept") >= 0);
    topic.tap(null, Nav.context(), 80, 220, :weight);
    Test.assert(topic.numbers(Nav.context(), :weight)[:span] == 7 && topic.numbers(Nav.context(), :fat)[:span] == 180);
    Nav.clock = null;
    return true;
}

(:test)
function biggerEmptyWatchShowsNoZero(logger as Test.Logger) as Boolean {
    fresh();
    Nav.clock = T0;
    Plan.vo2Profile = [1980, UserProfile.GENDER_MALE];
    var c = Nav.context();
    var topic = new Pages.BiggerTopic();
    var keys = topic.pages(null);
    for (var i = 0; i < keys.size(); i++) {
        var t = biggerPage(topic, c, keys[i]);
        Test.assert(t.indexOf("0") < 0 && t.indexOf("0.0") < 0);
    }
    var overview = biggerPage(topic, c, :longer);
    Test.assert(overview.indexOf("Bigger picture") >= 0 && overview.indexOf("--") >= 0);
    Test.assert(biggerPage(topic, c, :vo2).indexOf("No running reading") >= 0);
    Test.assert(biggerPage(topic, c, :vo2trend).indexOf("No running reading") >= 0);
    Test.assert(biggerPage(topic, c, :rhr).indexOf("Too few weeks") >= 0);
    Test.assert(biggerPage(topic, c, :age).indexOf("No Fitness Age") >= 0);
    Test.assert(biggerPage(topic, c, :fat).indexOf("No body fat readings") >= 0);
    Plan.vo2Profile = null;
    Nav.clock = null;
    return true;
}

(:test)
function biggerPagesSayWhatTheReadingsShow(logger as Test.Logger) as Boolean {
    fresh();
    Nav.clock = T0;
    var d = biggerToday();
    var m = Clock.month(d);
    Plan.vo2Profile = [1980, UserProfile.GENDER_MALE];
    Store.put("vo", [[m - 5, 43], [m - 4, 44], [m - 2, 45], [m - 1, 46], [m, 46]]);
    biggerNights(Calendar.firstOf(m - 1), d, 53);
    PersonalForegroundReads.saveAge(T0, biggerReply(d, 47));
    var c = Nav.context();
    var topic = new Pages.BiggerTopic();
    var overview = biggerPage(topic, c, :longer);
    // VO2 max spans the title's months; resting HR has only two, and says so.
    Test.assert(overview.indexOf("Aug – Jan") >= 0 && overview.indexOf("+3") >= 0 && overview.indexOf("0") >= 0 && overview.indexOf("1 mo") >= 0 &&
        overview.indexOf("41.5") >= 0);
    var vo = biggerPage(topic, c, :vo2);
    Test.assert(vo.indexOf("Good") >= 0 && vo.indexOf("Excellent from 46.4") >= 0);
    var trend = biggerPage(topic, c, :vo2trend);
    Test.assert(trend.indexOf("+3 since Aug") >= 0 && trend.indexOf("avg 43.5 to 45.7") >= 0);
    var age = biggerPage(topic, c, :age);
    Test.assert(age.indexOf("5.5 years under 47") >= 0 && age.indexOf("3 vigorous days/week") >= 0 && age.indexOf("All factors ›") >= 0);
    Test.assert(!topic.start(null, c, :longer) && !topic.start(null, c, :rhr));
    Plan.vo2Profile = null;
    Nav.clock = null;
    return true;
}

(:debug)
function biggerAgeIs(wanted) {
    var saved = Store.get("fa");
    var points = saved instanceof Dictionary ? saved["days"] : [];
    if (points.size() != wanted.size()) { return false; }
    for (var i = 0; i < wanted.size(); i++) {
        if (points[i][0] != wanted[i][0] || points[i][1] != wanted[i][1]) { return false; }
    }
    return true;
}

(:test)
function biggerWeeklyKeepsFitnessAgeUnderGarminsDate(logger as Test.Logger) as Boolean {
    var offsets = [0, -1, -6, -200, 1];
    for (var i = 0; i < offsets.size(); i++) {
        fresh();
        var d = PersonalReads.today(T0);
        var server = new PersonalTestReads();
        server.ageStamp = d + offsets[i];
        personalTransport(server);
        connected(T0);
        Test.assert(PersonalForegroundReads.weekly(T0, null, false, true));
        Test.assert(biggerAgeIs(offsets[i] > 0 ? [] : [[d + offsets[i], 414]]));
    }
    fresh();
    return true;
}

(:test)
function biggerOlderFitnessReplyNeverReplacesANewerOne(logger as Test.Logger) as Boolean {
    fresh();
    var d = biggerToday();
    PersonalForegroundReads.saveAge(T0, biggerReply(d - 2, 47));
    var older = biggerReply(d - 20, 46);
    older["fitnessAge"] = 39.95;
    PersonalForegroundReads.saveAge(T0, older);
    Test.assert(biggerAgeIs([[d - 20, 400], [d - 2, 415]]));
    var a = Plan.ageNow(d);
    Test.assert(a[:v] == 415 && a[:at] == d - 2 && a[:detail]["actual"] == 47);
    // Invalid and future replies leave it, and a full history drops the older one.
    var refused = biggerReply(d, 47);
    refused["invalidReason"] = "synthetic";
    PersonalForegroundReads.saveAge(T0, refused);
    PersonalForegroundReads.saveAge(T0, biggerReply(d + 1, 47));
    Test.assert(biggerAgeIs([[d - 20, 400], [d - 2, 415]]));
    for (var i = 0; i < Pages.Reads.KEEP_AGE; i++) { Pages.Reads.putAge(d - 11 + i, 420); }
    Pages.Reads.putAge(d - 30, 430);
    var points = Store.get("fa")["days"];
    Test.assert(points.size() == Pages.Reads.KEEP_AGE && points[0][0] == d - 11 && points[points.size() - 1][0] == d - 2);
    fresh();
    return true;
}

(:test)
function biggerOldMonthlyAgeYieldsOnlyToItsMonthOrLater(logger as Test.Logger) as Boolean {
    fresh();
    var d = biggerToday();
    var m = Clock.month(d);
    Store.put("fa", [[m - 2, 44]]);
    PersonalForegroundReads.saveAge(T0, biggerReply(Calendar.firstOf(m - 2) - 1, 47));
    var a = Plan.ageNow(d);
    Test.assert(Store.get("fa") instanceof Array && a[:v] == 440 && a[:at] == null && a[:change] == null);
    Test.assert(Pages.ageDate(a).equals(Calendar.monthName(m - 2) + " " + (m - 2) / 12));
    PersonalForegroundReads.saveAge(T0, biggerReply(Calendar.firstOf(m - 2), 47));
    Test.assert(biggerAgeIs([[Calendar.firstOf(m - 2), 415]]));
    fresh();
    return true;
}

// The history import from its Fitness Age phase on.
(:debug)
function biggerAgeImport(stamp, next, journal) {
    fresh();
    var d = PersonalReads.today(T0);
    var server = new PersonalTestReads();
    server.ageStamp = stamp == null ? null : d + stamp;
    server.vo2 = true;
    personalTransport(server);
    connected(T0);
    var q = {"end" => d, "first" => d - 59, "next" => next, "phase" => 3, "width" => 1, "revision" => 1};
    if (journal != null) { q["fitness"] = journal; }
    Store.put(PersonalForegroundReads.CURSOR, q);
    var pace = pacing();
    Test.assert(PersonalForegroundReads.history(T0, null, null, false, true, false));
    pace.drain();
    Test.assert(Store.get(PersonalForegroundReads.CURSOR) == null);
    return d;
}

(:test)
function biggerImportKeepsSparseAndDenseFitnessAges(logger as Test.Logger) as Boolean {
    var d = biggerAgeImport(null, 0, null);
    Test.assert(biggerAgeIs([[d - Pages.Reads.AGE_SPAN, 414], [d, 414]]));
    d = biggerAgeImport(-40, 0, null);
    Test.assert(biggerAgeIs([[d - 40, 414]]));
    // Dated after the earlier day asked about, that second reply adds nothing.
    d = biggerAgeImport(-10, 0, null);
    Test.assert(biggerAgeIs([[d - 10, 414]]));
    biggerAgeImport(1, 0, null);
    Test.assert(biggerAgeIs([]));
    fresh();
    return true;
}

(:test)
function biggerImportDatesAFitnessAgeJournaledBeforeAnUpdate(logger as Test.Logger) as Boolean {
    var d = biggerAgeImport(1, 0, 412);
    Test.assert(biggerAgeIs([[d, 412]]));
    d = biggerAgeImport(1, 1, 412);
    Test.assert(biggerAgeIs([[d - Pages.Reads.AGE_SPAN, 412]]));
    d = biggerAgeImport(1, 1, [PersonalReads.today(T0) - 45, 405]);
    Test.assert(biggerAgeIs([[d - 45, 405]]));
    fresh();
    return true;
}

(:test)
function biggerStaleFitnessAgeKeepsItsDateWithoutAComparison(logger as Test.Logger) as Boolean {
    fresh();
    Nav.clock = T0;
    var c = Nav.context();
    var d = c[:d];
    Store.put("fa", {"days" => [[d - 37, 400], [d - 7, 414]]});
    Test.assert(Plan.ageNow(d)[:change] == 14);
    Test.assert(biggerPage(new Pages.BiggerTopic(), c, :age).indexOf("+1.4 in 30 days") >= 0);
    Test.assert(biggerPage(new Pages.BiggerTopic(), c, :longer).indexOf("30d to " + Pages.WeekPages.date(d - 7)) >= 0);
    Store.put("fa", {"days" => [[d - 38, 400], [d - 8, 414]]});
    Test.assert(Plan.ageNow(d)[:change] == null);
    var page = biggerPage(new Pages.BiggerTopic(), c, :age);
    Test.assert(page.indexOf("41.4") >= 0 && page.indexOf(Pages.WeekPages.date(d - 8)) >= 0 && page.indexOf("+1.4 in 30 days") < 0);
    var overview = biggerPage(new Pages.BiggerTopic(), c, :longer);
    Test.assert(overview.indexOf(Pages.WeekPages.date(d - 8)) >= 0 && overview.indexOf("1.4") < 0);
    // A day and month alone could be last year's.
    var old = d - 400;
    var info = Pages.WeekPages.info(old);
    Store.put("fa", {"days" => [[old, 414]]});
    Test.assert(Pages.ageDate(Plan.ageNow(d)).equals(Calendar.monthName(info.month - 1) + " " + info.year));
    Nav.clock = null;
    fresh();
    return true;
}

// Every kept day checked, ending today, and weighed daily from `latest` to `earliest` days ago.
(:debug)
function biggerWeighs(latest, earliest, pounds) {
    fresh();
    Nav.clock = T0;
    Connect.clock = T0;
    connected(T0);
    Weight.setUnit(pounds ? "lb" : "kg");
    var d = PersonalReads.today(T0);
    var rows = new [Weight.DAYS];
    for (var i = 0; i < rows.size(); i++) {
        var ago = rows.size() - 1 - i;
        rows[i] = ago >= latest && ago <= earliest ? [78000 + (ago - latest) * 10, 200] : [];
    }
    Weight.save(1, d, d - rows.size() + 1, rows, T0);
    return d;
}

// The Weight page over one month or six.
(:debug)
function biggerWeightPage(x) {
    var topic = new Pages.BiggerTopic();
    topic.tap(null, Nav.context(), x, 220, :weight);
    return biggerPage(topic, Nav.context(), :weight);
}

(:debug)
function biggerWeightDone() {
    Weight.setUnit(:device);
    Nav.clock = null;
    fresh();
    return true;
}

(:debug)
function biggerOverview() { return biggerPage(new Pages.BiggerTopic(), Nav.context(), :longer); }

(:test)
function biggerWeightDatesAReadingPastThreeDays(logger as Test.Logger) as Boolean {
    for (var u = 0; u < 2; u++) {
        var value = u == 1 ? "172.0" : "78.0";
        for (var ago = 3; ago <= 4; ago++) {
            var day = biggerWeighs(ago, Weight.DAYS - 1, u == 1) - ago;
            var overview = biggerOverview();
            Test.assert(overview.indexOf("Wt trend ›") >= 0);
            Test.assert((overview.indexOf(Weight.date(day)) >= 0) == (ago > 3));
            var month = biggerWeightPage(130);
            if (ago == 3) {
                Test.assert(month.indexOf("trend, 1 month") >= 0 && month.indexOf("scale " + value) >= 0);
            } else {
                Test.assert(month.indexOf("scale, " + Weight.date(day)) >= 0 && month.indexOf("No 1 month change yet") >= 0);
                Test.assert(biggerWeightPage(180).indexOf("trend, " + Weight.date(day)) >= 0);
            }
        }
    }
    return biggerWeightDone();
}

(:test)
function biggerWeightLabelsALimitedTrend(logger as Test.Logger) as Boolean {
    for (var u = 0; u < 2; u++) {
        // Five days of readings spread over only four are a trend on limited data.
        var d = biggerWeighs(0, 4, u == 1);
        Test.assert(biggerOverview().indexOf("Wt limited ›") >= 0);
        var page = biggerWeightPage(130);
        Test.assert(page.indexOf("scale, " + Weight.date(d)) >= 0 && page.indexOf("Limited data") >= 0);
        Test.assert(biggerWeightPage(180).indexOf("limited trend, " + Weight.date(d)) >= 0);
    }
    return biggerWeightDone();
}

(:test)
function biggerWeightCallsALoneReadingTheScales(logger as Test.Logger) as Boolean {
    for (var u = 0; u < 2; u++) {
        var d = biggerWeighs(5, 5, u == 1);
        var one = biggerOverview();
        Test.assert(one.indexOf("Wt scale ›") >= 0 && one.indexOf(u == 1 ? "172.0" : "78.0") >= 0 && one.indexOf(Weight.date(d - 5)) >= 0);
        Test.assert(biggerWeightPage(130).indexOf("Not enough for a trend") >= 0);
    }
    biggerWeighs(-1, -1, false);
    var none = biggerOverview();
    Test.assert(none.indexOf("Weight ›") >= 0 && none.indexOf("--") >= 0);
    return biggerWeightDone();
}
