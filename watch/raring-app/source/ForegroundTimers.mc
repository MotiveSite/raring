import Toybox.Lang;
import Toybox.System;
using Toybox.Timer as NativeTimer;

// Nested only to stay out of the global table the service loads, so left unindented.
module Pages {
module ForegroundTimers {
    var _timers = [];
    var _native;
    var _armed;

    // All foreground callers use one-shots. Keep Timer's call shape so the
    // same owners can share the timer on both app versions.
    class Timer {
        var due;
        var callback;

        function start(action, delay, repeat) {
            if (callback == null) { _timers.add(self); }
            callback = action;
            due = System.getTimer() + delay;
            arm();
        }

        function stop() {
            if (callback == null) { return; }
            _timers.remove(self);
            callback = null;
            arm();
        }
    }

    function next() {
        var first = null;
        for (var i = 0; i < _timers.size(); i++) {
            var candidate = _timers[i];
            // Relative subtraction also handles the millisecond counter wrapping.
            if (first == null || candidate.due - first.due < 0) { first = candidate; }
        }
        return first;
    }

    function arm() {
        var first = next();
        var due = first == null ? null : first.due;
        if (_armed == due) { return; }
        if (_armed != null) { _native.stop(); }
        _armed = due;
        if (due == null) { return; }
        if (_native == null) { _native = new NativeTimer.Timer(); }
        var left = due - System.getTimer();
        // A due job still needs its own callback at the SDK's minimum interval.
        _native.start(new Lang.Method(Pages.ForegroundTimers, :dispatch), left > 50 ? left : 50, false);
    }

    function dispatch() as Void {
        _armed = null;
        var first = next();
        if (first == null || first.due - System.getTimer() > 0) { arm(); return; }
        var callback = first.callback;
        // Keep each slice in its own SDK callback and arm the next before
        // invoking this one, which may reschedule or cancel another alarm.
        first.stop();
        callback.invoke();
    }
}
}
