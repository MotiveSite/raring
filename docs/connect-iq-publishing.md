# Connect IQ packages

Use the [build instructions](../README.md#build-and-install-a-test-package) for signed, device-specific `.prg` test packages. For an update, use the same developer key and app ID. Record the source commit and package SHA-256 privately. A test build is not a Store package and does not reserve a version.

## Prepare an agreed Store handoff

The Connect IQ Store accepts signed `.iq` packages; see [Garmin's publishing guide](https://developer.garmin.com/connect-iq/articles/core-topics/Publishing_to_the_Store.html). **Raring** and **Raring Face** have separate listings and Store version histories. Confirm the intended listing and current published version before agreeing to post an exact next version. Do not assign a number or prepare a Store handoff before that agreement.

A numbered handoff binds one exact, clean source commit to one immutable signed package. Verify the embedded application ID, Store version, device targets and firmware requirements. The watch should show the embedded Store version, not a source SHA; a test build should not masquerade as a Store build. Keep the full source identity and package digest in the private handoff record. Never rebuild or reuse a handed-off number, with one exception. A number is used up once it is uploaded; a prepared package that was never uploaded may be withdrawn and its number reused only when the project owner says so, keeping the withdrawn record. If an older package has no verified source mapping, do not reconstruct one.

Give the uploader the version-named file, the direct link to the intended listing, the exact version to enter and paste-ready **What's New** for verified user-visible changes since that listing's published version. The project owner handles any beta uploads and installs through the Store, not by sideload. Track **prepared**, **uploaded** and **installed** separately and only on evidence of each event. Verify phone settings and the actual Store install or update on a paired watch. There is no automated Store publication; code on main, a signed export, a preview and a Store release are different states.
