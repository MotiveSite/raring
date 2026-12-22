# Raring

Raring is a Garmin Connect IQ app and optional companion face. The app tracks Garmin's native recordings, owns goals and history, and calculates Recovery, Exertion and the daily aim. The face reads the app's timestamped complications and does not calculate a second score. Missing data is unavailable, not zero. Keep the status colours: green is in range, amber is a little out and red is well out.

- Use the pinned SDK (`nix develop .#watch`). Keep developer keys, personal readings, watch logs and screenshots containing personal data out of git. Use synthetic fixtures and keep runs under `.data/`.
- Keep the canonical package names `RARING-APP.prg` and `RARING-FACE.prg`. Generated build files belong under `watch/build/` and `watch/*/gen/`. Regenerate face icon bitmaps with `scripts/watch-icons.py`.
- Run `just check` before submitting changes. Use `scripts/heavy` with measured memory and `scripts/watch-isolated.sh` for simulator jobs. Wait for observations or drive the test clock; do not add arbitrary sleeps.
- The simulator cannot verify physical complication delivery, background collection or the physical LTE overlay. See [Connect IQ development](docs/connect-iq.md) for the test routes.
- The [website workflow](.github/workflows/pages.yml) checks `site/`. It only deploys when explicitly enabled and does not build or publish watch packages.
