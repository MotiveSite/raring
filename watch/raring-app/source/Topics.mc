import Toybox.Lang;

module Pages {
// One of the five topics. Its pages run left to right; PageView moves between
// topics and pages, draws the dots, and keeps what Back returns to.
// Foreground only.
class Topic {
    function initialize() {}
    // The Start picker's heading.
    function name() { return ""; }
    // Page keys in order. Holds, taps and other topics name pages by key.
    function pages(view) { return []; }
    // The Start picker's name for a page.
    function title(key) { return ""; }
    function draw(dc, view, c, key) {}
    // A tap in layout pixels, on the round screen. False does what Start does.
    function tap(view, c, x, y, key) { return false; }
    // False opens the topic's page picker.
    function start(view, c, key) { return false; }
    // The topic is left: stop its timers and sessions.
    function hide() {}
}

module Topics {
    // Up and Down walk these, wrapping.
    const ORDER = [:dashboard, :stress, :sleep, :week, :bigger];

    // Null for a detail list, such as Last night, which is no topic.
    function of(id) {
        if (id == :dashboard) { return new RaringTopic(); }
        if (id == :stress) { return new StressTopic(); }
        if (id == :sleep) { return new RecoveryTopic(); }
        if (id == :week) { return new Pages.WeekTopic(); }
        if (id == :bigger) { return new Pages.BiggerTopic(); }
        return null;
    }
}
}
