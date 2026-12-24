#!/usr/bin/env python3
"""Prepare or record an explicitly agreed Connect IQ Store handoff; never upload."""
import argparse
from datetime import datetime, timezone
from fcntl import flock, LOCK_EX
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import sys
from tempfile import TemporaryDirectory
from xml.etree import ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
NS = "http://www.garmin.com/xml/connectiq"
LISTINGS = ("raring-app", "raring-face")
VERSION = r"(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){2}"
LISTING_URL = r"https://apps\.garmin\.com/apps/[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}"


def version_key(value, label):
    if len(value) > 20 or not re.fullmatch(VERSION, value):
        raise ValueError(f"{label} must be a canonical major.minor.patch version with no leading zeroes (20 characters max)")
    return tuple(map(int, value.split(".")))


def verified_listing_url(root, listing, supplied_url):
    config = root / "listings.json"
    if not config.exists():
        raise ValueError("create a private listings.json with verified Store URLs before preparing a handoff")
    metadata = config.lstat()
    if (not stat.S_ISREG(metadata.st_mode) or metadata.st_uid != os.getuid() or metadata.st_mode & 0o077):
        raise ValueError("listings.json must be an owned, private regular file")
    urls = json.loads(config.read_text(encoding="utf-8"))
    if (not isinstance(urls, dict) or any(name not in LISTINGS or not isinstance(url, str)
            or not re.fullmatch(LISTING_URL, url) for name, url in urls.items())):
        raise ValueError("listings.json must map known listings to canonical Connect IQ Store URLs")
    if len(set(urls.values())) != len(urls):
        raise ValueError("app and face must have different Store listing URLs")
    if listing not in urls:
        raise ValueError(f"listings.json has no verified Store URL for {listing}")
    if not re.fullmatch(LISTING_URL, supplied_url):
        raise ValueError("give a canonical Connect IQ Store listing URL")
    if supplied_url != urls[listing]:
        raise ValueError(f"Store listing URL does not match the verified URL for {listing}")
    return urls[listing]


def git(*args):
    return subprocess.check_output(["git", "-C", ROOT, *args], text=True).strip()


def timestamp():
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


def write_once(path, text):
    with path.open("x", encoding="utf-8") as f:
        f.write(text)
    path.chmod(0o400)


def digest(path):
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def export(args, record, package, commit, key):
    # Compile a snapshot of the recorded commit, not the checkout's ignored
    # files or the generated source used by a simulator build.
    with TemporaryDirectory(dir=record) as tmp:
        work = Path(tmp)
        archive = work / "source.tar"
        subprocess.run(["git", "-C", ROOT, "archive", "-o", archive, commit,
                        f"watch/{args.listing}", "watch/shared"], check=True)
        subprocess.run(["tar", "-xf", archive, "-C", work], check=True)
        app = work / "watch" / args.listing
        manifest = app / "manifest.xml"
        tree = ET.parse(manifest)
        application = tree.find(f"{{{NS}}}application")
        listing_id = application.attrib["id"]
        application.set("version", args.version)
        ET.register_namespace("iq", NS)
        tree.write(manifest, encoding="utf-8")
        strings = app / "resources/strings/strings.xml"
        tree = ET.parse(strings)
        tree.find("string[@id='StoreVersion']").text = args.version
        tree.write(strings, encoding="utf-8")
        (app / "gen").mkdir(exist_ok=True)
        with (app / "gen/BuildInfo.mc").open("w") as f:
            subprocess.run(["bash", ROOT / "scripts/watch-build-info.sh", f"Store {args.version}"],
                           stdout=f, check=True)
        signed = work / package.name
        compiled = subprocess.run(["monkeyc", "-f", "monkey.jungle", "-e", "-r", "-O", "2z", "-w",
                                   "-y", key, "-o", signed], cwd=app, stdout=subprocess.PIPE,
                                  text=True, check=True).stdout
        print(compiled, end="", flush=True)
        if not re.search(r"(?m)^([1-9][0-9]*) OUT OF \1 DEVICES BUILT\s*$", compiled):
            raise ValueError("the SDK did not report compiling every target")
        embedded = subprocess.check_output(["7z", "x", "-so", signed, "manifest.xml"])
        application = ET.fromstring(embedded).find(f"{{{NS}}}application")
        if (application is None or application.get("id", "").lower() != listing_id.lower()
                or application.get("version") != args.version):
            raise ValueError("signed export does not contain the selected listing ID and version")
        products = application.findall(f"{{{NS}}}products/{{{NS}}}product")
        if not products or any(not product.get("sig") for product in products):
            raise ValueError("signed export is missing product signatures")
        sha256 = digest(signed)
        signed.chmod(0o400)
        os.link(signed, package)
        return listing_id, sha256


def prepare(args, record, package, version):
    baseline = args.last_published
    if version <= version_key(baseline, "last published version"):
        raise ValueError("give a version higher than the verified last published version")
    for earlier in record.parent.iterdir():
        if re.fullmatch(VERSION, earlier.name) and version <= version_key(earlier.name, "recorded version"):
            raise ValueError(f"version must be higher than the existing record {earlier.name}")
    listing_url = verified_listing_url(record.parent.parent, args.listing, args.listing_url)
    whats_new = args.whats_new.read_text(encoding="utf-8").strip()
    if not whats_new:
        raise ValueError("write paste-ready What's New before preparing the handoff")
    if os.environ.get("RARING_WATCH_SHELL") != "1":
        raise ValueError("prepare inside the pinned watch shell")
    key = Path(os.environ["CIQ_DEVELOPER_KEY"]).resolve(strict=True)
    if not key.is_file():
        raise ValueError("the developer key must be a file")
    commit = git("rev-parse", "HEAD")
    if git("status", "--porcelain", "--untracked-files=all"):
        raise ValueError("prepare from a clean checkout")

    # Keep the reservation even if signing or inspection fails. A retry must
    # use a new agreed number, never produce a replacement for this version.
    record.mkdir()
    write_once(record / "reserved", timestamp() + "\n")
    listing_id, sha256 = export(args, record, package, commit, key)
    write_once(record / "record.json", json.dumps({"listing_id": listing_id, "version": args.version,
               "last_published": baseline, "commit": commit, "file": package.name,
               "sha256": sha256}, indent=2) + "\n")
    write_once(record / "WHATS-NEW.txt", whats_new + "\n")
    write_once(record / "HANDOFF.txt", f"Listing: {listing_url}\nFile: {package.name}\n"
               f"App Version: {args.version}\nWhat's New: WHATS-NEW.txt\n")
    write_once(record / "prepared", timestamp() + "\n")
    print(record / "HANDOFF.txt")


def confirm(action, record, package):
    if not (record / "reserved").is_file() or record.is_symlink():
        raise ValueError("no reservation for that listing and version")
    if (record / "skipped").exists():
        raise ValueError("a skipped version cannot be reused")
    if action == "skip":
        if (record / "uploaded").exists():
            raise ValueError("an uploaded version cannot be skipped")
        marker = "skipped"
    else:
        if not (record / "prepared").exists():
            raise ValueError("prepare the handoff first")
        if action == "confirm-install" and not (record / "uploaded").exists():
            raise ValueError("record the confirmed Store upload first")
        if digest(package) != json.loads((record / "record.json").read_text())["sha256"]:
            raise ValueError("package checksum differs from the prepared handoff")
        marker = "uploaded" if action == "confirm-upload" else "installed"
    write_once(record / marker, timestamp() + "\n")
    print(f"{record.parent.name} {record.name}: {marker}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("private_root", type=Path, help="one durable private directory outside Git")
    commands = parser.add_subparsers(dest="action", required=True)
    for action in ("prepare", "skip", "confirm-upload", "confirm-install"):
        command = commands.add_parser(action)
        command.add_argument("listing", choices=LISTINGS)
        command.add_argument("version")
        if action == "prepare":
            command.add_argument("--last-published", required=True)
            command.add_argument("--listing-url", required=True)
            command.add_argument("--whats-new", type=Path, required=True)
    args = parser.parse_args()
    version = version_key(args.version, "version")
    os.umask(0o077)
    root = args.private_root.resolve(strict=True)
    if (not root.is_dir() or root.stat().st_uid != os.getuid() or root.stat().st_mode & 0o077
            or root.is_relative_to(ROOT) or subprocess.run(["git", "-C", root, "rev-parse", "--git-dir"],
                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0):
        raise ValueError("use an owned, private directory outside any Git checkout")
    listing = root / args.listing
    listing.mkdir(exist_ok=True)
    if listing.is_symlink():
        raise ValueError("the listing record must not be a symlink")
    with (listing / ".lock").open("a") as lock:
        flock(lock, LOCK_EX)
        record = listing / args.version
        package = record / f"{args.listing.upper()}-{args.version}.iq"
        if args.action == "prepare":
            prepare(args, record, package, version)
        else:
            confirm(args.action, record, package)


if __name__ == "__main__":
    try:
        main()
    except (OSError, KeyError, ValueError, subprocess.CalledProcessError, ET.ParseError) as error:
        sys.exit(f"watch-store: {error}")
