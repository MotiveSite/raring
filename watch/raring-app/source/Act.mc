import Toybox.Activity;
import Toybox.Lang;

// One saved activity, read once (design, "Saved activity and goal credit").
// The watch's activity history gives a sport, a start and a length, no
// sub-sport: a strength session is generic training that the completion
// event reported as strength training. Zone minutes are counted only where
// the heart-rate samples cover the activity (COVER_PCT of its length at
// least); otherwise they are unavailable, never zero. Rows are
// [start, minutes, class, zone 2 minutes, zone 4-5 minutes, coverage %,
// weighted minutes, kind] with -1 for unavailable zone minutes. Rows kept
// before the last two were added end at the coverage.
(:background)
module Act {
    const OTHER = 0;
    const CARDIO = 1;
    const STRENGTH = 2;
    // Generic training no completion event vouched for.
    const UNSURE = 3;
    const COVER_PCT = 60;
    // A completion event can arrive after the save; the match allows this long.
    const RECEIPT_SLACK = 7200;
    const MIN_LENGTH = 60;

    // What a workout is called and drawn as; K_GENERIC is any other sport.
    const K_GENERIC = 0;
    const K_RUN = 1;
    const K_BIKE = 2;
    const K_SWIM = 3;
    const K_ROW = 4;
    const K_LIFT = 5;
    const K_YOGA = 6;
    const K_WALK = 7;
    const K_HIKE = 8;

    // receipts: [[received at, sport, sub-sport], ...].
    function classify(sport, start, end, receipts) {
        if (sport == Activity.SPORT_RUNNING || sport == Activity.SPORT_CYCLING || sport == Activity.SPORT_FITNESS_EQUIPMENT ||
                sport == Activity.SPORT_SWIMMING || sport == Activity.SPORT_WALKING || sport == Activity.SPORT_ROWING ||
                sport == Activity.SPORT_HIKING || sport == Activity.SPORT_E_BIKING) { return CARDIO; }
        if (sport != Activity.SPORT_TRAINING) { return OTHER; }
        var known = false;
        for (var i = 0; i < receipts.size(); i++) {
            var r = receipts[i];
            if (r[1] != Activity.SPORT_TRAINING || r[0] < start || r[0] > end + RECEIPT_SLACK) { continue; }
            if (r[2] == Activity.SUB_SPORT_STRENGTH_TRAINING) { return STRENGTH; }
            known = true;
        }
        return known ? OTHER : UNSURE;
    }

    // The sub-sport the completion event gave the save, or null without one.
    function subSport(sport, start, end, receipts) {
        for (var i = 0; i < receipts.size(); i++) {
            var r = receipts[i];
            if (r[1] == sport && r[0] >= start && r[0] <= end + RECEIPT_SLACK) { return r[2]; }
        }
        return null;
    }

    // The sport as a person names it. The history gives the sport only, so
    // yoga and indoor workouts are told from the completion event's sub-sport.
    function kind(sport, cls, start, end, receipts) {
        if (cls == STRENGTH) { return K_LIFT; }
        var sub = subSport(sport, start, end, receipts);
        if (sub == Activity.SUB_SPORT_YOGA) { return K_YOGA; }
        if (sub == Activity.SUB_SPORT_INDOOR_ROWING) { return K_ROW; }
        if (sub == Activity.SUB_SPORT_TREADMILL) { return K_RUN; }
        if (sub == Activity.SUB_SPORT_INDOOR_CYCLING) { return K_BIKE; }
        if (sport == Activity.SPORT_RUNNING) { return K_RUN; }
        if (sport == Activity.SPORT_CYCLING || sport == Activity.SPORT_E_BIKING) { return K_BIKE; }
        if (sport == Activity.SPORT_SWIMMING) { return K_SWIM; }
        if (sport == Activity.SPORT_ROWING) { return K_ROW; }
        if (sport == Activity.SPORT_WALKING) { return K_WALK; }
        if (sport == Activity.SPORT_HIKING) { return K_HIKE; }
        return K_GENERIC;
    }

    // The row for one activity, from the heart-rate tally over its length.
    function row(start, seconds, cls, t, kind) {
        var minutes = (seconds + 30) / 60;
        var cov = t.covered * 100 / seconds;
        var z2 = -1;
        var z45 = -1;
        if (cls == CARDIO && cov >= COVER_PCT) {
            z2 = (t.z2 + 30) / 60;
            z45 = (t.z45 + 30) / 60;
        }
        return [start, minutes, cls, z2, z45, cov, t.weighted, kind];
    }

    function words(cls) {
        return cls == CARDIO ? "cardio" : cls == STRENGTH ? "strength" : cls == UNSURE ? "training-unconfirmed" : "other";
    }
}
