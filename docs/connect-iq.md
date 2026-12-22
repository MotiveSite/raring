# Connect IQ development

Use the pinned SDK and build commands in the [README](../README.md#build-and-install-a-test-package). Device definitions live under `~/.Garmin/ConnectIQ/Devices/`. The [Garmin device reference](https://developer.garmin.com/connect-iq/compatible-devices/) lists device APIs, displays and per-app-type memory limits.

## Sideload a test build

1. Copy the signed, device-specific `RARING-APP.prg` to `GARMIN/APPS` over USB or MTP. Install the app before the optional `RARING-FACE.prg`.
2. Disconnect the watch, open Raring and set the weekly goals. Open the app or its glance once to make sure the app has registered its background event.
3. A sideloaded app does not have a phone settings page. For a test key, run `scripts/personal-key-settings /path/to/NAME.SET` and copy the file by itself to `GARMIN/APPS/SETTINGS` after the app is installed. Use the actual name the watch assigned the app (usually `RARING-APP`); it is also the basename used in `GARMIN/APPS/DATA`. Remove the local temporary settings file afterwards. Keep signing keys and settings files outside the checkout.
4. Reopen the app to check the key and start the import. Follow the [user guide](../README.md#install-and-connect-garmin) for expected status messages.

Use the same developer key and app ID for an update. Uninstalling the app removes the goals, readings and sync state it stored on the watch; it does not remove Garmin recordings.

## Display differences

Both packages use a 260 px layout scaled to the display. Raring and Raring Face use black on AMOLED. With always-on enabled, Raring Face draws only a dim clock in low power, alternating between two non-overlapping rows each minute. It does not use partial updates on AMOLED. Garmin controls always-on and when the display turns off. On MIP, the face retains its light and dark themes and partial updates. See [Garmin's AMOLED guide](https://developer.garmin.com/connect-iq/connect-iq-faq/how-do-i-make-a-watch-face-for-amoled-products/).

On devices that do not expose the day-specific upcoming sleep schedule or native Sleep Score complication, those inputs are unavailable. Raring still uses the other available readings.

## Run tests

`just check` runs repository checks, Connect IQ tests and signed-package simulator checks. It uses synthetic data. `just check-quick` omits signed-package smoke and app screenshots. For a focused simulator command, run the appropriate script inside the pinned SDK shell with `scripts/watch-isolated.sh`. Do not point simulator tests at a working watch installation.

Run `nix develop .#watch -c python3 scripts/watch-icons.py --check` to check the generated face icons. Historical reference comparisons in the screenshot helpers can be run if `WATCH_COLUMN_REFERENCE_DIR` or `WATCH_EDGE_REFERENCE_DIR` points to image directories; ordinary builds and checks do not use those references.

## Read a watch log

A sideloaded app logs only if a matching file already exists under `GARMIN/APPS/LOGS`. Create `NAME.TXT` using the basename the watch assigned the app. `RUN` marks a background or catch-up pass, and `NET personal` reports the last reply type, status and free memory. An HTTP 200 says Garmin replied, not that Raring could use the body. Match any `CIQ_LOG.YAML` record by app name and time. Keep raw logs private.

The simulator cannot prove physical on-watch delivery, background scheduling or the firmware's LTE overlay.
