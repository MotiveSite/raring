import Toybox.Lang;

// Last night's readings (design, "Morning recovery"), each as
// [value, quality, source, at, coverage] with quality "meas", "est" or "na".
// A watch app can't measure any of them (RAR-92), so they come from the
// person's Garmin account (RAR-101): Connect reads each night into that
// day's summary, and a reading it left out is unavailable, never zero. The
// exception is the resting heart rate, which Raring estimates from the night's
// heart rate (Garmin's own, or the watch's) inside Garmin's sleep window.
(:background)
module Night {
    // Functions, not constants: a module's constant arrays are built in the
    // service's small heap as soon as it touches the module.
    function names() { return ["rhr", "hrv", "sleep", "need", "score"]; }
    // The day summary's key for each reading.
    function keys() { return ["rh", "hv", "sl", "nd", "ss"]; }
}
