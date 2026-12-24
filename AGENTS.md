# Raring

Follow the [goals and watch stories](README.md) and the [Connect IQ behavior and checks](docs/connect-iq.md). Garmin records; the app owns goals, history, Recovery, Exertion and the daily aim. The optional face displays fresh app summaries and independent native readings. Missing is unavailable, not zero. Keep the status colours: green is in range, amber is a little out and red is well out.

- Record an owner decision in the relevant docs on main the same day, replacing what it overrules. Land approved designs and plans in their appropriate repository before implementation; public docs state the behavior and checks, not private plans or evidence. Link task briefs and pull requests to the repo goal or story they serve. Keep desired behavior, merged code and Store releases distinct.
- Contribute via reviewable pull requests. Use a GitHub noreply commit address and keep personal identities, account data, installation evidence and private material out of public files, commits and PR text. Follow the [package handoff rules](docs/connect-iq-publishing.md) for Store work.
- Use the pinned SDK (`nix develop .#watch`). Keep developer keys, personal readings, watch logs and screenshots containing personal data out of git. Use synthetic fixtures and keep runs under `.data/`.
- Keep the canonical package names `RARING-APP.prg` and `RARING-FACE.prg`. Generated build files belong under `watch/build/` and `watch/*/gen/`. Regenerate face icon bitmaps with `scripts/watch-icons.py`.
- Run `just check` before submitting changes. Use `scripts/heavy` with measured memory and `scripts/watch-isolated.sh` for simulator jobs. Wait for observations or drive the test clock; do not add arbitrary sleeps.
- The simulator cannot verify physical complication delivery, background collection or the physical LTE overlay. See [Connect IQ development](docs/connect-iq.md) for the test routes.
- The [website workflow](.github/workflows/pages.yml) checks `site/`. It only deploys when explicitly enabled and does not build or publish watch packages.
