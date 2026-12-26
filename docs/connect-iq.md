# Connect IQ development

Use the pinned SDK and build commands in the [README](../README.md#build-and-install-a-test-package). Device definitions live under `~/.Garmin/ConnectIQ/Devices/`. The [Garmin device reference](https://developer.garmin.com/connect-iq/compatible-devices/) lists device APIs, displays and per-app-type memory limits.

## Watch behavior to preserve

- The app owns Recovery, Exertion, daily aim, goals and history. Count Garmin-recorded workouts and separately measured everyday effort; intensity minutes are not zone minutes. Retain local background and saved-activity collection, and catch up on open without blocking navigation. Label estimates and never invent contributions, zones or scores.
- The face uses independent Garmin-native readings and the app's timestamped summaries. Reject stale, future or incompatible app data; never mix days or calculate another score. Keep protected complication IDs 0–2 unchanged. Reuse the reserved slot 3 for Raring Stress instead of the unused Coach slot. Holding Stress opens Raring Stress; without Raring, fall back to Garmin Stress where supported. Preserve the other native hold targets. See the [face guide](../watch/raring-face/README.md) for the current transport and freshness rules.
- On main the app and face manifests each list the same 40 watches, including fēnix 9 Pro Solar 47 mm and Forerunner 970, with minimum Connect IQ 5.2.0. A listed target is not proof that the Store offers it for that watch or that it has been tested on it; check the Store separately. When changing layouts, exercise small and large round screens, wide fonts, black-only AMOLED and both MIP themes. Check hold targets, system status clearance, partial updates where supported and low-power behavior on the appropriate display.

## Garmin account and morning reads

The official Personal API is the only account route: no legacy login, migration or fallback. Explain what the key is for, who receives it, and where to [get a key from Garmin](https://connect.garmin.com/app/settings/personalApiToken), including where the Garmin notice cannot open a browser. Use one standard Connect IQ setting for the wearer's own key, subject to Garmin's Personal API terms. Validate a replacement before keeping it; don't expose or log it. Retain only data needed for watch features. The face gets no account credentials and makes no account requests.

The target is automatic setup completion and a resumable first import of all available nights in the 60-night window. Test a save with the app open on setup and with it closed, the same key saved again, invalid and interrupted saves, import progress and resumption, and navigation during catch-up. A sideload does not verify delivery through phone settings.

Recovery needs usable overnight HRV and measured sleep for the correct night, sleep need and a comparable baseline. Raring's overnight resting HR estimate uses qualifying data inside Garmin's sleep window, not Garmin's daily resting HR or the wearer's profile setting. Read independent valid inputs without guessing a score. Until the night's Recovery inputs are in, the background collector asks about every ten minutes (every other timed pass) from 04:00 to noon and hourly otherwise, without steps, a sleep schedule or a learned wake time; the open app asks on opening and every five minutes. Respect request admission and Garmin backoff, keep incomplete nights pending, and never let an unanswered request delay the next. One access token is kept on the watch for up to 20 hours and erased when Garmin refuses it or the key changes; never log it. Show "Checking…" only while a request is out, then the result and its time, and keep the times and result codes of the last three mornings for "This morning", never readings. Check that delayed or empty replies, updates to main sleep, naps, and midnight do not turn yesterday's result into today's. A successful reply is not proof that it contains usable data.

Keep diagnostics, test coverage and background morning reads intact. Require at least **1,024 B** free at every representative simulator reply, including structured sleep replies with dated bedtime guidance, empty history and interrupted cases. Run the fault/resume case with the overnight heart-rate feed on Solar and fr970, with no saved reminder choice (on at 60 minutes) and with Off, 30, 60 and 90 saved. Keep service code resident: with the reminder paged by `(:extendedCode)`, the first timed pass after the app closed died with `File Read Error` in most simulator runs, which no test build or size check showed. `just check` therefore runs `scripts/watch-closed-pass.py` on both watches: the release build is opened, closed and required to survive its next timed pass, ten times, with no retry of a crash or of a missing pass. A module the service loads carries an entry for each of its functions, so put functions only screens use in another module, and do not build constant dictionaries from strings the code also uses, which keeps a second copy of each. The measured spare does not show heap layout: a sleep reply can fail with `-403` while it reads above the floor. So the gate also replays the late sync and the fed resume, unprobed, with 0 to 1,024 B of extra resident memory in 128 B steps, and every step must deliver. It sweeps no saved choice and saved Off; when service, reminder or request code changes, run `--mode memory-leads`, which also sweeps 30, 60 and 90. A case whose simulator did not start or lost its store runs once more and says so; any other failure stands. Measure the exact candidate on physical watches before pursuing more memory headroom; simulator margins are not hardware evidence.

## Verify the next watch stories

| Story | Acceptance checks |
| --- | --- |
| Page movement | Up/Down or a vertical swipe changes kinds and lands on page 1. On Sleep and Stress, swipe left or tap the named next page; the header stays and bottom dots track the sibling. Swipe right from the left edge or press Back to go back one sibling; on page 1 use normal Back. Start opens the page picker; verify choosing and cancelling with only buttons. Single-page kinds, including Week and This evening, have no bottom dots. |
| Stress | Navigate there directly after Today by touch and buttons. On a cold direct open, show the complete last hour on Now as soon as it is ready; prepare Details and Movement together behind it. Changing siblings must not show partial results. Show current stress and qualified direction. Show today's time in stress with measured coverage and movement; no measurement is not calm time. Check gaps, activity and midnight without changing scores. Check that the face hold opens Now and Back returns normally, including during catch-up or with stale scores. Verify the fallback without Raring and reuse of the unused Coach slot without changing a setting. |
| Weight | Keep Garmin weight and optional body fat distinct. Verify the solid blue trend against open amber marks for individual readings, gaps and partial history. The series colours do not grade the reading. Verify Off and 4/7/14-day reminder intervals; essential sync always takes priority. |
| Sleep | Tonight shows the latest feasible bed-by time from the dated next-night window, the wake source and a bed-to-wake line, plus estimated debt and supported change. Sleep page 2 plots seven nights of observed starts and compares only supported nights. Test both clock formats on both pages, missing nights, zero debt, too little data and no schedule. Don't equate an opportunity with actual sleep or add debt to Garmin's adjusted need. Keep the three weekly activity goals; no Sleep Score or timing goal. |
| Wind down | Keep the This evening page, Wind down and the bedtime cue, on unless the wearer turns it off. Code on main is not a Store release, and the simulator does not prove the cue arrives on a watch. With no saved choice it is on, 60 minutes before the suggested bedtime; offer Off, 30, 60 and 90 minutes, and keep a choice saved by an earlier build, including Off. On a watch that does not give apps the dated sleep schedule, say the reminder is not on this watch. Test at most one cue a night, only for a useful, feasible change with time to act, with the chosen lead and a reason, and none when inputs are stale or invalid or it is too late. No snooze or countdown. In Wind down, make the bedtime and wake easy to read, not a countdown or grade. Exercise invalidation, clock changes, reboot and delayed opening without a second or stale cue. Leave Garmin's own reports alone. Essential collection and Garmin reads run first. A missed slot, an overlapping fixed Garmin cue, Do Not Disturb when exposed and I’m sick suppress delivery. |

These are acceptance targets, not evidence of delivery. Confirm any unsettled Stress sample or coverage cutoffs, sleep comparison minimums, wake targets or reminder timing with the maintainer before choosing them; trial or simulator settings aren't final thresholds. Use synthetic fixtures and observation-driven tests; verify live timing, actual complication delivery, display overlays, phone settings and notification behavior separately on physical watches. Keep real evidence private.

## Sideload a test build

1. Copy the signed, device-specific `RARING-APP.prg` to `GARMIN/APPS` over USB or MTP. Install the app before the optional `RARING-FACE.prg`.
2. Disconnect the watch, open Raring and set the weekly goals. Open the app or its glance once to make sure the app has registered its background event.
3. A sideloaded app does not have a phone settings page. For a test key, run `scripts/personal-key-settings /path/to/NAME.SET` and copy the file by itself to `GARMIN/APPS/SETTINGS` after the app is installed. Use the actual name the watch assigned the app (usually `RARING-APP`); it is also the basename used in `GARMIN/APPS/DATA`. Remove the local temporary settings file afterwards. Keep signing keys and settings files outside the checkout.
4. Reopen the app to check the key and start the import. Follow the [user guide](../README.md#install-and-connect-garmin) for expected status messages.

Use the same developer key and app ID for an update. Uninstalling the app removes the goals, readings and sync state it stored on the watch; it does not remove Garmin recordings.

## Run tests

`just check` runs repository checks, Connect IQ tests and signed-package simulator checks. It uses synthetic data. `just check-quick` omits signed-package smoke and app screenshots. For a focused simulator command, run the appropriate script inside the pinned SDK shell with `scripts/watch-isolated.sh`. Do not point simulator tests at a working watch installation.

Use the Personal replay for the background memory gate. Run this once with `--device fenix9prosolar47mm` and once with `--device fr970`:

```bash
nix develop .#watch -c scripts/heavy --memory-gb 5 \
  python3 scripts/watch-personal-check.py --device fenix9prosolar47mm --mode memory
```

After a change to service, reminder or request code, use `--mode memory-leads` in place of `--mode memory`. It runs the same cases and the layout sweeps at the other saved leads.

Run `nix develop .#watch -c python3 scripts/watch-icons.py --check` to check the generated face icons. Historical reference comparisons in the screenshot helpers can be run if `WATCH_COLUMN_REFERENCE_DIR` or `WATCH_EDGE_REFERENCE_DIR` points to image directories; ordinary builds and checks do not use those references.

## Read a watch log

A sideloaded app logs only if a matching file already exists under `GARMIN/APPS/LOGS`. Create `NAME.TXT` using the basename the watch assigned the app. `RUN` marks a background or catch-up pass, and `NET personal` reports the last reply type, status and free memory. An HTTP 200 says Garmin replied, not that Raring could use the body. Match any `CIQ_LOG.YAML` record by app name and time. Keep raw logs private.

Use the app's send outcome and the face's per-source freshness to separate collector failures from delivery failures. Verify on physical watches with matching builds; the simulator cannot prove physical on-watch delivery, background scheduling or the firmware's LTE overlay.
