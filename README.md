# Raring

Raring is a Garmin watch app from [MotiveSite](https://github.com/MotiveSite). It tracks activities Garmin records, shows today's Exertion and daily aim, and keeps weekly goals and recent trends on the watch. The optional **Raring Face** shows Recovery, Exertion and the daily aim from the app, alongside the clock and readings from the watch. There is no Raring phone app or cloud service.

## Install and connect Garmin

Look for **Raring** in the [Garmin Connect IQ Store](https://apps.garmin.com/). The watch app works on its own. If you also install **Raring Face**, select it in the watch-face picker. See the [face guide](watch/raring-face/README.md) for what it shows.

1. Open Raring. On **Set your week**, choose your weekly goals or keep the defaults.
2. On the dashboard, press **Start → Garmin account → Connect**.
3. On your phone, follow the Garmin notice or open [Garmin's Personal API key page](https://connect.garmin.com/app/settings/personalApiToken). Create a key and keep the page open: Garmin only shows the key once.
4. In Garmin Connect or Connect IQ on the phone, open your watch's apps, then **Raring → Settings**. Paste the key into **Garmin Personal API key** and save.
5. Open Raring on the watch. **Key saved** includes the last four characters, so you can check that the watch has the right key. Keep the app open while it reads your last 60 nights. The import can take up to a minute to start and resumes if interrupted.

If Garmin rejects a replacement key, Raring keeps the old one. Check what you pasted and try again. If Garmin asks you to wait, retry after the time shown.

## Use Raring

Up and Down cycle through Dashboard, Today, Week, Trends and Bigger picture. On the dashboard, tap Exertion for Today, Recovery for Last night, or the goals for Week. Back returns to the dashboard and exits from there.

Garmin records your workouts. Raring uses Garmin's sleep window and overnight HRV, and estimates resting heart rate from the lowest 30 minutes of heart rate inside that window. If a reading is missing, Raring shows it as unavailable, not zero.

## Build and install a test package

On x86-64 Linux, `nix develop` (also `nix develop .#watch`) provides the pinned Connect IQ SDK. Install your target device with Garmin's SDK Manager. Use your own Connect IQ developer key for local builds, either at `~/.config/raring/ciq-developer-key.der` or at the path set in `CIQ_DEVELOPER_KEY`. Never commit it.

For the fēnix 9 Pro Solar 47 mm:

```sh
just build fenix9prosolar47mm
just check
```

This builds `RARING-APP.prg` and `RARING-FACE.prg` in `watch/build/fenix9prosolar47mm/`. They are device-specific packages, not Store releases. Pass the device ID to `just build` for other watches; both packages support the same devices.

| Display | Garmin watches |
| --- | --- |
| MIP | fēnix 9 Pro Solar 47 mm (`fenix9prosolar47mm`) |
| AMOLED | Forerunner 165 / 165 Music, 170 / 170 Music, 265 / 265S, 570 (42 / 47 mm), 965 and 970 |
| AMOLED | Venu 3 / 3S, Venu 4 (41 / 45 mm) and vívoactive 6 |
| AMOLED | epix Pro (Gen 2), fēnix 8 AMOLED (43 / 47 mm), fēnix 9 AMOLED (43 / 47 mm) and fēnix 9 Pro AMOLED (43 / 47 / 51 mm) |

AMOLED builds need Connect IQ 5.2 or later and scalable system fonts, which the vívoactive 5 does not expose. Raring and Raring Face use black on AMOLED; the light theme is for MIP. AMOLED support has been checked in the simulator, not on physical watches. See [Connect IQ development](docs/connect-iq.md) for sideloading, simulator checks and logging.

## Website

`just site-preview` serves the static site locally; `just site-check` checks its links and assets. The watch images are simulator captures using synthetic data. Set `RARING_SITE_BLOCKLIST` to a local pattern file for an additional content check. The Pages workflow checks the site but only deploys it when GitHub Pages is configured and `RARING_PAGES_ENABLED` is `true`.

See [CONTRIBUTING.md](CONTRIBUTING.md) for contribution guidelines and [SECURITY.md](SECURITY.md) for reporting a vulnerability.

## License

[MIT](LICENSE). The [watch fonts](watch/raring-face/fonts-LICENSE.md) are licensed under the SIL Open Font License.
