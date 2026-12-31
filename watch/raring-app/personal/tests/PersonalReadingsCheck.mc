import Toybox.Lang;
import Toybox.StringUtil;
import Toybox.System;
import Toybox.Timer;

// This fixture builds with -r to exercise the release reader. The usual
// debug capture is excluded; supply the sink only in the Personal check.
(:background :glance)
module Log {
    var capture = null;
}

module PersonalReadingsCheck {
    function run(done) { new PersonalReadingsCheckRun(done).next(); }

    function cases() {
        return [
            :personalSleepKeepsTheWindow,
            :personalSleepRetiresAReversedOrMissingWindow,
            :personalSleepNeedsAloneLeaveTheWindow,
            :personalSleepJoinsShuffledDatesAndReusesStoreFields,
            :personalSleepFallbackDoesNotTurnRecommendationsIntoMeasurements,
            :personalSleepKeepsSignedEpochWakeAndLeavesOtherFormsUnread,
            :personalSleepDoesNotUseInvalidScoreOrOverflowMinutes,
            :personalSleepRejectsBadJoinDatesAndConflictingDuplicates,
            :personalSleepTextKeepsSdkValuesWithinTheReplyLimit,
            :personalSleepTextBoundsDepthAndStrings,
            :personalSleepTextAcceptsSkippedJsonValues,
            :personalSleepTextRejectsMalformedSkippedValues,
            :personalSleepTextAcceptsCombinedLimits,
            :personalSleepTextRejectsLateMalformedByte,
            :personalSleepTextRejectsTooManyValuesAtCombinedLimits,
            :personalSleepTextAccepts5000AsciiBytes,
            :personalSleepTextAccepts5000Utf8Bytes,
            :personalSleepTextRejects5001Utf8Bytes,
            :personalSleepTextAcceptsLongSkippedNumber,
            :personalSleepTextKeepsUtf8AcrossWindows,
            :personalSleepTextBoundsUtf8StringBytes,
            :personalSleepTextAcceptsTheValueLimit,
            :personalSleepTextRejectsOneValueMore,
            :personalSleepTextAcceptsTheEscapeLimit,
            :personalSleepTextRejectsOneEscapeMore,
            :personalHrvOnlyMapsDatedLastNightValues,
            :personalAgeKeepsVerifiedTenthsUnderGarminsDate,
            :personalRunningTakesLatestEligiblePointInEachCalendarWindow
        ];
    }

    function expect(ok) { if (!ok) { throw new Lang.Exception(); } }

    function equal(want, got) { expect(want == got); }

    // Each dictionary case also runs as the plain text the service reads,
    // and must map to the same rows.
    function sleepRows(body, first, last) {
        var rows = PersonalForegroundReads.PersonalRanges.sleepRows(body, first, last);
        if (body instanceof Array || body instanceof Dictionary) {
            expect(same(rows, PersonalForegroundReads.PersonalRanges.sleepRows(json(body), first, last)));
        }
        return rows;
    }

    function same(a, b) {
        if (a instanceof Dictionary) {
            if (!(b instanceof Dictionary) || a.size() != b.size()) { return false; }
            var keys = a.keys();
            for (var i = 0; i < keys.size(); i++) {
                if (!b.hasKey(keys[i]) || !same(a[keys[i]], b[keys[i]])) { return false; }
            }
            return true;
        }
        if (a == null || b == null) { return a == b; }
        return a == b && (a instanceof Number) == (b instanceof Number) && (a instanceof Float) == (b instanceof Float);
    }

    // The JSON text the SDK decodes into v.
    function json(v) {
        if (v == null) { return "null"; }
        if (v instanceof Boolean) { return v ? "true" : "false"; }
        if (v instanceof Number || v instanceof Long) { return v.toString(); }
        if (v instanceof Float || v instanceof Double) { return v.format("%.6f"); }
        if (v instanceof String) {
            var out = "\"";
            var chars = v.toCharArray();
            for (var i = 0; i < chars.size(); i++) {
                var c = chars[i].toString();
                out += c.equals("\"") || c.equals("\\") ? "\\" + c : c;
            }
            return out + "\"";
        }
        var out = "";
        if (v instanceof Array) {
            for (var i = 0; i < v.size(); i++) { out += (i == 0 ? "" : ",") + json(v[i]); }
            return "[" + out + "]";
        }
        var keys = v.keys();
        for (var i = 0; i < keys.size(); i++) { out += (i == 0 ? "" : ",") + json(keys[i]) + ":" + json(v[keys[i]]); }
        return "{" + out + "}";
    }

    function repeat(part, count) {
        var text = "";
        while (count > 0) {
            if ((count & 1) != 0) { text += part; }
            count >>= 1;
            if (count > 0) { part += part; }
        }
        return text;
    }

    function personalSleepKeepsTheWindow() {
        var d = Calendar.civil(2024, 3, 1);
        var row = {"calendarDate" => "2024-03-01", "sleepTimeSeconds" => 25200,
            "sleepStartTimestampGMT" => 1709244000123l, "sleepEndTimestampGMT" => 1709272800456l};
        var day = sleepRows([row], d, d)[Store.dayKey(d)];
        expect(day["ws"] instanceof Number && day["we"] instanceof Number);
        equal(1709244000, day["ws"]);
        equal(1709272800, day["we"]);
        var conflict = {"calendarDate" => "2024-03-01", "sleepTimeSeconds" => 25200,
            "sleepStartTimestampGMT" => 1709244000123l, "sleepEndTimestampGMT" => 1709272801456l};
        expect(sleepRows([row, conflict], d, d) == null);
        return true;
    }

    function personalSleepRetiresAReversedOrMissingWindow() {
        var d = Calendar.civil(2024, 3, 1);
        var start = 1709244000000l;
        var row = {"calendarDate" => "2024-03-01", "sleepTimeSeconds" => 25200};
        var key = Store.dayKey(d);
        var invalid = [[start + 1000, start], [start, start], [start, null], [null, start],
            [0, start], [start, -1], [start, start + 86401000], [start, start + 1],
            [start, "1709272800000"], [start, 1709272800000.5d], [2147483647000l, 2147483648000l]];
        for (var i = 0; i < invalid.size(); i++) {
            row["sleepStartTimestampGMT"] = invalid[i][0];
            row["sleepEndTimestampGMT"] = invalid[i][1];
            var day = sleepRows([row], d, d)[key];
            equal(0, day["ws"]);
            equal(0, day["we"]);
            equal(420, day["sl"]);
        }
        row["sleepStartTimestampGMT"] = start;
        row.remove("sleepEndTimestampGMT");
        var missing = sleepRows([row], d, d)[key];
        equal(0, missing["ws"]);
        equal(0, missing["we"]);
        row["sleepEndTimestampGMT"] = start + 86400000;
        var limit = sleepRows([row], d, d)[key];
        equal(1709244000, limit["ws"]);
        equal(1709330400, limit["we"]);
        return true;
    }

    // A dated row with only sleep-need fields has no sleep reading to replace the stored window with.
    function personalSleepNeedsAloneLeaveTheWindow() {
        var d = Calendar.civil(2024, 3, 1);
        var key = Store.dayKey(d);
        var need = {"baseline" => 431, "actual" => 462, "calendarDate" => "2024-03-01"};
        var day = sleepRows([{"calendarDate" => "2024-03-01", "sleepNeed" => need,
            "nextSleepNeed" => {"actual" => 482, "calendarDate" => "2024-03-02"}}], d, d)[key];
        equal(3, day.size());
        equal(462, day["nd"]);
        equal(431, day["nb"]);
        equal(482, day["nx"]);
        expect(!day.hasKey("ws") && !day.hasKey("we"));
        // One sleep reading beside the needs does retire it.
        day = sleepRows([{"calendarDate" => "2024-03-01", "sleepNeed" => need, "awakeSleepSeconds" => 60}], d, d)[key];
        equal(0, day["ws"]);
        equal(0, day["we"]);
        equal(1, day["ab"]);
        return true;
    }

    function personalSleepJoinsShuffledDatesAndReusesStoreFields() {
        var first = Calendar.civil(2024, 2, 28);
        var rows = sleepRows([
            {"calendarDate" => "2024-03-01", "sleepTimeSeconds" => 25290, "awakeSleepSeconds" => 0,
             "sleepScores" => {"overall" => {"value" => 83}, "duration" => {"value" => 88}},
             "sleepNeed" => {"actual" => 461.5, "baseline" => 431, "calendarDate" => "2024-03-01"},
             "nextSleepNeed" => {"actual" => 482, "calendarDate" => "2024-03-02"},
             "sleepEndTimestampLocal" => 1709275647000l},
            {"calendarDate" => "2024-02-28", "awakeSleepSeconds" => 30}
        ], first, first + 2);
        expect(rows != null);
        equal(2, rows.size());
        equal(1, rows[Store.dayKey(first)]["ab"]);
        expect(rows[Store.dayKey(first + 1)] == null);
        var day = rows[Store.dayKey(first + 2)];
        // Seven readings plus the cleared event window and unavailable timing.
        equal(12, day.size());
        equal(0, day["pn"]);
        equal(0, day["pr"]);
        equal(0, day["lt"]);
        equal(422, day["sl"]);
        equal(83, day["ss"]);
        equal(462, day["nd"]);
        equal(431, day["nb"]);
        equal(482, day["nx"]);
        equal(24447, day["be"]);
        equal(0, day["ab"]);
        return true;
    }

    function personalSleepFallbackDoesNotTurnRecommendationsIntoMeasurements() {
        var d = Calendar.civil(2024, 2, 29);
        var need = {"calendarDate" => "2024-02-29", "baseline" => 430.5};
        var next = {"calendarDate" => "2024-03-01", "actual" => 480};
        var row = {"calendarDate" => "2024-02-29", "sleepNeed" => need, "nextSleepNeed" => next,
                   "sleepTimeSeconds" => 25290, "sleepEndTimestampLocal" => 1709189247000l,
                   "awakeSleepSeconds" => 0, "sleepScores" => {"overall" => {"value" => 83}}};
        var key = Store.dayKey(d);
        equal(431, sleepRows([row], d, d)[key]["nd"]);
        need["actual"] = null;
        equal(431, sleepRows([row], d, d)[key]["nd"]);
        for (var i = 0; i < 3; i++) {
            need["actual"] = ["460", 0, {"value" => 460}][i];
            var badActual = sleepRows([row], d, d)[key];
            expect(badActual["nd"] == null);
            equal(431, badActual["nb"]);
        }
        need["actual"] = 460;
        row["calendarDate"] = "";
        var recommendation = sleepRows([row], d, d)[key];
        equal(2, recommendation.size());
        equal(431, recommendation["nb"]);
        equal(480, recommendation["nx"]);
        row["calendarDate"] = "2024-02-29";
        need["calendarDate"] = "2024-03-01";
        next["calendarDate"] = "2024-03-02";
        var disagree = sleepRows([row], d, d)[key];
        equal(422, disagree["sl"]);
        expect(disagree["nb"] == null && disagree["nd"] == null && disagree["nx"] == null);
        return true;
    }

    function personalSleepKeepsSignedEpochWakeAndLeavesOtherFormsUnread() {
        var d = Calendar.civil(2024, 2, 29);
        var row = {"calendarDate" => "2024-02-29"};
        var key = Store.dayKey(d);
        var midnight = 1709164800000l;
        var good = [midnight - 60000, midnight + 129600000, midnight - 129600000, (midnight + 24447000).toDouble()];
        var want = [-60, 129600, -129600, 24447];
        for (var i = 0; i < good.size(); i++) {
            row["sleepEndTimestampLocal"] = good[i];
            equal(want[i], sleepRows([row], d, d)[key]["be"]);
        }
        // Garmin sends local epoch milliseconds. Any other end, text included, leaves the
        // night unread, with a log line, instead of a misread or a zero.
        var bad = ["2024-02-29T06:47:27", "2024-02-28T23:59:00Z", "", 0, -1, true,
                   midnight - 129600001, midnight + 129600001, midnight.toDouble() + 0.5];
        row["awakeSleepSeconds"] = 0;
        row["sleepTimeSeconds"] = 25290;
        row["sleepNeed"] = {"calendarDate" => "2024-02-29", "baseline" => 431, "actual" => 461};
        var off = Log.off;
        Log.off = false;
        for (var j = 0; j < bad.size(); j++) {
            row["sleepEndTimestampLocal"] = bad[j];
            Log.capture = [];
            var rows = sleepRows([row], d, d);
            var lines = Log.capture;
            Log.capture = null;
            expect(rows != null && rows.size() == 0);
            // Once as the dictionary and once as the text the service reads.
            expect(lines.size() == 2 && lines[0].equals("SLEEP end unreadable 2024-02-29") && lines[1].equals(lines[0]));
        }
        // Values the text form can't carry: refused the same way, logged once.
        var raw = [midnight.toFloat(), {}];
        for (var k = 0; k < raw.size(); k++) {
            row["sleepEndTimestampLocal"] = raw[k];
            Log.capture = [];
            var rows = PersonalForegroundReads.PersonalRanges.sleepRows([row], d, d);
            var lines = Log.capture;
            Log.capture = null;
            expect(rows != null && rows.size() == 0 && lines.size() == 1 && lines[0].equals("SLEEP end unreadable 2024-02-29"));
        }
        Log.off = off;
        row["sleepEndTimestampLocal"] = null;
        equal(422, sleepRows([row], d, d)[key]["sl"]);
        return true;
    }

    function personalSleepDoesNotUseInvalidScoreOrOverflowMinutes() {
        var d = Calendar.civil(2024, 2, 29);
        var key = Store.dayKey(d);
        var row = {"calendarDate" => "2024-02-29", "sleepTimeSeconds" => 2147483617,
            "sleepScores" => {"overall" => {"value" => 83, "qualifierKey" => "INVALID"}},
            "sleepNeed" => {"baseline" => 59.9}, "awakeSleepSeconds" => 43201};
        var day = sleepRows([row], d, d)[key];
        equal(6, day.size());
        equal(0, day["ws"]);
        equal(0, day["pn"]);
        equal(0, day["pr"]);
        equal(0, day["lt"]);
        equal(35791394, day["sl"]);
        row["sleepTimeSeconds"] = 0;
        equal(0, sleepRows([row], d, d).size());
        return true;
    }

    function personalSleepRejectsBadJoinDatesAndConflictingDuplicates() {
        var d = Calendar.civil(2024, 2, 29);
        var one = {"calendarDate" => "2024-02-29", "awakeSleepSeconds" => 0};
        var same = {"calendarDate" => "2024-02-29", "awakeSleepSeconds" => 0, "ignored" => 42};
        equal(1, sleepRows([one, same], d, d).size());
        same["awakeSleepSeconds"] = 1; // Different measurement even though both round to 0.
        expect(sleepRows([one, same], d, d) == null);
        var nested = {"sleepNeed" => {"calendarDate" => "2024-02-29", "baseline" => 431}};
        expect(sleepRows([one, nested], d, d) == null);
        nested["calendarDate"] = "2024-02-30";
        expect(sleepRows([nested], d, d) == null);
        nested.remove("calendarDate");
        nested["sleepNeed"]["calendarDate"] = "2024-02-28";
        expect(sleepRows([nested], d, d) == null);
        expect(sleepRows([{"nextSleepNeed" => {"calendarDate" => "2024-03-01"}}], d, d) == null);
        var invalid = new [2];
        invalid[0] = one;
        invalid[1] = 42;
        expect(sleepRows(invalid, d, d) == null);
        expect(sleepRows({}, d, d) == null);
        equal(0, sleepRows([], d, d).size());
        return true;
    }

    function personalSleepTextKeepsSdkValuesWithinTheReplyLimit() {
        var d = Calendar.civil(2024, 2, 29);
        var key = Store.dayKey(d);
        var row = "{\"calendarDate\":\"2024-02-29\",\"awakeSleepSeconds\":60";
        // A repeated member keeps its last value, as the SDK's decoder does.
        equal(2, PersonalForegroundReads.PersonalRanges.sleepRows("[" + row + ",\"awakeSleepSeconds\":120}]", d, d)[key]["ab"]);
        equal(1, PersonalForegroundReads.PersonalRanges.sleepRows("[" + row + ",\"x\":\"2024\\u002d\\\"\"}]", d, d)[key]["ab"]);
        // The whole reply, padding and skipped members included, fits in the
        // reply limit, counted in UTF-8 bytes.
        var text = "[" + row + ",\"x\":\"" + (233).toChar().toString() + "\"}]";
        var pad = repeat(" ", PersonalJson.MAX_BYTES - text.length() - 1);
        equal(1, PersonalForegroundReads.PersonalRanges.sleepRows(text + pad, d, d)[key]["ab"]);
        expect(PersonalForegroundReads.PersonalRanges.sleepRows(text + pad + " ", d, d) == null);
        return true;
    }

    // Depth, values, string length and escapes stay bounded, so the watchdog
    // never fires. Each worst-case reply gets its own step, as each reply has
    // its own callback.
    const DATED = "[{\"calendarDate\":\"2024-02-29\",";

    function personalSleepTextBoundsDepthAndStrings() {
        var d = Calendar.civil(2024, 2, 29);
        equal(0, PersonalForegroundReads.PersonalRanges.sleepRows(DATED + "\"x\":" + repeat("[", 6) + "0" + repeat("]", 6) + "}]", d, d).size());
        expect(PersonalForegroundReads.PersonalRanges.sleepRows(DATED + "\"x\":" + repeat("[", 7) + "0" + repeat("]", 7) + "}]", d, d) == null);
        equal(0, PersonalForegroundReads.PersonalRanges.sleepRows(DATED + "\"x\":\"" + repeat("a", 512) + "\"}]", d, d).size());
        expect(PersonalForegroundReads.PersonalRanges.sleepRows(DATED + "\"x\":\"" + repeat("a", 513) + "\"}]", d, d) == null);
        // The string limit counts encoded bytes, so escapes cannot stretch it.
        var escaped = DATED + "\"x\":\"" + repeat("\\u0061", 85) + "aa";
        equal(0, PersonalForegroundReads.PersonalRanges.sleepRows(escaped + "\"}]", d, d).size());
        expect(PersonalForegroundReads.PersonalRanges.sleepRows(escaped + "a\"}]", d, d) == null);
        equal(0, PersonalForegroundReads.PersonalRanges.sleepRows(DATED + "\"x\":1}]", d, d).size());
        var invalid = ["", DATED, DATED + "\"x\":1}]]", DATED + "\"x\":1}] x", DATED + "}]", DATED + "\"x\":01}]",
                       DATED + "\"x\":\"\t\"}]", DATED + "\"x\":\"\\ud800\"}]", DATED + "\"x\":tru}]", DATED + "\"x\":1.}]"];
        for (var i = 0; i < invalid.size(); i++) { expect(PersonalForegroundReads.PersonalRanges.sleepRows(invalid[i], d, d) == null); }
        return true;
    }

    function textRows(text) {
        var d = Calendar.civil(2024, 2, 29);
        return PersonalForegroundReads.PersonalRanges.sleepRows(text, d, d);
    }

    function checkTextReading(text) {
        var rows = textRows(text);
        var key = Store.dayKey(Calendar.civil(2024, 2, 29));
        expect(rows != null && rows.size() == 1 && rows[key] != null && rows[key].size() == 3 && rows[key]["ws"] == 0);
        equal(1, rows[key]["ab"]);
        return true;
    }

    function utf8(bytes) {
        return StringUtil.convertEncodedString(bytes, {:fromRepresentation => StringUtil.REPRESENTATION_BYTE_ARRAY,
            :toRepresentation => StringUtil.REPRESENTATION_STRING_PLAIN_TEXT, :encoding => StringUtil.CHAR_ENCODING_UTF8});
    }

    function personalSleepTextAcceptsSkippedJsonValues() {
        return checkTextReading(" \r\n" + DATED + "\"x\":{\"note\":\"\\\"\\\\\\/\\b\\f\\n\\r\\t\\u0000\\uD800\\uDC00\"," +
            "\"array\":[{},[],true,false,null,-0,-2.3e-9,1E+999999999]},\"awakeSleepSeconds\":60}]\t");
    }

    function personalSleepTextRejectsMalformedSkippedValues() {
        var invalid = ["{\"a\":0,}}]", "[0,]}]", "[null}}]", "{\"y\" 9}}]", "[0 true]}]", "{\"a\":0",
            "\"cut\\", "fal", "+1}]", "1.}]", "1e+}]", "falsex}]", "\"\\q\"}]", "\"\\u00k0\"}]",
            "\"\\uD800x\"}]", "\"\\uDC00\"}]", "\"\\uD800\\uD801\"}]", "\"a\nb\"}]"];
        for (var i = 0; i < invalid.size(); i++) {
            expect(textRows(DATED + "\"awakeSleepSeconds\":60,\"x\":" + invalid[i]) == null);
        }
        return true;
    }

    function denseText(extra, close) {
        var head = DATED + "\"awakeSleepSeconds\":60,\"x\":" + repeat("[", 6) + "\"" + repeat("\\n", 256) + "\"" +
            repeat("]", 6) + ",\"wide\":[";
        // 256 values, eight containers deep, with a 512-byte string of 256 escapes.
        var bare = head + repeat("0.0e+0,", extra ? 244 : 243) + "0]}";
        return bare + repeat(" ", 5000 - bare.length() - 1) + close;
    }

    function personalSleepTextAcceptsCombinedLimits() { return checkTextReading(denseText(false, "]")); }

    function personalSleepTextRejectsLateMalformedByte() {
        expect(textRows(denseText(false, "}")) == null);
        return true;
    }

    function personalSleepTextRejectsTooManyValuesAtCombinedLimits() {
        expect(textRows(denseText(true, "]")) == null);
        return true;
    }

    function longText(scalar, width) {
        var head = DATED + "\"awakeSleepSeconds\":60,\"x\":[";
        var end = "\"]}]";
        var left = 5000 - head.length() - 9 * (512 + 3) - 1 - end.length();
        return head + repeat("\"" + repeat(scalar, 512 / width) + "\",", 9) +
            "\"" + repeat(scalar, left / width) + repeat("a", left % width) + end;
    }

    function personalSleepTextAccepts5000AsciiBytes() { return checkTextReading(longText("a", 1)); }

    function personalSleepTextAccepts5000Utf8Bytes() { return checkTextReading(longText(utf8([195, 169]b), 2)); }

    function personalSleepTextRejects5001Utf8Bytes() {
        expect(textRows(longText(utf8([195, 169]b), 2) + " ") == null);
        return true;
    }

    function personalSleepTextAcceptsLongSkippedNumber() {
        var head = DATED + "\"awakeSleepSeconds\":60,\"x\":1.";
        return checkTextReading(head + repeat("9", 5000 - head.length() - 2) + "}]");
    }

    function personalSleepTextKeepsUtf8AcrossWindows() {
        var head = DATED + "\"x\":\"";
        var raw = utf8([195, 169, 224, 160, 128, 237, 159, 191, 240, 144, 128, 128, 244, 143, 191, 191]b);
        return checkTextReading(head + repeat("a", 127 - head.length()) + raw + "\",\"awakeSleepSeconds\":60}]");
    }

    function personalSleepTextBoundsUtf8StringBytes() {
        var head = DATED + "\"x\":\"" + repeat(utf8([195, 169]b), 256);
        var end = "\",\"awakeSleepSeconds\":60}]";
        checkTextReading(head + end);
        expect(textRows(head + "a" + end) == null);
        return true;
    }

    // The root, the row and its two members leave 252 values for the array.
    function values(n) { return DATED + "\"x\":[" + repeat("0,", n - 1) + "0]}]"; }

    function personalSleepTextAcceptsTheValueLimit() {
        var d = Calendar.civil(2024, 2, 29);
        equal(0, PersonalForegroundReads.PersonalRanges.sleepRows(values(252), d, d).size());
        return true;
    }

    function personalSleepTextRejectsOneValueMore() {
        var d = Calendar.civil(2024, 2, 29);
        expect(PersonalForegroundReads.PersonalRanges.sleepRows(values(253), d, d) == null);
        return true;
    }

    function escapes(more) {
        return DATED + "\"x\":\"" + repeat("\\n", 128) + "\",\"y\":\"" + repeat("\\n", 128) + "\"" + (more ? ",\"z\":\"\\n\"" : "") + "}]";
    }

    function personalSleepTextAcceptsTheEscapeLimit() {
        var d = Calendar.civil(2024, 2, 29);
        equal(0, PersonalForegroundReads.PersonalRanges.sleepRows(escapes(false), d, d).size());
        return true;
    }

    function personalSleepTextRejectsOneEscapeMore() {
        var d = Calendar.civil(2024, 2, 29);
        expect(PersonalForegroundReads.PersonalRanges.sleepRows(escapes(true), d, d) == null);
        return true;
    }

    function personalHrvOnlyMapsDatedLastNightValues() {
        var d = Calendar.civil(2024, 2, 29);
        var one = {"calendarDate" => "2024-02-29", "lastNightAvg" => 57.5, "weeklyAvg" => 99};
        var same = {"calendarDate" => "2024-02-29", "lastNightAvg" => 57.5, "weeklyAvg" => 98};
        var other = {"calendarDate" => "2024-02-28", "weeklyAvg" => 77};
        var batch = {"hrvSummaries" => [one, other, same]};
        var rows = PersonalForegroundReads.PersonalRanges.hrv(batch, d - 1, d);
        equal(1, rows.size());
        var day = rows[Store.dayKey(d)];
        equal(1, day.size());
        equal(58, day["hv"]);
        same["lastNightAvg"] = 57.6;
        expect(PersonalForegroundReads.PersonalRanges.hrv(batch, d - 1, d) == null);
        same["lastNightAvg"] = 57.5;
        var badDates = ["2024-03-01", "2024-02-30", "2024-02-29T00:00:00Z", "2024-2-29", "2024-02-+9", null];
        for (var i = 0; i < badDates.size(); i++) {
            other["calendarDate"] = badDates[i];
            expect(PersonalForegroundReads.PersonalRanges.hrv(batch, d - 1, d) == null);
        }
        expect(PersonalForegroundReads.PersonalRanges.hrv({"hrvSummaries" => [one, null]}, d, d) == null);
        expect(PersonalForegroundReads.PersonalRanges.hrv({"hrvSummaries" => {}}, d, d) == null);
        expect(PersonalForegroundReads.PersonalRanges.hrv({}, d, d) == null);
        equal(0, PersonalForegroundReads.PersonalRanges.hrv({"hrvSummaries" => []}, d, d).size());
        return true;
    }

    function dated(day, tenths, value) {
        expect(value != null);
        equal(day, value[0]);
        equal(tenths, value[1]);
    }

    function personalAgeKeepsVerifiedTenthsUnderGarminsDate() {
        var d = Calendar.civil(2024, 2, 29);
        var row = {"fitnessAge" => 41.45, "lastUpdated" => "2024-02-29"};
        dated(d, 415, PersonalForegroundReads.PersonalFitness.age(row, d));
        dated(d, 415, PersonalForegroundReads.PersonalFitness.age([row], d));
        // An earlier date is kept as Garmin gave it.
        dated(d - 1, 388, PersonalForegroundReads.PersonalFitness.age({"fitnessAge" => 38.76, "lastUpdated" => "2024-02-28T08:14:31.0"}, d));
        dated(d - 366, 415, PersonalForegroundReads.PersonalFitness.age({"fitnessAge" => 41.45, "lastUpdated" => "2023-02-28"}, d));
        // The live reply dates the reading with a local timestamp on the requested day.
        dated(d, 388, PersonalForegroundReads.PersonalFitness.age({"chronologicalAge" => 47, "fitnessAge" => 38.76, "achievableFitnessAge" => 36.2,
            "components" => {"rhr" => {"value" => 52, "stale" => false}}, "lastUpdated" => "2024-02-29T08:14:31.0"}, d));
        dated(d, 388, PersonalForegroundReads.PersonalFitness.age({"fitnessAge" => 38.76, "lastUpdated" => "2024-02-29T23:59:59.125"}, d));
        dated(d, 388, PersonalForegroundReads.PersonalFitness.age({"fitnessAge" => 38.76, "lastUpdated" => "2024-02-29T00:00:00"}, d));
        var bad = [null, [], [row, row], [[row]], [42], {"fitnessAge" => 40},
            {"fitnessAge" => 40, "lastUpdated" => "2024-02-29T00:30:00+02:00"},
            {"fitnessAge" => 40, "lastUpdated" => "2024-02-29T00:30:00.0Z"},
            {"fitnessAge" => 40, "lastUpdated" => "2024-03-01T00:00:00.0"},
            {"fitnessAge" => 40, "lastUpdated" => "2024-02-29T24:00:00.0"},
            {"fitnessAge" => 40, "lastUpdated" => "2024-02-29T08:60:00"},
            {"fitnessAge" => 40, "lastUpdated" => "2024-02-29T08:14:31."},
            {"fitnessAge" => 40, "lastUpdated" => "2024-02-29T08:14"},
            {"fitnessAge" => 40, "lastUpdated" => "2024-02-29 08:14:31.0"},
            {"fitnessAge" => 40, "lastUpdated" => "2024-02-30T08:14:31.0"},
            {"lastUpdated" => "2024-02-29"}, {"lastUpdated" => "2024-02-29", "fitnessAge" => null},
            {"lastUpdated" => "2024-03-01", "fitnessAge" => 41.45},
            {"lastUpdated" => "2024-02-29", "fitnessAge" => 41.45, "invalidReason" => "synthetic-invalid"}];
        for (var i = 0; i < bad.size(); i++) { expect(PersonalForegroundReads.PersonalFitness.age(bad[i], d) == null); }
        var badAges = ["41.45", 0, -1, 0.01, 214748364.8d, true];
        for (var j = 0; j < badAges.size(); j++) {
            row["fitnessAge"] = badAges[j];
            expect(PersonalForegroundReads.PersonalFitness.age(row, d) == null);
        }
        row["fitnessAge"] = 41.35;
        row["invalidReason"] = "";
        dated(d, 414, PersonalForegroundReads.PersonalFitness.age(row, d));
        row["fitnessAge"] = 41.349;
        dated(d, 413, PersonalForegroundReads.PersonalFitness.age(row, d));
        return true;
    }

    function personalRunningTakesLatestEligiblePointInEachCalendarWindow() {
        var feb = Calendar.civil(2024, 2, 1);
        var jan = Calendar.civil(2024, 1, 1);
        var points = [
            {"calendarDate" => "2024-02-29", "generic" => {"calendarDate" => "2024-02-29", "vo2MaxValue" => 48.5}},
            {"generic" => {"calendarDate" => "2024-02-01", "vo2MaxValue" => 60}},
            {"generic" => {"calendarDate" => "2024-01-02", "vo2MaxValue" => 46}},
            {"generic" => {"calendarDate" => "2023-12-31", "vo2MaxValue" => 62}},
            {"generic" => {"calendarDate" => "2024-03-04", "vo2MaxValue" => 63}},
            {"calendarDate" => "2024-02-03", "generic" => {"calendarDate" => "2024-02-29", "vo2MaxValue" => 80}},
            {"generic" => {"calendarDate" => "2024-02-30", "vo2MaxValue" => 90}},
            {"calendarDate" => "2024-02-29", "cycling" => {"calendarDate" => "2024-02-29", "vo2MaxValue" => 91}},
            {"generic" => {"calendarDate" => "2024-02-29", "vo2MaxValue" => "92"}},
            {"rowing" => {"calendarDate" => "2024-02-29", "vo2MaxValue" => 93}},
            {"unclassified" => {"calendarDate" => "2024-02-29", "vo2MaxValue" => 94}}
        ];
        equal(46, PersonalForegroundReads.PersonalFitness.running(points, jan, feb - 1));
        equal(49, PersonalForegroundReads.PersonalFitness.running(points, feb, feb + 28));
        expect(PersonalForegroundReads.PersonalFitness.running(points, feb + 29, feb + 31) == null);
        expect(PersonalForegroundReads.PersonalFitness.running({}, feb, feb + 28) == null);
        points.add({"generic" => {"calendarDate" => "2024-02-29", "vo2MaxValue" => 48.6}});
        expect(PersonalForegroundReads.PersonalFitness.running(points, feb, feb + 28) == null);
        return true;
    }
}

// Each case gets its own watchdog budget, like a network callback.
class PersonalReadingsCheckRun {
    private var _done;
    private var _timer;
    private var _index = 0;

    function initialize(done) {
        _done = done;
        _timer = new Timer.Timer();
    }

    function next() as Void {
        var cases = PersonalReadingsCheck.cases();
        if (_index == cases.size()) {
            System.println("PERSONAL readings controls " + cases.size());
            _done.invoke(true);
            return;
        }
        try {
            new Lang.Method(PersonalReadingsCheck, cases[_index]).invoke();
        } catch (e instanceof Lang.Exception) {
            System.println("PERSONAL FAIL readings control " + _index);
            _done.invoke(false);
            return;
        }
        _index++;
        _timer.start(method(:next), 50, false);
    }
}
