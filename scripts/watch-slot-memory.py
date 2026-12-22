#!/usr/bin/env python3
"""Measure slot-view peak in the watch-face heap (not the watch-app harness).

Run through scripts/watch-isolated.sh: scripts/watch-slot-memory.py [column] [out-dir]
The probe renders a SlotView during a real watch-face full update.
"""
import os
import re
from pathlib import Path
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
STYLE = sys.argv[1] if len(sys.argv) > 1 else 'column'
VARIANT = os.environ.get('WATCH_SLOT_VARIANT', 'default')
assert STYLE == 'column', 'Raring Face is the only face'
assert VARIANT == 'default', 'The retired style probes no longer apply'
out = (ROOT / (sys.argv[2] if len(sys.argv) > 2 else f'.data/slot-memory-{STYLE}')).resolve()
source = out / 'source'
source.mkdir(parents=True, exist_ok=True)
for src in (ROOT / 'watch/raring-face/source').glob('*.mc'):
    content = src.read_text()
    if src.name == 'App.mc':
        old = '        var m = Face.model(dc);'
        assert content.count(old) == 1
        content = content.replace(old, '        var slotProbe = new SlotView();\n'
            '        slotProbe.onUpdate(dc);\n'
            '        return;\n' + old)
    (source / src.name).write_text(content)
edge_slots = '["rtime", "bb", "weather", "alt"]' if VARIANT == 'more' else '["hr", "bb", "weather", "alt"]'
stress = 'false' if VARIANT == 'stress-off' else 'true'
(source / 'BuildInfo.mc').write_text('''import Toybox.Lang;
const BUILD_ID = "slot-memory-probe (never install)";
var DEMO as Dictionary or Null = {"cfg" => {"style" => "''' + STYLE + '''", "theme" => "dark",
    "edge" => ''' + edge_slots + ''', "slots" => ["hr", "steps", "battery"],
    "stress" => ''' + stress + ''', "temp" => "C", "batt" => "days"},
    "snap" => {"v" => 1, "r" => 67, "e" => 68, "stress" => 210, "lo" => 50, "hi" => 70},
    "n" => {18 => 72, 23 => 64, 2 => 8400, 8 => 0, 38 => 12, 21 => 1080, "bd" => 18, "sn" => 72}};
''')
(out / 'slot.jungle').write_text(f'project.manifest = {ROOT}/watch/raring-face/manifest.xml\nbase.sourcePath = {source};{ROOT}/watch/shared\nbase.resourcePath = {ROOT}/watch/raring-face/resources\n')
device = 'fenix9prosolar47mm'
prg = out / 'slot.prg'
with (out / 'build.log').open('w') as log:
    subprocess.run(['monkeyc', '-f', str(out / 'slot.jungle'), '-d', device, '-y', os.environ['CIQ_DEVELOPER_KEY'], '-o', str(prg)], stdout=log, stderr=subprocess.STDOUT, check=True)
with (out / 'sim.log').open('w') as log:
    subprocess.run([str(ROOT / 'scripts/watch-sim.sh'), str(prg), device, str(out / 'slot.png'), '15'], stdout=log, stderr=subprocess.STDOUT, check=True)
lines = (out / 'sim.log').read_text().splitlines()
for line in lines:
    if 'slot view ' in line or 'free=' in line:
        print(line)
samples = [int(m.group(2)) for line in lines if (m := re.search(r'slot view (edge|column) used=\d+ free=(\d+)', line))]
assert samples, 'slot view did not render'
print(f'{STYLE} {VARIANT} slot-view minimum free: {min(samples)} B ({min(samples) / 1024:.2f} KiB)')
if min(samples) < 24 * 1024:
    print('Below 24 KiB target (reported, not a memory gate)')
