# Connect IQ packages

Use the [build instructions](../README.md#build-and-install-a-test-package) for signed, device-specific test packages. For an update, use the same developer key and app ID. Record the source commit and SHA-256 with each package.

The Connect IQ Store accepts signed `.iq` packages. See [Garmin's publishing guide](https://developer.garmin.com/connect-iq/articles/core-topics/Publishing_to_the_Store.html). A Store installation is different from a sideload and needs separate testing, including phone settings, install and update. There is no automated Store publishing job in this repository.
