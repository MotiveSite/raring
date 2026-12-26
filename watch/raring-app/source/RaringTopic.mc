import Toybox.Lang;

// Raring: Today, What added up and Two weeks.
class RaringTopic extends Topic {
    function initialize() { Topic.initialize(); }
    function name() { return "Raring"; }
    function pages(view) { return [:raring, :effort, :fit]; }
    function title(key) { return key == :raring ? "Today" : key == :effort ? "What added up" : "Two weeks"; }

    function draw(dc, view, c, key) {
        if (key == :raring) { RaringPage.draw(dc, Pages.plan(:dashboard, c)); }
        else if (key == :effort) { Pages.today(dc, c); }
        else { Pages.trends(dc, c); }
    }

    // Today: Recovery opens Recovery, Effort what added up, and the bottom
    // line tonight's bedtime, or Week while sick. Without a night to open,
    // Recovery and the account's words open the Garmin account's page.
    function tap(view, c, x, y, key) {
        if (key == :effort && x >= 63 && x <= 197 && y >= 212 && y <= 237 && Pages.plan(:sleep, c)[:bed] != null) {
            view.go(:sleep, :tonight);
            return true;
        }
        if (key != :raring) { return false; }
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

    function start(view, c, key) {
        if (key == :raring) {
            view.push(:menu);
            return true;
        }
        if (key == :effort) {
            if (Pages.plan(:made, c)[:rows].size() > 0) {
                view.push(:made);
                return true;
            }
            if (Pages.plan(:sleep, c)[:bed] != null) {
                view.go(:sleep, :tonight);
                return true;
            }
        }
        return false;
    }
}
