# Raring

Raring is a standalone Garmin Connect IQ watch app from [MotiveSite](https://github.com/MotiveSite) for people who want to train and recover consistently. It helps you decide what is achievable today, what is left this week, and whether your habits are moving your fitness in the direction you want. Garmin records workouts; Raring puts those recordings and everyday movement in context. The optional **Raring Face** shows the app's Recovery, Exertion and daily aim alongside the clock and native Garmin readings. There is no Raring phone app, cloud service, workout recorder or coaching program.

## Install and connect Garmin

**Raring** is the watch app; **Raring Face** is optional. Check availability for your exact watch in the [Garmin Connect IQ Store](https://apps.garmin.com/). If you also install the Raring face, select it in the watch-face picker. See the [face guide](watch/raring-face/README.md) for what it shows. A source build does not establish Store availability.

1. Open Raring. On **Set your week**, choose your weekly goals or keep the defaults.
2. On the dashboard, press **Start → Garmin account → Connect**.
3. On your phone, follow the Garmin notice or open [Garmin's Personal API key page](https://connect.garmin.com/app/settings/personalApiToken). Create your own key and keep the page open: Garmin only shows it once.
4. In Garmin Connect or Connect IQ on the phone, open your watch's apps, then **Raring → Settings**. Paste only your key into **Garmin Personal API key** and save. Raring uses Garmin's official Personal API to read the data it needs from your Garmin account. MotiveSite receives neither your key nor your readings.
5. Open Raring on the watch. After a first save, **Key saved** appears with the import of your available history: the last 60 nights, then up to 100 days of weight and optional body fat. Keep Raring open while it reads. Recovery appears once the nights are read; the weight history follows. The import can take up to a minute to start and resumes where it stopped when you reopen. Until it finishes, Today keeps its scores and shows a short progress arc and **Keep app open**; tap it, or choose **History import** from the Start menu, to see how far it is or why it paused. After an update that adds older weight, the import starts by itself.

If Garmin rejects a replacement key, Raring keeps the old one. Check what you pasted and try again. If Garmin asks you to wait, retry after the time shown.

## Use Raring

- **Today:** Use Recovery to understand how you came into the day and Effort against your daily aim to decide what more is reasonable. See which workouts and everyday movement added it up, and how the last two weeks fit their aims.
- **This week:** Choose attainable Strength, Zone 2 and Zone 4–5 goals. See what counts and what is left, then review the week, when you choose, before keeping or adjusting your goals. A missed or unmeasured day is not a reason to chase a target.
- **Over time:** Use longer trends such as resting heart rate, HRV, VO₂ max, weight and Garmin's Fitness Age when available to notice change, not to judge a single day. Fitness Age is the latest figure Garmin has dated, shown with that date; its 30-day change is hidden once the figure is more than a week old.

Raring opens on Today. Up and Down move between five topics: Raring, Stress, Recovery, Week and Bigger picture. Swipe left for a topic's next page and tap a number or anything marked › to open what is behind it. Start opens the menu on Today, and elsewhere the page's own action or a list of its pages. Back returns to where you came from, then to Today, and leaves from there. The app is black day and night; only Raring Face has a light theme. Raring uses Garmin's sleep window and overnight HRV, and estimates resting heart rate from the lowest qualifying 30-minute stretch inside that window. Missing readings are unavailable, not zero.

## What comes next

These are target behaviors, not an implementation order or a claim about current Store downloads. Confirm the scope with the project maintainer before starting feature work. External contributors can use the [contribution guide](CONTRIBUTING.md) to submit a pull request; maintainer-authorized changes can land directly on `main` under the [working rules](AGENTS.md).

- **At setup and on waking:** Once a key is accepted, leave setup and start importing automatically; finish the available history and resume after an interruption. Keep navigation responsive. Have Recovery and Exertion ready without needing to walk or open the app as soon as their inputs permit. Say what is pending and catch up on open. The face still tells the time and shows native readings without the app; only show fresh app summaries, and guide the wearer to connect or refresh when needed.
- **During the day:** Put Stress immediately after Today. Show now and the last hour as soon as the page opens, direction only when the readings support it, and today's duration with coverage and movement for context, with the time in each range one page on. Stress does not change either score. Holding Stress on Raring Face opens the Stress page in Raring, or the Garmin Stress view if Raring is not installed and the watch provides a launch target.
- **Tonight and this week:** Help the wearer choose a feasible bedtime from the day's plan, not reread Garmin's morning report. Make estimated sleep debt and changes visible when supported, along with bedtime rhythm across comparable nights, without adding a weekly goal. Have the bedtime reminder on by default, 60 minutes before the suggested bedtime, with Off, 30, 60 and 90 minutes to choose from and any earlier saved choice kept, including Off. Send at most one a night, only when it helps and there is time to act, with a reason. Keep Wind down quiet, and withhold reminders and advice when inputs are stale or invalid or it is too late.
- **Over time:** Sync Garmin weight and optional body fat automatically whenever Raring is open, with no step to fetch older entries; closed, Raring reads only today's weight, after the night is in, and older days wait until you open it. Show them using a solid blue trend and open amber marks for the individual readings. Those colours identify the series, not your status. Every weight and body fat figure says whether it is a scale reading or the trend, says when the trend rests on limited data, and dates a reading more than three days old. Offer optional reminders after 4, 7 or 14 days and never put them ahead of essential Garmin sync.
- **Across watches:** Keep the app and face black on AMOLED, support Solar and other MIP layouts, and keep controls legible across screen sizes. These stories do not call for a face redesign.

See [Connect IQ development](docs/connect-iq.md) for the watch contracts and how to verify them. Use the [package guide](docs/connect-iq-publishing.md) for the separate Store handoff requirements.

## Build and install a test package

On x86-64 Linux, `nix develop` (also `nix develop .#watch`) provides the pinned Connect IQ SDK. Install your target device with Garmin's SDK Manager. Use your own Connect IQ developer key for local builds, either at `~/.config/raring/ciq-developer-key.der` or at the path set in `CIQ_DEVELOPER_KEY`. Never commit it.

The app and face build for the same 40 watches, memory-in-pixel and AMOLED; see [Connect IQ development](docs/connect-iq.md#watch-behavior-to-preserve). For the fēnix 9 Pro Solar 47 mm, for example:

```sh
just build fenix9prosolar47mm
just check
```

This builds `RARING-APP.prg` and `RARING-FACE.prg` in `watch/build/fenix9prosolar47mm/`. They are device-specific packages, not Store releases. See [Connect IQ development](docs/connect-iq.md) for sideloading, simulator checks and logging.

## Website

[raring.app](https://raring.app/) is the GitHub Pages site. Lead with the Store, keep setup compact and illustrated, and show why today, this week and longer-term progress matter. Under **See progress**, use the strongest relevant watch screens; use populated Stress once it is available. Screenshots should stay sharp and unclipped when scaled and reflect the actual watch UI. A preview is not approval to publish.

`just site-preview` serves the site locally; `just site-check` checks links and assets. Watch images use synthetic simulator data. Set `RARING_SITE_BLOCKLIST` to a local pattern file for an additional content check. The Pages workflow only deploys when GitHub Pages is configured and `RARING_PAGES_ENABLED` is `true`.

See [CONTRIBUTING.md](CONTRIBUTING.md) for contribution guidelines and [SECURITY.md](SECURITY.md) for reporting a vulnerability.

## License

[MIT](LICENSE). The [watch fonts](watch/raring-face/fonts-LICENSE.md) are licensed under the SIL Open Font License.
