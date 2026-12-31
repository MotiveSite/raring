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

    // White and not arrowed, so it doesn't look like something to tap.
    function title(dc, t) { Draw.centre(dc, 36, t, 20, Draw.ink); }
    function action(dc, y, label, px) { Draw.centre(dc, y, label + " ›", px, Draw.link); }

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
        out[:hrvLevel] = level(hrvWorse, hrvWorse == true && b[:hrv] && (Math.ln(hrv) - b[:base][0]) / b[:base][1] <= -Plan.UNWELL_SPREADS);
        out[:rhrLevel] = level(rhrWorse, rhrWorse == true && b[:rhr] && (rhr - b[:base][2]) / b[:base][3] >= Plan.UNWELL_SPREADS);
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
        var values = p[:slept] != null || p[:hrv] != null || p[:rhr] != null;
        if (rec != null) {
            Draw.centre(dc, 92, rec.toString(), 60, Draw.recColour(rec));
            // Right of centre: the longest note would meet the topic dots.
            Draw.text(dc, 133, 117, note == null ? standing(rec) : note, 20, note == null ? Draw.ink : Draw.caution, Graphics.TEXT_JUSTIFY_CENTER);
        } else {
            Draw.centre(dc, 70, "No score", 32, Draw.ink);
            Draw.centre(dc, 96, p[:why], 20, Draw.ink);
            Draw.centre(dc, 118, note, 18, waiting ? Draw.ink : Draw.caution);
        }
        if (values) {
            dc.setColor(Draw.track, Graphics.COLOR_TRANSPARENT);
            dc.drawLine(58, 125, 210, 125);
            readingRow(dc, 148, "Slept", p[:slept] == null ? "–" : hm(p[:slept]), p[:sleptLevel], p[:slept], p[:need]);
            readingRow(dc, 175, "HRV", p[:hrv] == null ? "–" : p[:hrv].toString(), p[:hrvLevel], p[:hrv], p[:uhrv]);
            readingRow(dc, 202, "Rest HR", p[:rhr] == null ? "–" : p[:rhr].toString(), p[:rhrLevel], p[:rhr], p[:urhr]);
            // One mark for all three rows: any of them opens Last night.
            dc.setColor(Draw.link, Graphics.COLOR_TRANSPARENT);
            dc.setPenWidth(3);
            dc.drawLine(219, 138, 227, 171);
            dc.drawLine(227, 171, 219, 204);
            dc.setPenWidth(1);
        }
        // Right of centre, clear of the arc's lower end.
        if (waiting) { Draw.text(dc, values ? 132 : 130, values ? 232 : 170, "Sync in Connect", values ? 20 : 22, Draw.ink, Graphics.TEXT_JUSTIFY_CENTER); }
        if (!waiting || !values) { action(dc, 235, "Tonight", 22); }
    }

    // What each reading is compared with is on Last night. The triangle says
    // which side of it the number is on; only the colour says if that is good.
    function readingRow(dc, y, name, value, level, v, ref) {
        var same = v == ref;
        var colour = same ? Draw.ink : rowColour(level);
        Draw.text(dc, 62, y, name, 22, Draw.ink, Graphics.TEXT_JUSTIFY_LEFT);
        Draw.text(dc, 193, y + 1, value, 27, colour, Graphics.TEXT_JUSTIFY_RIGHT);
        if (level == null || same) { return; }
        var up = v > ref;
        var base = up ? y - 2 : y - 14;
        var tip = up ? y - 14 : y - 2;
        dc.setColor(colour, Graphics.COLOR_TRANSPARENT);
        dc.fillPolygon([[198, base], [205, tip], [212, base]]);
    }

    // ------------------------------------------------------------ last night

    function drawNight(dc, c) {
        var p = readiness(c);
        title(dc, "Last night");
        scale(dc, 60, "HRV", p[:hrv] == null ? null : p[:hrv] + " ms", p[:hrv], p[:uhrv], 14, 14,
            p[:uhrv] == null ? "no usual" : "usual " + p[:uhrv]);
        scale(dc, 110, "Resting HR", p[:rhr] == null ? null : p[:rhr] + " bpm", p[:rhr], p[:urhr], 10, 10,
            p[:urhr] == null ? "no usual" : "usual " + p[:urhr]);
        scale(dc, 160, "Slept", p[:slept] == null ? null : hm(p[:slept]), p[:slept], p[:need], 180, 60,
            p[:need] == null ? "no need" : "need " + hm(p[:need]));
        var note = nightNote(c, p);
        if (note == null) {
            action(dc, 234, "7 nights", 22);
        } else {
            Draw.centre(dc, 215, note, 18, p[:checked] == null ? Draw.caution : Draw.ink);
            action(dc, 235, "7 nights", 20);
        }
    }

    // What the last check for a missing night came to, else the offer of the
    // sick switch when both readings are well out.
    function nightNote(c, p) {
        if (p[:checked] != null) { return p[:checked]; }
        var out = p[:hrvLevel] != null && p[:rhrLevel] != null && !Snap.sick() &&
            Plan.unwell(p[:hrv], p[:rhr], Score.nights(c[:d], new Lang.Method(Store, :day)));
        return out ? "Unwell? Menu › I'm sick" : null;
    }

    // A reading against its reference: the tick is the reference, the dot the
    // night, on a line from `below` under it to `above` over it.
    function scale(dc, y, name, text, v, ref, below, above, refText) {
        Draw.text(dc, 40, y, name, 20, Draw.ink, Graphics.TEXT_JUSTIFY_LEFT);
        Draw.text(dc, 40, y + 28, text == null ? "not in" : text, 29, Draw.ink, Graphics.TEXT_JUSTIFY_LEFT);
        dc.setColor(Draw.track, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(5);
        dc.drawLine(148, y + 9, 220, y + 9);
        dc.setPenWidth(1);
        if (ref != null) {
            var from = ref - below;
            var span = (below + above).toFloat();
            dc.setColor(Draw.ink, Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(148 + (72 * below / span).toNumber() - 1, y - 2, 3, 22);
            if (v != null) {
                dc.setColor(Draw.sleep, Graphics.COLOR_TRANSPARENT);
                dc.fillCircle(148 + (72 * Stats.clamp((v - from) / span, 0.0, 1.0)).toNumber(), y + 9, 8);
            }
        }
        Draw.text(dc, 224, y + 38, refText, 20, Draw.ink, Graphics.TEXT_JUSTIFY_RIGHT);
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
            debt[i] = Pages.SleepStory.debt(last - 6 + i);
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
        return read == 0 ? "No nights read" : known == 0 ? "No need to compare" : under + " of " + known + " short";
    }

    // The column whose night is written out, last night until a tap.
    var night = 6;

    function nightText(p) {
        var s = p[:slept][night];
        var n = p[:need][night];
        var day = weekdayShort(p[:last] - 6 + night);
        if (s == null) { return day + ": not read"; }
        return day + " " + colon(s) + (n == null ? ", no need" : " of " + colon(n));
    }

    function weekdayShort(d) { return Calendar.weekdayName(d).substring(0, 3); }

    function drawSleepNeed(dc, c) {
        var p = week(c);
        title(dc, "Sleep vs need");
        Draw.centre(dc, 62, sleepSummary(p), 22, Draw.ink);
        Draw.centre(dc, 86, nightText(p), 22, Draw.sleep);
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
            var top = s == null ? null : 184 - (s - lo) * 84 / (hi - lo);
            var mark = n == null ? null : 184 - (n - lo) * 84 / (hi - lo);
            if (top != null) {
                if (mark != null && mark < top) { Stress.hatch(dc, x - 8, x + 8, mark, top); }
                dc.setColor(Draw.sleep, Graphics.COLOR_TRANSPARENT);
                dc.fillRoundedRectangle(x - 8, top, 16, 184 - top, 3);
            }
            if (mark != null) {
                dc.setColor(Draw.ink, Graphics.COLOR_TRANSPARENT);
                dc.fillRectangle(x - 9, mark - 1, 18, 3);
            }
            if (s == null) { Draw.text(dc, x, 182, "–", 18, Draw.ink, Graphics.TEXT_JUSTIFY_CENTER); }
            Draw.text(dc, x, 204, weekdayLetter(p[:last] - 6 + i), 20, Draw.ink, Graphics.TEXT_JUSTIFY_CENTER);
            if (i == night) {
                dc.setColor(Draw.sleep, Graphics.COLOR_TRANSPARENT);
                dc.fillRectangle(x - 8, 208, 16, 3);
            }
        }
        Draw.text(dc, 94, 232, "Need ›", 20, Draw.link, Graphics.TEXT_JUSTIFY_CENTER);
        Draw.text(dc, 168, 232, "Debt ›", 20, Draw.link, Graphics.TEXT_JUSTIFY_CENTER);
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
            Draw.centre(dc, 148, p[:why], 20, Draw.ink);
            action(dc, 235, "Tonight", 22);
            return;
        }
        Draw.centre(dc, 82, short(now), 46, Draw.ink);
        var tone = p[:tone];
        var colour = tone > 0 ? Draw.caution : tone < 0 ? Draw.good : Draw.ink;
        if (tone == 0) { Draw.centre(dc, 108, p[:change], 22, colour); }
        else { arrowed(dc, 108, p[:change], 22, colour, tone < 0); }
        dc.setColor(Draw.track, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(36, 192, 188, 2);
        var debt = p[:debt];
        var first = null;
        for (var i = 0; i < 7; i++) {
            var x = 44 + i * 22;
            if (debt[i] == null) {
                Stress.hatch(dc, x - 8, x + 8, 134, 192);
            } else {
                if (first == null) { first = i; }
                if (i > 0 && debt[i - 1] != null) {
                    dc.setColor(Draw.sleep, Graphics.COLOR_TRANSPARENT);
                    dc.setPenWidth(4);
                    dc.drawLine(x - 22, debtY(debt[i - 1]), x, debtY(debt[i]));
                    dc.setPenWidth(1);
                }
            }
        }
        for (var i = 0; i < 7; i++) {
            var x = 44 + i * 22;
            if (debt[i] != null) {
                dc.setColor(Draw.sleep, Graphics.COLOR_TRANSPARENT);
                dc.fillCircle(x, debtY(debt[i]), i == 6 ? 6 : 4);
                // Only where the line starts: last night's is the big number.
                if (i == first && i < 5) { Draw.text(dc, x, debtY(debt[i]) - 9, debt[i].toString(), 18, Draw.ink, Graphics.TEXT_JUSTIFY_CENTER); }
            }
            Draw.text(dc, x, 213, weekdayLetter(p[:last] - 6 + i), 20, Draw.ink, Graphics.TEXT_JUSTIFY_CENTER);
        }
        var next = p[:next];
        if (next != null) {
            var y0 = debtY(now);
            var y1 = debtY(next);
            dc.setColor(Draw.ink, Graphics.COLOR_TRANSPARENT);
            dc.setPenWidth(3);
            for (var k = 1; k < 5; k += 2) { dc.drawLine(178 + 5 * k, y0 + (y1 - y0) * k / 5, 183 + 5 * k, y0 + (y1 - y0) * (k + 1) / 5); }
            dc.setPenWidth(2);
            dc.drawCircle(203, y1, 5);
            dc.setPenWidth(1);
            Draw.text(dc, 206, y1 - 9, next.toString(), 18, Draw.ink, Graphics.TEXT_JUSTIFY_CENTER);
            Draw.text(dc, 205, 213, "next", 18, Draw.ink, Graphics.TEXT_JUSTIFY_CENTER);
        }
        action(dc, 235, "Tonight", 20);
    }

    function debtY(v) { return 190 - v * 3 / 5; }

    // ------------------------------------------------------------ tonight

    // When Garmin's night was last read, if that read can have covered the
    // row of day `d`: a read on a later day need not have.
    function readAt(d) {
        var z = Store.get("gz");
        return z instanceof Array && z[0] == d ? "as of " + Snap.wallTime(z[1], Pages.SleepStory.hour24()) : "read time unknown";
    }

    // Tonight's need and where it came from: Garmin's own number for this
    // night, else the app's estimate from the recent usual need and debt.
    function need(c) {
        var d = Bed.evening(c[:now], c[:tz]);
        var input = Pages.BedPlan.inputs(c[:now], c[:tz], null);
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
        // A bed-by kept through one empty schedule reply can outlive the need it came from.
        var by = n[:min] == null ? null : bed[:bed];
        var out = {:sick => Snap.sick(), :bed => by, :wake => wake, :need => n,
            :usual => by != null && !bed[:scheduled]};
        if (by == null) {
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
        return why == null ? "Cue " + lead + " min" : why.equals("No sleep schedule") ? "No schedule" : why;
    }

    function moon(dc, x, y, r) {
        dc.setAntiAlias(true);
        dc.setColor(Draw.sleep, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(x, y, r);
        dc.setColor(Draw.paper, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(x + r * 9 / 20, y - r * 7 / 20, r * 17 / 20);
        dc.setAntiAlias(false);
    }

    function bigTime(dc, y, at, px) { Draw.centre(dc, y, Pages.SleepStory.shortTime(at), px, Draw.sleep); }

    function drawTonight(dc, c) {
        var p = tonight(c);
        title(dc, "Tonight");
        if (p[:sick]) {
            moon(dc, 130, 92, 26);
            Draw.centre(dc, 150, "Rest when ready", 27, Draw.ink);
            if (p[:wake] != null) { Draw.centre(dc, 182, "Wake " + Pages.SleepStory.time(p[:wake]), 25, Draw.ink); }
            Draw.centre(dc, 218, "No cue while sick", 20, Draw.ink);
            return;
        }
        var n = p[:need];
        if (p[:bed] == null) {
            Draw.centre(dc, 110, "No bed-by", 34, Draw.ink);
            Draw.centre(dc, 142, p[:why], 20, Draw.ink);
            action(dc, 212, "Sleep need", 22);
            return;
        }
        Draw.centre(dc, 62, "Bed by", 22, Draw.ink);
        bigTime(dc, 113, p[:bed], 60);
        timeline(dc, c, p);
        action(dc, 192, (n[:from] == :estimate ? "Estimate " : "Need ") + hm(n[:min]), 22);
        if (Pages.WindDown.plan(Bed.evening(c[:now], c[:tz]), c) != null) { action(dc, 217, "Wind down", 22); }
        action(dc, 239, cueText(), 18);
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
        dc.setColor(Draw.sleep, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(a, 126, b - a, 18, 6);
        if (c[:now] >= start) {
            var x = 34 + 192 * Stats.clamp(c[:now] - start, 0, span) / span;
            dc.setColor(Draw.ink, Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(x - 1, 120, 3, 30);
            Draw.text(dc, x, 168, "now", 20, Draw.ink, Graphics.TEXT_JUSTIFY_CENTER);
        }
        if (p[:wake] != null) {
            Draw.text(dc, b, 168, (p[:usual] ? "usual " : "wake ") + Pages.SleepStory.shortTime(p[:wake]), 20, Draw.ink, Graphics.TEXT_JUSTIFY_RIGHT);
        }
    }

    // ------------------------------------------------------------ tonight's need

    function needRows(n) {
        if (n[:from] == :garmin) {
            var diff = n[:base] == null ? null : n[:min] - n[:base];
            return [["Usual", n[:base] == null ? "–" : hm(n[:base])],
                ["Tonight", diff == null ? "–" : (diff < 0 ? "−" : "+") + diff.abs() + " min"], ["Total", hm(n[:min])]];
        }
        if (n[:from] == :estimate) {
            return [["Usual", hm(n[:base])], ["Debt", "+" + n[:debt] + " min"], ["Garmin", "not sent"]];
        }
        return [["Garmin", "not sent"], ["Recent", n[:base] == null ? "none" : hm(n[:base])], ["Bed by", "none"]];
    }

    function drawNeed(dc, c) {
        var n = need(c);
        title(dc, "Sleep need");
        if (n[:min] == null) {
            Draw.centre(dc, 96, "None", 36, Draw.ink);
        } else {
            Draw.centre(dc, 96, hm(n[:min]), 52, Draw.sleep);
        }
        Draw.centre(dc, 121, n[:from] == :garmin ? "Garmin Sleep Coach" : n[:from] == :estimate ? "Raring estimate" : "no Garmin need", 20, Draw.ink);
        if (n[:from] == :garmin) { Draw.centre(dc, 143, n[:asOf], 18, Draw.ink); }
        var rows = needRows(n);
        for (var i = 0; i < rows.size(); i++) {
            var y = 167 + i * 26;
            Draw.text(dc, 50, y, rows[i][0], 22, Draw.ink, Graphics.TEXT_JUSTIFY_LEFT);
            Draw.text(dc, 210, y, rows[i][1], 22, Draw.ink, Graphics.TEXT_JUSTIFY_RIGHT);
        }
    }

    // ------------------------------------------------------------ fell asleep

    // The seven nights to the last one, each detected sleep start in minutes
    // from the midnight that night ran over (negative before it).
    function starts(c) {
        var last = lastNight(c);
        var out = new [7];
        for (var i = 0; i < 7; i++) {
            var s = Pages.SleepStory.startOf(Store.day(last - 6 + i), last - 6 + i, c[:tz]);
            out[i] = s == null ? null : (s + Clock.DAY) / 60 - Clock.DAY / 60;
        }
        return {:last => last, :starts => out};
    }

    // What the time axis spans, in the same minutes: [from, to, labelled line].
    // Whole hours, at least two, with midnight labelled when the span reaches it.
    function startAxis(min, max) {
        var from = (min + 1440) / 60 * 60 - 1440;
        var to = (max + 1440 + 59) / 60 * 60 - 1440;
        if (to - from < 120) { to = from + 120; }
        var at = from <= 0 && to >= 0 ? 0 : from + (to - from) / 120 * 60;
        if (at == from) { from -= 60; }
        if (at == to) { to += 60; }
        return [from, to, at];
    }

    function daySecond(m) { return (m + 1440) % 1440 * 60; }

    function startText(m) {
        var h24 = Pages.SleepStory.hour24();
        var text = Snap.wallTime(daySecond(m), h24);
        return h24 ? text : text.substring(0, text.length() - 3);
    }

    function hourLabel(m) {
        var h = daySecond(m) / 3600;
        if (Pages.SleepStory.hour24()) { return h.format("%02d") + ":00"; }
        return (h % 12 == 0 ? 12 : h % 12).toString() + (h < 12 ? " am" : " pm");
    }

    function drawBedtimes(dc, c) {
        var p = starts(c);
        var s = p[:starts];
        title(dc, "Fell asleep");
        var count = 0;
        var min = null;
        var max = null;
        for (var i = 0; i < 7; i++) {
            if (s[i] == null) { continue; }
            count++;
            if (min == null || s[i] < min) { min = s[i]; }
            if (max == null || s[i] > max) { max = s[i]; }
        }
        if (count == 0) {
            Draw.centre(dc, 120, "No recorded starts", 25, Draw.ink);
            Draw.centre(dc, 150, "in these seven nights", 20, Draw.ink);
            action(dc, 235, "Tonight", 22);
            return;
        }
        Draw.centre(dc, 64, count == 1 ? "1 night recorded" : min == max ? "Same start time" : short(max - min) + " apart",
            25, Draw.ink);
        startRows(dc, p[:last], s, startAxis(min, max));
        action(dc, 235, "Tonight", 20);
    }

    // One row a night, later further right, the last night on a filled row.
    function startRows(dc, last, s, axis) {
        // Room for the widest time at the right, whatever the times are.
        var left = 96;
        var right = 197 - Draw.width(dc, "00:00", 20).toNumber();
        var from = axis[0];
        var span = axis[1] - from;
        var at = axis[2];
        var perHour = (right - left) * 60 / span;
        var step = perHour >= 14 ? 60 : perHour >= 7 ? 120 : 180;
        dc.setColor(Draw.track, Graphics.COLOR_TRANSPARENT);
        for (var t = from; t <= axis[1]; t += 60) {
            if ((t - at) % step != 0) { continue; }
            var x = left + (right - left) * (t - from) / span;
            dc.fillRectangle(t == at ? x - 1 : x, 92, t == at ? 3 : 1, 124);
        }
        var x = left + (right - left) * (at - from) / span;
        var name = hourLabel(at);
        var label = Stats.clamp(x, 112, 140);
        var half = Draw.width(dc, name, 18).toNumber() / 2;
        Draw.text(dc, label, 86, name, 18, Draw.ink, Graphics.TEXT_JUSTIFY_CENTER);
        Draw.text(dc, label - half - 8, 86, "earlier", 18, Draw.ink, Graphics.TEXT_JUSTIFY_RIGHT);
        Draw.text(dc, label + half + 8, 86, "later", 18, Draw.ink, Graphics.TEXT_JUSTIFY_LEFT);
        for (var i = 0; i < 7; i++) {
            var y = 98 + i * 18;
            var ink = Draw.ink;
            if (i == 6) {
                dc.setColor(Draw.sleep, Graphics.COLOR_TRANSPARENT);
                dc.fillRoundedRectangle(44, y - 9, 172, 19, 6);
                ink = Draw.paper;
            }
            // The evening the night began.
            Draw.text(dc, 82, y + 7, Calendar.weekdayName(last - 7 + i), 20, ink, Graphics.TEXT_JUSTIFY_RIGHT);
            Draw.text(dc, 211, y + 7, s[i] == null ? "–" : startText(s[i]), 20, ink, Graphics.TEXT_JUSTIFY_RIGHT);
            if (s[i] != null) {
                dc.setColor(ink, Graphics.COLOR_TRANSPARENT);
                dc.fillCircle(left + (right - left) * (s[i] - from) / span, y, i == 6 ? 7 : 5);
            }
        }
    }

    // ------------------------------------------------------------ bedtime cue

    function cueStatus(c) {
        var lead = Remind.settings()[0];
        if (lead == 0) { return "No reminder"; }
        var why = Pages.SleepCueMenu.missing();
        if (why != null) { return why; }
        if (Snap.sick()) { return "No cue while sick"; }
        var cue = Bed.cue(c[:now], Bed.evening(c[:now], c[:tz]), c[:tz]);
        return cue == null || cue[0] - lead * 60 < c[:now] ? "No cue due tonight" : "Tonight at " + Pages.SleepStory.shortTime(cue[0] - lead * 60);
    }

    function drawCue(dc, c) {
        title(dc, "Bedtime cue");
        var lead = Remind.settings()[0];
        for (var i = 0; i < 4; i++) {
            var x = i % 2 == 0 ? 43 : 133;
            var y = i < 2 ? 56 : 116;
            var on = lead == i * 30;
            if (on) {
                dc.setColor(Draw.link, Graphics.COLOR_TRANSPARENT);
                dc.fillRoundedRectangle(x, y, 84, 52, 16);
            } else {
                dc.setColor(Draw.ink, Graphics.COLOR_TRANSPARENT);
                dc.setPenWidth(2);
                dc.drawRoundedRectangle(x, y, 84, 52, 16);
                dc.setPenWidth(1);
            }
            Draw.text(dc, x + 42, y + 34, i == 0 ? "Off" : i * 30 + " min", 25, on ? Draw.paper : Draw.ink, Graphics.TEXT_JUSTIFY_CENTER);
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
            if (y < 218) { return y >= 126 ? :night : null; }
            // While the readings wait on a sync, the foot says so and isn't a way to Tonight.
            var p = readiness(c);
            return p[:checked] != null && (p[:slept] != null || p[:hrv] != null || p[:rhr] != null) ? :night : :tonight;
        }
        if (key == :night) { return y >= 210 ? :sleep : null; }
        if (key == :sleep) {
            if (y >= 214) { return x < 132 ? :need : :debt; }
            var i = (x - 36) / 27;
            if (y < 96 || i < 0 || i > 6) { return null; }
            night = i;
            return :sleep;
        }
        if (key == :debt || key == :rhythm) { return y >= 216 ? :tonight : null; }
        if (key != :tonight) { return null; }
        var p = tonight(c);
        if (p[:sick]) { return null; }
        if (p[:bed] == null) { return y >= 185 && y <= 225 ? :need : null; }
        if (y >= 222) { return :cue; }
        if (y >= 198) { return Pages.WindDown.plan(Bed.evening(c[:now], c[:tz]), c) == null ? null : :windDown; }
        return y >= 118 ? :need : null;
    }

    // The lead a tap on the cue page chose, or null.
    function leadAt(x, y) {
        if (x < 43 || x > 217 || y < 56 || y > 168) { return null; }
        return (y < 112 ? 0 : 60) + (x < 130 ? 0 : 30);
    }
}
}
