#!/usr/bin/env bash
# The watch build's output name, and every script that reads it: a rename that
# misses one consumer leaves a script opening a file nothing writes, which the
# simulator reports as a missing .prg long after the change. Runs without the
# SDK, a signing key or a device: a stand-in monkeyc records the arguments and
# writes the file it was handed, so the producer's own naming, build id, demo
# flag and signing arguments are all checked. scripts/checks runs it (step
# watch-names); it runs standalone too.
set -uo pipefail
cd "$(git rev-parse --show-toplevel)"
root=$PWD
fails=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fails=$((fails + 1)); }

# The app and its optional face must target the same watches and API floor.
python3 - <<'PY' || exit 1
from xml.etree import ElementTree


def targets(package):
    app = ElementTree.parse(f'watch/raring-{package}/manifest.xml').getroot().find('{*}application')
    ids = [product.attrib['id'] for product in app.findall('{*}products/{*}product')]
    assert ids and len(ids) == len(set(ids)), f'Empty or duplicate targets in Raring {package}'
    return set(ids), app.attrib['minApiLevel']


assert targets('app') == targets('face'), 'Raring app and face target different devices or API levels'
PY

work=$(scripts/scratch-dir.sh raring-test-watch-names)
trap 'rm -rf "$work"' EXIT
tree=$work/tree
# A scratch repository holding only what a build reads: the app trees, the
# shared sources and the .gitignore that keeps gen/ out of the dirty check.
# Every app under watch/ is built, so a new one is named-checked too.
apps=()
for jungle in watch/*/monkey.jungle; do
  apps+=("$(basename "$(dirname "$jungle")")")
done
for app in "${apps[@]}"; do
  mkdir -p "$tree/watch/$app/source" "$tree/watch/$app/gen"
done
mkdir -p "$tree/watch/shared"
printf 'module Shared\n' >"$tree/watch/shared/Shared.mc"
printf '/watch/build/\n/watch/*/gen/\n' >"$tree/.gitignore"
for app in "${apps[@]}"; do
  printf 'base.sourcePath = source;const BUILD = 1;\n' >"$tree/watch/$app/monkey.jungle"
  printf 'module App\n' >"$tree/watch/$app/source/App.mc"
done
git -C "$tree" init -q
git -C "$tree" -c user.name=test -c user.email=test@example.invalid add -A
git -C "$tree" -c user.name=test -c user.email=test@example.invalid commit -qm base
printf 'not a real key\n' >"$work/key.der"

# The stand-in compiler: records the working directory and every argument, and
# creates the file -o names, so a wrong path fails as a build would.
mkdir -p "$work/bin"
cat >"$work/bin/monkeyc" <<'STUB'
#!/usr/bin/env bash
set -eu
out=
for ((i = 1; i <= $#; i++)); do
  if [[ ${!i} == -o ]]; then j=$((i + 1)); out=${!j}; fi
done
[[ -n $out ]] || { echo 'stand-in monkeyc: no -o' >&2; exit 9; }
printf '%s\t%s\n' "$PWD" "$*" >>"$MONKEYC_CALLS"
printf 'signed\n' >"$out"
STUB
chmod +x "$work/bin/monkeyc"

# build <calls-file> <app> [device] [VAR=value...]: the producer on the scratch
# tree, on stdout, as scripts call it.
build() {
  local calls=$1 app=$2 device=fenix9prosolar47mm
  shift 2
  if [ $# -gt 0 ] && [[ $1 != *=* ]]; then device=$1; shift; fi
  ( cd "$tree" && env -u WATCH_DEMO -u WATCH_EXCLUDE PATH="$work/bin:$PATH" \
      CIQ_DEVELOPER_KEY="$work/key.der" MONKEYC_CALLS="$calls" "$@" \
      "$root/scripts/watch-build.sh" "$app" "$device" )
}

# The exact output name: the app directory uppercased, nothing added.
declare -A produced=()
for app in "${apps[@]}"; do
  want=$(tr '[:lower:]' '[:upper:]' <<<"$app")
  calls=$work/$app.calls
  line=$(build "$calls" "$app") || bad "$app: build failed"
  out=watch/build/fenix9prosolar47mm/$want.prg
  if [[ $line == "$out ("*")" ]]; then ok "$app writes $out"; else bad "$app printed '$line', not '$out'"; fi
  [[ -f $tree/$out ]] && ok "$app wrote $out" || bad "$app did not write $out"
  grep -qF -- "-o $out" "$calls" && ok "$app compiled to $out" || bad "$app compiled to something else"
  produced[$want.prg]=$app
  # The doubled R and the -live test suffix are what this change removes.
  [[ $want == RR* ]] && bad "$app keeps a doubled R: $want.prg"
  [[ $want == *-LIVE ]] && bad "$app keeps the -live suffix: $want.prg"
  [[ -z $(find "$tree/watch/build" -name 'RR*.prg' -o -name '*-live.prg') ]] \
    || bad "$app left an old name in watch/build"
done
[[ -n ${produced[RARING-FACE.prg]:-} && -n ${produced[RARING-APP.prg]:-} ]] \
  && ok 'the face and the app build as RARING-FACE.prg and RARING-APP.prg' \
  || bad 'the face or the app did not build under its canonical name'

# The device, the key and the stats flag still reach the compiler.
calls=$work/sign.calls
build "$calls" raring-face fr970 >/dev/null || bad 'fr970 build failed'
grep -qF -- '-d fr970' "$calls" && ok 'the device is passed through' || bad 'the device is not passed through'
grep -qF -- "-y $work/key.der" "$calls" && ok 'the signing key is passed through' || bad 'the signing key is not passed through'
grep -qF -- '-w --build-stats 0' "$calls" && ok 'the build-stats flag is passed through' || bad 'the build-stats flag is lost'
grep -qF -- '-r -O 2z' "$calls" && ok 'the release build uses -r -O 2z' || bad 'the build is not -r -O 2z'
grep -qF -- '-f watch/raring-face/monkey.jungle' "$calls" \
  && ok 'the app jungle is passed through' || bad 'the app jungle is not passed through'
[[ -f $tree/watch/build/fr970/RARING-FACE.prg ]] && ok 'the device names the output directory' \
  || bad 'the device does not name the output directory'

# WATCH_EXCLUDE adds its generated jungle to the compiler's inputs.
calls=$work/exclude.calls
build "$calls" raring-app fenix9prosolar47mm WATCH_EXCLUDE=glanceView >/dev/null || bad 'excluded build failed'
grep -qF -- '-f watch/raring-app/monkey.jungle;watch/raring-app/gen/exclude.jungle' "$calls" \
  && ok 'WATCH_EXCLUDE adds its jungle' || bad 'WATCH_EXCLUDE does not add its jungle'

# BUILD_ID still names the commit, marks a dirty tree and a demo build, and
# DEMO still reaches the glance.
calls=$work/id.calls
build "$calls" raring-face >/dev/null || bad 'clean build failed'
info=$tree/watch/raring-face/gen/BuildInfo.mc
short=$(git -C "$tree" rev-parse --short HEAD)
grep -qE "^\(:glance :background\) const BUILD_ID = \"[0-9]{4}-[0-9]{2}-[0-9]{2} $short\";$" "$info" \
  && ok 'a clean build id is the date and the commit' || bad "clean build id is not the date and $short"
grep -qF '(:glance :background) var DEMO as Dictionary or Null = null;' "$info" \
  && ok 'a normal build carries no demo' || bad 'a normal build carries a demo'
printf 'module App\n// changed\n' >"$tree/watch/raring-face/source/App.mc"
build "$calls" raring-face >/dev/null || bad 'dirty build failed'
grep -qE "^\(:glance :background\) const BUILD_ID = \"[0-9]{4}-[0-9]{2}-[0-9]{2} $short\+\";$" "$info" \
  && ok 'a dirty tree id ends in +' || bad 'a dirty tree id does not end in +'
git -C "$tree" -c user.name=test -c user.email=test@example.invalid checkout -q -- watch/raring-face/source/App.mc
build "$calls" raring-face fenix9prosolar47mm 'WATCH_DEMO={"a" => 1}' >/dev/null || bad 'demo build failed'
grep -qE "^\(:glance :background\) const BUILD_ID = \"[0-9]{4}-[0-9]{2}-[0-9]{2} $short demo\";$" "$info" \
  && ok 'a demo build id says demo' || bad 'a demo build id does not say demo'
grep -qF '(:glance :background) var DEMO as Dictionary or Null = {"a" => 1};' "$info" \
  && ok 'WATCH_DEMO reaches the glance' || bad 'WATCH_DEMO does not reach the glance'

# Every script that opens a build by name: the basename it opens must be the
# one the producer writes for the app it builds.
consumers=(
  scripts/watch-live-check.sh:raring-face
  scripts/watch-band-shots.sh:raring-face
  scripts/watch-face-centre-shots.sh:raring-face
  scripts/watch-face-icon-shots.sh:raring-face
  scripts/watch-face-shots.sh:raring-face
  scripts/watch-style-shots.sh:raring-face
  scripts/watch-column-shots.py:raring-face
  scripts/watch-app-shots.sh:raring-app
)
for entry in "${consumers[@]}"; do
  file=${entry%:*} app=${entry#*:}
  want=$(tr '[:lower:]' '[:upper:]' <<<"$app").prg
  grep -qE "watch/build/[^/\"']*/$want" "$file" \
    && ok "$file opens $want" || bad "$file does not open $want, the $app build"
done

# No script may name a build output no app writes, and the old doubled-R names
# must be gone from code.
mapfile -t named < <(grep -rhoE 'watch/build/[^"'"'"' ]*\.prg' scripts \
  --exclude=watch-build.sh --exclude=test-watch-names.sh \
  | sed 's#.*/##' | sort -u)
[[ ${#named[@]} -gt 0 ]] || bad 'found no watch build paths to compare'
for name in "${named[@]}"; do
  if [[ -n ${produced[$name]:-} ]]; then
    ok "a script names $name, which ${produced[$name]} writes"
  else
    bad "a script names $name, which no app build writes"
  fi
done
if grep -rnE 'RRARING|RPROBE' scripts --exclude=watch-build.sh \
    --exclude=test-watch-names.sh >/dev/null; then
  bad 'a script still names the old doubled-R build'
else
  ok 'no script or design capture names the old doubled-R build'
fi
# Build and install instructions must also use the canonical names.
if grep -rnE 'RRARING|RPROBE|-live\.(prg|PRG|TXT)' README.md AGENTS.md docs watch/raring-face/README.md >/dev/null; then
  bad 'the docs name a doubled-R or -live watch build'
else
  ok 'the docs name only the canonical watch builds'
fi
# The download helper serves the builder's own name, nothing added.
serve=$work/serve
mkdir -p "$tree/watch/build/fenix9prosolar47mm"
printf 'signed\n' >"$tree/watch/build/fenix9prosolar47mm/RARING-FACE.prg"
( cd "$tree" && WATCH_SERVE_DIR=$serve WATCH_SERVE_HOST=test "$root/scripts/watch-serve.sh" raring-face ) >/dev/null \
  || bad 'watch-serve.sh failed on a built face'
[[ $(ls "$serve" 2>/dev/null) == RARING-FACE.prg ]] \
  && ok 'watch-serve.sh serves RARING-FACE.prg and nothing else' \
  || bad "watch-serve.sh served: $(ls "$serve" 2>/dev/null | tr '\n' ' ')"

if [ "$fails" -ne 0 ]; then
  echo "$fails failed"
  exit 1
fi
echo 'all watch build names agree'
