import Toybox.Application.Storage;
import Toybox.Complications;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Test;
import Toybox.Time;
import Toybox.WatchUi;

(:test :privateConsumer)
function faceUsesPrivateAppPublication(logger as Test.Logger) as Boolean {
    var old = DEMO;
    var now = PrivateCompanion.STAMP;
    var view = new RaringFaceView();
    var dc = TestDc.layout(1);
    try {
        DEMO = {"now" => now, "midnight" => now - 3600, "publications" => CompanionWire.VALUES,
            "n" => {Complications.COMPLICATION_TYPE_HEART_RATE => 71, "sn" => 32}};
        view.onShow();
        for (var i = 0; i < 2; i++) {
            DEMO["publications"] = i == 0 ? [CompanionWire.VALUES[0], null] : [null, CompanionWire.VALUES[1]];
            var m = Face.model(dc);
            Test.assert(m[:raringStatus] == null && m[:s]["t"] == now && m[:rec] == PrivateCompanion.RECOVERY &&
                m[:exe] == PrivateCompanion.EXERTION && m[:r][:hr] == 71 && m[:level] == 32);
            Test.assert("fresh".equals(Data.sourceStates[i]));
            Test.assert(Theme.rec(m[:rec], false) == 0x00FF00 && Theme.rec(m[:rec], true) == 0x00AA00);
        }
        DEMO["publications"] = [CompanionWire.VALUES[0], PrivateCompanion.REFRESH[1]];
        DEMO["now"] = now + 30;
        var refreshed = Face.model(dc);
        Test.assert(refreshed[:s]["t"] == now + 30 && refreshed[:rec] == 72 && refreshed[:exe] == 31);
        DEMO["publications"] = PrivateCompanion.REFRESH;
        DEMO["now"] = now + 1831;
        var expired = Face.model(dc);
        Test.assert(expired[:raringStatus] == :refresh && expired[:rec] == null && expired[:exe] == null &&
            expired[:lo] == null && expired[:r][:hr] == 71 && expired[:level] == 32);
        return true;
    } finally { view.onHide(); DEMO = old; }
}

(:test)
function faceUsesTheAppFixtureAcrossShows(logger as Test.Logger) as Boolean {
    var old = DEMO;
    var now = 1800000000;
    DEMO = {"now" => now, "midnight" => now - 3600, "publications" => CompanionWire.VALUES,
        "n" => {Complications.COMPLICATION_TYPE_HEART_RATE => 71, "sn" => 32}};
    var view = new RaringFaceView();
    try {
        var dc = TestDc.layout(1);
        view.onShow();
        assertAppSummary(Face.model(dc), now);
        for (var i = 0; i < 2; i++) {
            DEMO["publications"] = i == 0 ? [CompanionWire.VALUES[0], null] : [null, CompanionWire.VALUES[1]];
            assertAppSummary(Face.model(dc), now);
            Test.assert("fresh".equals(Data.sourceStates[i]) && "missing".equals(Data.sourceStates[1 - i]));
        }
        view.onHide();
        DEMO["publications"] = [null, null];
        DEMO["now"] = now + 1;
        DEMO["n"] = {Complications.COMPLICATION_TYPE_HEART_RATE => 83, "sn" => 56};
        view.onShow();
        var returned = Face.model(dc);
        Test.assertMessage(returned[:raringStatus] == null && returned[:rec] == 72 && returned[:exe] == 45,
            "still-current app scores must not flash a prompt on return");
        assertAppSummary(returned, now);
        Test.assert(returned[:r][:hr] == 83 && returned[:level] == 56);
        Test.assert("missing".equals(Data.sourceStates[0]) && "missing".equals(Data.sourceStates[1]));
        DEMO["now"] = now + 2;
        DEMO["publications"] = [null, "1|1800000002|0|25|37|R:—|—|—|—|—|—|—|false"];
        var newer = Face.model(dc);
        Test.assert(newer[:raringStatus] == null && newer[:s]["t"] == now + 2 && newer[:rec] == null &&
            newer[:exe] == 0 && newer[:lo] == 25 && newer[:hi] == 37 && !newer[:prov]);
        DEMO["publications"] = [null, null];
        var bridged = Face.model(dc);
        Test.assert(bridged[:s]["t"] == now + 2 && bridged[:rec] == null && bridged[:exe] == 0 && bridged[:lo] == 25);
        view.onHide();
        DEMO["publications"] = CompanionWire.VALUES;
        DEMO["now"] = now + 3600;
        DEMO["n"] = {Complications.COMPLICATION_TYPE_HEART_RATE => 71, "sn" => 32};
        view.onShow();
        var m = Face.model(dc);
        Test.assert(m[:rec] == null && m[:exe] == null && m[:lo] == null && m[:raringStatus] == :refresh);
        Test.assert("expired".equals(Data.sourceStates[0]) && "expired".equals(Data.sourceStates[1]) && m[:r][:hr] == 71);
        // Arrive back after the publisher disappears; native readings still work.
        view.onHide();
        DEMO["publications"] = [null, null];
        view.onShow();
        m = Face.model(dc);
        Test.assert(m[:exe] == null && m[:raringStatus] == :refresh && m[:r][:hr] == 71);
        return true;
    } finally {
        view.onHide();
        DEMO = old;
    }
}

(:test)
function faceShowsExertionAndTheAimWhenTheAppCouldNotReadRecovery(logger as Test.Logger) as Boolean {
    var old = DEMO;
    var now = 1800000000;
    DEMO = {"now" => now, "midnight" => now - 3600, "publications" => CompanionWire.UNREADABLE,
        "n" => {Complications.COMPLICATION_TYPE_HEART_RATE => 71, "sn" => 32}};
    var view = new RaringFaceView();
    try {
        var dc = TestDc.layout(1);
        view.onShow();
        // The packets the app published for a day whose Recovery was unreadable, together and each alone.
        for (var i = 0; i < 3; i++) {
            DEMO["publications"] = i == 0 ? CompanionWire.UNREADABLE :
                i == 1 ? [CompanionWire.UNREADABLE[0], null] : [null, CompanionWire.UNREADABLE[1]];
            var m = Face.model(dc);
            Test.assert(m[:raringStatus] == null && m[:s]["t"] == now && m[:rec] == null);
            Test.assert(m[:exe] == 45 && m[:lo] == 40 && m[:hi] == 64 && m[:prov] && m[:r][:hr] == 71);
        }
        Test.assert("fresh".equals(Data.sourceStates[1]));
        return true;
    } finally {
        view.onHide();
        DEMO = old;
    }
}

(:test)
function stressReadJustAfterMidnightDoesNotCrash(logger as Test.Logger) as Boolean {
    var now = Time.now().value();
    // A history period under one sample is a fatal error, not an exception.
    var ages = [1, 179, 180];
    for (var i = 0; i < ages.size(); i++) {
        Data._stress = null;
        Data.watchStress(now, now - ages[i]);
    }
    Data._stress = null;
    return true;
}

class StressSamples {
    private var _rows;
    private var _i = 0;
    function initialize(rows) { _rows = rows; }
    function next() {
        if (_i >= _rows.size()) { return null; }
        var s = new StressSample(_rows[_i]);
        _i++;
        return s;
    }
}

class StressSample {
    var when;
    var data;
    function initialize(row) { when = new Time.Moment(row[0]); data = row[1]; }
}

(:test)
function stressCountsOnlySamplesFromMidnightToNow(logger as Test.Logger) as Boolean {
    // Local midnight in Toronto at the new year and on an ordinary day.
    var midnights = [1798779600, 1799211600];
    for (var i = 0; i < midnights.size(); i++) {
        var midnight = midnights[i];
        var now = midnight + 360;
        var read = Data.stressBetween(new StressSamples([[now + 1, 90], [now, 80], [midnight, 51], [midnight - 1, 90]]), midnight, now);
        Test.assert(read[0] == 6 && !read[1]);
        Test.assert(Data.stressBetween(new StressSamples([[now + 60, 90], [midnight - 60, 90], [midnight, null]]), midnight, now) == null);
        Test.assert(Data.stressBetween(new StressSamples([]), midnight, now) == null);
    }
    return true;
}

(:test)
function labelsAlonePromptSetupUntilAValidSummaryArrives(logger as Test.Logger) as Boolean {
    var old = DEMO;
    var now = 1800000000;
    DEMO = {"now" => now, "midnight" => now - 3600, "publications" => ["Raring Recovery", "Raring Exertion"],
        "n" => {Complications.COMPLICATION_TYPE_HEART_RATE => 71, "sn" => 32},
        "clock" => [15, 24, "WED", 4], "h24" => true};
    var view = new RaringFaceView();
    try {
        var dc = TestDc.layout(1);
        view.onShow();
        var m = Face.model(dc);
        Test.assertMessage(m[:raringStatus] == :setup && m[:rec] == null && m[:exe] == null && m[:lo] == null && m[:hi] == null,
            "the publisher labels alone are not a summary");
        Test.assert(m[:r][:hr] == 71 && m[:level] == 32 && "15".equals(m[:hh]) && "24".equals(m[:mm]));
        DEMO["now"] = now + 600;
        view.onHide(); view.onShow();
        Test.assert(Face.model(dc)[:raringStatus] == :setup);
        DEMO["now"] = now + 601;
        DEMO["publications"] = CompanionWire.VALUES;
        assertAppSummary(Face.model(dc), now);
        return true;
    } finally { view.onHide(); DEMO = old; }
}

function assertAppSummary(m, stamp) {
    Test.assert(m[:raringStatus] == null && m[:s]["t"] == stamp && m[:rec] == 72 &&
        m[:exe] == 45 && m[:lo] == 40 && m[:hi] == 64 && m[:prov]);
}

// The simulator doesn't expose the separate producer to this process. Intercept
// only the discovery and subscription API calls, leaving the face's logic intact.
class FixturePublisher {
    var longLabel;
    var complicationId;
    function initialize(label, id) { longLabel = label; complicationId = id; }
}

class FixturePublishers {
    var pos = 0;
    function next() {
        if (pos >= FacePublishers.entries.size()) { return null; }
        var entry = FacePublishers.entries[pos];
        pos++;
        return entry;
    }
}

module FacePublishers {
    var entries = null;
    var failOnce = null;
    var attempts = [];
    var removed = [];
    var lookups = null;
    var discoveries = 0;
    var updates = 0;
    var reads = [];

    function iterate() {
        if (entries == null) { return Complications.getComplications(); }
        discoveries++;
        return new FixturePublishers();
    }

    function read(id) {
        if (lookups == null) { return Complications.getComplication(id); }
        reads.add(id);
        var v = lookups[id.getType()];
        if (v == :throw) { throw new FixtureReadError(); }
        return v == null ? null : new FixturePublication(v);
    }

    function requestUpdate() as Void {
        if (entries == null) { WatchUi.requestUpdate(); }
        else { updates++; }
    }

    function subscribe(id) {
        if (entries == null) { return Complications.subscribeToUpdates(id); }
        attempts.add(id);
        if (failOnce != null && failOnce.equals(id)) { failOnce = null; return false; }
        return true;
    }

    function unsubscribe(id) {
        if (entries == null) { Complications.unsubscribeFromUpdates(id); }
        else { removed.add(id); }
    }
}

class FixtureReadError extends Lang.Exception {
    function initialize() { Exception.initialize(); }
    function getErrorMessage() as String or Null { return "fixture read failure"; }
}

class FixturePublication {
    var value;
    function initialize(raw) { value = raw; }
}

// These counters wrap real face Storage in the disposable simulator HOME.
module FacePreviewStorage {
    var enabled = false;
    var reads = 0;
    var writes = 0;
    var deletes = 0;
    var gapReads = 0;
    var gapWrites = 0;
    var gapDeletes = 0;
    var seenWrites = 0;
    var fail = null;

    function read(key) {
        if (Data.GAP_KEY.equals(key)) { gapReads++; }
        else if (Data.PREVIEW_KEY.equals(key)) { reads++; }
        if (fail == :read) { throw new FixtureReadError(); }
        return Storage.getValue(key);
    }

    function write(key, value) as Void {
        if (Data.GAP_KEY.equals(key)) { gapWrites++; }
        else if (Data.SEEN_KEY.equals(key)) { seenWrites++; }
        else { writes++; }
        if (fail == :write) { throw new FixtureReadError(); }
        Storage.setValue(key, value);
    }

    function erase(key) as Void {
        if (Data.GAP_KEY.equals(key)) { gapDeletes++; } else { deletes++; }
        if (fail == :erase) { throw new FixtureReadError(); }
        Storage.deleteValue(key);
    }

    function start() as Void {
        finish();
        enabled = true; reads = 0; writes = 0; deletes = 0;
        gapReads = 0; gapWrites = 0; gapDeletes = 0; seenWrites = 0;
    }

    function finish() as Void {
        Storage.deleteValue(Data.PREVIEW_KEY);
        Storage.deleteValue(Data.GAP_KEY);
        Storage.deleteValue(Data.SEEN_KEY);
        enabled = false; fail = null;
    }
}

(:test)
function aFreshFaceRestoresOnlyTheWinningPacket(logger as Test.Logger) as Boolean {
    var old = DEMO;
    var now = 1800000000;
    var view = new RaringFaceView();
    try {
        FacePreviewStorage.start();
        DEMO = {"now" => now, "midnight" => now - 3600, "publications" => CompanionWire.VALUES};
        var dc = TestDc.layout(1);
        view.onShow();
        assertAppSummary(Face.model(dc), now);
        assertAppSummary(Face.model(dc), now);
        var written = Storage.getValue(Data.PREVIEW_KEY);
        Test.assert(written.size() == 2 && written[0] == 0 && CompanionWire.VALUES[0].equals(written[1]));
        Test.assert(FacePreviewStorage.reads == 1 && FacePreviewStorage.writes == 1 && FacePreviewStorage.seenWrites == 1);

        FacePreviewStorage.enabled = false;
        DEMO = {"now" => now, "midnight" => now - 3600, "publications" => ["1|1800000000|84|green|X:45,40,64,1|—", null]};
        Test.assert(Face.model(dc)[:rec] == 84);
        Test.assert(FacePreviewStorage.reads == 1 && FacePreviewStorage.writes == 1 && FacePreviewStorage.deletes == 0);
        Test.assert(CompanionWire.VALUES[0].equals(Storage.getValue(Data.PREVIEW_KEY)[1]));
        FacePreviewStorage.enabled = true;
        view.onHide();
        // Fresh in-memory state, same on-disk storage, new face view.
        DEMO = {"now" => now + 1, "midnight" => now - 3600, "publications" => [null, null]};
        view = new RaringFaceView();
        view.onShow();
        assertAppSummary(Face.model(dc), now);
        DEMO["now"] = now + 60;
        assertAppSummary(Face.model(dc), now);
        DEMO["now"] = now + 61;
        Test.assert(Face.model(dc)[:raringStatus] == :refresh);
        Test.assert(FacePreviewStorage.reads == 2 && FacePreviewStorage.writes == 1);
        // An unchanged first live read in a fresh process doesn't rewrite storage.
        DEMO.remove("returnPreview");
        DEMO["publications"] = CompanionWire.VALUES;
        assertAppSummary(Face.model(dc), now);
        Test.assert(FacePreviewStorage.reads == 3 && FacePreviewStorage.writes == 1);

        DEMO["publications"] = [null, "1|1800000061|0|—|—|—|—|—|—|—|—|—|—"];
        var legacy = Face.model(dc);
        Test.assert(legacy[:raringStatus] == null && legacy[:rec] == null && legacy[:exe] == 0 && legacy[:lo] == null);
        Test.assert(Storage.getValue(Data.PREVIEW_KEY) == null && FacePreviewStorage.deletes == 1);
        DEMO["publications"] = [null, null];
        Test.assert(Face.model(dc)[:raringStatus] == :refresh && FacePreviewStorage.seenWrites == 1);
        return true;
    } finally { view.onHide(); FacePreviewStorage.finish(); DEMO = old; }
}

(:test)
function aFreshFaceDoesNotRestartAnExistingMissingEpisode(logger as Test.Logger) as Boolean {
    var old = DEMO;
    var now = 1800000000;
    var view = new RaringFaceView();
    try {
        var dc = TestDc.layout(1);
        for (var cached = 0; cached < 2; cached++) {
            FacePreviewStorage.start();
            DEMO = {"now" => now, "midnight" => now - 3600, "publications" => CompanionWire.VALUES};
            if (cached == 1) { assertAppSummary(Face.model(dc), now); }
            DEMO["publications"] = [null, null];
            DEMO["now"] = now + 1;
            var m = Face.model(dc);
            if (cached == 1) { assertAppSummary(m, now); }
            else { Test.assert(m[:raringStatus] == :setup); }

            view.onHide(); view = new RaringFaceView(); view.onShow();
            DEMO.remove("returnPreview");
            DEMO["now"] = now + 60;
            m = Face.model(dc);
            if (cached == 1) { assertAppSummary(m, now); }
            else { Test.assert(m[:raringStatus] == :setup); }
            DEMO["now"] = now + 61;
            var prompt = cached == 1 ? :refresh : :setup;
            Test.assertMessage(Face.model(dc)[:raringStatus] == prompt, "a cold start at +59s must not restart the minute");

            view.onHide(); view = new RaringFaceView(); view.onShow();
            DEMO.remove("returnPreview");
            DEMO["now"] = now + 62;
            m = Face.model(dc);
            Test.assertMessage(m[:raringStatus] == prompt && m[:rec] == null && m[:lo] == null,
                "saved values cannot return after timeout without a publication");
            Test.assert(FacePreviewStorage.gapReads == 3 && FacePreviewStorage.gapWrites == 1 && FacePreviewStorage.gapDeletes == 0);
            Test.assert(FacePreviewStorage.writes == cached);
            DEMO["publications"] = [null, "1|1800000062|0|—|—|—|—|—|—|—|—|—|—"];
            Test.assert(Face.model(dc)[:exe] == 0);
            DEMO["publications"] = [null, null];
            DEMO.remove("returnPreview");
            Test.assert(Face.model(dc)[:raringStatus] == :refresh);
        }
        return true;
    } finally { view.onHide(); FacePreviewStorage.finish(); DEMO = old; }
}

(:test)
function previewExpiresAtItsOriginalAgeOrLocalMidnight(logger as Test.Logger) as Boolean {
    var old = DEMO;
    var now = 1800000000;
    try {
        FacePreviewStorage.start();
        DEMO = {"now" => now + 1799, "midnight" => now - 3600, "publications" => CompanionWire.VALUES};
        var dc = TestDc.layout(1);
        assertAppSummary(Face.model(dc), now);
        DEMO["publications"] = [null, null];
        DEMO["now"] = now + 1800;
        assertAppSummary(Face.model(dc), now);
        DEMO["now"] = now + 1801;
        Test.assert(Face.model(dc)[:raringStatus] == :refresh);
        Test.assert(Storage.getValue(Data.PREVIEW_KEY) == null);

        DEMO["now"] = now;
        DEMO["publications"] = CompanionWire.VALUES;
        assertAppSummary(Face.model(dc), now);
        DEMO["publications"] = [null, null];
        assertAppSummary(Face.model(dc), now);
        DEMO["now"] = now + 1;
        DEMO["midnight"] = now + 1;
        Test.assert(Face.model(dc)[:raringStatus] == :refresh);
        Test.assert(Storage.getValue(Data.PREVIEW_KEY) == null);
        return true;
    } finally { FacePreviewStorage.finish(); DEMO = old; }
}

(:test)
function existingCacheOrExpiredPublicationRecordsSetupAcrossRestarts(logger as Test.Logger) as Boolean {
    var old = DEMO;
    var now = 1800001801;
    try {
        var dc = TestDc.layout(1);
        for (var i = 0; i < 2; i++) {
            FacePreviewStorage.start();
            DEMO = {"now" => now, "midnight" => now - 3600, "publications" => [null, null]};
            if (i == 0) { Storage.setValue(Data.PREVIEW_KEY, [0, CompanionWire.VALUES[0]]); }
            else { DEMO["publications"] = [CompanionWire.VALUES[0], "2|1800001801|72"]; }
            var m = Face.model(dc);
            Test.assert(m[:raringStatus] == :refresh && m[:rec] == null && m[:exe] == null && m[:lo] == null);
            Test.assert(Storage.getValue(Data.PREVIEW_KEY) == null && Storage.getValue(Data.SEEN_KEY) == true);
            DEMO.remove("returnPreview");
            DEMO["publications"] = [null, null];
            Test.assert(Face.model(dc)[:raringStatus] == :refresh && FacePreviewStorage.seenWrites == 1);
        }
        return true;
    } finally { FacePreviewStorage.finish(); DEMO = old; }
}

(:test)
function invalidSavedPacketsAndExplicitLiveErrorsDoNotBridge(logger as Test.Logger) as Boolean {
    var old = DEMO;
    var now = 1800000000;
    try {
        FacePreviewStorage.start();
        var dc = TestDc.layout(1);
        var bad = ["broken", [2, CompanionWire.VALUES[0]], [1, CompanionWire.VALUES[0]],
            [0, "1|1800000001|72|green|X:45,40,64,1|—"], [0, "1|1800000000|72|green|—|—"],
            [0, "1|1800000000|72|green|X:bad|—"]];
        for (var i = 0; i < bad.size(); i++) {
            Storage.setValue(Data.PREVIEW_KEY, bad[i]);
            DEMO = {"now" => now, "midnight" => now - 3600, "publications" => [null, null]};
            var m = Face.model(dc);
            Test.assertMessage(m[:raringStatus] == :setup && m[:rec] == null && m[:exe] == null &&
                Storage.getValue(Data.PREVIEW_KEY) == null && Storage.getValue(Data.SEEN_KEY) == null, "reject saved packet fixture " + i);
        }
        var errors = ["1|1799998199|72|green|X:45,40,64,1|—", "2|1800000000|72"];
        for (var i = 0; i < errors.size(); i++) {
            DEMO["publications"] = CompanionWire.VALUES;
            assertAppSummary(Face.model(dc), now);
            DEMO["publications"] = [errors[i], null];
            var status = Face.model(dc)[:raringStatus];
            Test.assert(i == 0 ? status == :refresh : "UPDATE".equals(status));
            Test.assert(Storage.getValue(Data.PREVIEW_KEY) == null);
            DEMO["publications"] = [null, null];
            Test.assert(Face.model(dc)[:raringStatus] == :refresh);
        }
        return true;
    } finally { FacePreviewStorage.finish(); DEMO = old; }
}

(:test)
function failedPreviewStorageCannotInterruptLiveReadings(logger as Test.Logger) as Boolean {
    var old = DEMO;
    var now = 1800000000;
    try {
        FacePreviewStorage.start();
        var dc = TestDc.layout(1);
        DEMO = {"now" => now, "midnight" => now - 3600, "publications" => CompanionWire.VALUES};
        FacePreviewStorage.fail = :read;
        assertAppSummary(Face.model(dc), now);
        Test.assert(FacePreviewStorage.reads == 1 && FacePreviewStorage.writes == 1);
        DEMO["publications"] = [null, null];
        assertAppSummary(Face.model(dc), now);
        Test.assert(FacePreviewStorage.reads == 1);

        FacePreviewStorage.fail = :write;
        DEMO["publications"] = ["1|1800000000|81|green|X:50,55,69,0|—", null];
        Test.assert(Face.model(dc)[:rec] == 81);
        Test.assert(Face.model(dc)[:lo] == 55 && FacePreviewStorage.writes == 2);
        Test.assert(Storage.getValue(Data.PREVIEW_KEY) == null); // not the superseded disk value
        DEMO["publications"] = [null, null];
        var m = Face.model(dc);
        Test.assert(m[:rec] == 81 && m[:exe] == 50 && m[:lo] == 55 && !m[:prov]);

        FacePreviewStorage.fail = :erase;
        DEMO["publications"] = ["2|1800000000|81", null];
        Test.assert("UPDATE".equals(Face.model(dc)[:raringStatus]));
        DEMO["publications"] = [null, null];
        Test.assert(Face.model(dc)[:raringStatus] == :refresh);
        return true;
    } finally { FacePreviewStorage.finish(); DEMO = old; }
}

class ReturnPublishers {
    var recType = Complications.COMPLICATION_TYPE_HEART_RATE;
    var exeType = Complications.COMPLICATION_TYPE_STEPS;
    var recId;
    var exeId;
    var rec;
    var exe;
    var oldIds = Data._ids;
    var oldSubs = Data._subscribed;
    var oldAt = Data._discoverAt;
    var oldRemoved = Data._removed;
    var oldErrors = Data.readErrors;

    function initialize(entries) {
        recId = new Complications.Id(recType); exeId = new Complications.Id(exeType);
        rec = new FixturePublisher("Raring Recovery", recId);
        exe = new FixturePublisher("Raring Exertion", exeId);
        FacePublishers.entries = entries ? [rec, exe] : [];
        FacePublishers.lookups = {recType => CompanionWire.VALUES[0], exeType => CompanionWire.VALUES[1]};
        FacePublishers.attempts = []; FacePublishers.removed = []; FacePublishers.reads = [];
        FacePublishers.discoveries = 0; FacePublishers.updates = 0;
        Data._ids = [null, null]; Data._subscribed = [null, null]; Data._discoverAt = 0;
        Data._removed = [false, false]; Data.readErrors = {};
    }

    function finish() as Void {
        Data._ids = oldIds; Data._subscribed = oldSubs; Data._discoverAt = oldAt;
        Data._removed = oldRemoved; Data.readErrors = oldErrors;
        FacePublishers.entries = null; FacePublishers.lookups = null;
        FacePublishers.attempts = []; FacePublishers.removed = []; FacePublishers.reads = [];
    }
}

(:test)
function stressHoldUsesTheCurrentRaringLabelWithoutReadingOrSubscribing(logger as Test.Logger) as Boolean {
    var old = Config.cfg;
    var fixture = new ReturnPublishers(true);
    var stressId = new Complications.Id(Complications.COMPLICATION_TYPE_HEART_RATE);
    try {
        Config.cfg = Config.normalize({"middle" => "stress"});
        var settings = Config.cfg;
        FacePublishers.entries.add(new FixturePublisher("Raring Stress", stressId));
        Test.assert(Holds.target(Z_STRESS)[1].equals(stressId));
        Test.assert(Holds.target(Z_REC)[1].equals(fixture.recId));
        Test.assert(Holds.target(Z_EXE)[1].equals(fixture.exeId));
        Test.assert(FacePublishers.attempts.size() == 2 && FacePublishers.reads.size() == 0);
        Test.assert(Config.cfg == settings && FaceFields.selected(false).equals("stress"));

        FacePublishers.entries = [];
        Test.assertEqual(Complications.COMPLICATION_TYPE_STRESS, Holds.target(Z_STRESS)[1].getType());
        Config.cfg = Config.normalize({"middle" => "bb"});
        Test.assertEqual(Complications.COMPLICATION_TYPE_BODY_BATTERY, Holds.target(Z_STRESS)[1].getType());
    } finally {
        Config.cfg = old;
        fixture.finish();
    }
    return true;
}

(:test)
function lookupFailuresKeepCallbacksUntilDiscoveryConfirmsRemoval(logger as Test.Logger) as Boolean {
    var old = DEMO;
    var now = 1800000000;
    var view = new RaringFaceView();
    var fixture = new ReturnPublishers(true);
    try {
        FacePreviewStorage.start();
        DEMO = {"now" => now, "midnight" => now - 3600, "n" => {fixture.recType => 71, "sn" => 45}};
        var dc = TestDc.layout(1);
        view.onShow();
        assertAppSummary(Face.model(dc), now);
        view.onHide();
        DEMO["now"] = now + 1;
        FacePublishers.lookups = {fixture.recType => :throw, fixture.exeType => null};
        FacePublishers.reads = [];
        view.onShow();
        assertAppSummary(Face.model(dc), now);
        Test.assert(FacePublishers.reads.size() == 2 && fixture.recId.equals(FacePublishers.reads[0]) &&
            fixture.exeId.equals(FacePublishers.reads[1]));
        view.changed(fixture.recId); view.changed(fixture.exeId);
        Test.assert(FacePublishers.updates == 2 && fixture.recId.equals(Data.raringId()));
        Test.assert(FacePublishers.discoveries == 1 && FacePublishers.attempts.size() == 2);
        FacePublishers.lookups[fixture.exeType] = CompanionWire.VALUES[1];
        assertAppSummary(Face.model(dc), now);
        Test.assert("missing".equals(Data.sourceStates[0]) && "fresh".equals(Data.sourceStates[1]));
        Test.assert(Storage.getValue(Data.PREVIEW_KEY)[0] == 1);

        DEMO["now"] = now + 599;
        FacePublishers.entries = [];
        FacePublishers.lookups = {};
        assertAppSummary(Face.model(dc), now);
        DEMO["now"] = now + 600;
        Test.assert(Face.model(dc)[:raringStatus] == :refresh);
        Test.assert(Data.raringId() == null && Storage.getValue(Data.PREVIEW_KEY) == null);
        view.changed(fixture.recId); view.changed(fixture.exeId);
        Test.assert(FacePublishers.updates == 2 && FacePublishers.discoveries == 2 &&
            FacePublishers.attempts.size() == 2 && FacePublishers.removed.size() == 2);
        return true;
    } finally { view.onHide(); FacePreviewStorage.finish(); fixture.finish(); DEMO = old; }
}

(:test)
function missingIdsGetOneEarlyDiscoveryPerGap(logger as Test.Logger) as Boolean {
    var old = DEMO;
    var now = 1800000000;
    var view = new RaringFaceView();
    var fixture = new ReturnPublishers(false);
    try {
        DEMO = {"now" => now, "midnight" => now - 3600, "n" => {fixture.recType => 71, "sn" => 45}};
        var dc = TestDc.layout(1);
        view.onShow();
        Test.assert(Face.model(dc)[:raringStatus] == :setup && FacePublishers.discoveries == 1);
        DEMO["now"] = now + 1;
        Test.assert(Face.model(dc)[:raringStatus] == :setup && FacePublishers.discoveries == 2);
        DEMO["now"] = now + 60;
        view.onHide(); view.onShow();
        Test.assert(Face.model(dc)[:raringStatus] == :setup && FacePublishers.discoveries == 2);
        DEMO["now"] = now + 600;
        FacePublishers.entries = [fixture.rec];
        Test.assert(Face.model(dc)[:raringStatus] == :setup && FacePublishers.discoveries == 2);
        DEMO["now"] = now + 601;
        assertAppSummary(Face.model(dc), now);
        Test.assert(FacePublishers.discoveries == 3 && FacePublishers.attempts.size() == 1);
        FacePublishers.lookups[fixture.recType] = "Raring Recovery";
        DEMO["now"] = now + 602;
        assertAppSummary(Face.model(dc), now);
        Test.assert(FacePublishers.discoveries == 3);
        FacePublishers.entries.add(fixture.exe);
        FacePublishers.lookups[fixture.exeType] = "1|1800000603|55|50|70|R:81|—|—|—|—|—|—|false";
        DEMO["now"] = now + 603;
        var m = Face.model(dc);
        Test.assert(m[:rec] == 81 && m[:exe] == 55 && m[:lo] == 50 && m[:hi] == 70 && !m[:prov]);
        Test.assert(FacePublishers.discoveries == 4 && FacePublishers.attempts.size() == 2 &&
            fixture.exeId.equals(FacePublishers.attempts[1]));
        return true;
    } finally { view.onHide(); fixture.finish(); DEMO = old; }
}

(:test)
function faceRetriesAFailedSubscriptionWithoutDuplicatingTheHealthyOne(logger as Test.Logger) as Boolean {
    var old = DEMO;
    var oldIds = Data._ids;
    var oldSubs = Data._subscribed;
    var oldAt = Data._discoverAt;
    var now = 1800000000;
    var recId = new Complications.Id(Complications.COMPLICATION_TYPE_HEART_RATE);
    var exeId = new Complications.Id(Complications.COMPLICATION_TYPE_STEPS);
    var view = new RaringFaceView();
    try {
        FacePublishers.entries = [new FixturePublisher("Raring Recovery", recId), new FixturePublisher("Raring Exertion", exeId)];
        FacePublishers.failOnce = exeId;
        FacePublishers.attempts = [];
        FacePublishers.removed = [];
        Data._ids = [null, null];
        Data._subscribed = [null, null];
        Data._discoverAt = 0;
        DEMO = {"now" => now, "midnight" => now - 3600, "publications" => CompanionWire.VALUES};
        var dc = TestDc.layout(1);
        view.onShow();
        assertAppSummary(Face.model(dc), now);
        Test.assertEqual(2, FacePublishers.attempts.size());
        Test.assert(recId.equals(FacePublishers.attempts[0]) && exeId.equals(FacePublishers.attempts[1]));

        view.onHide();
        DEMO["now"] = now + 599;
        view.onShow();
        assertAppSummary(Face.model(dc), now);
        Test.assertEqual(2, FacePublishers.attempts.size());

        DEMO["now"] = now + 600;
        assertAppSummary(Face.model(dc), now);
        Test.assertMessage(FacePublishers.attempts.size() == 3 && exeId.equals(FacePublishers.attempts[2]),
            "the readable but unsubscribed publisher retried at ten minutes");
        DEMO["now"] = now + 1200;
        assertAppSummary(Face.model(dc), now);
        Test.assertEqual(now + 600, Data._discoverAt);
        // A stuck value should trigger discovery even with both subscriptions healthy.
        DEMO["now"] = now + 1801;
        Test.assert(Face.model(dc)[:raringStatus] == :refresh);
        Test.assertEqual(now + 1801, Data._discoverAt);
        Test.assertEqual(3, FacePublishers.attempts.size());
        Test.assertEqual(0, FacePublishers.removed.size());
        return true;
    } finally {
        view.onHide();
        DEMO = old;
        Data._ids = oldIds;
        Data._subscribed = oldSubs;
        Data._discoverAt = oldAt;
        FacePublishers.entries = null;
        FacePublishers.failOnce = null;
        FacePublishers.attempts = [];
        FacePublishers.removed = [];
    }
}
