import Toybox.Lang;
import Toybox.Graphics;
import Toybox.Math;
import Toybox.System;
import Toybox.WatchUi;

// Reading positions stay fixed even when a reading is absent.
class ColumnStyle extends StyleBase {
    const CELLS = [[150, 168, 84, 28], [150, 196, 70, 28], [80, 222, 100, 30], [152, 43, 76, 25]];
    // League Gothic ink bearings and widths at 108 px, from col_num.fnt.
    const LEFT = [3, 1, 2, 2, 1, 3, 3, 0, 2, 3];
    const WIDTH = [32, 20, 33, 32, 35, 32, 31, 30, 32, 31];
    // The widest ink (a 4): the right column's cell, which ends at x 109.
    const CELL = 35;
    // First visible pixel row on the 260 px fēnix, not a shared baseline.
    const TOP = 45;
    var numFont = null; var exFont = null; var recFont = null;
    var valFont = null; var wordFont = null; var dateFont = null;
    // The top-right slot's text ends by x 228, where the bezel closes the row.
    const TOP_RIGHT_END = 228;
    // Pixels between the top reading and the top-right slot's icon when it moves over.
    const TOP_CLEAR = 3;
    const AMBIENT_INK = 0xAAAAAA;
    const BAR_LEFT = 152;
    const BAR_HEIGHT = 6;
    const LONG_BAR_WIDTH = 92;
    const STRESS_Y = 160;
    private var _statusClearance = false;
    private var _topLeft = 152;
    function id() as String { return "column"; }
    function load() as Void {
        if (numFont != null) { return; }
        numFont = WatchUi.loadResource(Rez.Fonts.col_num);
        exFont = WatchUi.loadResource(Rez.Fonts.col_exn);
        recFont = WatchUi.loadResource(Rez.Fonts.col_rec);
        valFont = WatchUi.loadResource(Rez.Fonts.col_val);
        wordFont = WatchUi.loadResource(Rez.Fonts.col_word);
        dateFont = WatchUi.loadResource(Rez.Fonts.col_date);
    }
    function unload() as Void {
        numFont = null; exFont = null; recFont = null;
        valFont = null; wordFont = null; dateFont = null;
        Live.reset();
    }
    function slotCount() as Number { return CELLS.size(); }
    function cell(i) as Array<Number> {
        return i == 3 ? [_topLeft, 43, TOP_RIGHT_END - _topLeft, 25] : CELLS[i];
    }
    function slotName(i) as String { return ["Upper line", "Lower line", "Bottom line", "Top right"][i]; }
    function shown() as Array<Number> { return [3, 0, 1, 2]; }
    function font(i, key) { return valFont; }
    function fontClass(i, key) as String { return "column"; }
    function cap(f) as Number { return 18; }
    // The top-right slot's room is its width from the furthest a top reading
    // moves it (x 164), so a reading that fits there fits whatever the top number is.
    function room(i) as Number { return [82, 64, 100, 64][i]; }
    function gap(i, key) as Number {
        // 280 px fonts round "100%" up; the usual gap would drop Solar there.
        if ((i == 1 || i == 3) && key.equals("solar")) { return 2; }
        return i == 2 || i == 1 ? 5 : 4;
    }
    function rich(i) as Boolean { return i == 0; }
    // Slots share x 152; the top-right one only moves right to clear a wide top reading.
    function slotLeft(i) { return i == 3 ? _topLeft : 152; }
    function allowed(i, key) {
        if (key.equals("none")) { return true; }
        if (key.equals("solar") && !FaceFields.solarAvailable()) { return false; }
        if (key.equals("sleep") && !Opt.sleepAvailable()) { return false; }
        if (i == 0) { return ["hr", "steps", "weather", "bb", "notif", "floors", "sleep", "sun", "battery", "imin", "event", "solar"].indexOf(key) >= 0; }
        if (i == 1 || i == 3) { return ["steps", "hr", "weather", "bb", "notif", "floors", "sleep", "sun", "battery", "solar"].indexOf(key) >= 0; }
        return ["battery", "bb", "weather", "notif", "floors", "sleep", "sun", "event", "hr", "steps", "solar"].indexOf(key) >= 0;
    }
    function baseline(i) { return [192, 218, 241, TOP + 16][i]; }
    function stressPartial(dc, m, level, next) {
        var track = m[:light] ? 0xAAAAAA : 0x555555;
        var colour = Theme.stress(m[:light]);
        if (level == null || next == null) {
            dc.setClip(BAR_LEFT, STRESS_Y, LONG_BAR_WIDTH, BAR_HEIGHT);
            dc.setColor(Theme.fg(m[:light]), Theme.bg(m[:light]));
            dc.clear();
            drawLevel(dc, LONG_BAR_WIDTH, next == null ? null : stressWidth(next), track, colour);
            return true;
        }
        var oldWidth = stressWidth(level);
        var newWidth = stressWidth(next);
        if (oldWidth == newWidth) { return false; }
        var x = BAR_LEFT + Ui.min(oldWidth, newWidth);
        var w = oldWidth < newWidth ? newWidth - oldWidth : oldWidth - newWidth;
        dc.setClip(x, STRESS_Y, w, BAR_HEIGHT);
        dc.setColor(oldWidth < newWidth ? colour : track, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(x, STRESS_Y, w, BAR_HEIGHT);
        return true;
    }
    function stressDraw(dc, m, level) as Void {
        var track = m[:light] ? 0xAAAAAA : 0x555555;
        var key = FaceFields.selected(false);
        var isStress = key.equals("stress");
        var width = isStress ? LONG_BAR_WIDTH : 80;
        var fill = level == null ? null : isStress ? stressWidth(level) :
            Math.round(width * Ui.min(100, Ui.max(0, level)) / 100.0).toNumber();
        drawLevel(dc, width, fill, track, FaceFields.colour(key, m[:light]));
    }
    function drawLevel(dc, width, fill, track, colour) as Void {
        if (fill == null) {
            for (var x = 0; x < width; x += 11) { Ui.rect(dc, BAR_LEFT + x, STRESS_Y, Ui.min(6, width - x), BAR_HEIGHT, track); }
        } else {
            Ui.rect(dc, BAR_LEFT, STRESS_Y, fill, BAR_HEIGHT, colour);
            Ui.rect(dc, BAR_LEFT + fill, STRESS_Y, width - fill, BAR_HEIGHT, track);
        }
    }
    function stressWidth(level) { return Ui.max(2, (LONG_BAR_WIDTH * Ui.min(100, Ui.max(0, level)) + 50) / 100); }
    function ruleTop() { return _statusClearance ? 72 : 46; }
    // With an aim, its top or Exertion when further sits Edge.RUN px below
    // the rule's top; without an aim the rule spans 0–100.
    function yOf(v, top) {
        var height = 213 - ruleTop();
        if (top == null) { return Math.round(213 - height * Ui.min(100, Ui.max(0, v)) / 100.0).toNumber(); }
        return Math.round(213 - (height - Edge.RUN) * Ui.min(top, Ui.max(0, v)) / top.toFloat()).toNumber();
    }
    function band(dc, m, ink, paper) {
        var exe = m[:exe]; var lo = m[:lo]; var hi = m[:hi];
        var scale = lo == null ? null : Edge.exTop(exe, hi, null);
        var start = ruleTop();
        Ui.rect(dc, 123, start, 14, 213 - start, m[:light] ? 0xAAAAAA : 0x555555);
        var state = Theme.aimState(m);
        if (scale != null && state > 0) {
            Ui.rect(dc, 117, yOf(hi, scale), 26, yOf(lo, scale) - yOf(hi, scale), Edge.aimTint(state, m[:light]));
        }
        ink = Edge.aimColour(state, m[:light], ink);
        if (exe != null) {
            var top = yOf(exe, scale);
            if (hi != null && lo != null && exe > hi) {
                var ceiling = yOf(hi, scale);
                Ui.rect(dc, 123, ceiling, 14, 213 - ceiling, Theme.blue(m[:light]));
                Ui.rect(dc, 123, top, 14, ceiling - top, paper);
                for (var stripe = ceiling - 4; stripe > top; stripe -= 6) {
                    Ui.rect(dc, 123, Ui.max(top, stripe - 3), 14, Ui.min(3, stripe - top), Theme.blue(m[:light]));
                }
                Ui.rect(dc, 123, top, 14, 3, Theme.blue(m[:light]));
            } else { Ui.rect(dc, 123, top, 14, 213 - top, Theme.blue(m[:light])); }
        }
        if (hi == null) { return; }
        var yh = yOf(hi, scale);
        edge(dc, yh, ink, paper);
        if (lo == null) { return; }
        var yl = yOf(lo, scale);
        edge(dc, yl, ink, paper);
        if (m[:prov]) {
            for (var y = yh - 1; y < yl + 2; y += 7) {
                Ui.rect(dc, 113, y, 4, Ui.min(4, yl + 2 - y), ink);
                Ui.rect(dc, 143, y, 4, Ui.min(4, yl + 2 - y), ink);
            }
        } else {
            Ui.rect(dc, 113, yh - 1, 4, yl - yh + 3, ink);
            Ui.rect(dc, 143, yh - 1, 4, yl - yh + 3, ink);
        }
    }
    function edge(dc, y, ink, paper) {
        Ui.rect(dc, 113, y - 1, 8, 3, ink);
        Ui.rect(dc, 139, y - 1, 8, 3, ink);
    }
    // Exertion blue for a number; a missing or stale day's dashes stay ink.
    function numColour(m, light) { return FaceFields.selected(true).equals("exertion") && m[:exe] != null ? Theme.blue(light) : Theme.fg(light); }
    function num(dc, s, x, y, f, color, just) {
        if (s.equals("--")) {
            var width = dc.getTextWidthInPixels("-", f) * 2 + 3;
            return Ui.dashes(dc, just == Graphics.TEXT_JUSTIFY_CENTER ? x - width / 2 : x, y, f, color);
        }
        return Ui.say(dc, s, x, y, f, just, color);
    }
    function row(dc, s, hour) {
        if (s.length() == 1) { digit(dc, s, 109, hour, false); return; }
        digit(dc, s.substring(0, 1), 40, hour, true);
        digit(dc, s.substring(1, 2), 109, hour, false);
    }
    // The left column is flush left on its ink at 40, as the design's "15".
    // The right column is a cell as wide as the widest digit, ending at 109,
    // and each digit's ink is centred in it. Flush right, a 1 (20 px of ink
    // against 30-35) sat with its stem on the rule and a 12 px hole before
    // it, so the units digit did not line up with the one above it.
    function digitX(s, edgeX, first) {
        var d = s.toNumber();
        if (first) { return edgeX - LEFT[d]; }
        var shift = Math.round((CELL - WIDTH[d]) / 2.0).toNumber();
        return edgeX - shift - WIDTH[d] + 1 - LEFT[d];
    }
    function digit(dc, s, edgeX, hour, first) {
        var y = hour ? 125 : 213;
        // The rounded digits in col_num extend one pixel above the flat ones.
        if (hour && _statusClearance) { y = TOP + ("023689".find(s) != null ? 80 : 79); }
        Ui.text(dc, s, digitX(s, edgeX, first), y, numFont, Graphics.TEXT_JUSTIFY_LEFT);
    }
    function readingBaseline(s, exertion) {
        if (!_statusClearance) { return 40; }
        if (!exertion) { return TOP + 16; }
        // col_exn is drawn as one string, so its tallest digit sets the top.
        for (var i = 0; i < s.length(); i++) {
            if ("02689".find(s.substring(i, i + 1)) != null) { return TOP + 21; }
        }
        return TOP + 20;
    }
    // Centred over the Exertion column (x 123-136). On the fēnix the top
    // reading shares rows with the hour, whose ink ends at x 109, so a reading
    // too wide to clear it moves right just enough.
    function readingX(dc, s, font) {
        if (!_statusClearance) { return 130; }
        return Ui.max(130, 110 + (readingWidth(dc, s, font) + 1) / 2);
    }
    function readingWidth(dc, s, font) {
        return s.equals("--") ? dc.getTextWidthInPixels("-", font) * 2 + 3 : dc.getTextWidthInPixels(s, font);
    }
    // The top-right slot starts at the lines' x 152 and moves right only as far
    // as the top reading's end needs.
    function topRightLeft(dc, s, font) {
        return Ui.max(152, readingX(dc, s, font) + (readingWidth(dc, s, font) + 1) / 2 + TOP_CLEAR);
    }
    // The bar's fill in pixels of its 80, or null when the reading has no scale.
    function barFill(percent) { return percent == null ? null : Math.round(80 * percent / 100.0).toNumber(); }
    function markX(x0, x1, percent) { return x0 + Math.round((x1 - x0) * percent / 100.0).toNumber(); }
    // Under the top-right slot: a bar for a reading with a scale, today's range
    // for weather, otherwise (and for a missing value) the plain rule.
    function topBar(dc, m, ink) {
        var key = Config.slots()[3]; var r = m[:r];
        var track = m[:light] ? 0xAAAAAA : 0x555555;
        if (key.equals("weather") && FaceFields.rangeKnown(r)) {
            var low = Data.deg(r[:lo]) + "°"; var high = Data.deg(r[:hi]) + "°";
            var x0 = 152 + dc.getTextWidthInPixels(low, wordFont) + 4;
            var x1 = 232 - dc.getTextWidthInPixels(high, wordFont) - 4;
            Ui.say(dc, low, 152, 78, wordFont, Graphics.TEXT_JUSTIFY_LEFT, ink);
            Ui.say(dc, high, 232, 78, wordFont, Graphics.TEXT_JUSTIFY_RIGHT, ink);
            Ui.rect(dc, x0, 70, x1 - x0, 5, track);
            var now = FaceFields.markPercent(r);
            if (now != null) { Ui.rect(dc, markX(x0, x1, now) - 2, 66, 4, 13, ink); }
            return;
        }
        var fill = barFill(FaceFields.barPercent(key, r));
        if (fill == null) { Ui.rect(dc, 152, 72, 80, 3, ink); return; }
        Ui.rect(dc, 152, 70, fill, 6, ink);
        Ui.rect(dc, 152 + fill, 70, 80 - fill, 6, track);
    }
    function duration(min) { return min == null ? "--" : min < 60 ? min + "m" : (min / 60).toNumber() + "h" + (min % 60).format("%02d"); }
    // The clock's ink runs from y 45 to 212; the date centres on its middle.
    const DATE_MID = 129;
    // scripts/watch-fonts.py: a rotated glyph's cell starts LEAD px below y.
    const LEAD = 2;
    function date(dc, day, number) as Void {
        // One line turned a quarter anticlockwise, reading upwards with the
        // letters' feet towards the clock. col_date's
        // glyphs are pre-rotated, one drawText each; their advance along the
        // line is their upright twin col_val's, at the readings' 24 px. The
        // line centres on the clock's middle and its ink ends at x31, 8 px
        // left of the hour's.
        day = day.substring(0, Ui.min(day.length(), 3));
        var s = day + " " + number.toString();
        var x = 32 - Ui.ascent(dateFont);
        var y = DATE_MID + (dc.getTextWidthInPixels(s, valFont) + 1) / 2;
        dc.setColor(Ui.ink, Graphics.COLOR_TRANSPARENT);
        for (var i = 0; i < s.length(); i++) {
            var c = s.substring(i, i + 1);
            y -= dc.getTextWidthInPixels(c, valFont);
            dc.drawText(x, y - LEAD, dateFont, c, Graphics.TEXT_JUSTIFY_LEFT);
        }
    }
    function draw(dc, m, focus) as Void {
        load(); placed = []; boxes = [];
        var light = m[:light]; var ink = Theme.fg(light); var paper = Theme.bg(light);
        dc.setAntiAlias(false); dc.setColor(ink, paper); dc.clear(); Ui.ink = ink;
        // Keep the top reading clear of the status space even when it is empty.
        _statusClearance = dc.getWidth() == 260;
        if (focus == null) {
            if (_statusClearance) { FaceStatus.draw(dc, m[:status], wordFont, light); }
            row(dc, m[:hh], true); row(dc, m[:mm], false);
            date(dc, m[:wd], m[:day]);
            if (m[:suffix] != null) {
                Ui.text(dc, m[:suffix].toUpper(), _statusClearance ? 51 : 180, _statusClearance ? 43 : 42,
                    wordFont, Graphics.TEXT_JUSTIFY_LEFT);
            }
        }
        var topKey = FaceFields.selected(true);
        var reading = FaceFields.value(topKey, m);
        var exertion = topKey.equals("exertion");
        var font = exertion ? exFont : valFont;
        num(dc, reading, readingX(dc, reading, font), readingBaseline(reading, exertion),
            font, numColour(m, light), Graphics.TEXT_JUSTIFY_CENTER);
        _topLeft = topRightLeft(dc, reading, font);
        band(dc, m, ink, paper);
        topBar(dc, m, ink);
        var rec = m[:rec]; var rs = rec == null ? "--" : rec.toString();
        var color = Theme.rec(rec, light);
        var status = m[:raringStatus];
        var prompt = status == :setup || status == :refresh;
        var rw = num(dc, rs, rec == null || rec == 0 ? 151 : 152, 112, prompt ? wordFont : recFont,
            color, Graphics.TEXT_JUSTIFY_LEFT);
        var recEnd = BAR_LEFT + LONG_BAR_WIDTH;
        if (rec != null) {
            Ui.say(dc, rec >= 67 ? "READY" : rec >= 34 ? "STEADY" : "LOW", 157 + rw, 112, wordFont, Graphics.TEXT_JUSTIFY_LEFT, ink);
            Ui.rect(dc, BAR_LEFT, 119, LONG_BAR_WIDTH, BAR_HEIGHT, color);
            if (m.hasKey(:rprov) && m[:rprov]) {
                Ui.rect(dc, recEnd - 15, 119, 3, BAR_HEIGHT, paper);
                Ui.rect(dc, recEnd - 8, 119, 3, BAR_HEIGHT, paper);
            }
        } else {
            if (prompt) {
                Ui.text(dc, "OPEN RARING", 170, 96, wordFont, Graphics.TEXT_JUSTIFY_LEFT);
                Ui.text(dc, status == :setup ? "TO SET UP" : "TO REFRESH", 170, 112, wordFont, Graphics.TEXT_JUSTIFY_LEFT);
            } else if (status != null) {
                Ui.text(dc, status, 157 + rw, 112, wordFont, Graphics.TEXT_JUSTIFY_LEFT);
            }
            for (var x = BAR_LEFT; x < recEnd; x += 11) { Ui.rect(dc, x, 119, Ui.min(6, recEnd - x), BAR_HEIGHT, ink); }
        }
        var middle = FaceFields.selected(false);
        if (middle.equals("weather") && m[:r][:lo] != null && m[:r][:hi] != null) {
            // Endpoints sit over their ends of the bar. Omitting degree marks
            // keeps even two negative three-digit Fahrenheit readings apart.
            num(dc, Data.deg(m[:r][:lo]), 152, 153, valFont, ink, Graphics.TEXT_JUSTIFY_LEFT);
            num(dc, Data.deg(m[:r][:hi]), 232, 153, valFont, ink, Graphics.TEXT_JUSTIFY_RIGHT);
        } else {
            num(dc, FaceFields.value(middle, m), 152, 153, valFont, FaceFields.colour(middle, light), Graphics.TEXT_JUSTIFY_LEFT);
        }
        stressDraw(dc, m, FaceFields.level(middle, m));
        for (var i = 0; i < slotCount(); i++) { slot(dc, m, i, focus, ink, paper); }
        if (focus != null) { labels(dc, m, focus, focus < 0 ? "" : Opt.name(Config.slots()[focus])); }
    }
    function ambient(dc) as Void {
        load();
        var time = System.getClockTime();
        var h24 = System.getDeviceSettings().is24Hour;
        var suffix = Face.suffix(time.hour, h24);
        var text = Face.hours(time.hour, h24) + ":" + time.min.format("%02d");
        if (suffix != null) { text += " " + suffix; }
        // Alternate between disjoint rows so no lit pixel is retained from
        // one minute to the next, even in the colon. Only the clock is lit.
        var y = time.min % 2 == 0 ? 124 : 156;
        dc.setColor(AMBIENT_INK, Graphics.COLOR_BLACK); dc.clear();
        Ui.say(dc, text, 130, y, valFont, Graphics.TEXT_JUSTIFY_CENTER, AMBIENT_INK);
        if (DEMO != null) { System.println("Raring ambient " + text + " baseline=" + y); }
    }
    function slot(dc, m, i, focus, ink, paper) {
        var key = Config.slots()[i]; var c = cell(i);
        if (key.equals("none")) { if (focus != null) { hole(dc, c, ink); } return; }
        placed.add([i, c[0], c[0] + c[2], c[1], c[1] + c[3]]);
        var value = Opt.value(key, m[:r]); var mask = value[0]; var s = value[1];
        var iconW = iconWidth(mask); var gapW = mask == null ? 0 : gap(i, key);
        if (key.equals("steps") && m[:r][:steps] != null && m[:r][:steps] >= 1000) {
            var n = m[:r][:steps];
            if (n < 100000) { s = (Math.floor(n / 100) / 10.0).format("%.1f") + "k"; }
            if (i == 2 && n < 1000000) {
                var digits = n.format("%.0f"); var cut = digits.length() - 3;
                var full = digits.substring(0, cut) + "," + digits.substring(cut, null);
                if (iconW + gapW + dc.getTextWidthInPixels(full, valFont) <= room(i)) { s = full; }
            }
        }
        if (key.equals("weather") && rich(i)) {
            var condition = Data.condition(m[:r][:cond]);
            if (condition != null && iconW + gapW + dc.getTextWidthInPixels(s + " " + condition, valFont) <= room(i)) { s += " " + condition; }
        }
        var w = iconW + gapW + (s.equals("--") ? dc.getTextWidthInPixels("-", valFont) * 2 + 3 : dc.getTextWidthInPixels(s, valFont));
        // The menu's measured envelopes gate supported readings. Never erase
        // an icon or discard a decimal from a supported reading to make room.
        var left = i == 2 ? 130 - w / 2 : slotLeft(i);
        var base = baseline(i);
        if (focus == i) { dc.setColor(ink, Graphics.COLOR_TRANSPARENT); dc.fillRoundedRectangle(c[0], c[1], c[2], c[3], 4); Ui.ink = paper; }
        if (mask != null) { drawIcon(dc, mask, left, i, focus == i ? !m[:light] : m[:light]); }
        num(dc, s, left + iconW + gapW, base, valFont, Ui.ink, Graphics.TEXT_JUSTIFY_LEFT);
        if (focus == i) { Ui.ink = ink; }
    }
    function iconWidth(mask) { return mask == null ? 0 : ColumnIcons.width(mask); }
    function drawIcon(dc, mask, x, i, light) {
        dc.setColor(Theme.fg(light), Graphics.COLOR_TRANSPARENT);
        // The intensity icon has one transparent leading column.
        dc.drawBitmap(mask == Icons.IMIN ? x - 1 : x, ColumnIcons.top(mask, i), ColumnIcons.bitmap(mask, light));
    }
    function hole(dc, c, ink) {
        for (var x = 0; x < c[2]; x += 7) { Ui.rect(dc, c[0] + x, c[1], Ui.min(3, c[2] - x), 2, ink); Ui.rect(dc, c[0] + x, c[1] + c[3] - 2, Ui.min(3, c[2] - x), 2, ink); }
    }
    function pickerName(dc, key) {
        var name = Opt.shortName(key);
        if (name.equals("Notifications")) { name = "Alerts"; }
        var f = valFont;
        if (dc.getTextWidthInPixels(name, valFont) > 100) {
            // The 16 px font has capitals only; lower case would draw as boxes.
            f = wordFont;
            name = name.toUpper();
        }
        if (dc.getTextWidthInPixels(name, f) > 100) {
            // Keep a complete first word rather than clipping the picker label.
            var space = name.find(" ");
            if (space != null) { name = name.substring(0, space); }
        }
        return [name, f];
    }
    function labels(dc, m, slot, optionName) as Void {
        if (slot < 0) { return; }
        Ui.text(dc, slotName(slot), 110, 104, valFont, Graphics.TEXT_JUSTIFY_RIGHT);
        var name = pickerName(dc, Config.slots()[slot]);
        Ui.text(dc, name[0], 110, 132, name[1], Graphics.TEXT_JUSTIFY_RIGHT);
        Ui.text(dc, "START", 110, 160, valFont, Graphics.TEXT_JUSTIFY_RIGHT);
    }
    function zoneAt(x, y) as Number {
        var dx = x - 130; var dy = y - 130;
        if (dx * dx + dy * dy > 130 * 130) { return Z_NONE; }
        for (var i = 0; i < slotCount(); i++) {
            var c = cell(i);
            if (!Config.slots()[i].equals("none") && x >= c[0] && x < c[0] + c[2] && y >= c[1] && y < c[1] + c[3]) { return i; }
        }
        if (!_statusClearance && x >= 110 && x < 162 && y >= 20 && y < 45) { return Z_TOP; }
        if (_statusClearance && x >= 110 && x < 162 && y >= 45 && y < 70) { return Z_TOP; }
        if (x >= 94 && x < 150 && y >= 45 && y < 222) { return Z_EXE; }
        if (x >= 150 && x < 250 && y >= 78 && y < 128) { return Z_REC; }
        if (x >= 150 && x < 250 && y >= 128 && y < 168) { return Z_STRESS; }
        return Z_NONE;
    }
}
