#!/usr/bin/env python3
"""Exercise private watch isolation in the pinned watch shell and heavy pool."""
import os
from pathlib import Path
import select
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parent.parent
LAUNCH = [str(ROOT / 'scripts/watch-isolated.sh'), '--private']
PROBE = r'''
import errno
import hashlib
import os
from pathlib import Path
import socket
import subprocess
import sys

host_home, host_net, host_file = sys.argv[1:]
root = Path(os.environ['WATCH_PRIVATE_ROOT'])
home = Path.home()
tmp = Path(os.environ['TMPDIR'])
key = Path(os.environ['CIQ_DEVELOPER_KEY'])
auth = Path(os.environ['XAUTHORITY'])
for path in (home, tmp, key, auth):
    assert path.resolve(strict=True).is_relative_to(root), path
assert home != Path(host_home)
assert root.stat().st_mode & 0o777 == 0o700
assert key.stat().st_mode & 0o777 == 0o600
assert auth.stat().st_mode & 0o777 == 0o600
assert not (home / '.config/raring').exists()
assert not (home / '.cache/raring').is_symlink()
assert not Path(host_file).exists(), 'caller filesystem visible through an absolute path'
escape = tmp / 'outside'
escape.symlink_to(host_file)
assert not escape.exists(), 'caller filesystem visible through a symlink'
for name in ('FAKE_HOST_CREDENTIAL', 'HTTPS_PROXY', 'SSH_AUTH_SOCK', 'PYTHONPATH', 'FAKETIME'):
    assert name not in os.environ, name
assert os.environ['RARING_HEAVY_SLOT'] != 'noslot'
assert Path(os.environ['HEAVY_SLOT']).is_file()
assert Path(os.environ['WATCH_SIM_WAIT_FOR']).is_file()
assert Path(os.environ['CIQ_FAKETIME']).is_file()
assert (home / '.Garmin/ConnectIQ/Devices/fenix9prosolar47mm/simulator.json').is_file()
assert not (home / '.Garmin/ConnectIQ/simulator.ini').exists()
subprocess.run(['openssl', 'pkey', '-inform', 'DER', '-in', key, '-check', '-noout'],
               check=True, stdout=subprocess.DEVNULL)
assert subprocess.run(['xdotool', 'getdisplaygeometry'], capture_output=True).stdout.strip() == b'1280 1024'
unauthenticated = dict(os.environ, XAUTHORITY=str(tmp / 'nonexistent'))
assert subprocess.run(['xdotool', 'getdisplaygeometry'], env=unauthenticated, capture_output=True).returncode != 0
assert os.readlink('/proc/self/ns/net') != host_net
assert socket.if_nameindex() == [(1, 'lo')]
with socket.socket() as server:
    server.bind(('127.0.0.1', 0))
    server.listen()
    with socket.create_connection(server.getsockname(), timeout=2) as peer, server.accept()[0] as connected:
        peer.sendall(b'loopback')
        assert connected.recv(8) == b'loopback'
with socket.socket() as outsider:
    outsider.settimeout(2)
    assert outsider.connect_ex(('192.0.2.1', 80)) == errno.ENETUNREACH
print(root, hashlib.sha256(key.read_bytes()).hexdigest(), flush=True)
'''


class PrivateIsolation(unittest.TestCase):
    def invoke(self, *args, env=None, timeout=30):
        return subprocess.run([*LAUNCH, *args], env=env, text=True, capture_output=True, timeout=timeout)

    def assert_refused(self, *args, env=None):
        result = self.invoke(*args, env=env)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('private watch isolation:', result.stderr)
        self.assertNotIn('child ran', result.stdout + result.stderr)

    def test_rejects_network_and_caller_context_overrides(self):
        child = ['bash', '-c', 'echo child ran']
        self.assert_refused('--network', '--', *child)
        self.assert_refused('--', *child, '--network')
        reversed_flags = subprocess.run([LAUNCH[0], '--network', '--private', '--', *child],
                                        text=True, capture_output=True, timeout=30)
        self.assertNotEqual(reversed_flags.returncode, 0)
        self.assertIn('private watch isolation:', reversed_flags.stderr)
        self.assertNotIn('child ran', reversed_flags.stdout + reversed_flags.stderr)
        for name, value in {
            'CIQ_DEVELOPER_KEY': '/tmp/invented-channel-key.der',
            'CIQ_FAKETIME': '/tmp/invented-host-lib.so',
            'WATCH_PRIVATE_ROOT': '/tmp/invented-private-root',
            'WATCH_SIM_WAIT_FOR': '/tmp/invented-wait-for',
            'HEAVY_SLOT': '/tmp/invented-heavy-slot',
            'WATCH_SIM_ISOLATED': '1',
        }.items():
            with self.subTest(name=name):
                self.assert_refused('--', *child, env=dict(os.environ, **{name: value}))

    def test_refuses_without_watch_shell_or_heavy_pool(self):
        for name in ('RARING_WATCH_SHELL', 'RARING_HEAVY_SLOT'):
            with self.subTest(name=name):
                self.assert_refused('--', 'bash', '-c', 'echo child ran', env=dict(os.environ, **{name: ''}))

    def test_refuses_when_kernel_isolation_is_unavailable(self):
        result = subprocess.run(['enosys', '-s', 'unshare', '-s', 'mount', *LAUNCH,
                                 '--', 'bash', '-c', 'echo child ran'], text=True, capture_output=True, timeout=30)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('bwrap:', result.stderr)
        self.assertNotIn('child ran', result.stdout + result.stderr)

    def test_private_inputs_display_network_and_cleanup(self):
        with tempfile.TemporaryDirectory() as outside:
            host_file = Path(outside, 'invented-host-input')
            host_file.touch()
            env = dict(os.environ, FAKE_HOST_CREDENTIAL='invented', HTTPS_PROXY='http://192.0.2.1',
                       SSH_AUTH_SOCK='/tmp/invented-agent.sock', PYTHONPATH=outside, FAKETIME='invented',
                       TMPDIR=outside, DISPLAY=':9876', XAUTHORITY=str(host_file))
            args = ('--', 'python3', '-c', PROBE, str(Path.home()), os.readlink('/proc/self/ns/net'), str(host_file))
            results = [self.invoke(*args, env=env) for _ in range(2)]
            keys = set()
            for result in results:
                self.assertEqual(result.returncode, 0, result.stderr)
                root, digest = result.stdout.strip().split()
                keys.add(digest)
                self.assertFalse(Path(root).exists(), 'scratch survived exit')
            self.assertEqual(len(keys), 2, 'signing key reused across runs')

    def test_only_fresh_canonical_evidence_can_be_written_outside_scratch(self):
        with tempfile.TemporaryDirectory() as outside:
            dest = Path(outside, 'evidence')
            dest.mkdir()
            alias = Path(outside, 'alias')
            alias.symlink_to(dest, target_is_directory=True)
            child = ['bash', '-c', 'printf "checked\\n" > "$WATCH_PRIVATE_EVIDENCE/result"']
            self.assert_refused('--evidence', str(alias), '--', 'bash', '-c', 'echo child ran')
            self.assert_refused('--evidence', str(alias / '..' / 'evidence'), '--', 'bash', '-c', 'echo child ran')
            result = self.invoke('--evidence', str(dest), '--', *child)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual((dest / 'result').read_text(), 'checked\n')
            self.assert_refused('--evidence', str(dest), '--', 'bash', '-c', 'echo child ran')

    def test_pinned_compiler_and_simulator_share_private_context(self):
        result = self.invoke('--', 'python3', str(Path(__file__).resolve()), '--probe-sdk', timeout=120)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn('Private isolation simulator saw 8', result.stdout)

    def test_failure_and_term_remove_scratch(self):
        result = self.invoke('--', 'bash', '-c', 'echo "$WATCH_PRIVATE_ROOT"; exit 19')
        self.assertEqual(result.returncode, 19, result.stderr)
        self.assertFalse(Path(result.stdout.strip()).exists(), 'scratch survived failure')

        child = 'echo "$WATCH_PRIVATE_ROOT"; exec python3 -c "import signal; signal.pause()"'
        with subprocess.Popen([*LAUNCH, '--', 'bash', '-c', child], text=True, stdout=subprocess.PIPE,
                              stderr=subprocess.PIPE) as process:
            try:
                ready, _, _ = select.select([process.stdout], [], [], 20)
                self.assertTrue(ready, 'child never started')
                root = process.stdout.readline().strip()
                self.assertTrue(root and Path(root).is_dir(), 'missing live scratch')
                process.terminate()
                _, errors = process.communicate(timeout=15)
                self.assertEqual(process.returncode, 143, errors)
                self.assertFalse(Path(root).exists(), 'scratch survived TERM')
            finally:
                if process.poll() is None:
                    process.kill()
                    process.communicate()


def probe_sdk():
    root = Path(os.environ['WATCH_PRIVATE_ROOT'])
    manifest = root / 'manifest.xml'
    source = root / 'Probe.mc'
    jungle = root / 'probe.jungle'
    program = root / 'probe.prg'
    manifest.write_text('''<iq:manifest version="3" xmlns:iq="http://www.garmin.com/xml/connectiq">
<iq:application id="79ccbc5b2c1949dc873762d2be89c3fb" type="watch-app" name="@Strings.AppName"
entry="IsolationProbe" launcherIcon="@Drawables.LauncherIcon" minApiLevel="6.0.0">
<iq:products><iq:product id="fenix9prosolar47mm"/></iq:products>
<iq:languages><iq:language>eng</iq:language></iq:languages>
</iq:application></iq:manifest>''')
    source.write_text('''import Toybox.Application;
import Toybox.System;
import Toybox.WatchUi;
class IsolationProbe extends Application.AppBase {
    function initialize() { AppBase.initialize(); }
    function getInitialView() {
        System.println("Private isolation simulator saw " + System.getClockTime().hour);
        return [new WatchUi.View()];
    }
}''')
    jungle.write_text(f'project.manifest = {manifest}\nbase.resourcePath = {ROOT}/watch/probe/resources\n'
                      f'base.sourcePath = {source}\n')
    subprocess.run(['monkeyc', '-f', jungle, '-d', 'fenix9prosolar47mm', '-y', os.environ['CIQ_DEVELOPER_KEY'],
                    '-o', program], check=True, timeout=60)
    env = dict(os.environ, WATCH_SIM_TIME='2026-12-18 08:00:00',
               WATCH_SIM_READY='^Private isolation simulator saw 8$')
    subprocess.run(['scripts/watch-sim.sh', program, 'fenix9prosolar47mm', root / 'probe.png'], env=env, check=True)
    assert (Path(os.environ['TMPDIR']) / 'com.garmin.connectiq/GARMIN/APPS/MEDIA/PROBE.PRG').is_file()


if __name__ == '__main__':
    if sys.argv[1:] == ['--probe-sdk']:
        probe_sdk()
    else:
        unittest.main()
