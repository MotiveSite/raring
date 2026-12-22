import Toybox.Application;
import Toybox.Lang;
import Toybox.System;

module Probe {
    // Every observation the runner reads starts with this label. Values
    // are never printed, only flags, outcomes and counts.
    function note(text as String) as Void {
        System.println("SPROBE " + text);
    }

    function flag(on as Boolean) as String {
        return on ? "1" : "0";
    }

    function run() as Void {
        var role = Config.ROLE;
        if (role.equals("seed")) {
            // Properties.setValue is how the SDK serialises a settings file
            // the runner can later replay into another profile.
            Application.Properties.setValue("transfer", Config.SEED_NUMBER + Config.SUFFIX);
            note("seeded");
        } else if (role.equals("arm")) {
            // An older attempt, then a newer one that supersedes it, and
            // the previous accepted record.
            var store = new SdkStore();
            store.setRecord("attempt", Config.NUMBER_OLD);
            store.setRecord("attempt", Config.NUMBER_NEW);
            store.setRecord("record", "old");
            note("armed current=" + flag(store.getRecord("attempt").equals(Config.NUMBER_NEW)));
        } else if (role.equals("parser")) {
            ParserCases.run();
        } else if (role.equals("read")) {
            var transfer = new Transfer(new SdkStore(), true);
            if (!transfer.deliver().equals("STOPPED")) {
                transfer.report();
                note("done");
            } else {
                return;
            }
        }
        System.exit();
    }
}
