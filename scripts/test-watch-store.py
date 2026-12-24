#!/usr/bin/env python3
"""Exercise handoff guards in a synthetic repo with a stand-in compiler."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[1]
URLS = {
    "raring-app": "https://apps.garmin.com/apps/00000000-0000-0000-0000-000000000001",
    "raring-face": "https://apps.garmin.com/apps/00000000-0000-0000-0000-000000000002",
}


def test(work):
    repo = work / "repo"
    scripts = repo / "scripts"
    scripts.mkdir(parents=True)
    for name in ("watch-store.py", "watch-build-info.sh"):
        shutil.copyfile(ROOT / "scripts" / name, scripts / name)
    watch = repo / "watch"
    (watch / "shared").mkdir(parents=True)
    (watch / "shared/shared.mc").touch()
    for listing in ("raring-app", "raring-face"):
        app = watch / listing
        strings = app / "resources/strings"
        strings.mkdir(parents=True)
        (strings / "strings.xml").write_text('<strings><string id="StoreVersion">Not a Store release</string></strings>')
        (app / "manifest.xml").write_text('<iq:manifest xmlns:iq="http://www.garmin.com/xml/connectiq" version="3">'
            '<iq:application id="00000000000000000000000000000000"><iq:products>'
            '<iq:product id="sample" sig="stub"/></iq:products></iq:application></iq:manifest>')
    subprocess.run(["git", "init", "-q", repo], check=True)
    subprocess.run(["git", "-C", repo, "add", "."], check=True)
    subprocess.run(["git", "-C", repo, "-c", "user.name=Test", "-c", "user.email=test@example.invalid",
                    "commit", "-qm", "fixture"], check=True)
    commit = subprocess.check_output(["git", "-C", repo, "rev-parse", "HEAD"], text=True).strip()
    private = work / "records"
    private.mkdir(mode=0o700)
    (work / "key").touch()
    notes = work / "notes"
    notes.write_text("Synthetic change.\n")
    # The signed-output stand-in contains the signed manifest and source
    # inputs so we can check which version reached the compiler.
    tools = work / "bin"
    tools.mkdir()
    compiler = tools / "monkeyc"
    compiler.write_text('''#!/usr/bin/env bash
set -eu
[[ $* == *" -e -r -O 2z -w -y "* ]]
[[ ! -e ignored.mc ]]
[[ -z ${FAIL_EXPORT:-} ]]
{
    head -n 1 manifest.xml
    printf '\\n'
    head -n 1 resources/strings/strings.xml
    printf '\\n'
    tail -n 2 gen/BuildInfo.mc
} >"${@: -1}"
printf '%s\\n' "1 OUT OF ${TOTAL_TARGETS:-1} DEVICES BUILT"
''')
    extractor = tools / "7z"
    extractor.write_text('#!/usr/bin/env bash\n[[ $# == 4 && $4 == manifest.xml ]] || exit 1\nhead -n 1 "$3"\n')
    compiler.chmod(0o700)
    extractor.chmod(0o700)
    env = dict(os.environ, PATH=f"{tools}:{os.environ['PATH']}", RARING_WATCH_SHELL="1",
               CIQ_DEVELOPER_KEY=str(work / "key"), WATCH_DEMO='{"synthetic" => true}', WATCH_EXCLUDE="glanceView")

    def run(action, listing, version, *, root=private, extra_env=None, want=None, baseline="7.0.0", url=""):
        cmd = [sys.executable, scripts / "watch-store.py", root, action, listing, version]
        if action == "prepare":
            cmd.extend(["--last-published", baseline, "--whats-new", notes])
            if url is not None:
                cmd.extend(["--listing-url", url or URLS[listing]])
        result = subprocess.run(cmd, env=env | (extra_env or {}), cwd=repo, text=True, capture_output=True)
        if want is None:
            assert not result.returncode, result.stderr
        else:
            assert result.returncode and want in result.stderr, result.stdout + result.stderr

    listing = "raring-app"
    run("prepare", listing, "7.1.0", root=repo, want="outside any Git checkout")
    run("prepare", listing, "07.1.0", want="no leading zeroes")
    run("prepare", listing, "7.0.0", want="higher than the verified last published version")
    for baseline in ("7.1.0 ", " 7.0.0", "07.0.0", "7.0", "7.0.0\n", "v7.0.0"):
        run("prepare", listing, "7.1.0", baseline=baseline, want="last published version must be a canonical")
    run("prepare", listing, "7.9.0", baseline="7.10.0", want="higher than the verified last published version")
    run("prepare", listing, "7.1.0", url=None, want="--listing-url")
    run("prepare", listing, "7.1.0", want="create a private listings.json")
    config = private / "listings.json"
    config.write_text(json.dumps({"raring-face": URLS["raring-face"]}))
    config.chmod(0o600)
    run("prepare", listing, "7.1.0", want="no verified Store URL for raring-app")
    config.write_text(json.dumps({**URLS, listing: "https://apps.garmin.com/a/apps/not-an-id"}))
    run("prepare", listing, "7.1.0", want="listings.json must map known listings to canonical")
    config.write_text(json.dumps({**URLS, listing: URLS["raring-face"]}))
    run("prepare", listing, "7.1.0", want="different Store listing URLs")
    config.write_text(json.dumps(URLS))
    config.chmod(0o644)
    run("prepare", listing, "7.1.0", want="owned, private regular file")
    config.chmod(0o600)
    elsewhere = config.rename(work / "outside-listings.json")
    config.symlink_to(elsewhere)
    run("prepare", listing, "7.1.0", want="owned, private regular file")
    config.unlink()
    elsewhere.rename(config)
    run("prepare", listing, "7.1.0", url=URLS["raring-face"], want="does not match the verified URL for raring-app")
    for url in ("https://apps.garmin.com/a/apps/anything", "https://apps.garmin.com/apps/", URLS[listing] + " ",
                URLS[listing] + "?query=1", URLS[listing] + "/extra"):
        run("prepare", listing, "7.1.0", url=url, want="give a canonical Connect IQ Store listing URL")
    run("prepare", listing, "7.1.0", extra_env={"RARING_WATCH_SHELL": ""}, want="pinned watch shell")
    notes.write_text("\n")
    run("prepare", listing, "7.1.0", want="paste-ready")
    notes.write_text("Synthetic change.\n")
    (repo / "dirty").touch()
    run("prepare", listing, "7.1.0", want="clean checkout")
    (repo / "dirty").unlink()
    with (repo / ".git/info/exclude").open("a") as f:
        f.write("\nignored.mc\n")
    (watch / listing / "ignored.mc").touch()
    assert not list((private / listing).glob("7.*"))

    run("prepare", listing, "7.1.0")
    record = private / listing / "7.1.0"
    package = record / "RARING-APP-7.1.0.iq"
    signed = package.read_bytes()
    assert b'version="7.1.0"' in signed and b'StoreVersion">7.1.0<' in signed
    assert b'BUILD_ID = "Store 7.1.0";' in signed and commit[:7].encode() not in signed
    assert b'null;' in signed and b'synthetic' not in signed
    details = json.loads((record / "record.json").read_text())
    assert details["commit"] == commit and details["sha256"] == hashlib.sha256(signed).hexdigest()
    assert details["last_published"] == "7.0.0"
    assert not package.stat().st_mode & 0o222
    handoff = (record / "HANDOFF.txt").read_text()
    assert f"Listing: {URLS[listing]}\n" in handoff and "App Version: 7.1.0" in handoff
    assert package.name in handoff and commit[:7] not in handoff
    assert details["sha256"] not in handoff and (record / "WHATS-NEW.txt").read_text() == notes.read_text()
    assert (record / "prepared").is_file() and not (record / "uploaded").exists()
    run("prepare", listing, "7.1.0", want="existing record")
    run("prepare", listing, "7.0.5", want="existing record")
    assert package.read_bytes() == signed
    run("confirm-install", listing, "7.1.0", want="confirmed Store upload")
    package.chmod(0o600)
    package.write_bytes(b"changed")
    run("confirm-upload", listing, "7.1.0", want="checksum differs")
    package.write_bytes(signed)
    run("confirm-upload", listing, "7.1.0")
    run("confirm-install", listing, "7.1.0")
    run("skip", listing, "7.1.0", want="uploaded version cannot be skipped")
    assert (record / "uploaded").is_file() and (record / "installed").is_file()

    run("prepare", "raring-face", "7.1.0", baseline="6.4.0")
    face = private / "raring-face/7.1.0/RARING-FACE-7.1.0.iq"
    signed_face = face.read_bytes()
    assert b'version="7.1.0"' in signed_face and b'StoreVersion">7.1.0<' in signed_face
    assert b'BUILD_ID = "Store 7.1.0";' in signed_face and commit[:7].encode() not in signed_face
    assert f"Listing: {URLS['raring-face']}\n" in (face.parent / "HANDOFF.txt").read_text()
    run("skip", "raring-face", "7.1.0")
    run("confirm-upload", "raring-face", "7.1.0", want="skipped version")
    run("prepare", listing, "7.2.0", extra_env={"FAIL_EXPORT": "1"}, want="non-zero exit status")
    run("prepare", listing, "7.2.0", want="existing record")
    run("confirm-upload", listing, "7.2.0", want="prepare the handoff first")
    run("skip", listing, "7.2.0")
    run("prepare", listing, "7.10.0", extra_env={"TOTAL_TARGETS": "2"}, want="every target")
    assert not list((private / listing / "7.10.0").glob("*.iq"))
    run("prepare", listing, "7.9.0", want="higher than the existing record 7.10.0")
    print("Store handoff safeguards passed without signing or reserving a real version")


if __name__ == "__main__":
    with TemporaryDirectory(prefix="raring-test-watch-store-") as tmp:
        test(Path(tmp))
