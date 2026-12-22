import Toybox.Application;
import Toybox.Complications;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.Time.Gregorian;
import Toybox.WatchUi;

class ProbeFaceApp extends Application.AppBase {
    function initialize() {
        AppBase.initialize();
    }

    function getInitialView() as [Views] or [Views, InputDelegates] {
        return [new ProbeFaceView()];
    }
}

// Shows which of Garmin's complications return a value to a watch face, and
// the face's memory budget. The first draw also prints them, which a
// sideloaded face writes to GARMIN/APPS/LOGS/<PRG name>.TXT when that file
// exists.
class ProbeFaceView extends WatchUi.WatchFace {
    private var _logged as Boolean = false;
    private var _types as Array<Complications.Type> = [
        Complications.COMPLICATION_TYPE_SLEEP_SCORE,
        Complications.COMPLICATION_TYPE_RECOVERY_TIME,
        Complications.COMPLICATION_TYPE_TRAINING_STATUS,
        Complications.COMPLICATION_TYPE_BODY_BATTERY,
        Complications.COMPLICATION_TYPE_STRESS,
        Complications.COMPLICATION_TYPE_HEART_RATE,
        Complications.COMPLICATION_TYPE_INTENSITY_MINUTES,
        Complications.COMPLICATION_TYPE_STEPS,
        Complications.COMPLICATION_TYPE_PULSE_OX,
        Complications.COMPLICATION_TYPE_RESPIRATION_RATE,
        Complications.COMPLICATION_TYPE_VO2MAX_RUN,
        Complications.COMPLICATION_TYPE_SUNRISE,
        Complications.COMPLICATION_TYPE_SOLAR_INPUT,
        Complications.COMPLICATION_TYPE_CURRENT_TEMPERATURE,
        Complications.COMPLICATION_TYPE_VO2MAX_BIKE,
        Complications.COMPLICATION_TYPE_SUNSET,
        Complications.COMPLICATION_TYPE_BATTERY,
        Complications.COMPLICATION_TYPE_CALENDAR_EVENTS,
    ];
    private var _names as Array<String> = [
        "Sleep", "Recov", "TrStat", "BodyB", "Stress", "HR",
        "IntMin", "Steps", "PulseOx", "Resp", "VO2run", "Sunrise",
        "Solar", "Temp", "VO2bike", "Sunset", "Batt", "Cal",
    ];

    function initialize() {
        WatchFace.initialize();
    }

    function onUpdate(dc as Dc) as Void {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var font = Graphics.FONT_XTINY;
        var lh = dc.getFontHeight(font);
        var center = Graphics.TEXT_JUSTIFY_CENTER;
        var log = !_logged;

        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        var now = Gregorian.info(Time.now(), Time.FORMAT_SHORT);
        dc.drawText(w / 2, h / 20, font, "PROBE FACE " + now.hour.format("%02d") + ":" + now.min.format("%02d"), center);
        dc.setColor(Graphics.COLOR_YELLOW, Graphics.COLOR_TRANSPARENT);
        dc.drawText(w / 2, h / 20 + lh, font, BUILD_ID, center);
        if (log) {
            System.println("== Raring probe face " + BUILD_ID);
        }

        // Two columns of the first 14, which fit the round screen; the log
        // has all. "-" is a null value, "x" a complication this watch
        // doesn't have.
        var shown = 14;
        var rows = shown / 2;
        var top = h / 20 + 2 * lh + 2;
        var colW = w * 2 / 5;
        for (var i = 0; i < _types.size(); i++) {
            var text = _names[i] + " " + read(_types[i], false);
            if (i < shown) {
                var x = i < rows ? w / 2 - colW / 2 - 2 : w / 2 + colW / 2 + 2;
                dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
                dc.drawText(x, top + (i % rows) * lh, font, text, center);
            }
            if (log) {
                System.println("C " + _names[i] + " " + read(_types[i], true));
            }
        }

        var s = System.getSystemStats();
        var mem = "mem " + s.freeMemory / 1024 + "K/" + s.totalMemory / 1024 + "K";
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(w / 2, top + rows * lh, font, mem, center);
        if (log) {
            System.println(mem);
            System.println("== end");
            _logged = true;
        }
    }

    // The value, cut to fit a column, with its unit when `full`.
    private function read(type as Complications.Type, full as Boolean) as String {
        try {
            var c = Complications.getComplication(new Complications.Id(type));
            if (c.value == null) {
                return "-";
            }
            var v = c.value.toString();
            if (full) {
                return v + (c.unit == null ? "" : " unit " + c.unit) + (c.longLabel == null ? "" : " (" + c.longLabel + ")");
            }
            return v.length() > 7 ? v.substring(0, 7) as String : v;
        } catch (e instanceof Lang.Exception) {
            return "x";
        }
    }
}
