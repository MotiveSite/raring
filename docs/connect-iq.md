# Connect IQ development

Use the pinned SDK and build commands in the [README](../README.md#build-and-install-a-test-package). Device definitions live under `~/.Garmin/ConnectIQ/Devices/`. The [Garmin device reference](https://developer.garmin.com/connect-iq/compatible-devices/) lists device APIs, displays and per-app-type memory limits.

## Sideload a test build

1. Copy the signed, device-specific `RARING-APP.prg` to `GARMIN/APPS` over USB or MTP. Install the app before the optional `RARING-FACE.prg`.
2. Disconnect the watch, open Raring and set the weekly goals. Open the app or its glance once to make sure the app has registered its background event.
3. A sideloaded app does not have a phone settings page. For a test key, run `scripts/personal-key-settings /path/to/NAME.SET` and copy the file by itself to `GARMIN/APPS/SETTINGS` after the app is installed. Use the actual name the watch assigned the app (usually `RARING-APP`); it is also the basename used in `GARMIN/APPS/DATA`. Remove the local temporary settings file afterwards. Keep signing keys and settings files outside the checkout.
4. Reopen the app to check the key and start the import. Follow the [user guide](../README.md#install-and-connect-garmin) for expected status messages.

Use the same developer key and app ID for an update. Uninstalling the app removes the goals, readings and sync state it stored on the watch; it does not remove Garmin recordings.

## Display differences

Both packages use a 260 px layout scaled to the display. Raring and Raring Face use black on AMOLED. With always-on enabled, Raring Face draws only a dim clock in low power, alternating between two non-overlapping rows each minute. It does not use partial updates on AMOLED. Garmin controls always-on and when the display turns off. On MIP, the face retains its light and dark themes and partial updates. Face bitmap fonts are generated at each supported display size; partial updates and their clip rectangles use the same scaled coordinates as full draws. See [Garmin's AMOLED guide](https://developer.garmin.com/connect-iq/connect-iq-faq/how-do-i-make-a-watch-face-for-amoled-products/).

On devices that do not expose the day-specific upcoming sleep schedule or native Sleep Score complication, those inputs are unavailable. Raring still uses the other available readings.

## Stress

Go down from Today to Stress. The current Garmin reading is separate from the time-stamped one-hour chart; hatching means no supported reading. Details shows estimated medium/high time from 07:00, the amount of time covered, and recent saved workouts alongside Exertion. The estimate only counts intervals between adjacent readings 150–210 seconds apart that agree on which side of 51 they belong to. Neither the readings nor the estimate changes Exertion, Recovery or the aim. No extra account read is needed.

Holding the face’s Stress row still opens Garmin Stress. Connect IQ permits four published complications; the staged app already uses slots 0–3 for Recovery, Exertion, Sleep and Coach. Reusing a slot would change the meaning of an existing app/face pairing, so there is no face shortcut to the Raring Stress page.

Simulator fixtures can verify the chart and coverage rules, not the cadence or retention of native Stress history, the age of Garmin’s rolling reading, touch on the watch or battery cost. Check those on physical Solar and AMOLED watches before relying on direction or duration in a Store build.

## Run tests

`just check` runs repository checks, Connect IQ tests and signed-package simulator checks. It uses synthetic data. `just check-quick` omits signed-package smoke and app screenshots. For app changes, the Solar app suite and a focused Forerunner 970 test round-trip Weight history, units and reminders through real `Application.Storage`. Screenshot fixtures use `Store.fake` and do not test the SDK serializer. For a focused simulator command, run the appropriate script inside the pinned SDK shell with `scripts/watch-isolated.sh`. Do not point simulator tests at a working watch installation.

Before signing a Store beta that changes the background reader, run `nix develop .#watch -c scripts/heavy --memory-gb 4 python3 scripts/watch-personal-check.py --mode memory` on the combined source. It checks delivery with and without the synthetic heart-rate iterator, including recovery after faults, and requires at least 1,024 B spare for each measured reply. The runner uses the private isolated simulator.

To check page input from the first frame, run the private startup walk with `nix develop .#watch -c scripts/heavy --memory-gb 4 scripts/watch-isolated.sh --private -- python3 scripts/watch-startup-check.py fenix9prosolar47mm pending`. Repeat with `fenix9pro47mm offline` to start with Up instead of Down and exercise a connection failure. The walk uses real simulator buttons, swipes and taps over synthetic stored history, at first draw and again during the opening read. Use `--first-swipe` to start with touch, or `--interrupt 'heart rate'`, `--interrupt 'activity scan'`, or `--interrupt 'activity tally'` to close during catch-up and walk the app after reopening. Its timings are simulator observations, not watch latency measurements.

Run `nix develop .#watch -c python3 scripts/watch-icons.py --check` to check the generated face icons. Historical reference comparisons in the screenshot helpers can be run if `WATCH_COLUMN_REFERENCE_DIR` or `WATCH_EDGE_REFERENCE_DIR` points to image directories; ordinary builds and checks do not use those references.

## Read a watch log

A sideloaded app logs only if a matching file already exists under `GARMIN/APPS/LOGS`. Create `NAME.TXT` using the basename the watch assigned the app. `RUN` marks a background or catch-up pass, and `NET personal` reports the last reply type, status and free memory. An HTTP 200 says Garmin replied, not that Raring could use the body. Match any `CIQ_LOG.YAML` record by app name and time. Keep raw logs private.

The simulator cannot prove physical on-watch delivery, background scheduling or the firmware's LTE overlay.

## Check first setup on a Store beta

Use a Store-installed test build on a paired physical watch; the simulator cannot check how Garmin's phone app renders the settings or when it delivers a save. Don't uninstall an existing copy just to test setup: use a separate test watch or installation with no saved Raring key and history.

1. Open Raring, keep or edit the weekly goals, and go to **Start → Garmin account → Connect**. In Raring's phone settings, check that the key's purpose and privacy text are readable. If the notice didn't open a browser, copy or type the address shown under **Create a key on Garmin**. It should lead to Garmin sign-in or the Personal API key page.
2. Save with the watch on the phone-instructions screen. After delivery, watch for **Checking key**, the last four characters once accepted, and import progress. Leave it open. It should return to the dashboard without pressing Back or **Sync now**. Saving the same key again should not start another import.
3. On a fresh test installation, repeat with Raring closed when saving, then reopen it. Close it after several days have been read and reopen; the import should resume rather than restart. Goals should remain unchanged.
4. Try an empty field and an invalid key. Neither should connect the app or replace a working key. Turn off the phone connection during a separate check or import: watch for a retry or reconnect message, not a success. Reconnect; re-save if the key check did not finish, or reopen Raring to resume an accepted key's import.
