import Toybox.Lang;

class WeekTopic extends Topic {
    function initialize() { Topic.initialize(); }
    function name() { return "Week"; }
    function pages(view) { return [:week]; }
    function title(key) { return "This week"; }
    function draw(dc, view, c, key) { Pages.week(dc, c); }

    function start(view, c, key) {
        var v = new ReviewView(false);
        Nav.open(v, new ReviewDelegate(v));
        return true;
    }
}
