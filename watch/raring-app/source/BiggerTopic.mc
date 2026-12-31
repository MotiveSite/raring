import Toybox.Lang;
import Toybox.WatchUi;

// Nested in Pages: a module or class of its own would take room in the background.
module Pages {
    // Bigger picture: Overview, VO2 max and its trend, Resting HR, HRV, Fitness
    // Age (with Garmin's factors over it), Weight and Body fat.
    class BiggerTopic extends Pages.Topic {
        private var _numbers = {};
        private var _version = null;
        private var _day = null;
        // The span Weight and Body fat show, in days.
        private var _span = {:weight => 180, :fat => 180};

        function initialize() { Topic.initialize(); }
        function name() { return "Bigger picture"; }
        function pages(view) { return [:longer, :vo2, :vo2trend, :rhr, :hrv, :age, :weight, :fat]; }
        function title(key) {
            return key == :longer ? "Overview" : key == :vo2 ? "VO2 max" : key == :vo2trend ? "VO2 trend" : key == :rhr ? "Resting HR" :
                key == :hrv ? "HRV" : key == :age ? "Fitness Age" : key == :weight ? "Weight" : "Body fat";
        }

        // A page's numbers, kept until the store or the day changes.
        function numbers(c, key) {
            Plan.keepMeans(c[:d]);
            if (_version != Store.version || _day != c[:d]) {
                _numbers = {};
                _version = Store.version;
                _day = c[:d];
            }
            if (!_numbers.hasKey(key)) {
                _numbers[key] = key == :longer ? Plan.biggerOverview(c) : key == :vo2 || key == :vo2trend ? Plan.vo2(c) :
                    key == :rhr ? Plan.eightWeeks("rh", c[:d]) : key == :hrv ? Plan.eightWeeks("hv", c[:d]) : key == :age ? Plan.ageNow(c[:d]) :
                    Plan.weightPage(c, key == :weight ? Weight.WEIGHT : Weight.FAT, _span[key]);
            }
            return _numbers[key];
        }

        function draw(dc, view, c, key) {
            var weight = key == :longer || key == :weight || key == :fat;
            if (weight) { Weight.visit(c[:now]); }
            var p = numbers(c, key);
            if (weight) {
                var w = key == :longer ? p[:weight] : p;
                w[:checking] = Weight.reading();
            }
            if (key == :longer) { Pages.drawOverview(dc, p); }
            else if (key == :vo2) { Pages.drawVo2(dc, p); }
            else if (key == :vo2trend) { Pages.drawVo2Trend(dc, p); }
            else if (key == :rhr) { Pages.drawWeeks(dc, p, "Resting HR", "bpm", true); }
            else if (key == :hrv) { Pages.drawWeeks(dc, p, "HRV", "ms", false); }
            else if (key == :age) { Pages.drawAge(dc, p); }
            else { Pages.drawWeight(dc, p); }
        }

        function tap(view, c, x, y, key) {
            if (key == :longer) {
                if (y >= 37 && y < 144) { view.go(:bigger, x < 130 ? :vo2 : :age); }
                else if (y >= 144) { view.go(:bigger, x < 98 ? :rhr : x < 162 ? :hrv : :weight); }
            } else if (key == :vo2) {
                if (y >= 215) { view.go(:bigger, :vo2trend); }
            } else if (key == :age) {
                if (y >= 215) { start(view, c, key); }
            } else if (key == :weight || key == :fat) {
                if (y >= 200 && x >= 55 && x < 205) {
                    _span[key] = Pages.SPANS[x < 105 ? 0 : x < 155 ? 1 : 2];
                    _numbers.remove(key);
                    WatchUi.requestUpdate();
                } else {
                    start(view, c, key);
                }
            }
            return true;
        }

        // Start: VO2 max's trend, Garmin's factors or the Weight pages; elsewhere the page picker.
        function start(view, c, key) {
            if (key == :vo2) { view.go(:bigger, :vo2trend); }
            else if (key == :age) {
                var detail = Plan.ageNow(c[:d])[:detail];
                if (detail != null && detail["parts"].size() > 0) { Pages.openFactors(detail["parts"]); }
            } else if (key == :weight || key == :fat) {
                Pages.openWeight(key == :weight ? Weight.WEIGHT : Weight.FAT);
            } else {
                return false;
            }
            return true;
        }
    }
}
