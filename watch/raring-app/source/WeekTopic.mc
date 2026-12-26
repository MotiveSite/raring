import Toybox.Lang;

// Nested in Pages: a module or class of its own would take room in the background.
module Pages {
    // Week: This week, Day by day, Weekly scores and Last week.
    class WeekTopic extends Pages.Topic {
        private var _numbers = {};
        private var _version = null;
        private var _day = null;

        function initialize() { Topic.initialize(); }
        function name() { return "Week"; }
        function pages(view) { return [:week, :days, :score, :last]; }
        function title(key) {
            return key == :week ? "This week" : key == :days ? "Day by day" : key == :score ? "Weekly scores" : "Last week";
        }

        // A page's numbers, kept until the store or the day changes.
        private function numbers(c, key) {
            if (_version != Store.version || _day != c[:d]) {
                _numbers = {};
                _version = Store.version;
                _day = c[:d];
            }
            if (!_numbers.hasKey(key)) {
                _numbers[key] = key == :week ? WeekPages.thisWeek(c) : key == :days ? WeekPages.days(c) :
                    key == :score ? WeekPages.scores(c) : WeekPages.last(c);
            }
            return _numbers[key];
        }

        function draw(dc, view, c, key) {
            var p = numbers(c, key);
            if (key == :week) { WeekPages.drawThisWeek(dc, p); }
            else if (key == :days) { WeekPages.drawDays(dc, p); }
            else if (key == :score) { WeekPages.drawScores(dc, p); }
            else { WeekPages.drawLast(dc, p); }
        }

        // Only what a page names opens anything.
        function tap(view, c, x, y, key) {
            var to = null;
            if (key == :week) { to = WeekPages.tapThisWeek(x, y); }
            else if (key == :days) {
                var i = WeekPages.tapDays(x, y, Clock.weekday(c[:d]));
                if (i != null) { WeekViews.openDay(Clock.weekStart(c[:d]) + i); }
            } else if (key == :score) { to = WeekPages.tapScores(x, y); }
            else { to = WeekPages.tapLast(x, y); }
            if (to == null) { return true; }
            if (to[0] == :days) { view.go(:week, :days); }
            else if (to[0] == :goals) { WeekViews.openGoals(); }
            else if (to[0] == :counted) { WeekViews.openCounted(to[1]); }
            else { WeekViews.openSums(to[1], to[0] == :goalSums); }
            return true;
        }

        // Start: Set your week, today's activities, or last week's sums.
        function start(view, c, key) {
            if (key == :days) { WeekViews.openDay(c[:d]); }
            else if (key == :score) { WeekViews.openSums(WeekPages.SHOWN - 1, false); }
            else { WeekViews.openGoals(); }
            return true;
        }
    }
}
