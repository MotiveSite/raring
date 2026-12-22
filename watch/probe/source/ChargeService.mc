import Toybox.Activity;
import Toybox.Application;
import Toybox.Background;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.UserProfile;

const CHARGE_KEY = "charge";
// A day of 5-minute samples.
const CHARGE_MAX = 288;
const COMPLETIONS_KEY = "probe-completions";
const SAVED_KEY = "probe-saved";
const ACTIVITY_MAX = 16;

// Absence of the API is distinct from an iterator with no saved activities.
// History has no event receipt timestamp or sub-sport; keep the sources separate.
(:background)
function savedActivities() as Array<Array<Number?>>? {
    if (!(UserProfile has :getUserActivityHistory)) {
        return null;
    }
    var rows = [] as Array<Array<Number?>>;
    var it = UserProfile.getUserActivityHistory();
    for (var i = 0; i < ACTIVITY_MAX; i++) {
        var a = it.next();
        if (a == null) {
            break;
        }
        rows.add([a.type, a.startTime == null ? null : a.startTime.value(),
            a.duration == null ? null : a.duration.value()]);
    }
    return rows;
}

// Runs on each temporal event, also while the app is closed, and appends
// [time, charging 0/1, battery %] to storage so the app can show whether a
// background service sees charging start and end.
(:background)
class ChargeService extends System.ServiceDelegate {
    function initialize() {
        ServiceDelegate.initialize();
    }

    function onTemporalEvent() as Void {
        var s = System.getSystemStats();
        var now = Time.now().value();
        var stored = Application.Storage.getValue(CHARGE_KEY);
        var samples = (stored instanceof Array ? stored : []) as Array<Array<Number> >;
        samples.add([now, s.charging ? 1 : 0, s.battery.toNumber()]);
        if (samples.size() > CHARGE_MAX) {
            samples = samples.slice(samples.size() - CHARGE_MAX, null);
        }
        Application.Storage.setValue(CHARGE_KEY, samples);
        try {
            Application.Storage.setValue(SAVED_KEY, {"at" => now, "rows" => savedActivities()});
        } catch (e instanceof Lang.Exception) {
            Application.Storage.setValue(SAVED_KEY, {"at" => now, "rows" => null, "error" => true});
        }
        Background.exit(null);
    }

    function onActivityCompleted(activity as { :sport as Activity.Sport, :subSport as Activity.SubSport }) as Void {
        recordCompletion(Time.now().value(), activity[:sport], activity[:subSport]);
        Background.exit(null);
    }

    function recordCompletion(at as Number, sport as Activity.Sport, subSport as Activity.SubSport) as Void {
        var stored = Application.Storage.getValue(COMPLETIONS_KEY);
        var rows = (stored instanceof Array ? stored : []) as Array<Array<Number>>;
        rows.add([at, sport, subSport]);
        if (rows.size() > ACTIVITY_MAX) {
            rows = rows.slice(rows.size() - ACTIVITY_MAX, null);
        }
        Application.Storage.setValue(COMPLETIONS_KEY, rows);
    }
}
