import Toybox.Complications;

module Holds {
    function nativeTarget(key, label) {
        var type = Opt.typeOf(key, Face.lastR);
        return [key, type == null ? null : new Complications.Id(type), label];
    }
    function raringTarget(side, label) {
        var id = Data._ids[side];
        if (id == null) { id = Data.raringId(); }
        if (id == null) { Data.discover(); id = Data._ids[side] != null ? Data._ids[side] : Data.raringId(); }
        return [side == 0 ? "recovery" : "exertion", id, label];
    }
    function target(zone) {
        if (zone >= 0) {
            var slots = Config.slots();
            if (zone >= slots.size() || slots[zone].equals("none")) { return ["none", null, "gap"]; }
            return nativeTarget(slots[zone], Style.r.slotName(zone));
        }
        if (zone == Z_STRESS) {
            var key = FaceFields.selected(false);
            if (key.equals("stress")) {
                var id = Data.stressId();
                if (id != null) { return [key, id, "middle row"]; }
            }
            return nativeTarget(key, "middle row");
        }
        if (zone == Z_TOP) {
            var key = FaceFields.selected(true);
            return key.equals("exertion") ? raringTarget(1, "top number") : nativeTarget(key, "top number");
        }
        if (zone == Z_TIME) { return ["time", null, "clock"]; }
        if (zone == Z_BATT) { return nativeTarget("battery", "foot"); }
        if (zone == Z_REC || zone == Z_EXE) { return raringTarget(zone == Z_REC ? 0 : 1, "scale"); }
        return ["none", null, "gap"];
    }
}
