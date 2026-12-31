import Toybox.Lang;
import Toybox.Time;
import Toybox.Time.Gregorian;

// Local days and weeks as whole numbers, so a week boundary is arithmetic
// the tests can drive with any clock. A day is days since 1970-01-01 in the
// local time of the offset it is computed with; Monday starts the week.
(:background :glance)
module Clock {
    const DAY = 86400;

    // Seconds local time is ahead of UTC at `t`, daylight saving included:
    // the difference of the two wall clocks Garmin reports for one moment.
    function offset(t) {
        var m = new Time.Moment(t);
        var l = Gregorian.info(m, Time.FORMAT_SHORT);
        var u = Gregorian.utcInfo(m, Time.FORMAT_SHORT);
        var d = (l.hour - u.hour) * 3600 + (l.min - u.min) * 60;
        // The dates are equal or adjacent. A jump of more than one day
        // number wraps at a month boundary.
        var shift = l.day - u.day;
        if (shift == 0) { return d; }
        return d + (shift == 1 || shift < -1 ? DAY : -DAY);
    }

    function day(t, tz) { return (t + tz) / DAY; }

    // The UTC second a local day starts.
    function start(d, tz) { return d * DAY - tz; }

    // Seconds into the local day.
    function secondOf(t, tz) { return (t + tz) % DAY; }

    // The calendar month a day falls in, as year * 12 + month - 1, so months
    // compare and subtract as numbers.
    function month(d) {
        var i = Gregorian.utcInfo(new Time.Moment(d * DAY + 43200), Time.FORMAT_SHORT);
        return i.year * 12 + i.month - 1;
    }

    // "2026-12-10" for a day number, as Garmin writes dates.
    function iso(d) {
        var i = Gregorian.utcInfo(new Time.Moment(d * DAY + 43200), Time.FORMAT_SHORT);
        return i.year + "-" + i.month.format("%02d") + "-" + i.day.format("%02d");
    }
}

// Foreground only.
module Clock {
    // 0 Monday ... 6 Sunday; 1970-01-01 was a Thursday.
    function weekday(d) { return (d + 3) % 7; }

    function weekStart(d) { return d - weekday(d); }
}

// Not in the service.
(:glance)
module Calendar {
    // The day number of a calendar date (days since 1970-01-01).
    function civil(y, m, d) {
        var yy = m <= 2 ? y - 1 : y;
        var era = yy / 400;
        var yoe = yy - era * 400;
        var doy = (153 * (m > 2 ? m - 3 : m + 9) + 2) / 5 + d - 1;
        return era * 146097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719468;
    }

    // "21:45" from seconds into a day.
    function hhmm(s) {
        return (s / 3600 % 24).format("%02d") + ":" + (s % 3600 / 60).format("%02d");
    }

    // The first day of month `m`, as a day number.
    function firstOf(m) { return civil(m / 12, m % 12 + 1, 1); }

    function monthName(m) {
        return ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"][m % 12];
    }
}

// Foreground only.
module Calendar {
    // "Mon 8", "Tue 9": the day's weekday and date for a day number.
    function weekdayName(d) { return ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"][Clock.weekday(d)]; }

    // The day number of a "2026-12-10" date, or null for anything else.
    function parse(s) {
        if (!(s instanceof String) || s.length() != 10 || !s.substring(4, 5).equals("-") || !s.substring(7, 8).equals("-")) { return null; }
        var y = s.substring(0, 4).toNumber();
        var m = s.substring(5, 7).toNumber();
        var d = s.substring(8, 10).toNumber();
        if (y == null || m == null || d == null || m < 1 || m > 12 || d < 1 || d > 31) { return null; }
        return civil(y, m, d);
    }
}
