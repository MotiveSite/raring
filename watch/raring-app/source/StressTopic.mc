import Toybox.Lang;

class StressTopic extends Topic {
    function initialize() { Topic.initialize(); }
    function name() { return "Stress"; }

    function pages(view) {
        return view.side != 0 || Stress.hasPages() ? [:stress, :details, :movement] : [:stress];
    }

    function title(key) { return key == :stress ? "Now" : key == :details ? "Details" : "Movement"; }

    function draw(dc, view, c, key) {
        var s = view.stress(c);
        if (key == :details) { Stress.today(dc, s, c); }
        else if (key == :movement) { Stress.movement(dc, s, c); }
        else { Stress.now(dc, s, c); }
    }

    function tap(view, c, x, y, key) { return true; }
}
