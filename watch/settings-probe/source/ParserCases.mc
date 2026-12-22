import Toybox.Lang;
import Toybox.System;

// Labelled parser cases, each against fresh in-memory state: attempt open,
// previous record in place, no consumption. The SDK is not involved, so
// nothing here says how a phone or the platform transforms a long value.
module ParserCases {
    function cases() as Array {
        var number = Config.NUMBER_NEW;
        var suffix = Config.SUFFIX;
        return [
            ["valid", number + suffix],
            ["short-prefix", number.substring(0, 7) + "k" + suffix],
            ["non-ascii-digit-prefix", (0x663).toChar().toString() + number.substring(1, 8) + suffix],
            ["empty-suffix", number],
            ["malformed-suffix", number + suffix.substring(0, 100) + " " + suffix.substring(101, suffix.length())],
            ["length-265", number + suffix + "A"],
            ["length-266", number + suffix + "AB"]
        ];
    }

    function run() as Void {
        var all = cases();
        for (var i = 0; i < all.size(); i++) {
            var label = (all[i] as Array)[0] as String;
            var value = (all[i] as Array)[1] as String;
            var store = new MemoryStore(value);
            store.setRecord("attempt", Config.NUMBER_NEW);
            store.setRecord("record", "old");
            var transfer = new Transfer(store, false);
            var outcome = transfer.deliver();
            var open = !Config.NUMBER_NEW.equals(store.getRecord("consumed"));
            Probe.note("case " + label + " length=" + value.length() + " outcome=" + outcome
                + " calls=" + transfer.calls() + " attempt_open=" + Probe.flag(open)
                + " replaced=" + Probe.flag(!store.getRecord("record").equals("old"))
                + " property_empty=" + Probe.flag(store.getProperty().length() == 0));
        }
    }
}
