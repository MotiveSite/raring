# Raring Face

The face is optional. The Raring watch app does the tracking and computes Recovery,
Exertion and the day's aim. The face reads those values from the app; it neither scores
nor receives data from a phone. Garmin still provides the face's clock, weather, heart
rate, stress and other native readings.

## Install on the watch

1. Build the two packages for the watch's device ID, for example
   `nix develop .#watch -c scripts/heavy scripts/watch-build.sh raring-app fenix9prosolar47mm`
   and the same command with `raring-face`. The two files are in `watch/build/fenix9prosolar47mm/`.
2. Copy `RARING-APP.prg` into the watch's `GARMIN/APPS` over USB/MTP. Disconnect,
   open Raring and finish setup so the app can start its background tracking.
3. Copy `RARING-FACE.prg` into the same folder and select Raring Face in the watch-face
   picker. Hold Recovery or the Exertion bar to open the app. Switching to another
   face does not turn off the app's scheduled collector.

Dashes are not zeros. Each of the app's two score publications now carries both
scores and the aim. The face takes the newest usable publication from today, up
to 30 minutes old, and never fills in a missing reading from another time. With
an older app, it combines the two halves only when their timestamps match;
otherwise it shows only the current half. If both sources briefly go missing,
the face keeps the last complete app summary, including its aim, for the first
60 seconds of the gap, but only while that summary is still from today and at
most 30 minutes old. Neither returning to the face nor restarting it extends
that window. Without a usable summary, it shows dashes and **Open Raring to set up**
if it has never received a valid summary, or **Open Raring to refresh** if a
previously valid summary is expired or no longer available. The face remembers
that a summary existed even after the cached scores are cleared. Missing
complications do not prove the app is uninstalled. A new live value takes over
immediately; an incompatible or future-dated publication still shows `UPDATE`
when neither publication is valid. The clock and native readings still work.

The face re-reads both sources on return and refreshes on callbacks and full
minute draws. A transient lookup failure keeps the subscription and its hold
target. If an ID is absent at the start of a gap, the next full draw can try
finding it early once; ordinary discovery retries for missing or stuck expired
sources and failed subscriptions are ten minutes apart. Partial ticks do not
check app scores. On the fēnix, the top value leaves room for
available LTE, phone, alert, Do Not Disturb and alarm indicators. The date runs
down the left of the clock; change the top-right reading in **Complications** in
the face settings.
Hold Stress to open the Stress page in Raring through protected complication
slot 3, which replaces the unused Coach slot. Without Raring, the hold opens
Garmin Stress where supported. Other native readings still open their Garmin
glances if the watch provides a launch target.

AMOLED watches always use a black background, so the face does not offer a
Theme setting on them. When Garmin's always-on display is enabled and the face
is asleep, only the time is drawn. It alternates between two rows each minute;
the full face returns when the display wakes. MIP watches retain automatic,
Light and Dark themes and their partial updates.

## Verify

`nix develop .#watch -c scripts/heavy --memory-gb 3 scripts/watch-isolated.sh scripts/watch-face-tests.sh`
checks what the app attempts to send and what the face shows from those same strings,
including either packet alone. It does not test Garmin delivery.
The separate `watch/raring-face/tests/lte-pixels.py` check renders synthetic
status states and checks that the top reading stays clear of a simulated Garmin
overlay. It does not measure Garmin's real LTE indicator.

On the physical fēnix 9 Pro inReach with matching builds, return immediately
from the dashboard and watch both scores and the aim through the next minute.
Compare them again after more than 30 minutes
without reopening the app, and after saving an activity. If the face stays stale,
use collector status, the app's send outcomes and the face's per-source freshness
to distinguish collection, send and subscription failures without sharing readings.
Check that holding Recovery opens the app, holding Stress opens the Stress page,
and the largest top values fit with and without the system LTE indicator. The simulator cannot verify those hardware
checks.
