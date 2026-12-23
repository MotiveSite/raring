# Connect IQ packages

Use the [build instructions](../README.md#build-and-install-a-test-package) for signed, device-specific test packages. For an update, use the same developer key and app ID. Record the source commit and SHA-256 with each package.

The Connect IQ Store accepts signed `.iq` packages. See [Garmin's publishing guide](https://developer.garmin.com/connect-iq/articles/core-topics/Publishing_to_the_Store.html). A Store installation is different from a sideload and needs separate testing, including phone settings, install and update. There is no automated Store publishing job in this repository.

An export with `monkeyc -e` uses the project manifest's targets; `scripts/watch-build.sh` instead produces a single-device `.prg`. Before submitting an app and face update, inspect each signed `.iq`'s embedded manifest. Check that the two exports contain the same Garmin product parts and minimum firmware, and that each matches the intended listing ID and its existing signing key. A device in source or in an export is not proof that Garmin offers the download to a given account or watch.
