#!/usr/bin/env bash
# Screenshots the standalone watch app at the watch's
# native size (WATCH_TEST_DEVICE) in every screen it has, from synthetic days
# (watch/raring-app/source/Demo.mc), normally Tuesday 2026-12-08:
#   scripts/watch-app-shots.sh [out-dir] [names, as "overview|week"]
# Each shot is a demo build (WATCH_DEMO names the fixture and the screen,
# built in a heavy-work slot) run in the simulator. A shot fails when
# the app never drew, the simulator reported an error, the app logged text
# past radius 124 (the glance: past its width) or an ellipsis, or any ink
# outside the glance lies past radius 123: the watch's case can cover the
# outermost pixels (the simulator's bezel starts at 129). Run it under scripts/watch-isolated.sh. Writes <name>-<theme>.png and
# .log. The overview shot (Raring Today) walks the topics and pages
# with the simulator's buttons, swipes and taps before capturing it again.
# Wind down captures the foreground menu route using the simulator's Start button.
# An app crash fails the shot at once (watch-sim.sh keeps the evidence).
# Each menu shot waits for the line the app logs when it pushes the
# menu over the dashboard, and is retaken while the dashboard still shows.
# Menu2 is drawn by the system, so its text isn't in
# the log and its scroll rail, switch and rows reach the rim (ink at radius 128
# is the system's, not the app's): the menu is checked by looking, and only for
# a flat capture and a simulator error. The installable app is rebuilt at the end.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
command -v monkeydo >/dev/null || exec nix develop .#watch -c "$0" "$@"
out=${1:-.data/watch-app-shots}
only=${2:-}
device=${WATCH_TEST_DEVICE:-fenix9prosolar47mm}
day=2026-12-08
# watch-isolated resolves the real host pool before replacing HOME.
. scripts/heavy-memory.sh
heavy() { scripts/heavy --memory-gb "$(memory_gb watch-build)" "$@"; }
mkdir -p "$out"
failed=0
at() { date -d "$day $1" +%s; }

sick_label_visible() { # png, the run's log
  # Glance.mc draws the word on a 199 px wide layout: right aligned 69 units in
  # from the left of the Exertion bar, above it. Find the bar's corner (the first
  # long blue run) and require near-white ink across the whole word there, inside
  # the bezel. AMOLED watches render white as #FFFAFF.
  local width
  width=$(sed -n 's/^Raring demo draw glance \([0-9]*\)x.*/\1/p' <<<"$2" | tail -1)
  [[ -n $width ]] || return 1
  magick "$1" -depth 8 txt:- | awk -F'[,: ()]+' -v k="$width" '
    NR == 1 { side = $5; k /= 199; next }
    !found && /#0055FF/ {
      if ($2 == y && $1 == x + 1) run++; else run = 1
      x = $1; y = $2
      if (run >= 15 * k) { found = 1; left = x - run + 1; top = y }
    }
    $3 >= 240 && $4 >= 240 && $5 >= 240 { wx[++w] = $1; wy[w] = $2 }
    END {
      if (!found) exit 1
      centre = (side - 1) / 2; rim = 124 * side / 260
      for (i = 1; i <= w; i++) {
        if (wx[i] < left + 35 * k || wx[i] > left + 72 * k || wy[i] < top - 24 * k || wy[i] >= top - k) continue
        if ((wx[i] - centre) ^ 2 + (wy[i] - centre) ^ 2 >= rim * rim) continue
        if (!n || wx[i] < lo) lo = wx[i]
        if (!n || wx[i] > hi) hi = wx[i]
        n++
      }
      exit !(n >= 75 * k * k && hi - lo >= 26 * k && hi - left <= 70 * k)
    }'
}

# Ink inside the middle of the screen: a page that no longer exists captures black.
page_drawn() {
  magick "$1" -depth 8 txt:- | awk -F'[,: ()]+' '
    NR == 1 { side = $5; next }
    ($3 || $4 || $5) && ($1 - (side - 1) / 2) ^ 2 + ($2 - (side - 1) / 2) ^ 2 < (side * 100 / 260) ^ 2 { n++ }
    END { exit n < 100 }'
}

# The system menu has no bright green; the dashboard under it has plenty.
menu_covers_app() {
  magick "$1" -depth 8 txt:- | awk -F'[,: ()]+' 'NR > 1 && $4 >= 200 && $3 <= 90 && $5 <= 90 { n++ } END { exit n > 200 }'
}

start_hint_clear() {
  local paper=black
  # Include antialiased edges in the ink mask. Flood from the Start arc:
  # that connected ink must not reach the text farther inside the circle.
  magick "$1" -sample 260x260 -fill '#FF00FF' -opaque "$paper" -fill black +opaque '#FF00FF' \
    -fill white -opaque '#FF00FF' -fill '#FF00FF' -draw 'color 234,70 floodfill' -depth 8 txt:- |
    awk -F'[,: ]+' '
      /#FF00FF/ {
        dx = $1 - 129.5; dy = $2 - 129.5
        if (dx*dx + dy*dy < 117*117) touches++
        ink++
      }
      END { exit !ink || touches > 0 }'
}

readable_text() {
  local name=$1 log=$2 expected
  case $name in
    todayLearningNone)
      expected=$'20 Effort today\n22 early aim 39–53\n22 Everyday\n20 Week ›' ;;
    trends)
      expected=$'20 Effort vs aim\n25 10 of 12 days fit\n18 2 left out\n20 need met 6/12' ;;
    trendsGaps)
      expected=$'25 7 of 8 days fit\n20 need met 3/8' ;;
    trendsEdges)
      expected=$'25 10 of 12 days fit\n18 2 left out\n20 need met 5/12' ;;
    trendsNear)
      expected=$'18 need met 11/14' ;;
    trendsExtremes)
      expected=$'18 need met 14/14' ;;
    trendsFresh|trendsFirstWeek)
      expected=$'22 No aim to compare' ;;
    overviewLearning)
      expected=$'20 Raring\n52 55\n22 Recovery ›\n22 Effort ›\n25 Tonight ›' ;;
    overviewWide)
      expected=$'20 Raring\n52 42\n52 100\n25 Tonight ›' ;;
    overviewBedtime)
      expected=$'20 Raring\n22 Early aim 73–87\n25 Bed 10:55 ›' ;;
    overviewLow)
      expected=$'52 8\n25 Tonight ›' ;;
    windDown|windLate)
      expected=$'22 Bed by\n52 10:55\n22 Wake 7:20 AM\n18 Put the phone down' ;;
    fitness|fitnessRising|fitnessFlat)
      expected=$'18 VO2 max ›\n40 42.0\n18 30d to 8 Dec\n18 Rest HR ›\n18 -2\n18 1 mo\n18 HRV ›' ;;
    fitnessWideAge)
      expected=$'40 42.0\n22 11.0\n18 30d to 8 Dec' ;;
    fitnessWide)
      expected=$'40 58\n18 +12\n22 11.0\n30 64\n18 -6\n30 120\n18 +10\n18 1 mo' ;;
    fitnessSparse)
      expected=$'18 +4\n30 54\n30 43\n18 1 mo' ;;
    fitnessUnread|fitnessFresh)
      expected=$'18 VO2 max ›\n40 53\n18 Fit age ›\n30 --' ;;
    *) return 0 ;;
  esac
  awk -v expected="$expected" '
    /^Raring text [0-9]+: / {
      size = $3 + 0
      sub(/^Raring text [0-9]+: /, "")
      if (!($0 in fitted) || size < fitted[$0]) fitted[$0] = size
    }
    END {
      n = split(expected, lines, "\n")
      for (i = 1; i <= n; i++) {
        minimum = lines[i] + 0
        label = substr(lines[i], index(lines[i], " ") + 1)
        if (!(label in fitted) || fitted[label] < minimum) {
          printf "  %s: %s (need at least %d)\n", label, (label in fitted ? fitted[label] : "not drawn"), minimum
          failed = 1
        }
      }
      exit failed
    }' <<<"$log" >&2
}

shot() { # name time open-screen fixture [extra demo keys]
  local name=$1 time=$2 open=$3 fixture=$4 extra=${5:-}
  [[ -n $only && ! $name =~ ^($only)$ ]] && return 0
  local ready='Raring demo draw'
  [[ $name != menu* ]] || ready='Raring demo draw page=menu'
  # The app has only its black theme; the file names keep saying so.
  for theme in dark; do
    local demo="{\"now\" => $(at "$time"), \"fixture\" => :$fixture${open:+, \"open\" => :$open}${extra:+, $extra}}"
    local exclude=glanceView
    [[ $open == glance ]] && { exclude=; demo=${demo/, \"open\" => :glance/}; }
    local built log png=$out/$name-$theme.png drawn= walk=
    case $name in
      overview|weighedDaily) walk=scripts/watch-app-walk.sh ;;
      trends*Picked*) walk=scripts/watch-app-walk.sh ;;
      windDown|windLate) walk=scripts/watch-app-walk.sh; ready='^Raring demo draw page=menu$' ;;
    esac
    built=$(heavy env WATCH_DEMO="$demo" WATCH_EXCLUDE="$exclude" scripts/watch-build.sh raring-app "$device" 2>&1) || { printf '%s\n' "$built" >&2; exit 1; }
    # The simulator sometimes never opens its port, or is captured before
    # its window paints: up to five tries.
    local status
    for _ in 1 2 3 4 5; do
      status=0
      log=$(env WATCH_SIM_TIME="$day $time:00" WATCH_SIM_CROP=1 WATCH_SIM_WALK="$walk" WATCH_APP_WALK="$name" \
        WATCH_SIM_READY="$ready" scripts/watch-sim.sh "watch/build/$device/RARING-APP.prg" "$device" "$png" 12 2>&1) || status=$?
      # 70 is a crashed app: it fails at once, where a simulator that did not start is tried again.
      (( status != 70 )) || break
      (( status == 0 )) || { printf '%s\n' "$log" >&2; continue; }
      printf '%s\n' "$log" >"$out/$name-$theme.log"
      # A capture of a window that hadn't painted is one flat colour.
      [[ $(magick "$png" -format '%[fx:standard_deviation > 0.01]' info:) == 1 ]] || continue
      if [[ $name == windDown || $name == windLate ]]; then
        # The native menu must not cover the app view that logged the draw.
        [[ $(magick "$png" -format '%[fx:p{w*112/260,h*58/260}.r > p{w*112/260,h*58/260}.g]' info:) == 1 ]] || continue
      fi
      # The menu can still be painting over the dashboard that pushed it.
      [[ $name != menu* ]] || menu_covers_app "$png" || continue
      if grep -q 'demo draw' <<<"$log"; then drawn=1; break; fi
    done
    if (( status == 70 )); then
      printf '%s\n' "$log" >&2; echo "$name-$theme: the app crashed; not retried" >&2; failed=1; continue
    fi
    if [[ -z $drawn ]]; then
      echo "$name-$theme: no successful simulator capture" >&2; failed=1; continue
    fi
    if ! readable_text "$name" "$log"; then
      echo "$name-$theme: fitted text below minimum or missing" >&2; failed=1
    fi
    case $name in
      overview|overviewLearning|overviewWide|overviewLow|sick)
        if ! start_hint_clear "$png" "$theme"; then
          echo "$name-$theme: the Start hint touches the page" >&2; failed=1
        fi ;;
    esac
    local far side
    side=$(magick identify -format '%w' "$png")
    far=$(magick "$png" -depth 8 txt:- | awk -F'[,: ]+' -v side="$side" -v bg=000000 \
      'BEGIN { centre = (side - 1) / 2; scale = 260 / side } NR > 1 { dx = ($1 - centre) * scale; dy = ($2 - centre) * scale; if (dx*dx + dy*dy >= 123*123 && dx*dx + dy*dy < 129*129 && index($0, "#" bg) == 0) n++ } END { print n + 0 }')
    if grep -q 'Error\|Unhandled Exception' <<<"$log"; then
      echo "$name-$theme: the simulator reported an error" >&2; grep -A6 'Error' <<<"$log" >&2; failed=1
    elif grep -q 'Raring clip\|Raring ellipsis' <<<"$log"; then
      echo "$name-$theme: text past r 124 or an ellipsis" >&2; grep 'Raring clip\|Raring ellipsis' <<<"$log" >&2; failed=1
    elif [[ $name == glanceSick || $name == glanceSickNoBand || $name == glanceSickFull ]] && ! sick_label_visible "$png" "$log"; then
      echo "$name-$theme: the Sick label is missing or clipped" >&2; failed=1
    elif [[ $open != glance ]] && ! page_drawn "$png"; then
      echo "$name-$theme: the page is blank" >&2; failed=1
    elif [[ $far -gt 0 && $open != glance && $name != menu* ]]; then
      echo "$name-$theme: $far px of ink past r 123" >&2; failed=1
    else
      echo "$name-$theme: drawn ($(grep -o 'memory=[0-9/]*' <<<"$log" | tail -1))"
    fi
  done
}

# name, time, screen, fixture, extra demo keys
first='"import" => :first'
upgrade='"import" => :upgrade, "checked" => 42'
shot importFirstNights 09:00 importHistory empty "$first"', "phase" => 0, "read" => 12'
shot importFirstHeart 09:00 importHistory empty "$first"', "phase" => 2, "read" => 14'
shot importFirstWeight 09:00 importHistory empty "$first"', "phase" => 5, "read" => 42, "checked" => 42'
shot importFirstFailed 09:00 importHistory empty "$first"', "phase" => 0, "read" => 12, "idle" => true, "failed" => true'
shot menuImport 09:00 "" dashboard "$upgrade"', "menu" => true'
shot importUpgrade 09:00 importHistory empty "$upgrade"
shot importUpgradeWeightPage 09:00 weightTrend empty '"import" => :upgrade, "checked" => 20'
shot importPausedPhone 09:00 importHistory empty "$upgrade"', "idle" => true, "phone" => false'
shot importPausedGarmin 09:00 importHistory empty "$upgrade"', "idle" => true, "backedOff" => true'
shot importPausedFailed 09:00 importHistory empty "$upgrade"', "idle" => true, "failed" => true'
shot importReopened 09:00 importHistory empty "$upgrade"', "idle" => true'
shot importBehindToday 09:00 importHistory empty "$upgrade"', "idle" => true, "syncing" => true'
shot todayImport 09:00 "" dashboard "$upgrade"', "scores" => true'
shot todayImportPaused 09:00 "" dashboard "$upgrade"', "scores" => true, "idle" => true, "phone" => false'
shot importFirstFitness 09:00 importHistory empty "$first"', "phase" => 3, "read" => 0'
shot importDone 09:00 importHistory empty '"import" => :upgrade, "checked" => 100, "idle" => true'
shot glance 07:20 glance trained '"snap" => {"e" => 26, "lo" => 55, "hi" => 70, "pv" => false, "rv" => false, "r" => 49}'
shot glanceNoRecovery 07:20 glance trained '"snap" => {"e" => 26, "lo" => 55, "hi" => 70, "pv" => false, "rv" => false}'
shot glanceLearning 07:20 glance trained '"snap" => {"e" => 26, "lo" => null, "hi" => null, "pv" => null, "rv" => false, "r" => 72}'
shot glanceStale 07:20 glance trained '"snap" => {"e" => null, "lo" => null, "hi" => null, "pv" => null, "rv" => false}'
shot overview 07:20 "" dashboard
shot overviewAhead 07:20 "" ahead
shot overviewNoRecovery 07:20 "" trained
shot overviewWaiting 08:20 "" trained '"connected" => true'
shot overviewWaitingForHrv 06:10 "" waitingForHrv '"connected" => true'
shot lastNightWaitingForHrv 06:10 sleep waitingForHrv '"connected" => true'
shot overviewEmpty 07:20 "" empty
shot thisMorning 09:20 thisMorning empty '"mornings" => true'
shot overviewFresh 17:20 "" fresh
shot todayFresh 17:20 today fresh
shot trendsFresh 17:20 trends fresh
shot fitnessFresh 17:20 bigger fresh
shot overviewFirstWeek 17:20 "" firstWeek
shot overviewLearning 07:20 "" readable
shot overviewLearningEvening 19:20 "" readable
shot overviewWide 07:20 "" readable '"wide" => true'
shot overviewLow 07:20 "" readable '"low" => true'
shot overviewBedtime 19:20 "" bedtime
shot trendsFirstWeek 17:20 trends firstWeek
shot todayFirstWeek 17:20 today firstWeek
shot today 17:20 today trained
shot todayWorkouts 19:40 today made
shot todayLearning 19:40 today made '"learning" => true'
shot todayLearningNone 19:40 today readable
shot todayNone 07:20 today dashboard
shot madeTop 19:40 made made
shot madeScrolled 19:40 made made '"top" => 2'
shot madeOldWorkouts 17:20 made trained
shot week 17:20 week trained
shot trends 17:20 trends trends
shot trendsGaps 17:20 trends trends '"gaps" => true'
shot trendsEdges 17:20 trends trends '"edges" => true'
shot trendsStates 17:20 trends trends '"states" => true'
shot trendsStatesPicked 17:20 trends trends '"states" => true'
shot trendsStatesPickedMid 17:20 trends trends '"states" => true'
shot trendsNear 17:20 trends trends '"near" => true'
shot trendsNearPicked 17:20 trends trends '"near" => true'
shot trendsExtremes 17:20 trends trends '"extremes" => true'
shot trendsExtremesPicked 17:20 trends trends '"extremes" => true'
shot trendsExtremesPickedMid 17:20 trends trends '"extremes" => true'
shot fitness 07:20 bigger dashboard
shot fitnessRising 07:20 bigger dashboard '"ageBefore" => 410'
shot fitnessFlat 07:20 bigger dashboard '"ageBefore" => 415'
shot fitnessWideAge 07:20 bigger dashboard '"ageBefore" => 530'
shot fitnessUnread 07:20 bigger trained
# A weigh-in on every kept day, through the overview into Weight over six months, inside the watchdog.
shot weighedDaily 07:20 bigger dashboard '"weightFixture" => :daily'
shot fitnessSparse 07:20 bigger fitnessSparse
# January through June includes both March and May.
day=2026-06-09 shot fitnessWide 07:20 bigger fitnessWide
shot morning 07:20 sleep night
shot 'sleep' 21:25 sleep bedtime
shot sleepRecovery 07:30 sleep bedtime
shot sleepToday 13:10 today bedtime
shot sleepLimited 21:25 sleep bedtime '"limited" => true'
shot sleepHistory 21:25 sleep bedtime '"side" => 1'
shot windDown 22:00 "" bedtime '"menu" => true, "windDown" => true'
shot windLate 22:54 "" bedtime '"menu" => true, "windDown" => true'
shot sleepNoBed 21:25 sleep trained
shot menu 07:20 "" dashboard '"menu" => true'
shot menuGarmin 07:20 "" dashboard '"menu" => true'
shot todayWaiting 08:20 today trained '"connected" => true'
shot review 07:20 review review
shot reviewSick 07:20 review review '"sickLast" => true'
shot sick 07:20 "" dashboard '"sick" => true'
shot sickToday 19:40 today made '"sick" => true'
shot sickEvening 19:20 "" bedtime '"sick" => true'
shot sickWeek 17:20 week trained '"sick" => true'
shot suggest 07:20 sleep night '"suggest" => true'
shot glanceSick 07:20 glance trained '"snap" => {"e" => 18, "lo" => 14, "hi" => 22, "pv" => false, "rv" => false, "r" => 41, "sk" => true}'
shot glanceSickEarly 07:20 glance trained '"snap" => {"e" => null, "lo" => 14, "hi" => 22, "pv" => false, "rv" => false, "sk" => true}'
shot glanceSickNoBand 07:20 glance trained '"snap" => {"e" => 18, "lo" => null, "hi" => null, "pv" => null, "rv" => false, "r" => 41, "sk" => true}'
shot glanceSickFull 07:20 glance trained '"snap" => {"e" => 100, "lo" => 14, "hi" => 22, "pv" => false, "rv" => false, "r" => 100, "sk" => true}'
shot reviewGoals 07:20 review review '"focus" => 1'
shot reviewEdit 07:20 review review '"focus" => 1, "editing" => true'
heavy env -u WATCH_DEMO scripts/watch-build.sh raring-app "$device" 2>&1 | tail -1
exit $failed
