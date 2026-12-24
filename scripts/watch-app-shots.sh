#!/usr/bin/env bash
# Screenshots the standalone watch app at native
# 260 px in every screen it has, dark and light, from synthetic days
# (watch/raring-app/source/Demo.mc), normally Tuesday 2026-12-08:
#   scripts/watch-app-shots.sh [out-dir] [names, as "overview|week"]
# Each shot is a demo build (WATCH_DEMO names the fixture, the screen and the
# theme, built in a heavy-work slot) run in the simulator. A shot fails when
# the app never drew, the simulator reported an error, the app logged text
# past radius 124 (the glance: past its width) or an ellipsis, or any ink
# outside the glance lies past radius 128 (the simulator's bezel starts at
# 129). Run it under scripts/watch-isolated.sh. Writes <name>-<theme>.png and
# .log. The overview shot (the dashboard) walks the pages using the
# simulator's buttons and taps before capturing the dashboard again. The
# eveningLoop shot starts with the automatic evening update and walks the wrap.
# Wind down captures the initial notification route, with a separate button
# and swipe walk that revisits ordinary Sleep.
# Each menu shot waits for the line the app logs when it pushes the
# menu over the dashboard. Menu2 is drawn by the system, so its text isn't in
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

sick_label_visible() {
  # In the fēnix crop, sample the top row right of a three-digit Exertion
  # and above the bar and box, staying inside the bezel. Require grey ink
  # across the word, not just a few pixels of a clipped letter.
  magick "$1" -depth 8 txt:- | awk -F'[,: ]+' '
    /#AAAAAA/ && $1 >= 154 && $1 <= 188 && $2 >= 16 && $2 <= 30 {
      dx = $1 - 129.5; dy = $2 - 129.5
      if (dx*dx + dy*dy >= 124*124) next
      if (!n || $1 < lo) lo = $1
      if (!n || $1 > hi) hi = $1
      n++
    }
    END { exit !(n >= 100 && hi - lo >= 22) }'
}

bedtime_debt_visible() {
  local colour
  case $2 in
    glanceBedInk) colour=FFFFFF ;;
    glanceBedAmber) colour=FF5500 ;;
    glanceBedRed) colour=FF0000 ;;
  esac
  # The rectangular glance surface reaches under the round rim. Keep the
  # coloured debt on the second line visibly inside it, not cut by the mask.
  magick "$1" -depth 8 txt:- | awk -F'[,: ]+' -v colour="#$colour" '
    index($0, colour) && $1 >= 48 && $2 >= 46 && $2 <= 70 {
      dx = $1 - 129.5; dy = $2 - 129.5
      if (dx*dx + dy*dy >= 124*124) clipped++
      n++
    }
    END { exit !(n >= 35 && !clipped) }'
}

start_hint_clear() {
  local paper=black
  [[ $2 != light ]] || paper=white
  # Include antialiased edges in the ink mask. Flood from the Start arc:
  # that connected ink must not reach the text farther inside the circle.
  magick "$1" -fill '#FF00FF' -opaque "$paper" -fill black +opaque '#FF00FF' \
    -fill white -opaque '#FF00FF' -fill '#FF00FF' -draw 'color 219,43 floodfill' -depth 8 txt:- |
    awk -F'[,: ]+' '
      /#FF00FF/ {
        dx = $1 - 129.5; dy = $2 - 129.5
        if (dx*dx + dy*dy < 120*120) touches++
        ink++
      }
      END { exit !ink || touches > 0 }'
}

recovery_row_aligned() {
  local ink=FFFFFF paper=000000 score
  [[ $2 != light ]] || { ink=000000; paper=FFFFFF; }
  case $3 in
    overviewLearning) score=FF5500 ;;
    overviewLow) score=$([[ $2 == dark ]] && echo FF0000 || echo AA0000) ;;
    *) score=$([[ $2 == dark ]] && echo 00FF00 || echo 00AA00) ;;
  esac
  # Isolate the right column above HRV. Ignore the Start arc near the rim;
  # start_hint_clear checks separately that its ink does not touch this row.
  magick "$1" -depth 8 txt:- | awk -F'[,: ]+' -v ink="#$ink" -v paper="#$paper" -v score="#$score" '
    NR == 1 { native = /^# ImageMagick pixel enumeration: 260,260,/; next }
    $1 >= 98 && $2 < 72 {
      x = $1; y = $2; dx = x - 129.5; dy = y - 129.5
      if (dx*dx + dy*dy >= 120*120) next
      if (y == 71) {
        if (!index($0, paper)) gapInk++
      } else if (index($0, score)) {
        if (x > scoreRight) scoreRight = x
        if (y > scoreBottom) scoreBottom = y
        digits++
      } else if (index($0, ink)) {
        if (!word || x < wordLeft) wordLeft = x
        if (y > wordBottom) wordBottom = y
        word++
      }
    }
    END {
      printf "  Recovery pixels: digits=%d bottom=%d right=%d; word=%d bottom=%d left=%d; HRV gap ink=%d\n",
        digits, scoreBottom, scoreRight, word, wordBottom, wordLeft, gapInk
      delta = scoreBottom - wordBottom
      exit !(native && digits && word && scoreRight + 1 < wordLeft && delta >= -1 && delta <= 1 && !gapInk)
    }'
}

goal_bands_separate() {
  local paper=000000 top=128
  [[ $2 != light ]] || paper=FFFFFF
  [[ $3 != sick ]] || top=144  # Skip the paused heading.
  # Three text rows and three bars, each separated from the next by paper.
  magick "$1" -crop "122x$((219-top))+98+$top" +repage -depth 8 txt:- |
    awk -F'[,: ]+' -v paper="#$paper" -v height="$((219-top))" '
      NR > 1 && index($0, paper) == 0 { ink[$2] = 1 }
      END {
        for (y = 0; y < height; y++) if (ink[y] && !ink[y-1]) bands++
        exit bands != 6
      }'
}

readable_text() {
  local name=$1 log=$2 expected
  case $name in
    todayLearningNone)
      expected=$'20 TODAY\n22 AIM LEARNING\n24 No workouts yet\n20 everyday moving' ;;
    overviewLearning|overviewWide)
      expected=$'18 HRV\n18 RHR\n22 57\n18 +3\n20 Aim\n18 learning\n20 Strength\n20 2 left\n20 Zone 2\n20 Zone 4–5\n20 11m'
      if [[ $name == overviewLearning ]]; then
        expected+=$'\n46 55\n18 STEADY\n22 48\n18 +4\n20 88m'
      else
        expected+=$'\n18 READY\n46 100\n22 124\n18 +14\n20 178m'
      fi ;;
    overviewLow)
      expected=$'46 8\n18 LOW' ;;
    windDown|windReview|windLate|windSchedule)
      expected=$'14 WIND DOWN\n14 BED BY\n52 10:55 PM\n14 Wake 7:20 AM' ;;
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

fitness_age_gap() {
  local paper=000000
  [[ $2 != light ]] || paper=FFFFFF
  # On the normal chart row, keep paper between the HRV endpoint and the
  # minus of a two-digit age change. A radius check can't detect this join.
  magick "$1" -crop '10x14+146+188' +repage -depth 8 txt:- |
    awk -F'[,: ]+' -v paper="#$paper" '
      NR > 1 && index($0, paper) == 0 { ink[$1] = 1 }
      END {
        for (x = 1; x < 10; x++) if (!ink[x - 1] && !ink[x]) exit 0
        exit 1
      }'
}

bigger_text() {
  local name=$1 theme=$2 log=$3 vo=53 age_min=32
  local months=$'18 J\n18 A\n18 S\n18 O\n18 N\n18 D' top_change='+3' reads= age comparison=
  case $name in
    fitness) comparison='−1 in 30d' ;;
    fitnessRising) comparison='+1 in 30d' ;;
    fitnessFlat) comparison='0 in 30d' ;;
    fitnessWideAge) comparison='−11 in 30d' ;;
    fitnessSparse) top_change='+4' reads=$'32 52\n20 −4\n32 46\n20 +6' ;;
    fitnessWide)
      vo=58 age_min=28 top_change='+12' comparison='−11 in 30d'
      months=$'18 J\n18 F\n18 M\n18 A\n18 M\n18 J'
      reads=$'28 57\n18 −14\n28 124\n18 +14' ;;
    fitnessUnread) top_change='+2' ;;
    fitnessFresh) top_change= ;;
  esac
  case $name in
    fitnessUnread|fitnessFresh) reads=$'32 --\n32 --'; age='--' ;;
    *) reads=${reads:-$'32 52\n20 −3\n32 46\n20 +5'}; age=42 ;;
  esac
  local expected=$'20 VO2 MAX\n18 RHR\n18 HRV\n18 FIT AGE\n18 8 wk\n18 8 wk'
  expected+=$'\n'"$months"$'\n'"54 $vo"$'\n'"$reads"$'\n'"$age_min $age"
  if [[ -n $top_change ]]; then expected+=$'\n'"20 $top_change"; fi
  if [[ -n $comparison ]]; then expected+=$'\n'"18 $comparison"; fi
  # A draw marker closes one frame; never count a repeated draw as a second caption.
  awk -v expected="$expected" -v theme="$theme" '
    BEGIN {
      marker = "^Raring demo draw light=" (theme == "light" ? "true" : "false") " page=bigger "
      n = split(expected, lines, "\n")
      for (i = 1; i <= n; i++) {
        label = substr(lines[i], index(lines[i], " ") + 1)
        want[label]++
        minimum[label] = lines[i] + 0
      }
    }
    /^Raring text [0-9]+: / {
      size = $3 + 0
      sub(/^Raring text [0-9]+: /, "")
      seen[$0]++
      if (!($0 in fitted) || size < fitted[$0]) fitted[$0] = size
    }
    /^Raring demo draw / {
      if ($0 ~ marker) {
        draws++
        for (label in want) {
          if (seen[label] != want[label] || fitted[label] < minimum[label]) {
            printf "  draw %d: %s appeared %d times at %d px minimum (need %d at %d px)\n",
              draws, label, seen[label], fitted[label], want[label], minimum[label]
            failed = 1
          }
        }
        for (label in seen) {
          if (!(label in want)) {
            printf "  draw %d: unexpected text %s\n", draws, label
            failed = 1
          }
        }
      }
      delete seen
      delete fitted
    }
    END {
      if (!draws) print "  no complete Bigger picture draw in the expected theme"
      exit failed || !draws
    }' <<<"$log" >&2
}

trends_text() {
  local name=$1 theme=$2 log=$3 exertion recovery note=0
  case $name in
    trends) exertion='– – 41 36 44 46 69'; recovery='65 25 60 38 69 28 49' ;;
    trendsGaps) exertion='– – 41 36 44 100 100'; recovery='65 – 60 – 69 100 100'; note=1 ;;
    trendsFresh) exertion='– – – – – – –'; recovery=$exertion ;;
    trendsFirstWeek) exertion='40 31 53 37 45 48 34'; recovery='– – – – – – –'; note=1 ;;
    trendsEdges) exertion='100 46 0 5 44 46 100'; recovery='100 25 0 7 69 28 100' ;;
  esac
  # The chart draws the initial and both scores for each column in turn.
  awk -v exertion="$exertion" -v recovery="$recovery" -v note="$note" -v theme="$theme" '
    function expect(label, floor) {
      want[++n] = label
      minimum[n] = floor
    }
    BEGIN {
      marker = "^Raring demo draw light=" (theme == "light" ? "true" : "false") " page=trends "
      split("T W T F S S M", days)
      split(exertion, e)
      split(recovery, r)
      expect("LAST 7 DAYS", 20)
      for (i = 1; i <= 7; i++) {
        expect(days[i], 20)
        expect(e[i], e[i] == "100" ? 18 : 22)
        expect(r[i], r[i] == "100" ? 18 : 22)
      }
      expect("EXERTION", 18)
      expect("RECOVERY", 18)
      if (note) expect("Outline = est.", 18)
    }
    /^Raring text [0-9]+: / {
      fitted[++count] = $3 + 0
      sub(/^Raring text [0-9]+: /, "")
      seen[count] = $0
    }
    /^Raring demo draw / {
      if ($0 ~ marker) {
        draws++
        if (count != n) {
          printf "  draw %d: expected %d lines, got %d\n", draws, n, count
          failed = 1
        }
        for (i = 1; i <= n; i++) {
          if (seen[i] != want[i] || fitted[i] < minimum[i]) {
            printf "  draw %d line %d: %s at %d px (need %s at %d px or larger)\n",
              draws, i, (i in seen ? seen[i] : "not drawn"), fitted[i], want[i], minimum[i]
            failed = 1
          }
        }
      }
      count = 0
      delete seen
      delete fitted
    }
    END {
      if (!draws) print "  no complete Trends draw in the expected theme"
      exit failed || !draws
    }' <<<"$log" >&2
}

shot() { # name time open-screen fixture [extra demo keys]
  local name=$1 time=$2 open=$3 fixture=$4 extra=${5:-}
  [[ -n $only && ! $name =~ ^($only)$ ]] && return 0
  local themes='dark light' ready='Raring demo draw'
  [[ $device != fr970 ]] || themes=dark
  [[ $name == menu* ]] && { themes=dark; ready='Raring demo draw .*page=menu'; }
  for theme in $themes; do
    local demo="{\"now\" => $(at "$time"), \"theme\" => \"$theme\", \"fixture\" => :$fixture${open:+, \"open\" => :$open}${extra:+, $extra}}"
    local exclude=glanceView
    [[ $open == glance ]] && { exclude=; demo=${demo/, \"open\" => :glance/}; }
    local built log png=$out/$name-$theme.png drawn= walk=
    case $name in
      overview) walk=scripts/watch-app-walk.sh ;;
      eveningLoop) walk=scripts/watch-app-walk.sh; ready='^Raring demo draw .* page=evening ' ;;
      windReview) walk=scripts/watch-app-walk.sh; ready='^Raring demo draw .* review at=0 results=true$' ;;
      wind*) ready='^Raring demo draw .* page=winddown ' ;;
    esac
    built=$(heavy env WATCH_DEMO="$demo" WATCH_EXCLUDE="$exclude" scripts/watch-build.sh raring-app "$device" 2>&1) || { printf '%s\n' "$built" >&2; exit 1; }
    # The simulator sometimes never opens its port, or is captured before
    # its window paints: up to five tries.
    for _ in 1 2 3 4 5; do
      log=$(env WATCH_SIM_TIME="$day $time:00" WATCH_SIM_CROP=1 WATCH_SIM_WALK="$walk" WATCH_APP_WALK="$name" \
        WATCH_SIM_READY="$ready" scripts/watch-sim.sh "watch/build/$device/RARING-APP.prg" "$device" "$png" 12 2>&1) || { printf '%s\n' "$log" >&2; continue; }
      printf '%s\n' "$log" >"$out/$name-$theme.log"
      # A capture of a window that hadn't painted is one flat colour.
      [[ $(magick "$png" -format '%[fx:standard_deviation > 0.01]' info:) == 1 ]] || continue
      if grep -q 'demo draw' <<<"$log"; then drawn=1; break; fi
    done
    if [[ -z $drawn ]]; then
      echo "$name-$theme: no successful simulator capture" >&2; failed=1; continue
    fi
    if [[ $name == fitness* ]]; then
      if ! bigger_text "$name" "$theme" "$log"; then
        echo "$name-$theme: incorrect Bigger picture text or fitted size" >&2; failed=1
      fi
    elif [[ $name == trends* ]]; then
      if ! trends_text "$name" "$theme" "$log"; then
        echo "$name-$theme: incorrect Trends text or fitted size" >&2; failed=1
      fi
    elif ! readable_text "$name" "$log"; then
      echo "$name-$theme: fitted text below minimum or missing" >&2; failed=1
    fi
    case $name in
      overview|overviewLearning|overviewWide|overviewLow|sick)
        if ! recovery_row_aligned "$png" "$theme" "$name"; then
          echo "$name-$theme: Recovery digits and word are missing, misaligned or crowded" >&2; failed=1
        fi
        if ! start_hint_clear "$png" "$theme"; then
          echo "$name-$theme: the Start hint touches the Recovery row" >&2; failed=1
        fi ;;
    esac
    if [[ $name == windDown && $theme == dark && $device == fenix9prosolar47mm ]]; then
      if ! env WATCH_SIM_TIME="$day $time:00" WATCH_SIM_CROP=1 WATCH_SIM_READY="$ready" \
        WATCH_SIM_WALK=scripts/watch-app-walk.sh WATCH_APP_WALK="$name" \
        scripts/watch-sim.sh "watch/build/$device/RARING-APP.prg" "$device" "$out/wind-walk-end.png" 12 >"$out/wind-walk.log" 2>&1; then
        echo "Wind down navigation walk failed: $out/wind-walk.log" >&2; failed=1
      fi
    fi
    local far side
    side=$(magick identify -format '%w' "$png")
    far=$(magick "$png" -depth 8 txt:- | awk -F'[,: ]+' -v side="$side" -v bg="$([[ $theme == dark ]] && echo 000000 || echo FFFFFF)" \
      'BEGIN { centre = (side - 1) / 2; scale = 260 / side } NR > 1 { dx = ($1 - centre) * scale; dy = ($2 - centre) * scale; if (dx*dx + dy*dy >= 128*128 && dx*dx + dy*dy < 129*129 && index($0, "#" bg) == 0) n++ } END { print n + 0 }')
    if grep -q 'Error\|Unhandled Exception' <<<"$log"; then
      echo "$name-$theme: the simulator reported an error" >&2; grep -A6 'Error' <<<"$log" >&2; failed=1
    elif grep -q 'Raring clip\|Raring ellipsis' <<<"$log"; then
      echo "$name-$theme: text past r 124 or an ellipsis" >&2; grep 'Raring clip\|Raring ellipsis' <<<"$log" >&2; failed=1
    elif [[ $name == fitnessWideAge ]] && ! fitness_age_gap "$png" "$theme"; then
      echo "$name-$theme: HRV chart touches the fitness age comparison" >&2; failed=1
    elif [[ $name == overviewLearning || $name == overviewWide || $name == sick ]] && ! goal_bands_separate "$png" "$theme" "$name"; then
      echo "$name-$theme: goal text or bars are missing or touch" >&2; failed=1
    elif [[ $name == glanceSick || $name == glanceSickNoBand || $name == glanceSickFull ]] && ! sick_label_visible "$png"; then
      echo "$name-$theme: the grey Sick label is missing or clipped" >&2; failed=1
    elif [[ $name == glanceBed* ]] && ! bedtime_debt_visible "$png" "$name"; then
      echo "$name-$theme: the coloured debt is missing or reaches the rim" >&2; failed=1
    elif [[ $far -gt 0 && $open != glance && $name != menu* ]]; then
      echo "$name-$theme: $far px of ink past r 128" >&2; failed=1
    else
      echo "$name-$theme: drawn ($(grep -o 'memory=[0-9/]*' <<<"$log" | tail -1))"
    fi
  done
}

# name, time, screen, fixture, extra demo keys
shot glance 07:20 glance trained '"snap" => {"e" => 26, "lo" => 55, "hi" => 70, "pv" => false, "rv" => false, "r" => 49}'
shot glanceNoRecovery 07:20 glance trained '"snap" => {"e" => 26, "lo" => 55, "hi" => 70, "pv" => false, "rv" => false}'
shot glanceLearning 07:20 glance trained '"snap" => {"e" => 26, "lo" => null, "hi" => null, "pv" => null, "rv" => false, "r" => 72}'
shot glanceStale 07:20 glance trained '"snap" => {"e" => null, "lo" => null, "hi" => null, "pv" => null, "rv" => false}'
shot glanceBedInk 21:25 glance trained "\"snap\" => {\"bt\" => $(at 22:10), \"bn\" => 500, \"bd\" => 10}"
shot glanceBedAmber 21:25 glance trained "\"snap\" => {\"bt\" => $(at 22:10), \"bn\" => 500, \"bd\" => 35}"
shot glanceBedRed 21:25 glance trained "\"snap\" => {\"bt\" => $(at 22:10), \"bn\" => 620, \"bd\" => 115}"
shot overview 07:20 "" dashboard
shot overviewAhead 07:20 "" ahead
shot overviewNoRecovery 07:20 "" trained
shot overviewWaiting 08:20 "" trained '"connected" => true'
shot overviewWaitingForHrv 06:10 "" waitingForHrv '"connected" => true'
shot lastNightWaitingForHrv 06:10 morning waitingForHrv '"connected" => true'
shot overviewEmpty 07:20 "" empty
shot overviewFresh 17:20 "" fresh
shot todayFresh 17:20 today fresh
shot trendsFresh 17:20 trends fresh
shot fitnessFresh 17:20 bigger fresh
shot overviewFirstWeek 17:20 "" firstWeek
shot overviewLearning 07:20 "" readable
shot overviewLearningEvening 19:20 "" readable
shot overviewWide 07:20 "" readable '"wide" => true'
shot overviewLow 07:20 "" readable '"low" => true'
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
shot fitness 07:20 bigger dashboard
shot fitnessRising 07:20 bigger dashboard '"ageBefore" => 410'
shot fitnessFlat 07:20 bigger dashboard '"ageBefore" => 415'
shot fitnessWideAge 07:20 bigger dashboard '"ageBefore" => 530'
shot fitnessUnread 07:20 bigger trained
shot fitnessSparse 07:20 bigger fitnessSparse
# January through June includes both March and May.
day=2026-06-09 shot fitnessWide 07:20 bigger fitnessWide
shot morning 07:20 morning night
shot 'sleep' 21:25 sleep bedtime
shot sleepRecovery 07:30 morning bedtime
shot sleepToday 13:10 today bedtime
shot sleepTonight 20:45 sleepTonight bedtime
shot sleepHistory 21:25 sleepHistory bedtime
shot windDown 22:00 "" bedtime '"windDown" => true, "autoEvening" => true'
shot windLate 22:54 "" bedtime '"windDown" => true'
shot windSchedule 22:00 "" bedtime '"windDown" => true'
shot windReview 22:00 "" bedtime '"windDown" => true, "windReview" => true, "autoEvening" => true'
shot sleepNoBed 21:25 sleep trained
shot evening 19:20 evening bedtime
shot eveningAfterBed 22:20 evening bedtime
shot eveningLoop 22:20 "" bedtime '"autoEvening" => true'
shot menu 07:20 "" dashboard '"menu" => true'
shot menuRemindOff 07:20 "" dashboard '"menu" => true, "remindOff" => true'
shot todayWaiting 08:20 today trained '"connected" => true'
shot review 07:20 review review
shot reviewSick 07:20 review review '"sickLast" => true'
shot sick 07:20 "" dashboard '"sick" => true'
shot sickToday 19:40 today made '"sick" => true'
shot sickEvening 19:20 evening trained '"sick" => true'
shot sickWeek 17:20 week trained '"sick" => true'
shot suggest 07:20 morning night '"suggest" => true, "top" => 4'
shot glanceSick 07:20 glance trained '"snap" => {"e" => 18, "lo" => 14, "hi" => 22, "pv" => false, "rv" => false, "r" => 41, "sk" => true}'
shot glanceSickEarly 07:20 glance trained '"snap" => {"e" => null, "lo" => 14, "hi" => 22, "pv" => false, "rv" => false, "sk" => true}'
shot glanceSickNoBand 07:20 glance trained '"snap" => {"e" => 18, "lo" => null, "hi" => null, "pv" => null, "rv" => false, "r" => 41, "sk" => true}'
shot glanceSickFull 07:20 glance trained '"snap" => {"e" => 100, "lo" => 14, "hi" => 22, "pv" => false, "rv" => false, "r" => 100, "sk" => true}'
shot reviewGoals 07:20 review review '"focus" => 1'
shot reviewEdit 07:20 review review '"focus" => 1, "editing" => true'
heavy env -u WATCH_DEMO scripts/watch-build.sh raring-app "$device" 2>&1 | tail -1
exit $failed
