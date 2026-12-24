# Connect IQ packages

Use the [build instructions](../README.md#build-and-install-a-test-package) for signed, device-specific `.prg` test builds. They do not reserve a Store version or produce a Store handoff. In Raring, press **Start → About** to see the Store version, or **Not a Store release** on a normal test build. Raring Face shows its own Store version in its **Version** setting and has a separate listing and version sequence.

## Prepare an agreed Store update

Do not assign a Store version or export a signed `.iq` until the update for that listing and its exact next version have been agreed. Verify the last published version and listing URL in Garmin first. Do not infer a source commit for an earlier release. Write plain, paste-ready **What's New** for verified changes users will see since that published version, not since the last test. If an earlier release's source is unknown, use only changes you can verify without it.

Keep one durable, backed-up private directory (mode `0700`, outside Git) for both listings. Use that same directory for every handoff. From the clean source commit, with the existing signing key for the selected listing, run:

```sh
nix develop .#watch -c scripts/heavy --memory-gb 13 python3 scripts/watch-store.py \
  "$private_dir" prepare "$listing" "$agreed_version" \
  --last-published "$last_published" --listing-url "$listing_url" --whats-new "$notes_file"
```

Use `raring-app` or `raring-face` for `listing` and a forward `major.minor.patch` number for the agreed version. The full app export measured 9.8 GiB peak; the heavy-pool request includes headroom. The script reserves the number before signing. It exports the manifest's targets with `monkeyc -e`, checks the embedded application ID and version, and retains one read-only, version-named `.iq`. `record.json` privately records the full clean commit and SHA-256. Do not delete a reservation, rebuild over a number, or rename a signed package to reuse it for another number. If signing fails or the handoff is dropped, record `skip` and agree on a new number if needed.

## Hand off and record

Use the **prepared** handoff's `HANDOFF.txt` and `WHATS-NEW.txt`: give the uploader the one named file, the listing link, the exact **App Version** to type in Garmin, and the paste-ready notes. Keep `record.json` internal. Check the archive against the recorded digest before uploading. When updating both listings, inspect each embedded `manifest.xml` (`7z x -so FILE.iq manifest.xml`) for matching Garmin product parts and minimum firmware. A packaged target is not proof that Garmin offers it to a given account or watch.

The uploader uploads manually (see [Garmin's publishing guide](https://developer.garmin.com/connect-iq/articles/core-topics/Publishing_to_the_Store.html)). Do not record an upload or an install based on a prepared file. Run the following separately with the same directory, listing and version, and only after the uploader confirms the corresponding event:

```sh
python3 scripts/watch-store.py "$private_dir" confirm-upload "$listing" "$agreed_version"
python3 scripts/watch-store.py "$private_dir" confirm-install "$listing" "$agreed_version"
```

For an unused reservation or handoff, use `skip` instead of `confirm-upload`. The markers preserve what actually happened. Store installation is different from a sideload; test the actual install or update and phone settings separately.
