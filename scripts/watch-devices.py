#!/usr/bin/env python3
"""Build and test Raring and Raring Face on the supported watches.

Watch shell:
    python3 scripts/watch-devices.py list
    python3 scripts/heavy --memory-gb 3 python3 scripts/watch-devices.py build OUT
    python3 scripts/watch-devices.py test OUT [--all | --devices ID,ID] [--jobs N]

`build` makes the release packages for every supported watch. `test` runs both unit suites in the
simulator on one watch of each screen and button layout, or with --all on every supported watch.
Each suite takes its own heavy slot. A failure is reported by watch and never retried.
"""
import argparse
import json
import os
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from xml.etree import ElementTree

ROOT = Path(__file__).resolve().parent.parent
APPS = ('raring-app', 'raring-face')
# The watches both apps promise. A manifest that drops or adds one fails every run.
SUPPORTED = """
    fenix9prosolar47mm enduro3 enduro4 fenix7 fenix7pro fenix7pronowifi fenix7s fenix7spro fenix7x fenix7xpro
    fenix7xpronowifi fenix8solar47mm fenix8solar51mm fenix9prosolar51mm fr955 fr165 fr165m fr170 fr170m fr265
    fr265s fr57042mm fr57047mm fr965 fr970 venu3 venu3s venu441mm venu445mm vivoactive6 epix2pro42mm
    epix2pro47mm epix2pro51mm fenix843mm fenix847mm fenix943mm fenix947mm fenix9pro43mm fenix9pro47mm
    fenix9pro51mm
""".split()
# Always simulated: the fēnix 9 Pro Solar 47 mm (MIP) and the Forerunner 970 (AMOLED).
ALWAYS = ('fenix9prosolar47mm', 'fr970')
NS = '{http://www.garmin.com/xml/connectiq}'


def products(manifest):
    tree = ElementTree.parse(manifest)
    return [p.get('id') for p in tree.iterfind(f'{NS}application/{NS}products/{NS}product')]


def check_products(listed, where):
    missing = sorted(set(SUPPORTED) - set(listed))
    extra = sorted(set(listed) - set(SUPPORTED))
    if missing or extra or len(listed) != len(set(listed)):
        raise ValueError(f'{where} does not list exactly the {len(SUPPORTED)} supported watches: '
                         f'missing {missing or "none"}, extra {extra or "none"}')


def definition(device, name):
    return json.loads((Path.home() / '.Garmin/ConnectIQ/Devices' / device / name).read_text())


def layout(device):
    """What a watch's screen and buttons look like to the apps: display, width and button names."""
    compiled = definition(device, 'compiler.json')
    keys = [key['id'] for key in definition(device, 'simulator.json')['keys'] if key.get('id')]
    return compiled['displayType'], compiled['resolution']['width'], '+'.join(sorted(keys))


def representatives():
    """The always-simulated watches, then the first listed watch of every other layout."""
    chosen = {layout(device): device for device in ALWAYS}
    for device in SUPPORTED:
        chosen.setdefault(layout(device), device)
    return [device for device in SUPPORTED if device in chosen.values()]


def build(out, devices):
    def one_app(app):
        failed = []
        for device in devices:
            # Each build has its own folder: monkeyc writes intermediates beside its output.
            target = out / device / app
            target.mkdir(parents=True, exist_ok=True)
            log = target / 'build.log'
            with log.open('w') as sink:
                done = subprocess.run(['scripts/watch-build.sh', app, device], stdout=sink, stderr=subprocess.STDOUT,
                                      env={**os.environ, 'WATCH_BUILD_OUT_DIR': str(target)})
            passed = done.returncode == 0 and (target / f'{app.upper()}.prg').is_file()
            print(f'build {app} {device}: {"built" if passed else "FAILED " + str(log)}', flush=True)
            if not passed:
                failed.append(f'{app} {device}')
        return failed

    with ThreadPoolExecutor(len(APPS)) as pool:
        return [failure for failed in pool.map(one_app, APPS) for failure in failed]


def test(out, devices, jobs):
    def one(case):
        app, device = case
        target = out / device / app
        target.mkdir(parents=True, exist_ok=True)
        log = target / 'run.log'
        with log.open('w') as sink:
            done = subprocess.run(['scripts/heavy', '--memory-gb', '4', 'env', f'WATCH_TEST_APP={app}',
                                   'scripts/watch-isolated.sh', 'scripts/watch-face-tests.sh', str(target), device],
                                  stdout=sink, stderr=subprocess.STDOUT)
        summary = re.findall(r'^(?:PASSED|FAILED) \(.*\)$', log.read_text(errors='replace'), re.M)
        passed = done.returncode == 0
        said = summary[-1] if summary else f'no test summary, exit {done.returncode}'
        print(f'test {app} {device}: {said}{"" if passed else " FAILED " + str(log)}', flush=True)
        return None if passed else f'{app} {device}'

    with ThreadPoolExecutor(jobs) as pool:
        return [failure for failure in pool.map(one, [(app, device) for device in devices for app in APPS]) if failure]


def main():
    parser = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    parser.add_argument('command', choices=('list', 'build', 'test'))
    parser.add_argument('out', type=Path, nargs='?')
    which = parser.add_mutually_exclusive_group()
    which.add_argument('--all', action='store_true', help='test every supported watch')
    which.add_argument('--devices', help='comma-separated supported watch IDs, for targeted iteration')
    parser.add_argument('--jobs', type=int, default=6, help='simulator suites side by side')
    args = parser.parse_args()
    for app in APPS:
        check_products(products(ROOT / 'watch' / app / 'manifest.xml'), f'watch/{app}/manifest.xml')
    if args.command == 'list':
        simulated = representatives()
        for device in SUPPORTED:
            print(device, *layout(device), 'routine' if device in simulated else 'full')
        return 0
    if args.out is None:
        parser.error(f'{args.command} needs an output directory')
    if args.devices:
        devices = args.devices.split(',')
        if unknown := sorted(set(devices) - set(SUPPORTED)):
            parser.error(f'not a supported watch: {unknown}')
    elif args.all or args.command == 'build':
        devices = SUPPORTED
    else:
        devices = representatives()
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    if args.command == 'build':
        failed, count = build(out, devices), f'{len(devices) * len(APPS)} builds'
    else:
        failed, count = test(out, devices, args.jobs), f'{len(devices) * len(APPS)} suites'
    print(f'{args.command}: {count} on {len(devices)} watches, {len(failed)} failed'
          + (f': {", ".join(failed)}' if failed else ''), flush=True)
    return 1 if failed else 0


if __name__ == '__main__':
    os.chdir(ROOT)
    try:
        sys.exit(main())
    except ValueError as error:
        sys.exit(str(error))
