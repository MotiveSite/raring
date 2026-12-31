import Toybox.Lang;
import Toybox.Math;

// Nested only to stay out of the global table the service loads, so left unindented.
module Pages {
// Synthetic days for simulator screenshots (scripts/watch-app-shots.sh): a
// demo build's DEMO dictionary names the fixture, the screen and the clock.
// Nothing here is a person's reading, and the log stays silent.
module Demo {
    function weight(now, d, mode) {
        Store.put(PersonalReads.KEY, {"version" => 1, "revision" => 1, "key" => "demo"});
        Weight.setUnit("kg");
        var through = mode == :stale || mode == :nudgeStale ? d - 2 : d;
        // :daily fills every kept day, the most a page has to draw.
        var rows = new [mode == :daily ? Weight.DAYS : 44];
        for (var i = 0; i < rows.size(); i++) {
            var ago = rows.size() - 1 - i;
            if (mode == :sparse) { rows[i] = ago == 9 ? [79100, null] : ago == 0 ? [78700, null] : []; }
            else if (((mode == :nudge || mode == :nudgeStale) && ago < 7) || (mode != :daily && ago > 0 && i % 5 == 0)) { rows[i] = []; }
            else {
                var mass = 80200 - i * 36 + (i % 4) * 100;
                if (i == 17) { mass += 1300; }
                rows[i] = [mass, i % 6 == 0 ? null : 231 - i / 3];
            }
        }
        Weight.save(1, through, through - rows.size() + 1, rows, now - (d - through) * Clock.DAY);
        if (mode == :nudge || mode == :nudgeStale) { Weight.settings(7); }
    }

    // A first install reading nights or weight, or an upgrade with only weight left.
    function history(now, d, mode) {
        Store.put(PersonalReads.KEY, {"version" => 1, "revision" => 1, "key" => "x7Q2"});
        Weight.setUnit("kg");
        // This week is set and this morning was just asked for, so neither comes first.
        Goals.confirm(d, Goals.settings());
        Store.put("ga", now);
        PersonalReads.fresh = false;
        var checked = DEMO["checked"] instanceof Number ? DEMO["checked"] : 0;
        var rows = new [checked];
        for (var i = 0; i < checked; i++) {
            rows[i] = i % 3 == 0 ? [78400 + (checked - i) * 25 + (i % 4) * 100, null] : [];
        }
        if (checked > 0) { Weight.save(1, d, d - checked + 1, rows, now); }
        if (mode == :first) {
            var phase = DEMO["phase"];
            var next = DEMO["read"];
            Store.put(PersonalForegroundReads.CURSOR, {"end" => d, "first" => d - 59, "phase" => phase,
                "next" => phase == 5 ? next : d - 59 + next, "width" => 5, "revision" => 1});
            if (DEMO["failed"] == true) {
                var q = Store.get(PersonalForegroundReads.CURSOR);
                q["fail"] = [500, now];
                Store.put(PersonalForegroundReads.CURSOR, q);
            }
            if (DEMO["idle"] != true) { PersonalForegroundReads.stage = [phase, next, phase == 5 ? Weight.DAYS : 60]; }
            return;
        }
        Store.put(PersonalForegroundReads.IMPORTED, {"revision" => 1, "end" => d, "days" => 60, "nights" => 58});
        if (DEMO["idle"] != true) { Weight.job = new Reading(); }
        if (DEMO["backedOff"] == true) { Store.put("gb", now); }
        if (DEMO["failed"] == true) {
            var saved = Weight.load(1);
            saved["why"] = 500;
            Store.put(Weight.HISTORY_KEY, saved);
        }
        Menu.syncing = DEMO["syncing"] == true;
    }

    // Stands for a weight read that is out.
    class Reading {
        function current() { return true; }
        function leave() {}
    }

    function stress(c) {
        var now = c[:now];
        var read = new Stress.Read(now, c[:tz], true);
        read.current = 63;
        for (var i = 0; now - i * 180 >= read.dayFrom; i++) {
            if (i < 8 || i > 13 && (i < 20 || i > 30) && i % 19 < 15) {
                var value = i < 20 ? 63 - i * 2 : 28 + (i % 17) * 4;
                read.sample(now - i * 180, value);
            }
        }
        read.endInput();
        while (!read.step()) {}
        return read;
    }

    function start() {
        Log.off = true;
        var now = DEMO["now"];
        var d = Clock.day(now, Clock.offset(now));
        var store = {};
        Store.fake = store;
        var fixture = DEMO["fixture"];
        if (DEMO["weightFixture"] != null) { weight(now, d, DEMO["weightFixture"]); }
        if (DEMO["import"] != null) {
            history(now, d, DEMO["import"]);
            // Today's shot also needs a day's scores under the entry.
            if (DEMO["scores"] != true) { return; }
        }
        // I'm sick is on.
        if (DEMO["sick"] == true) { Store.put("sk", 1); }
        // The menu's Sync now says when it last asked.
        if (DEMO["menu"] == true) { Store.put("gz", [d, 7 * 3600 + 12 * 60]); }
        // A saved Garmin key, so the morning can wait for Garmin.
        if (DEMO["connected"] == true) { Store.put(PersonalReads.KEY, {"version" => 1, "revision" => 1, "key" => "demo"}); }
        // A morning that needed the phone, then had no heart rate counted: the longest page.
        if (DEMO["mornings"] == true) {
            Store.put(Pages.MorningPage.KEY, [[d, 14460, 33, 31, 109, 30000, 27, 27600, null, null, null, 200, 30000, -104, [200, 29000, -1002]]]);
        }
        if (fixture == :empty) { return; }
        if (fixture == :firstWeek) {
            var effort = [10.0, 28.0, 22.0, 12.0, 40.0, 8.0, 15.0];
            for (var i = 0; i < effort.size(); i++) { Store.putDay(d - i - 1, {"est" => effort[i]}); }
            Store.putDay(d, {});
            Goals.confirm(d, Goals.settings());
            Snap.refresh(now, false);
            return;
        }
        if (fixture == :trends) {
            // Two weeks of closed days: [Effort, aim low, aim high, minutes slept].
            var days = [[58, 55, 69, 492], [66, 55, 69, 505], [61, 40, 52, 430], [31, 49, 63, 500], null,
                [64, 55, 69, 498], [57, 45, 58, 440], [60, 40, 52, 450], [41, 40, 53, 455], null,
                [25, 55, 69, 470], [52, 52, 66, 468], [66, 55, 69, 495], [64, 55, 69, 490]];
            if (DEMO["edges"] == true) {
                days[0] = [100, 86, 100, 700];
                days[1] = [0, 0, 14, 0];
                days[13] = [100, 86, 100, 485];
            }
            // Exactly on each end of the aim, mid-aim, a point outside each end, well past,
            // missing, no aim saved, estimated, unread with an aim, a rest day, the top, and
            // three like days side by side.
            if (DEMO["states"] == true) {
                days = [[55, 55, 69, 485], [69, 55, 69, 480], [62, 55, 69, 500], [54, 55, 69, 470],
                    [70, 55, 69, 490], [92, 40, 52, 430], null, [45, null, null, 486],
                    [null, null, null, 495], [null, 40, 52, 500], [8, 0, 14, 470], [100, 86, 100, 485],
                    [61, 55, 69, 490], [63, 55, 69, 460]];
            }
            // A few points either side of an aim's limits and of the 20 and 60 lines; 11 nights met.
            if (DEMO["near"] == true) {
                days = [[58, 43, 57, 485], [62, 63, 77, 485], [58, null, null, 485], [62, null, null, 485],
                    [54, 55, 69, 485], [55, 55, 69, 470], [69, 55, 69, 485], [70, 55, 69, 470],
                    [20, 21, 35, 485], [19, 7, 19, 485], [20, 7, 19, 470], [18, 19, 33, 485],
                    [60, 60, 74, 485], [59, 60, 74, 485]];
            }
            // Zero and narrow aims, and Efforts at the top under the key; 14 nights met.
            if (DEMO["extremes"] == true) {
                days = [[0, 0, 0, 485], [0, 0, 1, 485], [100, 99, 100, 485], [99, 99, 100, 485],
                    [100, 84, 98, 485], [2, 0, 3, 485], [4, 0, 3, 485], [40, 0, 0, 485],
                    [100, 100, 100, 485], [100, null, null, 485], [99, 84, 98, 485], [3, 0, 3, 485],
                    [0, 0, 14, 485], [0, 55, 69, 485]];
            }
            var gaps = DEMO["gaps"] == true;
            for (var i = 0; i < days.size(); i++) {
                var row = days[i];
                if (row == null) { continue; }
                var dd = {"c" => 70000, "sl" => row[3], "nd" => 485};
                if (row[0] != null) { dd["t"] = Math.pow(Math.E, row[0] * Math.ln(1.0 + Score.TMAX) / 100.0) - 1.0 + 0.05; }
                else if (row[1] == null) { dd = {"est" => 24.0, "sl" => row[3], "nd" => 485}; }
                else { dd["c"] = 100; dd["t"] = 1.0; }
                if (row[1] != null) { dd["tg"] = [row[1], row[2], false]; }
                if (gaps && i % 3 == 0) { dd = i < 7 ? {} : {"est" => 24.0}; }
                Store.putDay(d - days.size() + i, dd);
            }
            Goals.confirm(d, Goals.settings());
            Snap.refresh(now, false);
            return;
        }
        var week = Clock.weekStart(d);
        if (fixture == :dashboard || fixture == :ahead) {
            picture(d, now, fixture == :ahead);
            Snap.refresh(now, false);
            return;
        }
        if (fixture == :readable) {
            readable(d, now, DEMO["wide"] == true);
            Snap.refresh(now, false);
            return;
        }
        if (fixture == :fitnessSparse || fixture == :fitnessWide) {
            pictureDetail(d, fixture == :fitnessWide);
            Snap.refresh(now, false);
            return;
        }
        // The first day: a few hours read since the app was installed, this
        // month's VO2 max and the week just set; nothing older.
        if (fixture == :fresh) {
            Store.putDay(d, {"c" => 14400, "t" => 40.0, "s" => 3000, "as" => []});
            Store.put("vo", [[Clock.month(d), 53]]);
            Store.put("gl", [[1, 2], [1, 150], [1, 20]]);
            Store.put("rv", {"wk" => week, "set" => [[1, 2], [1, 150], [1, 20]]});
            Snap.refresh(now, false);
            return;
        }
        if (fixture == :made) {
            made(d, now);
            Snap.refresh(now, false);
            return;
        }
        closedDays(d);
        // Last week, for the review: a ride a day, so Zone 2 runs past its
        // target and the longest result line is on screen.
        if (fixture == :review) {
            for (var k = week - 7; k < week; k++) {
                var dd = Store.day(k);
                // Sick last week: a sick day, Zone 2 met and nothing else done.
                dd["as"] = [[Clock.start(k, Clock.offset(now)) + 36000, 60, Act.CARDIO, 25, DEMO["sickLast"] == true ? 0 : 4, 90]];
                if (DEMO["sickLast"] == true && k == week - 3) { dd["sk"] = 1; }
                Store.putDay(k, dd);
            }
        }
        var today = {"c" => 30000, "t" => 150.0, "s" => 4000, "as" => []};
        if (fixture == :trained || fixture == :bedtime) {
            today["as"] = [[now - 7200, 62, Act.CARDIO, 40, 6, 90], [now - 20000, 45, Act.STRENGTH, -1, -1, 80],
                [now - 30000, 30, Act.CARDIO, -1, -1, 10]];
            today["aw"] = 120.0;
            today["am"] = 107;
            today["sd"] = 45;
        }
        if (fixture == :bedtime) {
            today["rc"] = 72;
            today["sl"] = 420;
            today["nb"] = 465;
            today["pn"] = DEMO["limited"] == true ? 580 : 505;
            today["pr"] = Bed.packRange(22 * 60 + 35, 23 * 60 + 15);
            today["sdb"] = DEMO["sleepCase"] == :zero ? 0.0 : 35.0;
            today["hv"] = 43;
            today["rh"] = 53;
            var tz = Clock.offset(now);
            var wake = 7 * 3600 + 20 * 60;
            var at = Clock.start(d, tz);
            today["we"] = at + wake;
            today["be"] = wake;
            today["lt"] = 6 * 3600 + 41;
            var noSchedule = DEMO["sleepCase"] == :noSchedule;
            Source.scheduleFeed = noSchedule ? [null, null] : [at + 23 * 3600 + 20 * 60, at + Clock.DAY + wake];
            for (var k = 1; k <= 14; k++) {
                var dd = Store.day(d - k);
                dd["be"] = wake;
                dd["we"] = at - k * Clock.DAY + wake;
                dd["lt"] = noSchedule || k == 2 ? 0 : 6 * 3600 + (k % 7) * 343 + (k > 7 ? 600 : 1);
                dd["ab"] = 10;
                dd["nb"] = 465;
                dd["sl"] = 423 + k;
                dd["sdb"] = DEMO["sleepCase"] == :gap && k == 4 ? null : 35.0 + 7 * k;
                Store.putDay(d - k, dd);
            }
        }
        if (fixture == :waitingForHrv) {
            today["t"] = 1.5;
            today["sl"] = 441;
            today["nd"] = 480;
            today["ss"] = 81;
            Store.put("ga", now - 4 * 60);
        }
        if (fixture == :night) {
            today["rh"] = 52;
            today["hv"] = 68;
            today["sl"] = 441;
            today["nd"] = 480;
            today["nb"] = 480;
            today["sdb"] = 39.0;
            today["rc"] = 72;
            today["ss"] = 81;
        }
        // Last night well out from the usual (50 and 50): the suggestion.
        if (fixture == :night && DEMO["suggest"] == true) {
            for (var k = 1; k <= 14; k++) {
                var dd = Store.day(d - k);
                dd["hv"] = 50;
                dd["rh"] = 50;
                Store.putDay(d - k, dd);
            }
            today["rh"] = 58;
            today["hv"] = 39;
            today["rc"] = 41;
        }
        Store.putDay(d, today);
        Store.put("vo", [[Clock.month(d) - 3, 51], [Clock.month(d) - 2, 52], [Clock.month(d) - 1, 52], [Clock.month(d), 53]]);
        Store.put("gl", [[1, 2], [1, 150], [1, 20]]);
        var reviewWeek = fixture == :review ? week - 7 : week;
        Store.put("rv", {"wk" => reviewWeek, "set" => [[1, 2], [1, 150], [1, 20]]});
        Snap.refresh(now, false);
        if (fixture == :bedtime) { Pages.SleepStory.refresh(now, Clock.offset(now)); }
    }

    // Enough nights for reading changes, but no closed effort days to teach
    // the aim. Monday counts toward the goals; today is everyday moving only.
    function readable(d, now, wide) {
        for (var k = 1; k <= 7; k++) {
            Store.putDay(d - k, {"rh" => 54, "hv" => wide ? 110 : 44, "est" => k <= 3 ? 10.0 * k : null});
        }
        var week = Clock.weekStart(d);
        var monday = Store.day(week);
        var start = Clock.start(week, Clock.offset(now)) + 36000;
        monday["as"] = [[start, 71, Act.CARDIO, 62, 9, 95], [start + 7200, 45, Act.STRENGTH, -1, -1, 80]];
        Store.putDay(week, monday);
        Store.putDay(d, {"c" => 30000, "t" => 18.0, "s" => 4000, "as" => [],
            "rh" => 57, "hv" => wide ? 124 : 48, "rc" => wide ? 100 : DEMO["low"] == true ? 8 : 55,
            "tg" => wide ? [28, 42, true] : null});
        var goals = [[1, 3], [1, wide ? 240 : 150], [1, 20]];
        Store.put("gl", goals);
        Store.put("rv", {"wk" => week, "set" => goals});
    }

    // Twenty closed days of everyday and workout effort.
    function closedDays(d) {
        for (var k = 1; k <= 20; k++) {
            var day = d - k;
            var workout = k % 3 == 0;
            Store.putDay(day, {"c" => 70000, "t" => workout ? 260.0 : 60.0 + (k % 4) * 20.0, "aw" => workout ? 200.0 : 0.0,
                "am" => workout ? 70 : 0, "hm" => workout ? 20 : 0, "rc" => 25 + (k * 23) % 70});
        }
    }

    // An evening of Today and what made its Exertion (74): a row, a run,
    // strength and yoga, each with its own weighted minutes, and everyday
    // moving. "learning" leaves out the closed days that teach the aim.
    function made(d, now) {
        if (DEMO["learning"] != true) { closedDays(d); }
        var begin = Clock.start(d, Clock.offset(now));
        var rows = [[begin + 23400, 20, Act.CARDIO, -1, -1, 95, 26.0, Act.K_ROW], [begin + 43800, 32, Act.CARDIO, 12, 3, 95, 45.0, Act.K_RUN],
            [begin + 61200, 41, Act.STRENGTH, -1, -1, 80, 22.0, Act.K_LIFT], [begin + 68400, 30, Act.OTHER, -1, -1, 90, 10.0, Act.K_YOGA]];
        Store.putDay(d, {"c" => 60000, "t" => 130.0, "aw" => 103.0, "lf" => Collect.lifting(41), "s" => 9000, "as" => rows, "rc" => 72,
            "tg" => DEMO["learning"] == true ? null : [55, 70, false]});
        Store.put("gl", [[1, 2], [1, 150], [1, 20]]);
        Store.put("rv", {"wk" => Clock.weekStart(d), "set" => [[1, 2], [1, 150], [1, 20]]});
    }

    // Bigger picture with either holes in the monthly history or wide readings.
    function pictureDetail(d, wide) {
        var rhr = wide ? [71, 70, 67, 68, 62, 62, 60, 57] : [56, 56, 54, 55, 53, 54, 53, 52];
        var hrv = wide ? [110, 108, 120, 115, 119, 127, 121, 124] : [40, 41, 41, 43, 44, 42, 45, 46];
        for (var k = 0; k < 56; k++) {
            var i = 7 - k / 7;
            Store.putDay(d - k, {"rh" => rhr[i], "hv" => hrv[i]});
        }
        var m = Clock.month(d);
        var months = wide ? [46, 47, 52, 53, 54, 58] : [49, null, null, 52, null, 53];
        var vo = [];
        for (var i = 0; i < months.size(); i++) {
            if (months[i] != null) { vo.add([m - 5 + i, months[i]]); }
        }
        Store.put("vo", vo);
        var ages = [];
        if (wide) { ages.add([d - 30, 530]); }
        ages.add([d, 420]);
        Store.put("fa", {"days" => ages});
        Goals.confirm(d, Goals.settings());
    }

    // A morning of the dashboard and the Bigger picture: Recovery 72 after a
    // night of HRV 48 (usual 44) and resting heart rate 52 (usual 54), Exertion
    // 12 against an aim of 55-69, Strength 1 of 3, Zone 2 62 of 150 and Zone 4-5
    // 9 of 20 minutes since Monday. Resting heart rate and HRV have improved
    // over eight weeks; VO2 max is monthly and fitness age compares to 30 days ago.
    // `ahead`: Exertion past the aim and every goal but Zone 4-5 done.
    function picture(d, now, ahead) {
        var tz = Clock.offset(now);
        var week = Clock.weekStart(d);
        var rhr = [55, 55, 54, 54, 53, 53, 52, 52];
        var hrv = [41, 42, 41, 43, 44, 44, 45, 46];
        for (var k = 1; k <= 59; k++) {
            // The seven nights ending on each seventh day back share a week's mean.
            var block = k > 55 ? 0 : 7 - k / 7;
            var dd = {"rh" => k > 55 ? 55 : rhr[block], "hv" => k > 55 ? 45 : hrv[block]};
            if (k == 6) { dd["hv"] = 44; }
            if (k <= 20) {
                // Everyday, light, shorter workout and hard days teach the aim's four rungs.
                var kind = k % 5;
                var t = kind == 0 ? 5.0 : kind <= 2 ? 25.0 : kind == 3 ? 73.0 : 260.0;
                dd["c"] = 70000;
                dd["t"] = t;
                dd["aw"] = kind == 3 ? 60.0 : kind == 4 ? 200.0 : 0.0;
                dd["am"] = kind == 3 ? 45 : kind == 4 ? 70 : 0;
                dd["hm"] = kind == 3 ? 10 : kind == 4 ? 20 : 0;
                dd["rc"] = 25 + (k * 23) % 70;
            }
            Store.putDay(d - k, dd);
        }
        var monday = Store.day(week);
        var start = Clock.start(week, tz) + 36000;
        var rows = [[start, 71, Act.CARDIO, 62, 9, 95], [start + 7200, 45, Act.STRENGTH, -1, -1, 80]];
        if (ahead) {
            rows.add([start + 14400, 90, Act.CARDIO, 90, 0, 95]);
            rows.add([start + 21600, 40, Act.STRENGTH, -1, -1, 80]);
            rows.add([start + 28800, 40, Act.STRENGTH, -1, -1, 80]);
        }
        monday["as"] = rows;
        Store.putDay(week, monday);
        Store.putDay(d, {"c" => 30000, "t" => ahead ? 206.0 : 1.3, "s" => 4000, "as" => [], "rh" => 52, "hv" => 48, "rc" => 72});
        var m = Clock.month(d);
        Store.put("vo", [[m - 5, 50], [m - 4, 51], [m - 3, 51], [m - 2, 52], [m - 1, 52], [m, 53]]);
        var ageBefore = DEMO["ageBefore"];
        Store.put("fa", {"days" => [[d - 30, ageBefore == null ? 430 : ageBefore], [d, 420]]});
        var goals = [[1, 3], [1, 150], [1, 20]];
        Store.put("gl", goals);
        Store.put("rv", {"wk" => week, "set" => goals});
    }
}
}
