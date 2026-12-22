import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;

module FaceStatus {
    function read(settings) {
        if (DEMO != null && DEMO["st"] instanceof Dictionary) {
            var demo = DEMO["st"];
            return [demo["lte"], demo["phone"], demo["notif"], demo["dnd"], demo["alarms"]];
        }
        var lte = null;
        if (settings has :connectionInfo && settings.connectionInfo != null) {
            var connection = settings.connectionInfo[:lte];
            if (connection != null && connection has :state) { lte = connection.state; }
        }
        return [lte, settings has :phoneConnected ? settings.phoneConnected : null,
            settings has :notificationCount ? settings.notificationCount : null,
            settings has :doNotDisturb ? settings.doNotDisturb : null,
            settings has :alarmCount ? settings.alarmCount : null];
    }

    function draw(dc, status, font, light) as Void {
        if (status == null) { return; }
        // Only what is on shows: LTE when connected, the phone
        // when connected, alerts when there are some, Do Not Disturb when on and
        // the alarm when one is set. CIQ reports no RF signal strength.
        var lte = status[0] == System.CONNECTION_STATE_CONNECTED ? "LTE" : null;
        var capped = status[2] != null && status[2] > 99;
        var alerts = status[2] != null && status[2] > 0 ? (capped ? "99" : status[2].toString()) : null;
        var bell = ColumnIcons.width(Icons.NOTIF);
        var widths = [lte == null ? 0 : dc.getTextWidthInPixels(lte, font), status[1] == true ? 11 : 0,
            alerts == null ? 0 : bell + 2 + dc.getTextWidthInPixels(alerts, font) + (capped ? 6 : 0),
            status[3] == true ? Icons.width(Icons.DND) : 0, status[4] != null && status[4] > 0 ? 13 : 0];
        var size = 0;
        for (var i = 0; i < widths.size(); i++) { if (widths[i] > 0) { size += widths[i] + 5; } }
        var x = 130 - (size - 5) / 2;
        dc.setColor(Theme.fg(light), Graphics.COLOR_TRANSPARENT);
        for (var i = 0; i < widths.size(); i++) {
            if (widths[i] == 0) { continue; }
            if (i == 0) {
                Ui.text(dc, lte, x, 34, font, Graphics.TEXT_JUSTIFY_LEFT);
            } else if (i == 1) {
                dc.drawRectangle(x + 1, 21, 9, 14);
                dc.fillRectangle(x + 4, 32, 3, 1);
            } else if (i == 2) {
                dc.drawBitmap(x, 21, ColumnIcons.bitmap(Icons.NOTIF, light));
                Ui.text(dc, alerts, x + bell + 2, 34, font, Graphics.TEXT_JUSTIFY_LEFT);
                if (capped) {
                    var end = x + widths[i] - 1;
                    dc.drawLine(end - 4, 28, end, 28);
                    dc.drawLine(end - 2, 26, end - 2, 30);
                }
            } else if (i == 3) {
                dc.drawBitmap(x, Icons.top(Icons.DND, 27), Icons.bitmap(Icons.DND, light));
            } else {
                dc.drawCircle(x + 6, 28, 5);
                dc.drawLine(x + 6, 25, x + 6, 28);
                dc.drawLine(x + 6, 28, x + 8, 29);
                dc.drawLine(x, 23, x + 2, 21);
                dc.drawLine(x + 10, 21, x + 12, 23);
            }
            x += widths[i] + 5;
        }
    }
}
