import Toybox.Activity;
import Toybox.Application;
import Toybox.Lang;
import Toybox.Test;

(:test)
function keepsLatestCompletionReceipts(logger as Test.Logger) as Boolean {
    var service = new ChargeService();
    if (!(service has :recordCompletion)) {
        logger.error("No completion receipt is stored for the next app open");
        return false;
    }
    var selectors = [:recordCompletion];
    var record = new Lang.Method(service, selectors[0]);
    Application.Storage.deleteValue("probe-completions");
    try {
        // Fictional cardio then strength events, supplied with a controlled clock.
        for (var i = 0; i < 16; i++) {
            record.invoke(1000 + i, Activity.SPORT_RUNNING, Activity.SUB_SPORT_GENERIC);
        }
        record.invoke(2000, Activity.SPORT_TRAINING, Activity.SUB_SPORT_STRENGTH_TRAINING);
        var rows = Application.Storage.getValue("probe-completions") as Array<Array<Number>>;
        Test.assert(rows.size() == 16 && rows[0][0] == 1001 && rows[14][0] == 1015);
        var strength = rows[15];
        Test.assert(strength[0] == 2000 && strength[1] == Activity.SPORT_TRAINING &&
            strength[2] == Activity.SUB_SPORT_STRENGTH_TRAINING);
    } finally {
        Application.Storage.deleteValue("probe-completions");
    }
    return true;
}
