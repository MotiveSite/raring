#!/usr/bin/env python3
"""Check that the release app survives its timed background passes once it is closed.

Watch shell, heavy pool:
    python3 scripts/watch-closed-pass.py [--device DEVICE] [--prg PRG] [--runs N] [--jobs N] [EVIDENCE_DIR]

Each run installs the release build in a fresh simulator, lets the pass that runs while the app is open
finish, closes the app with Back and waits for the next timed pass. A service crash, or no timed pass after
closing, fails the check and is never retried: paged code once ended most closed passes with "File Read
Error", which no test build or image-size check showed. The runs are independent and mostly wait on the
simulated clock, so --jobs of them run side by side, each in its own sandbox. --prg checks an already built
package instead of building this checkout.
"""
import argparse
import importlib
import json
import os
import re
import shutil
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from tempfile import TemporaryDirectory
from time import monotonic

ROOT = Path(__file__).resolve().parent.parent
DEVICES = ('fr970', 'fenix9prosolar47mm')
NAME = 'RARING-APP'
# Ten simulated minutes before an hour, thirty times faster than real: the second pass lands in the next hour.
CLOCK = '@2026-12-08 15:50:00 x30'
# Longer than a simulated hour (120 s): a slow start can leave the next hourly RUN line a whole hour away.
NEXT_HOUR_TIMEOUT = 150
# Starts that ran the app but could not be judged, and starts whose connection was refused so it never ran.
STARTS = 3
REFUSED_STARTS = 10


def wait_for(log, pattern, pid, seconds):
    """Whether `log` showed a line matching `pattern` before the process ended or the time ran out."""
    return subprocess.run([os.environ['WATCH_SIM_WAIT_FOR'], '--log', str(log), '--until', pattern, '--pid', str(pid),
                           '--timeout', str(seconds)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0


class NotJudged(Exception):
    """The app was not closed between its two passes, and nothing crashed: the run says nothing about the package."""


class Refused(Exception):
    """The simulator refused the connection, so the app never ran."""


def one_run(key_check, run_dir, prg, device, evidence):
    apps = run_dir / 'com.garmin.connectiq/GARMIN/APPS'
    for folder in ('DATA', 'MEDIA', 'SETTINGS', 'LOGS'):
        shutil.rmtree(apps / folder, ignore_errors=True)
    log = apps / 'LOGS' / f'{NAME}.TXT'
    log.parent.mkdir(parents=True)
    log.touch()
    env = {**os.environ, 'TMPDIR': str(run_dir), 'FAKETIME': CLOCK}
    sim_env = {**env, 'LD_PRELOAD': os.environ['CIQ_FAKETIME']}
    keys = json.loads((Path.home() / f'.Garmin/ConnectIQ/Devices/{device}/simulator.json').read_text())['keys']
    back = next(key['location'] for key in keys if key['id'] == 'esc')

    def crash():
        found = sorted(log.parent.glob('CIQ_LOG*'))
        for path in found:
            shutil.copyfile(path, evidence.with_suffix(f'.{path.name}'))
        text = ' '.join(path.read_text(errors='replace') for path in found)
        error = re.search(r'Error: (.*)', text)
        return (error[1].strip() if error else 'crash log without an error line') if found else None

    try:
        with evidence.with_suffix('.sdk.log').open('wb') as sdk, evidence.with_suffix('.app.log').open('wb') as console, \
                key_check.process(['simulator'], env=sim_env, cwd=run_dir, stdout=sdk) as sim:
            key_check.wait_for_listener(sim)
            with key_check.process(['monkeydo', str(prg), device], env=env, cwd=run_dir, stdout=console) as app:
                # The reminder's result is the last line of a pass, so the one that runs while open is over.
                if not wait_for(log, '^REMIND ', app.pid, 60):
                    if crash() is not None:
                        return f'crashed while open: {crash()}'
                    if not log.stat().st_size and b'Unable to connect to simulator.' in \
                            evidence.with_suffix('.app.log').read_bytes():
                        raise Refused()
                    raise NotJudged('no pass while the app was open')
                window = key_check.simulator_window()
                subprocess.run(['xdotool', 'mousemove', '--window', window, str(1 + back['x'] + back['width'] // 2),
                                str(26 + back['y'] + back['height'] // 2), 'click', '1'], check=True, timeout=10)
                app.wait(timeout=20)
                # A crash log that is already there cannot be the closed pass's.
                if crash() is not None:
                    return f'crashed while open or closing: {crash()}'
                # Read once the app has exited: a pass logged while it was open or closing is not a closed pass.
                before = log.read_bytes()
                opened = re.findall(rb'^RUN at=(\d+)', before, re.M)
                if len(opened) != 1:
                    raise NotJudged('the next hour began before the app closed')
                # The collector logs RUN once an hour, so the next one is a timed pass in the next hour.
                wait_for(log, rf'^RUN at=(?!{opened[0].decode()}\b)', sim.pid, NEXT_HOUR_TIMEOUT)
                # Asked now: the simulator can also end during the wait for a crash log.
                ended = sim.poll() is not None
                # A crash late in a pass is written after its first line: give it five more simulated minutes.
                wait_for(log.parent / 'CIQ_LOG.YML', '^Error', sim.pid, 10)
                if crash() is not None:
                    return f'crashed closed: {crash()}'
                if b'RUN at=' not in log.read_bytes()[len(before):]:
                    why = 'the simulator ended' if ended else f'the {NEXT_HOUR_TIMEOUT} s wait ran out'
                    return f'no timed pass after closing, {why} (rerun on a quiet host to tell a busy host from a real fault)'
                return 'passed'
    except (key_check.SimulatorNotStarted, key_check.Failure, subprocess.SubprocessError) as error:
        if crash() is not None:
            return f'crashed: {crash()}'
        raise NotJudged(type(error).__name__) from error
    finally:
        if log.exists():
            shutil.copyfile(log, evidence.with_suffix('.watch.log'))


def inside(device, run):
    """One run in its private simulator: the package arrives on standard input."""
    sys.path.insert(0, str(ROOT / 'scripts'))
    key_check = importlib.import_module('watch-personal-key-check')
    root = importlib.import_module('watch-personal-check').private_root()
    out = Path(os.environ.get('WATCH_PRIVATE_EVIDENCE', root / 'evidence'))
    out.mkdir(exist_ok=True)
    (Path.home() / '.Garmin/ConnectIQ/simulator.ini').write_text('Glance=0\nUseHttpsRequirements=0\n')
    run_dir = root / 'tmp/drive'
    run_dir.mkdir()
    prg = run_dir / f'{NAME}.prg'
    prg.write_bytes(sys.stdin.buffer.read())
    starts = refused = 0
    while True:
        try:
            result = one_run(key_check, run_dir, prg, device, out / f'{run:02d}-{starts + refused}')
            break
        except Refused:
            refused += 1
            print(f'run {run}: connection refused, the app never ran ({refused} of {REFUSED_STARTS})', flush=True)
            if refused == REFUSED_STARTS:
                result = f'not judged, {refused} connections refused'
                break
        except NotJudged as error:
            starts += 1
            print(f'run {run}: not judged, {error} ({starts} of {STARTS})', flush=True)
            if starts == STARTS:
                result = f'not judged in {starts} starts'
                break
    print(f'run {run}: {result}', flush=True)
    return 0 if result == 'passed' else 1


def sandbox(prg, device, run, evidence):
    """Runs `inside` for one run in its own sandbox and returns that run's result."""
    command = [str(ROOT / 'scripts/watch-isolated.sh'), '--private']
    if evidence:
        folder = evidence / f'run-{run:02d}'
        folder.mkdir(exist_ok=True)
        command += ['--evidence', str(folder)]
    command += ['--', 'python3', str(Path(__file__).resolve()), '--inside', '--device', device, '--run', str(run)]
    with prg.open('rb') as package:
        done = subprocess.run(command, stdin=package, stdout=subprocess.PIPE, text=True)
    print(done.stdout, end='', flush=True)
    last = (done.stdout.splitlines() or [''])[-1]
    passed = last == f'run {run}: passed'
    # A pass needs both the line and a clean exit; anything else than a judged failure names the exit status.
    if passed and done.returncode == 0:
        return 'passed'
    if not passed and done.returncode == 1 and last.startswith(f'run {run}: '):
        return last.removeprefix(f'run {run}: ')
    return f'the sandbox exited {done.returncode}'


def main():
    parser = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    parser.add_argument('--device', choices=DEVICES, default=DEVICES[0])
    parser.add_argument('--prg', type=Path, help='a built package to check instead of this checkout')
    parser.add_argument('--runs', type=int, default=10)
    parser.add_argument('--jobs', type=int, default=5, help='runs side by side')
    parser.add_argument('--inside', action='store_true', help=argparse.SUPPRESS)
    parser.add_argument('--run', type=int, help=argparse.SUPPRESS)
    parser.add_argument('evidence', type=Path, nargs='?')
    args = parser.parse_args()
    if args.inside:
        return inside(args.device, args.run)
    if args.runs < 1 or args.jobs < 1:
        parser.error('--runs and --jobs must be at least 1')
    with TemporaryDirectory(prefix='closed-pass-') as scratch:
        prg = args.prg
        if prg is None:
            subprocess.run([str(ROOT / 'scripts/watch-build.sh'), 'raring-app', args.device], check=True,
                           env={**os.environ, 'WATCH_BUILD_OUT_DIR': scratch})
            prg = Path(scratch) / f'{NAME}.prg'
        evidence = args.evidence.resolve() if args.evidence else None
        if evidence:
            evidence.mkdir(parents=True, exist_ok=True)
        with ThreadPoolExecutor(args.jobs) as pool:
            results = list(pool.map(lambda run: sandbox(prg, args.device, run, evidence), range(args.runs)))
    passed = results.count('passed')
    failed = ''.join(f'; run {run}: {result}' for run, result in enumerate(results) if result != 'passed')
    print(f'closed pass on {args.device}: {passed} of {args.runs} runs passed{failed}', flush=True)
    return 0 if passed == args.runs else 1


if __name__ == '__main__':
    os.chdir(ROOT)
    sys.exit(main())
