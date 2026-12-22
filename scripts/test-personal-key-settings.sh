#!/usr/bin/env bash
# Offline checks for scripts/personal-key-settings: the file reads back through
# the key check's own parser, refusals write nothing, the file is private from
# its creation, and the key never reaches the terminal. Every key here is
# invented at run time.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
script=$here/personal-key-settings
scratch=$("$here/scratch-dir.sh" raring-test-key-settings)
trap 'rm -rf -- "$scratch"' EXIT

fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }

key=$(python3 -c 'import secrets; print("42-lab-" + secrets.token_hex(18) + "-_~.Z")')
[[ -x $script ]] || fail "scripts/personal-key-settings is missing or not executable"

# run NAME KEY: feeds the key from a pipe, as when stdin is not a terminal.
run() {
  local name=$1
  printf '%s\n' "$2" | "$script" "$scratch/$name.SET" >"$scratch/$name.out" 2>"$scratch/$name.err"
}
silent() {
  if grep -qF -- "$2" "$scratch/$1.out" "$scratch/$1.err"; then fail "$1 printed the key"; fi
}
refused() {
  local name=$1
  if run "$name" "$2"; then fail "$name: accepted $3"; fi
  [[ ! -e $scratch/$name.SET ]] || fail "$name: wrote a file for $3"
  [[ -s $scratch/$name.err ]] || fail "$name: refused without saying why"
  [[ -z $2 ]] || silent "$name" "$2"
}

# A correct file reads back to exactly the key, mode 0600 even under a
# permissive umask.
( umask 000; run good "$key" ) || fail "a correct key was refused"
[[ $(stat -c %a "$scratch/good.SET") == 600 ]] || fail "the file is not mode 0600"
silent good "$key"
KEY=$key SET=$scratch/good.SET python3 -I -B - "$here/watch-personal-key-check.py" <<'PY'
import importlib.util, os, sys
spec = importlib.util.spec_from_file_location('key_check', sys.argv[1])
check = importlib.util.module_from_spec(spec)
spec.loader.exec_module(check)
with open(os.environ['SET'], 'rb') as file:
    value = check.setting_value(file.read())
assert value == os.environ['KEY'].encode(), 'round trip differs'
PY

# The app treats 265 characters or more as possibly cut off, so 264 is the longest.
longest=$(python3 -c 'print("k" * 264)')
run longest "$longest" || fail "a 264-character key was refused"

refused empty '' 'an empty key'
refused spaced 'a b' 'a key with a space'
refused accented "caf$(printf '\303\251')-key" 'a non-ASCII key'
over=$(python3 -c 'print("k" * 265)')
refused over "$over" 'a 265-character key'

# A symlink in the output's place is refused, and what it points at is left alone.
printf 'untouched\n' >"$scratch/target"
ln -s "$scratch/target" "$scratch/link.SET"
if run link "$key"; then fail "a symlink output was accepted"; fi
[[ $(cat "$scratch/target") == untouched ]] || fail "a symlink's target was written"
# A missing folder is a plain message, with no traceback.
if "$script" "$scratch/nowhere/x.SET" </dev/null >"$scratch/nowhere.out" 2>"$scratch/nowhere.err"; then
  fail "a missing folder was accepted"
fi
grep -q 'create it first' "$scratch/nowhere.err" || fail "a missing folder gave no plain message"
! grep -q Traceback "$scratch/nowhere.err" || fail "a missing folder gave a traceback"

# On a terminal the key is typed hidden. Where echo can't be controlled getpass would fall back to
# echoing it with a warning; the script must refuse, before it reads the key and writing nothing.
# The child has no controlling terminal (a new session), so getpass uses the pseudo-terminal on
# stdin. `broken` makes its echo control fail, as on a terminal that can't hide input.
pty_run() { # NAME broken|working
  KEY=$key OUT=$scratch/$1.SET BROKEN=$2 SCRIPT=$script python3 -I -B - <<'PY'
import os, pty, select, subprocess, sys, termios, tty
master, slave = pty.openpty()
attrs = termios.tcgetattr(slave)
attrs[3] &= ~termios.ECHO  # what the child prints is all that shows on the master
termios.tcsetattr(slave, termios.TCSANOW, attrs)
child = '''
import os, runpy, sys, termios
if os.environ["BROKEN"] == "broken":
    def refuse(fd):
        raise termios.error(25, "echo control is not available")
    termios.tcgetattr = refuse
sys.argv = [os.environ["SCRIPT"], os.environ["OUT"]]
runpy.run_path(os.environ["SCRIPT"], run_name="__main__")
'''
process = subprocess.Popen([sys.executable, '-I', '-B', '-c', child], stdin=slave, stdout=slave, stderr=slave,
                           start_new_session=True, env={**os.environ, 'PYTHONPATH': ''})
os.close(slave)
shown = b''
typed = False
while True:
    ready, _, _ = select.select([master], [], [], 20)
    if not ready:
        process.kill()
        sys.exit('script did not finish')
    try:
        chunk = os.read(master, 4096)
    except OSError:
        break
    if not chunk:
        break
    shown += chunk
    # Typed once the prompt is up: a hidden prompt discards what was typed ahead of it.
    if b'typing is hidden' in shown and not typed:
        typed = True
        os.write(master, os.environ['KEY'].encode() + b'\n')
code = process.wait()
sys.stdout.write(f'{code}\n')
sys.stdout.write('key shown\n' if os.environ['KEY'].encode() in shown else 'key hidden\n')
sys.stdout.write(shown.decode(errors='replace'))
PY
}
broken=$(pty_run ptybroken broken)
[[ $(sed -n 1p <<<"$broken") != 0 ]] || fail "a terminal that can't hide the key was accepted"
[[ $(sed -n 2p <<<"$broken") == 'key hidden' ]] || fail "a terminal that can't hide the key showed it"
[[ ! -e $scratch/ptybroken.SET ]] || fail "a terminal that can't hide the key still wrote a file"
grep -q 'cannot hide' <<<"$broken" || fail "a terminal that can't hide the key gave no plain message"
! grep -q Traceback <<<"$broken" || fail "the refusal gave a traceback"
working=$(pty_run ptyworking working)
[[ $(sed -n 1p <<<"$working") == 0 ]] || fail "a terminal that hides the key was refused: $working"
[[ -s $scratch/ptyworking.SET ]] || fail "a terminal that hides the key wrote no file"

# An existing file is never overwritten.
before=$(sha256sum <"$scratch/good.SET")
if run good "$longest"; then fail "an existing file was overwritten"; fi
[[ $(sha256sum <"$scratch/good.SET") == "$before" ]] || fail "the existing file was changed"
printf 'OK personal-key-settings\n'
