import Toybox.Lang;
import Toybox.WatchUi;

class RecoveryTopic extends Topic {
    function initialize() { Topic.initialize(); }
    function name() { return "Recovery"; }
    function pages(view) { return [:tonight, :rhythm]; }
    function title(key) { return key == :tonight ? "Tonight" : "7 nights"; }

    function draw(dc, view, c, key) {
        if (key == :rhythm) { SleepStory.timing(dc, c); }
        else { SleepStory.tonight(dc, c); }
    }

    function tap(view, c, x, y, key) { return !view.windShown(); }

    function start(view, c, key) {
        if (!view.windShown()) { return false; }
        view.leaveWind();
        WatchUi.requestUpdate();
        return true;
    }
}
