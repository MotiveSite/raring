import Toybox.Lang;
import Toybox.WatchUi;

// Raring: Today, What added up and Two weeks.
class RaringTopic extends Topic {
    // The column Two weeks shows, or null.
    var day = null;
    private var _fit = null;
    private var _version = null;
    private var _today = null;

    function initialize() { Topic.initialize(); }
    function name() { return "Raring"; }
    function pages(view) { return [:raring, :effort, :fit]; }
    function title(key) { return key == :raring ? "Today" : key == :effort ? "What added up" : "Two weeks"; }

    private function fit(c) {
        if (_version != Store.version || _today != c[:d]) {
            _fit = RaringPages.fit(c);
            _version = Store.version;
            _today = c[:d];
        }
        return _fit;
    }

    function draw(dc, view, c, key) {
        if (key == :raring) { RaringPage.draw(dc, Pages.plan(:dashboard, c)); }
        else if (key == :effort) { RaringPages.drawEffort(dc, RaringPages.effort(c)); }
        else { RaringPages.drawFit(dc, fit(c), day); }
    }

    // Today: Recovery opens Recovery, Effort what added up, and the bottom
    // line tonight's bedtime, or Week while sick. Without a night to open,
    // Recovery and the account's words open the Garmin account's page.
    function tap(view, c, x, y, key) {
        if (key == :effort) {
            var to = RaringPages.tapEffort(x, y);
            if (to == :week) { view.go(:week, :week); }
            else if (to == :made && Pages.plan(:made, c)[:rows].size() > 0) { view.push(:made); }
            else { return false; }
            return true;
        }
        if (key == :fit) {
            var i = RaringPages.tapFit(x, y);
            if (i != null) {
                day = day == i ? null : i;
                WatchUi.requestUpdate();
            }
            return true;
        }
        var t = Pages.plan(:dashboard, c);
        if (y >= RaringPage.FOOT_Y) {
            if (t[:sick]) { view.go(:week, :week); }
            else { view.go(:sleep, :tonight); }
        } else if (y >= RaringPage.SCORES_Y && x >= 130) {
            view.go(:dashboard, :effort);
        } else if (y >= RaringPage.SCORES_Y || t[:status] != null) {
            if (y >= RaringPage.SCORES_Y && view.offers(:sleep, :recovery)) {
                view.go(:sleep, :recovery);
            } else if (Pages.plan(:morning, c) != null || PersonalAppHost.WAITING.equals(PersonalAppHost.status(c[:now]))) {
                view.push(:morning);
            } else if (PersonalAppHost.status(c[:now]) != null) {
                view.push(:garmin);
            }
        }
        return true;
    }

    // Start on Two weeks steps back a day at a time, then clears.
    function start(view, c, key) {
        if (key == :raring) {
            view.push(:menu);
            return true;
        }
        if (key == :fit) {
            day = day == null ? RaringPages.FIT_DAYS - 1 : day == 0 ? null : day - 1;
            WatchUi.requestUpdate();
            return true;
        }
        if (Pages.plan(:made, c)[:rows].size() > 0) {
            view.push(:made);
            return true;
        }
        return false;
    }
}
