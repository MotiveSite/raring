# Connect IQ packages

Use the [build instructions](../README.md#build-and-install-a-test-package) for signed, device-specific `.prg` test builds. For an update, use the same developer key and app ID. Record the source commit and package SHA-256 privately. A test build is not a Store package and does not reserve a version. In Raring, press **Start → About** to see the Store version, or **Not a Store release** on a normal test build. In Raring Face's settings menu, the **Version** row shows its own Store version or the same test-build message. The app and face have separate listings and version sequences.

## Prepare an agreed Store update

A package, private beta included, lists every supported watch: the same list as the manifests. `just check` builds each of them and simulates one of each screen and button layout; `just check-full`, before leaving beta or releasing more widely, simulates every one.

Do not assign a Store version or export a signed `.iq` until the update for that listing and its exact next version have been agreed. Verify the last published version and listing URL in Garmin first. Do not infer a source commit for an earlier release. Write plain, paste-ready **What's New** for verified changes users will see since that published version, not since the last test. If an earlier release's source is unknown, use only changes you can verify without it.

Keep one durable, backed-up private directory (mode `0700`, outside Git) for both listings. Use that same directory for every handoff. Before the first handoff for a listing, add its verified Store URL to `listings.json` in that directory (mode `0600`). The file is a JSON object with `raring-app` and/or `raring-face` keys and values in the form `https://apps.garmin.com/apps/<listing-uuid>` (lowercase, no query or trailing slash). Leave unverified listings out. Copy the URL from the intended Store listing; don't derive it from the application ID in source. The URL supplied for a handoff must match the independently verified entry for that listing.

From the clean source commit, with the existing signing key for the selected listing, run:

```sh
nix develop .#watch -c scripts/heavy --memory-gb 13 python3 scripts/watch-store.py \
  "$private_dir" prepare "$listing" "$agreed_version" \
  --last-published "$last_published" --listing-url "$listing_url" --whats-new "$notes_file"
```

Both versions must be exact `major.minor.patch` numbers with no leading zeroes or whitespace. The agreed version must be higher than the last published version and every prior reservation for that listing. The full app export measured 9.8 GiB peak; the heavy-pool request includes headroom. The script reserves the number before signing. It exports the manifest's targets with `monkeyc -e`, checks the embedded application ID and version, and retains one read-only, version-named `.iq`. The signed programs use the Store version for their build diagnostics, not the source SHA. The full clean commit and SHA-256 stay in private `record.json`. Do not delete a reservation, rebuild over a number, or rename a signed package to reuse it for another number. A number is used up once it is uploaded; a prepared package that was never uploaded may be withdrawn and its number reused only when the project owner says so, keeping the withdrawn record. To do that, move the whole version folder out of the listing's folder, keep it, and prepare again. Otherwise, if signing fails or the handoff is dropped, record `skip` and agree on a new number if needed.

## Hand off and record

Use the **prepared** handoff's `HANDOFF.txt` and `WHATS-NEW.txt`: give the uploader the one named file, the listing link, the exact **App Version** to type in Garmin, and the paste-ready notes. Keep `record.json` internal. Check the archive against the recorded digest before uploading. Verify the embedded application ID, Store version, device targets and firmware requirements. When updating both listings, inspect each embedded `manifest.xml` (`7z x -so FILE.iq manifest.xml`) for matching Garmin product parts and minimum firmware. A packaged target is not proof that Garmin offers it to a given account or watch.

The uploader uploads manually (see [Garmin's publishing guide](https://developer.garmin.com/connect-iq/articles/core-topics/Publishing_to_the_Store.html)). The project owner handles any beta uploads and installs through the Store, not by sideload. The command above exports the selected checked-in application ID; do not use a public ID for a separate beta listing. Do not record an upload or an install based on a prepared file. Run the following separately with the same directory, listing and version, and only after the uploader confirms the corresponding event:

```sh
python3 scripts/watch-store.py "$private_dir" confirm-upload "$listing" "$agreed_version"
python3 scripts/watch-store.py "$private_dir" confirm-install "$listing" "$agreed_version"
```

For an unused reservation or handoff, use `skip` instead of `confirm-upload`. The markers preserve what actually happened. Track **prepared**, **uploaded** and **installed** separately and only on evidence of each event. Verify phone settings and the actual Store install or update on a paired watch. There is no automated Store publication; code on main, a signed export, a preview and a Store release are different states.
