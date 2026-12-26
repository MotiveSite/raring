import Toybox.Lang;

class BiggerTopic extends Topic {
    function initialize() { Topic.initialize(); }
    function name() { return "Bigger picture"; }
    function pages(view) { return [:longer]; }
    function title(key) { return "Overview"; }
    function draw(dc, view, c, key) { Pages.bigger(dc, c); }
}
