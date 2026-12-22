#!/usr/bin/env python3
"""Raring Face design comparisons, simulator-only (run in nix develop .#watch)."""
import json
import os
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / '.data/watch-column'
SHIFT = 6
OUT.mkdir(parents=True, exist_ok=True)


def run(*args, **kw):
    return subprocess.run([str(a) for a in args], cwd=ROOT, check=True, **kw)


states = {
    'normal': (15, 42, 28, 74, 58, 55, 69, 28, 105, 64, 6420, 12),
    'red': (8, 14, 28, 22, 9, 18, 32, 67, 50, 78, 1210, 12),
    'over': (19, 27, 28, 81, 88, 62, 76, 71, 190, 96, 14212, 12),
    'missing': (6, 5, 28, None, None, None, None, None, None, None, None, None),
    'extreme': (23, 58, 30, 100, 100, 70, 84, 100, 615, 172, 18412, 24),
}


def scalar(value):
    return 'null' if value is None else str(value)


def fixture(theme, h12, state, variant=None):
    h, minute, day, rec, exe, lo, hi, level, stress, hr, steps, batt = states[state]
    snap = ('{"v" => 1, "r" => %s, "e" => %s, "lo" => %s, "hi" => %s, "stress" => %s, "age" => 0%s}' %
        (scalar(rec), scalar(exe), scalar(lo), scalar(hi), scalar(stress),
         ', "prov" => true' if variant == 'prov-band' else ', "rp" => true' if variant == 'prov-rec' else ''))
    if variant == 'calibrating':
        snap = snap.replace('"r" => ' + scalar(rec), '"r" => null')
    if variant == 'stale':
        snap = snap.replace('"age" => 0', '"age" => 100000')
    return ('{"cfg" => {"style" => "column", "slots" => ["hr", "steps", "battery"], "theme" => "%s"}, '
            '"clock" => [%d, %d, "WED", %d], "h24" => %s, '
            '"n" => {18 => %s, 2 => %s, "bd" => %s, "sn" => %s}, "snap" => %s}' %
            (theme, h, minute, day, 'false' if h12 else 'true', scalar(hr), scalar(steps), scalar(batt), scalar(level), snap))


def shot(theme, hour, state, variant=None):
    tag = f'{theme}-{hour}-{state}' + (f'-{variant}' if variant else '')
    png = OUT / (tag + '.png')
    env = dict(os.environ, WATCH_DEMO=fixture(theme, hour == '12', state, variant))
    with (OUT / (tag + '.build.log')).open('w') as log:
        run('scripts/watch-build.sh', 'raring-face', 'fenix9prosolar47mm', env=env, stdout=log, stderr=subprocess.STDOUT)
    env.pop('WATCH_DEMO')
    env['WATCH_SIM_CROP'] = '1'
    for attempt in range(3):
        with (OUT / (tag + '.sim.log')).open('w') as log:
            run('scripts/watch-isolated.sh', 'scripts/watch-sim.sh',
                'watch/build/fenix9prosolar47mm/RARING-FACE.prg', 'fenix9prosolar47mm', png, '12',
                env=env, stdout=log, stderr=subprocess.STDOUT)
        if 'Encountered an app crash' in (OUT / (tag + '.sim.log')).read_text():
            raise RuntimeError(f'{tag}: simulator crashed')
        colors = int(run('magick', png, '-format', '%k', 'info:', capture_output=True, text=True).stdout)
        if colors > 2:
            break
    else:
        raise RuntimeError(f'{tag}: simulator capture was blank three times')
    return png


def compare(ref_dir, theme, hour, state):
    tag = f'{theme}-{hour}-{state}'
    ref = ref_dir / (tag + '.png')
    actual = OUT / (tag + '.png')
    diff = OUT / ('diff-' + tag + '.png')
    # Count only native panel pixels; the square canvas includes a bezel that
    # the simulator and browser reference paint differently.
    # The face sits SHIFT px left of the v3a frames; roll the frame to match
    # and count only pixels inside the panel in both positions.
    def rgb(path, *pre):
        raw = run('magick', path, *pre, '-depth', '8', 'rgb:-', capture_output=True).stdout
        assert len(raw) == 260 * 260 * 3, path
        return raw
    a, b = rgb(ref, '-roll', f'-{SHIFT}+0'), rgb(actual)
    count = sum(a[j:j+3] != b[j:j+3]
                for y in range(260) for x in range(260)
                if max(x - 130, x + SHIFT - 130, key=abs) ** 2 + (y - 130) ** 2 <= 130 ** 2
                for j in (3 * (y * 260 + x),))
    # Preserve the actual difference inside the panel, mask only the bezel.
    run('magick', '(', ref, '-roll', f'-{SHIFT}+0', ')', actual, '-compose', 'difference', '-composite',
        '(', '-size', '260x260', 'xc:black', '-fill', 'white', '-draw', 'circle 130,130 130,0', ')',
        '-alpha', 'off', '-compose', 'multiply', '-composite', diff)
    montage = OUT / ('compare-' + tag + '.png')
    run('magick', ref, actual, diff, '+append', montage)
    print(f'{tag}: {count} {montage.relative_to(ROOT)}', flush=True)
    return count


if __name__ == '__main__':
    if not (reference_dir := os.environ.get('WATCH_COLUMN_REFERENCE_DIR')):
        raise SystemExit('Set WATCH_COLUMN_REFERENCE_DIR to the column reference images')
    ref_dir = Path(reference_dir).expanduser().resolve()
    results = {}
    for theme in ('dark', 'light'):
        for hour in ('12', '24'):
            for state in states:
                shot(theme, hour, state)
                results[f'{theme}-{hour}-{state}'] = compare(ref_dir, theme, hour, state)
    for variant in ('prov-band', 'prov-rec', 'calibrating', 'stale'):
        shot('dark', '24', 'normal', variant)
    (OUT / 'mismatches.json').write_text(json.dumps(results, indent=2) + '\n')
