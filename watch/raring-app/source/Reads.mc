import Toybox.Lang;

// Nested only to stay out of the global table the service loads, so left unindented.
module Pages {
// Fitness Age uses dated points in "fa"; running VO₂ max uses monthly points in "vo".
module Reads {
    const WEEK = 7 * 86400;
    // The months the Bigger picture page shows.
    const MONTHS = 6;
    const KEEP_VO2 = 12;
    const KEEP_AGE = 10;
    const AGE_SPAN = 30;
    // The fitness age in a reply, as tenths of a year.
    function age(data) {
        var v = data instanceof Dictionary ? data["fitnessAge"] : null;
        if (!(v instanceof Number || v instanceof Float || v instanceof Long || v instanceof Double) || v <= 0) { return null; }
        return (10 * v + 0.5).toNumber();
    }

    function putAge(day, v) {
        var saved = Store.get("fa");
        var points = saved instanceof Dictionary ? saved["days"] : null;
        // The old monthly series is replaced only by a figure from its latest month or later.
        var month = saved instanceof Array ? Plan.fitnessAge(saved)[:month] : null;
        if (month != null && Clock.month(day) < month) { return; }
        Store.put("fa", {"days" => withPoint(points, day, v, KEEP_AGE)});
    }

    // The latest running VO2 max in a reply's days, or null. Rows carry the
    // value under "generic" and, usually, their date.
    function maxmet(data) {
        if (!(data instanceof Array)) { return null; }
        var out = null;
        var at = null;
        for (var i = 0; i < data.size(); i++) {
            var row = data[i];
            var generic = row instanceof Dictionary ? row["generic"] : null;
            var raw = generic instanceof Dictionary ? generic["vo2MaxValue"] : null;
            if (raw instanceof Dictionary) { raw = raw["value"]; }
            var n = Connect.number(raw);
            if (n == null || n <= 0) { continue; }
            var v = (n + 0.5).toNumber();
            var d = Calendar.parse(row["calendarDate"]);
            if (out == null || d == null || at == null || d >= at) {
                out = v;
                at = d;
            }
        }
        return out;
    }

    function put(key, m, v, limit) {
        Store.put(key, withPoint(Store.get(key), m, v, limit));
    }

    // Replace or insert a date in order, keeping the newest points.
    function withPoint(list, at, v, limit) {
        if (!(list instanceof Array)) { list = []; }
        var out = [];
        var placed = false;
        for (var i = 0; i < list.size(); i++) {
            if (!placed && list[i][0] >= at) {
                out.add([at, v]);
                placed = true;
                if (list[i][0] == at) { continue; }
            }
            out.add(list[i]);
        }
        if (!placed) { out.add([at, v]); }
        return out.size() > limit ? out.slice(out.size() - limit, null) : out;
    }

    function kept(key, m) {
        var list = Store.get(key);
        if (!(list instanceof Array)) { return false; }
        for (var i = 0; i < list.size(); i++) { if (list[i][0] == m) { return true; } }
        return false;
    }
}
}
