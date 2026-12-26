import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;

module Pages {
// The Recovery topic's screens (V6): Readiness, Last night, Sleep vs need,
// Sleep debt, Tonight, Tonight's need, Bedtimes and Bedtime cue. Each screen
// reads its data into a dictionary, so tests read what the watch shows; a
// reading the watch doesn't have is null and is never drawn as zero.
// Foreground only.
module RecoveryPages {
    // Sleep this far under need (1.5 of Recovery's sleep spreads) is well short.
    const WELL_SHORT = 0.85;

    function pink() { return 0xFFAAFF; }

    function title(dc, t) { Draw.centre(dc, 35, t, t.length() > 14 ? 17 : 19, pink()); }
    function action(dc, y, label, px) { Draw.centre(dc, y, label + " ›", px, pink()); }

    function hm(min) { return (min / 60).toString() + "h " + (min % 60).format("%02d"); }
    function short(min) { return min < 60 ? min.toString() + " min" : hm(min); }
    function positive(row, key) {
        var v = row == null ? null : row[key];
        return (v instanceof Number || v instanceof Float) && v > 0 ? v.toNumber() : null;
    }

    // Last night's day: today, or yesterday while today's night isn't in and
    // the clock is still before the evening ends.
    function lastNight(c) {
        var d = c[:d];
        return positive(c[:dd], "sl") == null && Clock.secondOf(c[:now], c[:tz]) < Bed.CUTOFF ? d - 1 : d;
    }

    // ------------------------------------------------------------ readiness

    // 2 as good as usual or better, 1 a little worse, 0 well out, null without
    // something to compare with.
    function level(worse, wellOut) { return worse == null ? null : !worse ? 2 : wellOut ? 0 : 1; }

    function readiness(c) {
        var dd = c[:dd];
        var slept = positive(dd, "sl");
        var need = positive(dd, "nd");
        var hrv = positive(dd, "hv");
        var rhr = positive(dd, "rh");
        var rec = dd == null ? null : dd["rc"];
        var u = Plan.usual(c[:d]);
        var out = {:rec => rec, :slept => slept, :need => need, :hrv => hrv, :rhr => rhr, :uhrv => u[2], :urhr => u[3]};
        var hrvWorse = hrv == null || u[2] == null ? null : hrv < u[2];
        var rhrWorse = rhr == null || u[3] == null ? null : rhr > u[3];
        var b = null;
        var nights = null;
        if (hrvWorse == true || rhrWorse == true || rec == null) {
            nights = Score.nights(c[:d], new Lang.Method(Store, :day));
            b = Score.baseline(nights);
        }
        out[:hrvLevel] = level(hrvWorse, hrvWorse == true && b[:hrv] && (Math.ln(hrv) - b[:base][0]) / b[:base][1] <= -Score.UNWELL_SPREADS);
        out[:rhrLevel] = level(rhrWorse, rhrWorse == true && b[:rhr] && (rhr - b[:base][2]) / b[:base][3] >= Score.UNWELL_SPREADS);
        out[:sleptLevel] = slept == null || need == null ? null : level(slept < need, slept < need * WELL_SHORT);
        if (rec == null) {
            var status = PersonalAppHost.status(c[:now]);
            if (PersonalAppHost.WAITING.equals(status)) {
                out[:why] = Plan.missingNight(dd);
                out[:checked] = Plan.nightChecked(c);
            } else if (hrv == null && slept == null) {
                out[:why] = status != null ? status : "no night read";
            } else if (status != null) {
                out[:why] = status;
            } else if (slept != null && hrv != null && need != null) {
                var r = Score.recovery(hrv, rhr, slept, need, nights);
                out[:why] = r[1].equals("calibrating") ? "learning: " + r[2] + " of " + Score.CALIBRATING + " nights" : "not scored yet";
            } else {
                out[:why] = Plan.missingNight(dd);
            }
        }
        return out;
    }

    function rowColour(level) {
        return level == null ? Draw.ink : level == 2 ? Draw.good : level == 1 ? Draw.caution : Draw.debtColour(2);
    }

    function standing(rec) {
        return rec > RaringPages.TYPICAL ? "above typical 65" : rec == RaringPages.TYPICAL ? "at typical 65" :
            Score.band(rec) > 0 ? "below typical 65" : "far below typical 65";
    }

    function drawReadiness(dc, c) {
        var p = readiness(c);
        var rec = p[:rec];
        RaringPages.arc(dc, 215, 325, Draw.track);
        if (rec != null && rec > 0) { RaringPages.arc(dc, 215, RaringPages.recDeg(rec), Draw.recColour(rec)); }
        RaringPages.tick(dc, RaringPages.recDeg(RaringPages.TYPICAL), Draw.ink);
        title(dc, "Recovery");
        var note = nightNote(c, p);
        var waiting = p[:checked] != null;
        if (rec != null) {
            Draw.centre(dc, 90, rec.toString(), 60, Draw.recColour(rec));
            Draw.centre(dc, 111, note == null ? standing(rec) : note, 17, note == null ? Draw.grey : Draw.caution);
        } else if (waiting) {
            Draw.centre(dc, 66, "No score", 28, Draw.ink);
            Draw.centre(dc, 87, p[:why], 18, Draw.grey);
            Draw.centre(dc, 104, note, 15, Draw.grey);
            Draw.centre(dc, 120, "Sync in Garmin Connect", 14, Draw.grey);
        } else {
            Draw.centre(dc, 80, "No score", 32, Draw.ink);
            Draw.centre(dc, 106, p[:why], 19, Draw.grey);
            Draw.centre(dc, 119, note, 14, Draw.caution);
        }
        dc.setColor(Draw.track, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(44, 124, 226, 124);
        readingRow(dc, 144, "Slept", p[:slept] == null ? "–" : hm(p[:slept]), p[:need] == null ? "need –" : "of " + hm(p[:need]), p[:sleptLevel], p[:slept] == p[:need]);
        readingRow(dc, 173, "HRV", p[:hrv] == null ? "–" : p[:hrv] + " ms", p[:uhrv] == null ? "usual –" : "usual " + p[:uhrv], p[:hrvLevel], p[:hrv] == p[:uhrv]);
        readingRow(dc, 202, "Rest HR", p[:rhr] == null ? "–" : p[:rhr] + " bpm", p[:urhr] == null ? "usual –" : "usual " + p[:urhr], p[:rhrLevel], p[:rhr] == p[:urhr]);
        action(dc, 234, "Tonight", 20);
    }

    // The arrow says whether the reading is on the good side of its reference.
    function readingRow(dc, y, name, value, ref, level, same) {
        var colour = same ? Draw.ink : rowColour(level);
        Draw.text(dc, 49, y, name, 15, Draw.grey, Graphics.TEXT_JUSTIFY_LEFT);
        Draw.text(dc, 169, y + 1, value, 22, colour, Graphics.TEXT_JUSTIFY_RIGHT);
        Draw.text(dc, 173, y, ref, 14, Draw.grey, Graphics.TEXT_JUSTIFY_LEFT);
        if (level == null || same) { return; }
        var up = level == 2;
        var base = up ? y - 2 : y - 11;
        var tip = up ? y - 11 : y - 2;
        dc.setColor(colour, Graphics.COLOR_TRANSPARENT);
        dc.fillPolygon([[223, base], [228, tip], [233, base]]);
    }

    // ------------------------------------------------------------ last night

    function drawNight(dc, c) {
        var p = readiness(c);
        title(dc, "Last night");
        scale(dc, 64, "HRV", p[:hrv] == null ? null : p[:hrv] + " ms", p[:hrv], p[:uhrv], 14, 14,
            p[:uhrv] == null ? "no usual yet" : "usual " + p[:uhrv]);
        scale(dc, 116, "Resting HR", p[:rhr] == null ? null : p[:rhr] + " bpm", p[:rhr], p[:urhr], 10, 10,
            p[:urhr] == null ? "no usual yet" : "usual " + p[:urhr]);
        scale(dc, 168, "Slept", p[:slept] == null ? null : hm(p[:slept]), p[:slept], p[:need], 180, 60,
            p[:need] == null ? "no need" : "need " + hm(p[:need]));
        var note = nightNote(c, p);
        if (note == null) {
            action(dc, 232, "7 nights", 20);
        } else {
            Draw.centre(dc, 221, note, 15, p[:checked] == null ? Draw.caution : Draw.grey);
            action(dc, 240, "7 nights", 19);
        }
    }

    // What the last check for a missing night came to, else the offer of the
    // sick switch when both readings are well out.
    function nightNote(c, p) {
        if (p[:checked] != null) { return p[:checked]; }
        var out = p[:hrvLevel] != null && p[:rhrLevel] != null && !Snap.sick() &&
            Score.unwell(p[:hrv], p[:rhr], Score.nights(c[:d], new Lang.Method(Store, :day)));
        return out ? "Unwell? Menu › I'm sick" : null;
    }

    // A reading against its reference: the tick is the reference, the dot the
    // night, on a line from `below` under it to `above` over it.
    function scale(dc, y, name, text, v, ref, below, above, refText) {
        Draw.text(dc, 36, y, name, 18, Draw.grey, Graphics.TEXT_JUSTIFY_LEFT);
        Draw.text(dc, 36, y + 28, text == null ? "not in" : text, 29, text == null ? Draw.grey : Draw.ink, Graphics.TEXT_JUSTIFY_LEFT);
        dc.setColor(Draw.track, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(5);
        dc.drawLine(140, y + 9, 218, y + 9);
        dc.setPenWidth(1);
        if (ref != null) {
            var from = ref - below;
            var span = (below + above).toFloat();
            dc.setColor(Draw.ink, Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(140 + (78 * below / span).toNumber() - 1, y - 2, 3, 22);
            if (v != null) {
                dc.setColor(pink(), Graphics.COLOR_TRANSPARENT);
                dc.fillCircle(140 + (78 * Stats.clamp((v - from) / span, 0.0, 1.0)).toNumber(), y + 9, 8);
            }
        }
        Draw.text(dc, 224, y + 37, refText, 16, Draw.grey, Graphics.TEXT_JUSTIFY_RIGHT);
    }

    // ------------------------------------------------------------ seven nights

    // The seven days ending on last night, each night's sleep, need and debt.
    function week(c) {
        var last = lastNight(c);
        var slept = new [7];
        var need = new [7];
        var debt = new [7];
        for (var i = 0; i < 7; i++) {
            var row = Store.day(last - 6 + i);
            slept[i] = positive(row, "sl");
            need[i] = positive(row, "nd");
            debt[i] = SleepStory.debt(last - 6 + i);
        }
        return {:last => last, :slept => slept, :need => need, :debt => debt};
    }

    function weekdayLetter(d) { return Calendar.weekdayName(d).substring(0, 1); }

    function colon(min) { return (min / 60).toString() + ":" + (min % 60).format("%02d"); }

    function sleepSummary(p) {
        var known = 0;
        var under = 0;
        var read = 0;
        for (var i = 0; i < 7; i++) {
            if (p[:slept][i] == null) { continue; }
            read++;
            if (p[:need][i] == null) { continue; }
            known++;
            if (p[:slept][i] < p[:need][i]) { under++; }
        }
        return read == 0 ? "No nights read" : known == 0 ? "No need to compare" : under + " of " + known + " nights short";
    }

    function drawSleepNeed(dc, c) {
        var p = week(c);
        title(dc, "Sleep vs need");
        Draw.centre(dc, 56, sleepSummary(p), 21, Draw.ink);
        Draw.runs(dc, 72, [["slept", 14, pink()], 4, ["and", 14, Draw.grey], 4, ["need", 14, Draw.ink], 4, ["in hours", 14, Draw.grey]], 130);
        var lo = 300;
        var hi = 540;
        for (var i = 0; i < 7; i++) {
            var s = p[:slept][i];
            var n = p[:need][i];
            if (s != null) {
                if (s - 30 < lo) { lo = s - 30; }
                if (s > hi) { hi = s; }
            }
            if (n != null && n > hi) { hi = n; }
        }
        for (var i = 0; i < 7; i++) {
            var x = 49 + i * 27;
            var s = p[:slept][i];
            var n = p[:need][i];
            var top = s == null ? null : 162 - (s - lo) * 88 / (hi - lo);
            var mark = n == null ? null : 162 - (n - lo) * 88 / (hi - lo);
            if (top != null) {
                if (mark != null && mark < top) { Stress.hatch(dc, x - 8, x + 8, mark, top); }
                dc.setColor(pink(), Graphics.COLOR_TRANSPARENT);
                dc.fillRoundedRectangle(x - 8, top, 16, 162 - top, 3);
            }
            if (mark != null) {
                dc.setColor(Draw.ink, Graphics.COLOR_TRANSPARENT);
                dc.fillRectangle(x - 9, mark - 1, 18, 3);
            }
            Draw.text(dc, x, 178, weekdayLetter(p[:last] - 6 + i), 15, i == 6 ? Draw.ink : Draw.grey, Graphics.TEXT_JUSTIFY_CENTER);
            Draw.text(dc, x, 194, s == null ? "–" : colon(s), 14, pink(), Graphics.TEXT_JUSTIFY_CENTER);
            Draw.text(dc, x, 209, n == null ? "–" : colon(n), 14, Draw.ink, Graphics.TEXT_JUSTIFY_CENTER);
        }
        Draw.text(dc, 100, 238, "Need ›", 18, pink(), Graphics.TEXT_JUSTIFY_CENTER);
        Draw.text(dc, 164, 238, "Debt ›", 18, pink(), Graphics.TEXT_JUSTIFY_CENTER);
    }

    // ------------------------------------------------------------ sleep debt

    // Debt in whole minutes: the change over the unbroken run of nights ending
    // last night, a rise since the night before taking its place, and the debt
    // after one more night at the baseline need.
    function debtData(c) {
        var p = week(c);
        var debt = p[:debt];
        var now = debt[6];
        var row = Store.day(p[:last]);
        var base = positive(row, "nb");
        var out = {:last => p[:last], :debt => debt, :now => now, :base => base};
        if (now == null) {
            out[:why] = positive(row, "sl") == null ? "no sleep read for last night" : "no sleep need from Garmin";
            return out;
        }
        var first = 6;
        while (first > 0 && debt[first - 1] != null) { first--; }
        out[:next] = base == null ? null : SnapText.wholeMinutes(Score.sleepDebt(Collect.debt(row), base, base));
        if (first == 6) {
            out[:change] = "one night only";
            out[:tone] = 0;
        } else if (now > debt[5]) {
            out[:change] = short(now - debt[5]) + " last night";
            out[:tone] = 1;
        } else {
            var diff = now - debt[first];
            out[:change] = (diff == 0 ? "Steady" : short(diff.abs())) + " since " + Calendar.weekdayName(p[:last] - 6 + first);
            out[:tone] = diff > 0 ? 1 : diff < 0 ? -1 : 0;
        }
        return out;
    }

    // An up or down arrow left of centred text.
    function arrowed(dc, y, text, px, colour, down) {
        var w = Draw.width(dc, text, px);
        var x = 130 - (w + 14) / 2;
        Draw.text(dc, x + 14, y, text, px, colour, Graphics.TEXT_JUSTIFY_LEFT);
        arrow(dc, x + 4, y - (px * 2) / 5, down, colour);
    }

    function arrow(dc, x, y, down, colour) {
        var tip = down ? y + 7 : y - 7;
        var tail = down ? y - 7 : y + 7;
        var side = down ? tip - 5 : tip + 5;
        dc.setColor(colour, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(3);
        dc.drawLine(x, tail, x, tip);
        dc.drawLine(x - 5, side, x, tip);
        dc.drawLine(x, tip, x + 5, side);
        dc.setPenWidth(1);
    }

    function drawDebt(dc, c) {
        var p = debtData(c);
        title(dc, "Sleep debt");
        var now = p[:now];
        if (now == null) {
            Draw.centre(dc, 120, "Not estimated", 28, Draw.ink);
            Draw.centre(dc, 148, p[:why], 17, Draw.grey);
            action(dc, 235, "Tonight", 20);
            return;
        }
        Draw.centre(dc, 80, short(now), 46, pink());
        var tone = p[:tone];
        var colour = tone > 0 ? Draw.caution : tone < 0 ? Draw.good : Draw.ink;
        if (tone == 0) { Draw.centre(dc, 103, p[:change], 19, colour); }
        else { arrowed(dc, 103, p[:change], 19, colour, tone < 0); }
        dc.setColor(Draw.track, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(36, 181, 188, 2);
        var debt = p[:debt];
        for (var i = 0; i < 7; i++) {
            var x = 44 + i * 25;
            if (debt[i] == null) {
                Stress.hatch(dc, x - 8, x + 8, 122, 181);
            } else if (i > 0 && debt[i - 1] != null) {
                dc.setColor(pink(), Graphics.COLOR_TRANSPARENT);
                dc.setPenWidth(4);
                dc.drawLine(x - 25, debtY(debt[i - 1]), x, debtY(debt[i]));
                dc.setPenWidth(1);
            }
        }
        for (var i = 0; i < 7; i++) {
            var x = 44 + i * 25;
            if (debt[i] != null) {
                dc.setColor(pink(), Graphics.COLOR_TRANSPARENT);
                dc.fillCircle(x, debtY(debt[i]), i == 6 ? 6 : 4);
                Draw.text(dc, x, debtY(debt[i]) - 9, debt[i].toString(), 14, i == 6 ? Draw.ink : Draw.grey, Graphics.TEXT_JUSTIFY_CENTER);
            }
            Draw.text(dc, x, 199, weekdayLetter(p[:last] - 6 + i), 14, i == 6 ? Draw.ink : Draw.grey, Graphics.TEXT_JUSTIFY_CENTER);
        }
        var next = p[:next];
        if (next != null) {
            var y0 = debtY(now);
            var y1 = debtY(next);
            dc.setColor(Draw.ink, Graphics.COLOR_TRANSPARENT);
            dc.setPenWidth(3);
            for (var k = 1; k < 5; k += 2) { dc.drawLine(194 + 5 * k, y0 + (y1 - y0) * k / 5, 199 + 5 * k, y0 + (y1 - y0) * (k + 1) / 5); }
            dc.setPenWidth(2);
            dc.drawCircle(219, y1, 5);
            dc.setPenWidth(1);
            Draw.text(dc, 219, y1 - 9, next.toString(), 14, Draw.grey, Graphics.TEXT_JUSTIFY_CENTER);
            Draw.text(dc, 219, 199, "next", 14, Draw.grey, Graphics.TEXT_JUSTIFY_CENTER);
        }
        Draw.centre(dc, 217, p[:base] == null ? null : "vs baseline " + hm(p[:base]), 16, Draw.grey);
        action(dc, 240, "Tonight", 19);
    }

    function debtY(v) { return 182 - v * 3 / 5; }

    // ------------------------------------------------------------ tonight

    // When Garmin's night was last read, if that read can have covered the
    // row of day `d`: a read on a later day need not have.
    function readAt(d) {
        var z = Store.get("gz");
        return z instanceof Array && z[0] == d ? "as of " + Snap.wallTime(z[1], SleepStory.hour24()) : "read time unknown";
    }

    // Tonight's need and where it came from: Garmin's own number for this
    // night, else the app's estimate from the recent usual need and debt.
    function need(c) {
        var d = Bed.evening(c[:now], c[:tz]);
        var input = BedPlan.inputs(c[:now], c[:tz], null);
        var base = input["baseline"];
        var next = input["next"];
        var out = {:base => base, :min => null, :from => :none};
        var min = next != null ? next : SnapText.wholeMinutes(Bed.fallbackNeed(d, c[:tz], base, input["debt"]));
        if (min == null || min < 240 || min > 720) { return out; }
        out[:min] = min;
        if (next != null) {
            out[:from] = :garmin;
            out[:asOf] = readAt(d);
        } else {
            out[:from] = :estimate;
            out[:debt] = min - base;
        }
        return out;
    }

    function tonight(c) {
        var bed = Pages.plan(:sleep, c);
        var n = need(c);
        var schedule = Source.schedule();
        var wake = bed[:wake];
        if (wake == null && schedule != null) { wake = schedule[1]; }
        var out = {:sick => Snap.sick(), :bed => bed[:bed], :wake => wake, :need => n,
            :usual => bed[:bed] != null && !bed[:scheduled]};
        if (bed[:bed] == null) {
            var status = bed[:status];
            out[:why] = bed[:limited] ? "Too far before your bedtime" : bed[:expired] ? "Bedtime has passed" :
                n[:min] != null ? "Garmin wake unavailable" :
                status != null && !PersonalAppHost.WAITING.equals(status) ? status : "No recent Garmin sleep need";
        }
        return out;
    }

    function cueText() {
        var lead = Remind.settings()[0];
        if (lead == 0 && Pages.SleepCueMenu.offersSchedule()) { return "Cue off"; }
        var why = Pages.SleepCueMenu.missing();
        return why == null ? "Cue " + lead + " min before" : why;
    }

    function moon(dc, x, y, r) {
        dc.setAntiAlias(true);
        dc.setColor(pink(), Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(x, y, r);
        dc.setColor(Draw.paper, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(x + r * 9 / 20, y - r * 7 / 20, r * 17 / 20);
        dc.setAntiAlias(false);
    }

    function bigTime(dc, y, at, px) { Draw.centre(dc, y, SleepStory.shortTime(at), px, pink()); }

    function drawTonight(dc, c) {
        var p = tonight(c);
        title(dc, "Tonight");
        if (p[:sick]) {
            moon(dc, 130, 92, 26);
            Draw.centre(dc, 150, "Rest when ready", 27, Draw.ink);
            if (p[:wake] != null) { Draw.centre(dc, 180, "Wake " + SleepStory.time(p[:wake]), 21, Draw.grey); }
            Draw.centre(dc, 214, "No cue while sick", 18, Draw.grey);
            return;
        }
        var n = p[:need];
        if (p[:bed] == null) {
            Draw.centre(dc, 110, "No bed-by", 34, Draw.ink);
            Draw.centre(dc, 140, p[:why], 17, Draw.grey);
            action(dc, 210, "Sleep need", 20);
            return;
        }
        Draw.centre(dc, 59, "Bed by", 20, Draw.grey);
        bigTime(dc, 111, p[:bed], 60);
        timeline(dc, c, p);
        Draw.centre(dc, 187, "for " + hm(n[:min]) + (n[:from] == :estimate ? " estimate ›" : " need ›"), 20, Draw.ink);
        Draw.centre(dc, 202, n[:from] == :garmin ? "Garmin, " + n[:asOf] : null, 14, Draw.grey);
        if (WindDown.plan(Bed.evening(c[:now], c[:tz]), c) != null) { action(dc, 221, "Wind down", 19); }
        Draw.centre(dc, 239, cueText() + " ›", 16, Draw.grey);
    }

    // From 5 pm to the wake, or to 8 am when the wake is earlier.
    function timeline(dc, c, p) {
        var start = Clock.start(Bed.evening(c[:now], c[:tz]), c[:tz]) + 17 * 3600;
        var end = start + 15 * 3600;
        if (p[:wake] != null && p[:wake] > end) { end = p[:wake]; }
        var span = end - start;
        dc.setColor(Draw.track, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(34, 130, 192, 10, 5);
        var a = 34 + 192 * Stats.clamp(p[:bed] - start, 0, span) / span;
        var b = p[:wake] == null ? 226 : 34 + 192 * Stats.clamp(p[:wake] - start, 0, span) / span;
        dc.setColor(pink(), Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(a, 126, b - a, 18, 6);
        if (c[:now] >= start) {
            var x = 34 + 192 * Stats.clamp(c[:now] - start, 0, span) / span;
            dc.setColor(Draw.ink, Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(x - 1, 120, 3, 30);
            Draw.text(dc, x, 167, "now", 17, Draw.ink, Graphics.TEXT_JUSTIFY_CENTER);
        }
        if (p[:wake] != null) {
            Draw.text(dc, b, 167, (p[:usual] ? "usual " : "wake ") + SleepStory.shortTime(p[:wake]), 17, Draw.ink, Graphics.TEXT_JUSTIFY_RIGHT);
        }
    }

    // ------------------------------------------------------------ tonight's need

    function needRows(n) {
        if (n[:from] == :garmin) {
            var diff = n[:base] == null ? null : n[:min] - n[:base];
            return [["Garmin usual", n[:base] == null ? "–" : hm(n[:base])],
                ["Tonight’s change", diff == null ? "–" : (diff < 0 ? "−" : "+") + diff.abs() + " min"], ["Total", hm(n[:min])]];
        }
        if (n[:from] == :estimate) {
            return [["Garmin usual", hm(n[:base])], ["Recent debt", "+" + n[:debt] + " min"], ["Garmin tonight", "not sent"]];
        }
        return [["Garmin tonight", "not sent"], ["Recent need", n[:base] == null ? "none" : hm(n[:base])], ["Bed-by time", "none"]];
    }

    function drawNeed(dc, c) {
        var n = need(c);
        title(dc, "Tonight’s need");
        if (n[:min] == null) {
            Draw.centre(dc, 96, "None", 36, Draw.grey);
        } else {
            Draw.centre(dc, 96, hm(n[:min]), 52, pink());
        }
        Draw.centre(dc, 120, n[:from] == :garmin ? "total, Garmin Sleep Coach" : n[:from] == :estimate ? "total, Raring estimate" : "no Garmin need", 18, Draw.ink);
        if (n[:from] == :garmin) { Draw.centre(dc, 137, n[:asOf], 15, Draw.grey); }
        var rows = needRows(n);
        for (var i = 0; i < rows.size(); i++) {
            var y = 161 + i * 25;
            Draw.text(dc, 42, y, rows[i][0], 16, Draw.grey, Graphics.TEXT_JUSTIFY_LEFT);
            Draw.text(dc, 218, y, rows[i][1], 17, Draw.ink, Graphics.TEXT_JUSTIFY_RIGHT);
        }
    }

    // ------------------------------------------------------------ bedtimes

    // Seven detected sleep starts and tonight's bed-by, each in seconds from
    // the midnight the night ran over (negative before it).
    function starts(c) {
        var last = lastNight(c);
        var out = new [7];
        for (var i = 0; i < 7; i++) {
            out[i] = SleepStory.startOf(Store.day(last - 6 + i), last - 6 + i, c[:tz]);
        }
        var bed = Snap.sick() ? null : Pages.plan(:sleep, c)[:bed];
        var line = bed == null ? null : Clock.secondOf(bed, c[:tz]);
        if (line != null && line > Clock.DAY / 2) { line -= Clock.DAY; }
        return {:last => last, :starts => out, :bed => bed, :line => line};
    }

    function wall(seconds, suffix) {
        var at = (seconds + Clock.DAY) % Clock.DAY;
        var text = Snap.wallTime(at, SleepStory.hour24());
        return suffix || SleepStory.hour24() ? text : text.substring(0, text.length() - 3);
    }

    function hourLabel(seconds) {
        var h = (seconds + Clock.DAY) % Clock.DAY / 3600;
        if (SleepStory.hour24()) { return h.format("%02d") + ":00"; }
        return (h % 12 == 0 ? 12 : h % 12).toString() + (h < 12 ? " am" : " pm");
    }

    function drawBedtimes(dc, c) {
        var p = starts(c);
        var s = p[:starts];
        title(dc, "Fell asleep");
        var min = null;
        var max = null;
        for (var i = 0; i < 7; i++) {
            if (s[i] == null) { continue; }
            if (min == null || s[i] < min) { min = s[i]; }
            if (max == null || s[i] > max) { max = s[i]; }
        }
        if (min == null) {
            Draw.centre(dc, 120, "No recorded starts", 24, Draw.ink);
            Draw.centre(dc, 148, "in these seven nights", 17, Draw.grey);
            action(dc, 235, "Tonight", 20);
            return;
        }
        Draw.centre(dc, 61, min == max ? wall(min, true) : wall(min, false) + " to " + wall(max, false), 24, Draw.ink);
        Draw.centre(dc, 81, p[:bed] == null ? "detected sleep starts" : "line: tonight’s bed-by " + SleepStory.shortTime(p[:bed]), 17, pink());
        var lo = p[:line] != null && p[:line] < min ? p[:line] : min;
        var hi = p[:line] != null && p[:line] > max ? p[:line] : max;
        lo = (lo + Clock.DAY) / 3600 * 3600 - Clock.DAY;
        hi = (hi + Clock.DAY + 3599) / 3600 * 3600 - Clock.DAY;
        if (hi - lo < 7200) { hi = lo + 7200; }
        var span = hi - lo;
        var step = span > 4 * 3600 ? 7200 : 3600;
        for (var t = lo; t <= hi; t += step) {
            var y = 100 + 88 * (t - lo) / span;
            dc.setColor(Draw.track, Graphics.COLOR_TRANSPARENT);
            dc.drawLine(72, y, 226, y);
            Draw.text(dc, 66, y + 6, hourLabel(t), 17, Draw.grey, Graphics.TEXT_JUSTIFY_RIGHT);
        }
        if (p[:line] != null) {
            var y = 100 + 88 * (p[:line] - lo) / span;
            dc.setColor(pink(), Graphics.COLOR_TRANSPARENT);
            for (var x = 72; x < 222; x += 11) { dc.fillRectangle(x, y - 1, 7, 3); }
        }
        for (var i = 0; i < 7; i++) {
            var x = 82 + i * 22;
            if (s[i] != null) {
                var y = 100 + 88 * (s[i] - lo) / span;
                dc.setColor(Draw.ink, Graphics.COLOR_TRANSPARENT);
                dc.fillCircle(x, y, 6);
                if (i == 6 || s[i] == min || s[i] == max) {
                    Draw.text(dc, x, i == 6 || s[i] == max ? y + 20 : y - 9, wall(s[i], false), 14, Draw.ink, Graphics.TEXT_JUSTIFY_CENTER);
                }
            }
            // The evening the night began.
            Draw.text(dc, x, 213, weekdayLetter(p[:last] - 7 + i), 16, Draw.grey, Graphics.TEXT_JUSTIFY_CENTER);
        }
        action(dc, 237, "Tonight", 19);
    }

    // ------------------------------------------------------------ bedtime cue

    function cueStatus(c) {
        var lead = Remind.settings()[0];
        if (lead == 0) { return "No reminder"; }
        var why = Pages.SleepCueMenu.missing();
        if (why != null) { return why; }
        if (Snap.sick()) { return "No cue while sick"; }
        var cue = Bed.cue(c[:now], Bed.evening(c[:now], c[:tz]), c[:tz]);
        return cue == null || cue[0] - lead * 60 < c[:now] ? "No cue due tonight" : "Tonight at " + SleepStory.shortTime(cue[0] - lead * 60);
    }

    function drawCue(dc, c) {
        title(dc, "Bedtime cue");
        var lead = Remind.settings()[0];
        for (var i = 0; i < 4; i++) {
            var x = i % 2 == 0 ? 43 : 133;
            var y = i < 2 ? 56 : 116;
            var on = lead == i * 30;
            if (on) {
                dc.setColor(pink(), Graphics.COLOR_TRANSPARENT);
                dc.fillRoundedRectangle(x, y, 84, 52, 16);
            } else {
                dc.setColor(Draw.grey, Graphics.COLOR_TRANSPARENT);
                dc.setPenWidth(2);
                dc.drawRoundedRectangle(x, y, 84, 52, 16);
                dc.setPenWidth(1);
            }
            Draw.text(dc, x + 42, y + 34, i == 0 ? "Off" : i * 30 + " min", 23, on ? Draw.paper : Draw.ink, Graphics.TEXT_JUSTIFY_CENTER);
        }
        Draw.centre(dc, 204, cueStatus(c), 22, Draw.ink);
    }

    // Saves the lead the way the menu does, keeping the fixed Garmin cue.
    function setLead(lead) {
        var prefs = Remind.settings();
        prefs[0] = lead;
        Store.put(Remind.SETTINGS, prefs);
        Menu.refresh();
    }

    // ------------------------------------------------------------ taps

    // Whether the account, not the night, is what keeps Readiness waiting.
    function blocked(c) {
        var p = readiness(c);
        return p[:rec] == null && p[:checked] == null && p[:why].equals(PersonalAppHost.status(c[:now]));
    }

    // The page a tap on `key` at (x, y) opens, or null.
    function target(c, key, x, y) {
        if (key == :recovery) {
            return y >= 212 ? :tonight : y >= 126 ? :night : null;
        }
        if (key == :night) { return y >= 210 ? :sleep : null; }
        if (key == :sleep) { return y < 220 ? null : x < 132 ? :need : :debt; }
        if (key == :debt || key == :rhythm) { return y >= 216 ? :tonight : null; }
        if (key != :tonight) { return null; }
        var p = tonight(c);
        if (p[:sick]) { return null; }
        if (p[:bed] == null) { return y >= 185 && y <= 225 ? :need : null; }
        if (y >= 225) { return :cue; }
        if (y >= 206) { return WindDown.plan(Bed.evening(c[:now], c[:tz]), c) == null ? null : :windDown; }
        return y >= 118 ? :need : null;
    }

    // The lead a tap on the cue page chose, or null.
    function leadAt(x, y) {
        if (x < 43 || x > 217 || y < 56 || y > 168) { return null; }
        return (y < 112 ? 0 : 60) + (x < 130 ? 0 : 30);
    }
}
}
