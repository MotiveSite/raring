# Raring

Raring is a Garmin watch app from [MotiveSite](https://github.com/MotiveSite). It tracks activities Garmin records, shows today's Exertion and daily aim, and keeps weekly goals and recent trends on the watch. The optional **Raring Face** shows Recovery, Exertion and the daily aim from the app, alongside the clock and readings from the watch. There is no Raring phone app or cloud service.

## Install and connect Garmin

Check your watch in the [Garmin Connect IQ Store](https://apps.garmin.com/) for availability. The device list below describes the source builds, not which Store downloads Garmin currently offers. The watch app works on its own. If you also install **Raring Face**, select it in the watch-face picker. See the [face guide](watch/raring-face/README.md) for what it shows.

1. Open Raring. On **Set your week**, choose your weekly goals or keep the defaults.
2. On the dashboard, press **Start → Garmin account → Connect**.
3. On your phone, follow the Garmin notice. If it doesn't open, use the address under **Create a key on Garmin** in **Raring → Settings**, or open [Garmin's Personal API key page](https://connect.garmin.com/app/settings/personalApiToken) directly. Create a key and keep the page open: Garmin only shows the key once.
4. In Garmin Connect or Connect IQ on the phone, open your watch's apps, then **Raring → Settings**. Paste the key into **Garmin Personal API key** and save. Garmin delivers the setting to the watch; Raring uses the key to read data from Garmin, not to change your account. MotiveSite receives neither the key nor your readings.
5. If Raring is closed, reopen it after the setting syncs to the watch. Raring checks the key and shows its last four characters once accepted. Keep Raring open while it reads the last 60 days and shows its progress. It starts on its own once Garmin can be asked and returns to the app when done. If interrupted, the import resumes on the next open. There's no need to press **Sync now** or back out of setup after a successful import.

If the check didn't finish, reconnect your phone and save the key again. If Garmin rejects a replacement key, Raring keeps the old one. Check what you pasted and try again. If Garmin asks you to wait, retry after the time shown.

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
| MIP | fēnix 9 Pro Solar and 8 Solar (47 / 51 mm); fēnix 7 and 7 Pro (7S 42 mm, 7 47 mm, 7X 51 mm, including the 47 / 51 mm Pro Solar no-Wi-Fi editions) |
| MIP | Enduro 2, 3 and 4 (51 mm); tactix 7 and tactix 8 Solar (51 mm); quatix 7 (47 mm) and 7X Solar (51 mm); Forerunner 955 / 955 Solar |
| AMOLED | Forerunner 165 / 165 Music, 170 / 170 Music, 265 / 265S, 570 (42 / 47 mm), 965 and 970 |
| AMOLED | Venu 3 / 3S, Venu 4 (41 / 45 mm) and vívoactive 6 |
| AMOLED | epix Pro (Gen 2), fēnix 8 AMOLED, fēnix 9 AMOLED and fēnix 9 Pro AMOLED (43 / 47 / 51 mm each, except epix Pro starts at 42 mm) |

Both packages need Connect IQ 5.2 or later and scalable system fonts. Raring and Raring Face use black on AMOLED; MIP supports light and dark. See the [watch list](https://raring.app/guide.html#devices) for Garmin models that share a device target and the difference between simulator and physical-watch checks. See [Connect IQ development](docs/connect-iq.md) for sideloading, simulator checks and logging.

## Website

`just site-preview` serves the static site locally; `just site-check` checks its links and assets. The watch images are simulator captures using synthetic data. Set `RARING_SITE_BLOCKLIST` to a local pattern file for an additional content check. The Pages workflow checks the site but only deploys it when GitHub Pages is configured and `RARING_PAGES_ENABLED` is `true`.

See [CONTRIBUTING.md](CONTRIBUTING.md) for contribution guidelines and [SECURITY.md](SECURITY.md) for reporting a vulnerability.

## License

[MIT](LICENSE). The [watch fonts](watch/raring-face/fonts-LICENSE.md) are licensed under the SIL Open Font License.
