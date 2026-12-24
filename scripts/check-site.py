#!/usr/bin/env python3
"""Checks the static website in site/ (no build step; the directory is what gets served).

    python3 -I scripts/check-site.py [site-dir]

Only home, setup and the guide load the local image viewer. Home also plays the local film.
Every page must have a strict Content-Security-Policy, no inline code or third-party
resources, local links and
#anchors that resolve and images with alt text and dimensions. Set RARING_SITE_BLOCKLIST to
also check against a local list of case-insensitive regular expressions, one
per line. Exits 1 if it finds a problem.
"""
import os
import re
import struct
import sys
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import urldefrag, urlparse

# The only pages other than our own that a link may leave for.
ALLOWED_HOSTS = {"github.com", "connect.garmin.com", "apps.garmin.com"}
# Marks the Connect IQ Store link until the listing exists; the check reports it but does not fail.
PLACEHOLDER = "STORE-LINK-PLACEHOLDER"
CSP = "default-src 'none'; img-src 'self'; style-src 'self'; font-src 'self'; base-uri 'none'; form-action 'none'"
VIEWER_CSP = CSP + "; script-src 'self'; worker-src 'none'"
HOME_CSP = VIEWER_CSP + "; media-src 'self'"


def forbidden_words():
    path = os.environ.get("RARING_SITE_BLOCKLIST")
    if not path:
        return None
    contents = Path(path).expanduser().read_text(encoding="utf-8")
    lines = (line.strip() for line in contents.splitlines())
    patterns = [line for line in lines if line and not line.startswith("#")]
    return re.compile("|".join(patterns), re.IGNORECASE) if patterns else None


class Page(HTMLParser):
    def __init__(self):
        super().__init__()
        self.ids, self.links, self.sources, self.problems = set(), [], [], []
        self.watch_images = []
        self.csp = self.canonical = None
        self.in_script = False
        self.scripts = []
        self.text = []

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        if "id" in a:
            self.ids.add(a["id"])
        if "style" in a:
            self.problems.append(f"inline style on <{tag}>")
        if any(k.startswith("on") for k in a):
            self.problems.append(f"event handler on <{tag}>")
        if tag in ("style", "iframe", "form", "object", "embed"):
            self.problems.append(f"<{tag}> is not allowed")
        if tag == "script":
            self.in_script = True
            self.scripts.append(a.get("src"))
            deferred = len(attrs) == 2 and a.get("src") and a == {"src": a["src"], "defer": None}
            if self.csp not in (HOME_CSP, VIEWER_CSP) or not deferred:
                self.problems.append("expected deferred local script after the CSP")
            else:
                self.sources.append(a["src"])
        if tag in ("video", "source"):
            if self.csp != HOME_CSP:
                self.problems.append("only home may play the film")
            if "src" in a:
                self.sources.append(a["src"])
        if tag == "meta" and (a.get("http-equiv") or "").lower() == "content-security-policy":
            self.csp = a.get("content")
        if tag == "a" and "href" in a:
            self.links.append(a["href"])
        if tag == "link" and "href" in a:
            if a.get("rel") == "canonical":
                self.canonical = a["href"]
            else:
                self.sources.append(a["href"])
        if tag == "img":
            if "src" in a:
                self.sources.append(a["src"])
                if a["src"].startswith("assets/watch/"):
                    self.watch_images.append((a["src"], a.get("width"), a.get("height")))
            if not a.get("alt", "").strip() and a.get("alt") != "":
                self.problems.append(f"image {a.get('src')} has no alt attribute")
            if not (a.get("width") and a.get("height")):
                self.problems.append(f"image {a.get('src')} has no width and height")

    def handle_endtag(self, tag):
        if tag == "script":
            self.in_script = False

    def handle_data(self, data):
        if self.in_script and data.strip():
            self.problems.append("inline script is not allowed")
        self.text.append(data)


def main() -> int:
    root = Path(sys.argv[1] if len(sys.argv) > 1 else "site").resolve()
    pages = sorted(root.glob("*.html"))
    if not pages:
        print(f"no pages in {root}", file=sys.stderr)
        return 1
    try:
        forbidden = forbidden_words()
    except (OSError, UnicodeError, re.error):
        print("Cannot load the configured RARING_SITE_BLOCKLIST", file=sys.stderr)
        return 1
    parsed = {}
    problems = []
    for page in pages:
        p = Page()
        p.feed(page.read_text(encoding="utf-8"))
        parsed[page.name] = p
    for name, p in parsed.items():
        found = [f"{name}: {m}" for m in p.problems]
        if p.canonical is not None and not p.canonical.startswith("https://raring.app/"):
            found.append(f"{name}: canonical link {p.canonical} is not on raring.app")
        policy, scripts = CSP, []
        if name == "index.html":
            policy, scripts = HOME_CSP, ["viewer.js", "motion.js"]
        elif name in {"setup.html", "guide.html"}:
            policy, scripts = VIEWER_CSP, ["viewer.js"]
        if p.csp != policy:
            found.append(f"{name}: Content-Security-Policy is missing or changed")
        if p.in_script or p.scripts != scripts:
            found.append(f"{name}: expected scripts {scripts}")
        for href in p.links + p.sources:
            if href.startswith(("mailto:", "tel:")):
                found.append(f"{name}: {href} is not allowed")
                continue
            url = urlparse(href)
            if url.scheme or url.netloc:
                if href in p.sources:
                    found.append(f"{name}: third-party resource {href}")
                elif url.scheme != "https" or url.netloc not in ALLOWED_HOSTS:
                    found.append(f"{name}: link to {href} is not on the allowed list")
                continue
            target, fragment = urldefrag(href)
            # Pages sit at the root, so a relative and a root-relative link name the same file.
            path = root / target.lstrip("/") if target not in ("", "./", "/") else root / ("index.html" if target else name)
            if not path.exists():
                found.append(f"{name}: {href} does not exist")
                continue
            if fragment and path.suffix == ".html":
                ids = parsed[path.name].ids if path.name in parsed else set()
                if fragment not in ids:
                    found.append(f"{name}: {href} has no #{fragment}")
        for src, width, height in p.watch_images:
            # The viewer sizes its fit mode from these intrinsic dimensions.
            path = root / src
            if path.is_file():
                with path.open("rb") as png:
                    header = png.read(24)
                if len(header) != 24 or header[:16] != b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR":
                    found.append(f"{name}: {src} is not a PNG with dimensions")
                else:
                    actual = struct.unpack(">II", header[16:])
                    if (width, height) != tuple(map(str, actual)):
                        found.append(f"{name}: {src} width and height should be {actual[0]}×{actual[1]}")
        text = " ".join(p.text)
        hit = forbidden and forbidden.search(text + " " + (root / name).read_text(encoding="utf-8"))
        if hit:
            found.append(f"{name}: matches an entry in RARING_SITE_BLOCKLIST")
        problems += found
    for script in root.glob("*.js"):
        if script.name not in {"viewer.js", "motion.js"}:
            problems.append(f"{script.name}: unexpected script")
        if forbidden and forbidden.search(script.read_text(encoding="utf-8")):
            problems.append(f"{script.name}: matches an entry in RARING_SITE_BLOCKLIST")
    for css in sorted(root.glob("*.css")):
        text = css.read_text(encoding="utf-8")
        if forbidden and forbidden.search(text):
            problems.append(f"{css.name}: matches an entry in RARING_SITE_BLOCKLIST")
        for m in re.finditer(r"url\(['\"]?([^)'\"]+)", text):
            ref = m.group(1)
            if re.match(r"[a-z]+:|//", ref) or not (root / ref).exists():
                problems.append(f"{css.name}: url({ref}) is external or missing")
    for asset in sorted((root / "assets").rglob("*.png")):
        if asset.stat().st_size > 150_000:
            problems.append(f"{asset.relative_to(root)} is over 150 kB")
    if problems:
        print("\n".join(sorted(set(problems))), file=sys.stderr)
        return 1
    left = [name for name in parsed if PLACEHOLDER in (root / name).read_text(encoding="utf-8")]
    print(f"site ok: {len(pages)} pages" + ("" if forbidden else "; no optional blocklist rules applied"))
    if left:
        print(f"notice: {PLACEHOLDER} is still in {', '.join(left)}; replace it with the Store link before the site goes live")
    return 0


if __name__ == "__main__":
    sys.exit(main())
