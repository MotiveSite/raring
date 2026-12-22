#!/usr/bin/env python3
"""Offline test of what the Connect IQ simulator keeps when a numbered settings save is interrupted.

Run from the Raring checkout on a managed dev host:

  nix develop .#watch -c scripts/heavy --memory-gb 3 python3 scripts/watch-settings-probe.py OUTPUT_DIR

OUTPUT_DIR must not exist. A passing run leaves only OUTPUT_DIR/results.json: a
sanitized report of labels, counts and booleans. A failing run exits nonzero
with a case and a reason code and leaves no report. The command takes no key,
settings file, profile or network target; every input is invented per run.

What it does, with a separate permissionless test app (watch/settings-probe/,
its own UUID, one empty-default password setting), built only in a private
scratch tree so the normal app and face builds never discover it:

  * cold deliveries of a numbered save through the real Application.Properties
    and Application.Storage APIs: a stale number, a matching 264-character
    value (accepted once, intact, with no input between launch and the local
    counter), redelivery after exit, and the same bytes restored twice under
    two origin labels, which the app cannot tell apart;
  * parser cases for a short or non-ASCII-digit prefix, an empty or malformed
    suffix and lengths 265 and 266 (a synthetic cap, not a platform limit);
  * the simulator killed with SIGKILL at three observed write boundaries (a)
    consumption acknowledged before clear, (b) empty readback before the
    counter, (c) complete new record read back, reporting what stayed on disk,
    what a fresh process recovered and that replaying the original save
    cannot call the counter again;
  * three expected-failure subcases (an escaping path, a child that exits
    before its stop marker, a wrong record after restart) that must each fail
    for their own reason before the outer command can pass.

Isolation: a private 0700 workspace holds the HOME, TMPDIR (the SDK's drive),
XDG directories, a disposable RSA-4096 developer key and a private Xvfb with
cookie authentication; each simulator runs in its own loopback-only user and
network namespace with no route out. The workspace is removed on completion
and on handled failures.

Simulator install quirk: the simulator re-encrypts the installed executable
on every install, and some installs delete the app's settings and data when the
next build is installed over them. A launch is repeated from a fresh install
only if the stored record was still on disk before the launch and the app then
finds nothing; a record missing on disk before the launch fails the case. The
report counts these resets per case in installs_that_reset_state. A simulator
that crashes before it listens is started again, up to 4 tries, and counted in
simulator_start_retries; if all fail the display is replaced once
(display_restarts). Expect
about 17 to 25 launches and 4 to 8 minutes; the deadline is 20 minutes.

Limits: this is the simulator reading the foreground-only probe in
AppBase.onStart, a simulated cold delivery. It is not a phone settings
callback, the Garmin writer, the phone proxy, secure storage, durable erasure
or a safe key length, and says nothing about real hardware. Residue on disk is
a finding for the real Store-linked preflight, not a pass for it.
"""
import argparse
import dataclasses
import errno
import hashlib
import json
import os
import pwd
import re
import secrets
import select
import shutil
import signal
import socket
import stat
import string
import struct
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PROBE = ROOT / 'watch/settings-probe'
DEVICE = 'fenix9prosolar47mm'
PACKAGE = 'SPROBE'
PROBE_ID = '4f478af13b424c6f98625cd5bb20e4f8'
SETTING_KEY = 'transfer'
LISTEN_PORT = 1234
RUN_SECONDS = 20 * 60
RESET_RETRIES = 6
START_TRIES = 4
MARKER_SECONDS = 90
EXIT_SECONDS = 90
CLEANUP_SECONDS = 15
LENGTH_CAP = 265
VISIBLE = ''.join(chr(c) for c in range(0x21, 0x7F))
SET_MAGIC = bytes.fromhex('abcdabcd')
SET_FOOTER = bytes.fromhex('da7ada7a')
# Only these names reach the simulator and compiler; display, authority,
# Wayland, D-Bus, XDG runtime and SSH-agent variables are never inherited.
ENV_ALLOWED = ('PATH', 'LANG', 'LC_ALL', 'TZ')
STOPS = {
    'A': 'consumption acknowledged before clear',
    'B': 'empty foreground readback before counter and commit',
    'C': 'complete new record written and read back',
}
STOP_COUNTER = {'A': 0, 'B': 0, 'C': 1}
STOP_RECORD = {'A': 'old', 'B': 'old', 'C': 'new'}
STOP_EVENTS = {
    'A': ['consumed'],
    'B': ['consumed', 'cleared'],
    'C': ['consumed', 'cleared', 'check', 'counter-call', 'record written'],
}
PARSER_CASES = {
    'valid': (264, 'VALID', 1, 0, 1),
    'short-prefix': (264, 'BAD_PREFIX', 0, 1, 0),
    'non-ascii-digit-prefix': (264, 'BAD_PREFIX', 0, 1, 0),
    'empty-suffix': (8, 'EMPTY_SUFFIX', 0, 0, 0),
    'malformed-suffix': (264, 'MALFORMED_SUFFIX', 0, 0, 0),
    'length-265': (265, 'OVERSIZE', 0, 0, 0),
    'length-266': (266, 'OVERSIZE', 0, 0, 0),
}


class SimulatorReset(Exception):
    """The simulator reinstalled the app on launch and dropped its stored state."""


class ProbeFailure(Exception):
    """A failed check, named only by a case label and a fixed reason code."""

    def __init__(self, case, reason):
        super().__init__(f'{case}: {reason}')
        self.case = case
        self.reason = reason


def expect(ok, case, reason):
    if not ok:
        raise ProbeFailure(case, reason)


# ---------------------------------------------------------------- waiting

def pidfd_of(pid):
    try:
        return os.pidfd_open(pid)
    except ProcessLookupError:
        return None


def wait_until(predicate, fds, seconds, tick_ms=50):
    """Wait for predicate() or for any pidfd in fds to become readable.

    Used where the SDK gives no signal (its listener opening and closing): the
    poll interval is only a re-check, and a child exiting wakes it at once.
    Returns 'ready', 'exited' or 'timeout'.
    """
    poller = select.poll()
    for fd in fds:
        poller.register(fd, select.POLLIN)
    end = time.monotonic() + seconds
    while True:
        if predicate():
            return 'ready'
        left = end - time.monotonic()
        if left <= 0:
            return 'timeout'
        if poller.poll(min(tick_ms, left * 1000)):
            return 'ready' if predicate() else 'exited'


def wait_exit(proc, seconds):
    """Reap a direct child within the deadline; None if it is still running."""
    fd = pidfd_of(proc.pid)
    try:
        if fd is not None:
            poller = select.poll()
            poller.register(fd, select.POLLIN)
            poller.poll(seconds * 1000)
    finally:
        if fd is not None:
            os.close(fd)
    return proc.poll()


# ---------------------------------------------------------------- processes

def proc_stat(pid):
    """(state, pgrp, session) from /proc, or None if the process is gone."""
    try:
        text = Path(f'/proc/{pid}/stat').read_text()
    except (FileNotFoundError, ProcessLookupError, PermissionError):
        return None
    fields = text[text.rindex(')') + 2:].split()
    return fields[0], int(fields[2]), int(fields[3])


def live_in_session(sid):
    """Pids in a session that are not dead; zombies are only unreaped corpses."""
    live = []
    for entry in os.scandir('/proc'):
        if not entry.name.isdigit():
            continue
        stat = proc_stat(int(entry.name))
        if stat and stat[2] == sid and stat[0] not in ('Z', 'X'):
            live.append(int(entry.name))
    return live


def drain_session(sid, seconds):
    """Wait for every live process of a session to exit; True if none remain."""
    end = time.monotonic() + seconds
    while True:
        live = live_in_session(sid)
        if not live:
            return True
        fds = [fd for fd in map(pidfd_of, live) if fd is not None]
        try:
            left = end - time.monotonic()
            if left <= 0:
                return False
            if fds:
                poller = select.poll()
                for fd in fds:
                    poller.register(fd, select.POLLIN)
                poller.poll(left * 1000)
        finally:
            for fd in fds:
                os.close(fd)


def listening_ports():
    ports = set()
    for name in ('tcp', 'tcp6'):
        try:
            lines = Path(f'/proc/net/{name}').read_text().splitlines()[1:]
        except FileNotFoundError:
            continue
        for line in lines:
            fields = line.split()
            if len(fields) > 3 and fields[3] == '0A':
                ports.add(int(fields[1].rsplit(':', 1)[1], 16))
    return ports


def network_isolation():
    """Loopback only: no other interface, no route, no way to reach a host."""
    interfaces = [line.split(':')[0].strip() for line in Path('/proc/net/dev').read_text().splitlines()[2:]]
    routes = Path('/proc/net/route').read_text().splitlines()[1:]
    v6 = Path('/proc/net/ipv6_route').read_text().splitlines() if Path('/proc/net/ipv6_route').exists() else []
    v6_devices = {line.split()[-1] for line in v6 if line.split()}
    probe = socket.socket()
    try:
        probe.settimeout(2)
        probe.connect(('192.0.2.1', 9))
        unreachable = False
    except OSError as error:
        unreachable = error.errno == errno.ENETUNREACH
    finally:
        probe.close()
    return {'only_loopback': interfaces == ['lo'] and v6_devices <= {'lo'}, 'no_routes': not routes,
            'external_unreachable': unreachable}


# ---------------------------------------------------------------- values

@dataclasses.dataclass(frozen=True)
class Invented:
    """The invented numbered save: two attempt numbers and a 256-character suffix."""
    number_old: str
    number_new: str
    suffix: str

    @classmethod
    def generate(cls):
        rng = secrets.SystemRandom()
        numbers = set()
        while len(numbers) < 2:
            numbers.add('0' + ''.join(rng.choice(string.digits) for _ in range(7)))
        old, new = sorted(numbers)
        suffix = rng.choice(string.digits) + ''.join(rng.choice(VISIBLE) for _ in range(255))
        return cls(old, new, suffix)

    def value(self, kind):
        return (self.number_new if kind == 'current' else self.number_old) + self.suffix

    def secrets(self):
        """Every string that must never appear in anything published."""
        values = [self.number_old, self.number_new, self.suffix, self.suffix[-24:],
                  self.value('current'), self.value('stale')]
        return values + [v.encode(enc).decode('latin-1') for v in values for enc in ('utf-16-le', 'utf-16-be')]


def mc_string(text):
    return '"' + text.replace('\\', '\\\\').replace('"', '\\"') + '"'


@dataclasses.dataclass(frozen=True)
class Build:
    name: str
    role: str
    stop: str = ''
    fault: str = ''
    seed: str = 'current'

    def config(self, invented):
        number = invented.number_new if self.seed == 'current' else invented.number_old
        constants = {'ROLE': self.role, 'STOP': self.stop, 'FAULT': self.fault, 'SEED_NUMBER': number,
                     'NUMBER_OLD': invented.number_old, 'NUMBER_NEW': invented.number_new, 'SUFFIX': invented.suffix}
        body = ''.join(f'    const {key} = {mc_string(value)};\n' for key, value in constants.items())
        return f'module Config {{\n{body}}}\n'


BUILDS = (
    Build('seed-current', 'seed', seed='current'),
    Build('seed-stale', 'seed', seed='stale'),
    Build('arm', 'arm'),
    Build('read', 'read'),
    Build('parser', 'parser'),
    Build('stop-a', 'read', stop='A'),
    Build('stop-b', 'read', stop='B'),
    Build('stop-c', 'read', stop='C'),
)
FAULT_BUILDS = {
    'exit-before-stop': Build('fault-exit-a', 'read', stop='A', fault='exit-before-stop'),
    'wrong-record': Build('fault-record-c', 'read', stop='C', fault='wrong-record'),
}


def marker_encodings(text):
    return {'utf-8': text.encode(), 'utf-16-le': text.encode('utf-16-le'), 'utf-16-be': text.encode('utf-16-be')}


def marker_in(data, text):
    """The encodings in which the whole text appears in serialized bytes."""
    return sorted(name for name, raw in marker_encodings(text).items() if raw in data)


def parse_settings(data):
    """The settings file's properties and any stale bytes after its structure.

    The SDK rewrites this file in place without truncating: a shorter value
    leaves the rest of the old file behind the new footer.
    """
    ok = len(data) >= 12 and data[:4] == SET_MAGIC
    length = struct.unpack('>I', data[4:8])[0] if ok else 0
    end = 8 + length
    ok = ok and data[end:end + 4] == SET_FOOTER and len(data) >= end + 8
    footer = struct.unpack('>I', data[end + 4:end + 8])[0] if ok else 0
    expect(ok and len(data) >= end + 8 + footer, 'settings-file', 'unknown_format')
    props, pos = {}, 8
    while pos < end:
        key_len = struct.unpack('>H', data[pos:pos + 2])[0]
        key = data[pos + 2:pos + 1 + key_len].decode()
        pos += 2 + key_len
        value_len = struct.unpack('>H', data[pos:pos + 2])[0]
        props[key] = data[pos + 2:pos + 1 + value_len].decode(errors='replace')
        pos += 2 + value_len
    expect(pos == end, 'settings-file', 'unknown_format')
    return props, len(data) - (end + 8 + footer)


def sha(data):
    return hashlib.sha256(data).hexdigest()[:16]


# ---------------------------------------------------------------- workspace

class Workspace:
    """A private 0700 directory; every probe file operation goes through contain()."""

    def __init__(self, base):
        self.root = Path(tempfile.mkdtemp(prefix='raring-settings-probe-', dir=base)).resolve()
        os.chmod(self.root, 0o700)
        for name in ('build', 'seeds', 'snaps', 'profiles', 'sessions', 'tool'):
            (self.root / name).mkdir(mode=0o700)
        self.checks = 0
        self.refusals = 0

    def contain(self, path):
        """Resolve a path and refuse one outside the workspace, before any file access."""
        self.checks += 1
        lexical = Path(os.path.normpath(os.path.abspath(path)))
        if lexical != self.root and self.root not in lexical.parents:
            self.refusals += 1
            raise ProbeFailure('containment', 'path_escape')
        resolved = Path(os.path.realpath(lexical))
        if resolved != self.root and self.root not in resolved.parents:
            self.refusals += 1
            raise ProbeFailure('containment', 'path_escape')
        return lexical

    def path(self, *parts):
        return self.contain(self.root.joinpath(*parts))

    def exists(self, path):
        return os.path.lexists(self.contain(path))

    def read(self, path):
        return self.contain(path).read_bytes()

    def write(self, path, data, mode=0o600):
        target = self.contain(path)
        target.write_bytes(data)
        os.chmod(target, mode)

    def copy_file(self, source, target):
        shutil.copyfile(self.contain(source), self.contain(target))

    def copy_tree(self, source, target):
        shutil.copytree(self.contain(source), self.contain(target), symlinks=True)

    def remove(self, path):
        target = self.contain(path)
        if target.is_symlink() or target.is_file():
            target.unlink()
        elif target.exists():
            shutil.rmtree(target)

    def destroy(self):
        shutil.rmtree(self.root, ignore_errors=True)


# ---------------------------------------------------------------- tools

@dataclasses.dataclass(frozen=True)
class Tools:
    wait_for: str
    sdk: Path
    devices: Path
    fonts: Path
    path: str
    sdk_version: str


def resolve_tools():
    """Resolve the repository's wait-for and the SDK before HOME is ever replaced."""
    expect(os.environ.get('RARING_HEAVY_SLOT') not in (None, '', 'noslot'), 'setup', 'not_in_heavy_pool')
    expect(os.environ.get('RARING_WATCH_SHELL') == '1' and shutil.which('monkeyc'), 'setup', 'not_in_watch_shell')
    wait_for = os.environ.get('WATCH_SIM_WAIT_FOR') or str(Path(__file__).resolve().with_name('wait-for'))
    expect(os.access(wait_for, os.X_OK), 'setup', 'wait_for_missing')
    sdk = Path(subprocess.run(['ciq-sdk-home'], capture_output=True, text=True, check=True).stdout.strip())
    garmin = Path.home() / '.Garmin/ConnectIQ'
    expect(sdk.is_dir() and (garmin / 'Devices' / DEVICE).is_dir() and (garmin / 'Fonts').is_dir(), 'setup', 'sdk_inputs_missing')
    version = re.search(r'connectiq-sdk-(\d[\d.]*)$', sdk.name)
    expect(version, 'setup', 'sdk_version_unknown')
    return Tools(wait_for, sdk, garmin / 'Devices', garmin / 'Fonts', os.environ['PATH'], version[1])


class Profile:
    """One simulator profile: a private HOME and a TMPDIR that holds the SDK's drive."""

    def __init__(self, ws, name):
        self.ws = ws
        self.root = ws.path('profiles', name)

    home = property(lambda self: self.root / 'home')
    tmp = property(lambda self: self.root / 'tmp')
    drive = property(lambda self: self.tmp / 'com.garmin.connectiq')
    settings_file = property(lambda self: self.drive / 'GARMIN/APPS/SETTINGS' / f'{PACKAGE}.SET')

    def create(self, tools):
        ws = self.ws
        expect(not ws.exists(self.root), 'profile', 'unexpected_existing_profile')
        for path in (self.home / '.Garmin/ConnectIQ', self.tmp, self.root / 'xdg/cache/raring',
                     self.root / 'xdg/config', self.root / 'xdg/data', self.root / 'xdg/state'):
            ws.contain(path).mkdir(parents=True, mode=0o700)
        links = {self.home / '.Garmin/ConnectIQ/Devices': tools.devices, self.home / '.Garmin/ConnectIQ/Fonts': tools.fonts,
                 self.root / 'xdg/cache/raring' / tools.sdk.name: tools.sdk}
        for link, target in links.items():
            ws.contain(link).symlink_to(target)
        expect(not ws.exists(self.drive), 'profile', 'unexpected_existing_drive')

    def restore(self, snapshot):
        expect(self.ws.exists(snapshot) and not self.ws.exists(self.root), 'profile', 'bad_snapshot')
        self.ws.copy_tree(snapshot, self.root)

    def env(self, key, display=None):
        env = {name: os.environ[name] for name in ENV_ALLOWED if name in os.environ}
        env.update(HOME=str(self.home), TMPDIR=str(self.tmp), XDG_CACHE_HOME=str(self.root / 'xdg/cache'),
                   XDG_CONFIG_HOME=str(self.root / 'xdg/config'), XDG_DATA_HOME=str(self.root / 'xdg/data'),
                   XDG_STATE_HOME=str(self.root / 'xdg/state'), CIQ_DEVELOPER_KEY=str(key))
        if display:
            env.update(display.env())
        return env

    def snapshot(self, target):
        self.ws.copy_tree(self.root, target)


class Display:
    """A private Xvfb on an unused display: cookie authentication, no TCP."""

    def __init__(self, ws, tools):
        self.ws, self.tools = ws, tools
        self.proc = None
        self.number = None
        self.authority = ws.path('tool/Xauthority')

    def env(self):
        return {'DISPLAY': f':{self.number}', 'XAUTHORITY': str(self.authority)}

    def paths(self):
        return Path(f'/tmp/.X11-unix/X{self.number}'), Path(f'/tmp/.X{self.number}-lock')

    def start(self):
        for _ in range(20):
            number = 100 + secrets.randbelow(800)
            self.number = number
            if any(p.exists() for p in self.paths()):
                continue
            host, cookie = socket.gethostname().encode(), secrets.token_bytes(16)
            self.ws.write(self.authority, b''.join(self._entry(family, address, number, cookie)
                                                   for family, address in ((256, host), (65535, b''))))
            read_end, write_end = os.pipe()
            self.proc = subprocess.Popen(
                ['Xvfb', f':{number}', '-nolisten', 'tcp', '-auth', str(self.authority), '-screen', '0', '640x480x24',
                 '-displayfd', str(write_end)], env={'PATH': self.tools.path, 'HOME': str(self.ws.path('tool'))},
                stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                pass_fds=(write_end,), start_new_session=True)
            os.close(write_end)
            fd = pidfd_of(self.proc.pid)
            try:
                poller = select.poll()
                poller.register(read_end, select.POLLIN)
                if fd is not None:
                    poller.register(fd, select.POLLIN)
                ready = [descriptor for descriptor, _ in poller.poll(CLEANUP_SECONDS * 1000)]
                if read_end in ready and os.read(read_end, 16).strip() == str(number).encode():
                    return
            finally:
                os.close(read_end)
                if fd is not None:
                    os.close(fd)
            self.stop(check=False)
        raise ProbeFailure('display', 'no_free_display')

    @staticmethod
    def _entry(family, address, number, cookie):
        out = struct.pack('>H', family)
        for field in (address, str(number).encode(), b'MIT-MAGIC-COOKIE-1', cookie):
            out += struct.pack('>H', len(field)) + field
        return out

    def stop(self, check=True):
        proc, self.proc = self.proc, None
        if proc is None:
            return True
        if proc.poll() is None:
            proc.terminate()
            if wait_exit(proc, CLEANUP_SECONDS) is None:
                proc.kill()
                proc.wait()
        proc.wait()
        gone = wait_until(lambda: not any(p.exists() for p in self.paths()), [], CLEANUP_SECONDS) == 'ready'
        expect(gone or not check, 'display', 'teardown_incomplete')
        return gone


# ---------------------------------------------------------------- build

def prg_sections(data):
    sections, pos = {}, 0
    while pos + 8 <= len(data):
        magic, size = struct.unpack('>II', data[pos:pos + 8])
        if magic == 0:
            break
        sections.setdefault(magic, data[pos + 8:pos + 8 + size])
        pos += 8 + size
    return sections


def verify_build(ws, prg, case):
    """The compiled app is the probe: its UUID, no permissions, one password setting."""
    sections = prg_sections(ws.read(prg))
    identity, permissions = sections.get(0x6060C0DE), sections.get(0x6000DB01)
    expect(identity and permissions is not None, case, 'build_identity_unreadable')
    expect(identity[2:18].hex() == PROBE_ID, case, 'wrong_app_identity')
    expect(permissions == b'\0\0', case, 'unexpected_permissions')
    settings = json.loads(ws.read(prg.with_name(f'{PACKAGE}-settings.json')))['settings']
    expect(len(settings) == 1, case, 'unexpected_settings')
    only = settings[0]
    expect(only['key'] == SETTING_KEY and only['valueType'] == 'string' and only['defaultValue'] == ''
           and only['configType'] == 'password', case, 'unexpected_setting_schema')


def build(ws, tools, key, invented, spec, env):
    """Build one test executable: the shared probe source plus a generated Config module."""
    out = ws.path('build', spec.name)
    ws.contain(out / 'gen').mkdir(parents=True, mode=0o700)
    ws.write(out / 'gen/Config.mc', spec.config(invented).encode())
    ws.write(out / 'monkey.jungle', (f'project.manifest = {PROBE}/manifest.xml\nbase.sourcePath = {PROBE}/source;gen\n'
                                     f'base.resourcePath = {PROBE}/resources\n').encode())
    prg = out / f'{PACKAGE}.prg'
    with ws.contain(out / 'build.log').open('wb') as log:
        result = subprocess.run(['monkeyc', '-f', 'monkey.jungle', '-d', DEVICE, '-y', str(key), '-o', str(prg), '-w'],
                                cwd=out, env=env, stdin=subprocess.DEVNULL, stdout=log, stderr=subprocess.STDOUT)
    expect(result.returncode == 0, f'build-{spec.name}', 'build_failed')
    verify_build(ws, prg, f'build-{spec.name}')
    return prg


def make_key(ws, tools, env):
    """A disposable RSA-4096 developer key, never the ordinary one."""
    key, pem = ws.path('tool/developer-key.der'), ws.path('tool/developer-key.pem')
    quiet = dict(env=env, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    made = subprocess.run(['openssl', 'genpkey', '-algorithm', 'RSA', '-pkeyopt', 'rsa_keygen_bits:4096',
                           '-outform', 'PEM', '-out', str(pem)], **quiet)
    expect(made.returncode == 0, 'setup', 'key_generation_failed')
    converted = subprocess.run(['openssl', 'pkcs8', '-topk8', '-nocrypt', '-inform', 'PEM', '-outform', 'DER',
                                '-in', str(pem), '-out', str(key)], **quiet)
    pem.unlink()
    expect(converted.returncode == 0, 'setup', 'key_conversion_failed')
    os.chmod(key, 0o600)
    described = subprocess.run(['openssl', 'pkey', '-inform', 'DER', '-in', str(key), '-noout', '-text'], env=env,
                               capture_output=True, text=True)
    expect('4096 bit' in described.stdout, 'setup', 'key_not_rsa_4096')
    return key


# ---------------------------------------------------------------- probe output

LINES = [
    ('seeded', re.compile(r'seeded')),
    ('armed', re.compile(r'armed current=(1)')),
    ('pre', re.compile(r'pre nonempty=([01]) seed=(none|current|stale|other)')),
    ('consumed', re.compile(r'consumed')),
    ('cleared', re.compile(r'cleared empty=(1)')),
    ('check', re.compile(r'check exact=(1) consumed=1 empty=1')),
    ('counter-call', re.compile(r'counter-call')),
    ('record written', re.compile(r'record written')),
    ('stop', re.compile(r'stop ([ABC])')),
    ('state', re.compile(r'state attempt_open=([01]) consumed_current=([01]) record=(\w*) property_empty=([01]) calls=(\d+)')),
    ('done', re.compile(r'done')),
    ('case', re.compile(r'case ([a-z0-9-]+) length=(\d+) outcome=([A-Z_]+) calls=(\d+) attempt_open=([01]) '
                        r'replaced=([01]) property_empty=([01])')),
]


RESET_STATE = re.compile(r'state attempt_open=0 consumed_current=0 record= property_empty=[01] calls=0')


def parse_events(lines, case):
    """Probe lines as (kind, fields); anything the probe could not have printed is a failure."""
    events = []
    for line in lines:
        text = line[len('SPROBE '):]
        for kind, pattern in LINES:
            match = pattern.fullmatch(text)
            if match:
                events.append((kind, match.groups()))
                break
        else:
            raise ProbeFailure(case, 'unrecognised_probe_output')
    return events


def kinds(events):
    return [kind for kind, _ in events]


def counter_events(events):
    return kinds(events).count('counter-call')


def state_of(events, case):
    states = [fields for kind, fields in events if kind == 'state']
    expect(len(states) == 1, case, 'missing_state')
    attempt_open, consumed, record, empty, calls = states[0]
    return {'attempt_open': attempt_open == '1', 'consumed_current': consumed == '1', 'record': record,
            'property_empty': empty == '1', 'calls': int(calls)}


# ---------------------------------------------------------------- session

def session_main(config_path):
    """Run one cold launch inside the isolated namespace; write a sanitized result.

    Internal entry point, started by the outer runner under unshare. It owns
    the simulator and monkeydo, observes event markers, optionally SIGKILLs the
    simulator's process group at one, and reports what it observed.
    """
    config = json.loads(Path(config_path).read_text())
    result = {'failure': None, 'lines': [], 'kill': None, 'sessions': [], 'isolation': {}, 'start_retries': 0}
    procs = []
    try:
        run_session(config, result, procs)
    except ProbeFailure as failure:
        result['failure'] = failure.reason
    except Exception as error:  # reported by class only; the message may hold paths
        result['failure'] = 'internal_' + type(error).__name__
    finally:
        result['cleanup_forced'] = cleanup(procs, result)
        Path(config['result']).write_text(json.dumps(result))


def isolation_report(config):
    root = Path(config['workspace'])
    home, tmp = Path(os.environ.get('HOME', '')), Path(os.environ.get('TMPDIR', ''))
    def inside(path):
        real = Path(os.path.realpath(path)) if path else None
        return real is not None and (real == root or root in real.parents)
    report = network_isolation()
    report['environment_private'] = (inside(home) and inside(tmp)
                                     and all(inside(os.environ.get(v, '')) for v in
                                             ('XDG_CACHE_HOME', 'XDG_CONFIG_HOME', 'XDG_DATA_HOME', 'XDG_STATE_HOME', 'XAUTHORITY'))
                                     and not any(os.environ.get(v) for v in
                                                 ('WAYLAND_DISPLAY', 'DBUS_SESSION_BUS_ADDRESS', 'XDG_RUNTIME_DIR', 'SSH_AUTH_SOCK')))
    report['display_private'] = os.environ.get('DISPLAY') == config['display']
    report['drive_inside'] = inside(tmp / 'com.garmin.connectiq')
    expect(all(report.values()), 'session', 'isolation_absent')
    return report


def run_session(config, result, procs):
    result['isolation'] = isolation_report(config)
    mdo_log_path = config['mdo_log']
    for attempt in range(START_TRIES):
        with open(config['sim_log'], 'wb') as sim_log:
            sim = subprocess.Popen(['simulator'], stdin=subprocess.DEVNULL, stdout=sim_log, stderr=subprocess.STDOUT,
                                   start_new_session=True)
        procs.append(sim)
        result['sessions'].append(sim.pid)
        fd = pidfd_of(sim.pid)
        try:
            state = wait_until(lambda: LISTEN_PORT in listening_ports(), [fd] if fd is not None else [], 60)
        finally:
            if fd is not None:
                os.close(fd)
        if state == 'ready':
            break
        expect(state == 'exited' and attempt + 1 < START_TRIES, 'session',
               'simulator_exited' if state == 'exited' else 'listener_timeout')
        sim.wait()
        expect(drain_session(sim.pid, CLEANUP_SECONDS), 'session', 'session_leak')
        result['start_retries'] += 1
    with open(mdo_log_path, 'wb') as mdo_log:
        mdo = subprocess.Popen(['monkeydo', config['prg'], DEVICE], stdin=subprocess.DEVNULL, stdout=mdo_log,
                               stderr=subprocess.STDOUT, start_new_session=True)
    procs.append(mdo)
    result['sessions'].append(mdo.pid)
    if config['marker']:
        waited = subprocess.run([config['wait_for'], '--log', mdo_log_path, '--until', config['marker'],
                                 '--pid', str(mdo.pid), '--timeout', str(config['marker_seconds'])],
                                stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        collect(mdo_log_path, result)
        reasons = {0: None, 1: 'child_exited_before_marker', 124: 'marker_timeout'}
        expect(waited.returncode in reasons, 'session', 'wait_failed')
        expect(reasons[waited.returncode] is None, 'session', reasons[waited.returncode])
        result['kill'] = hard_stop(sim, result)
        expect(wait_exit(mdo, CLEANUP_SECONDS) is not None, 'session', 'monkeydo_survived_kill')
    else:
        expect(wait_exit(mdo, config['exit_seconds']) is not None, 'session', 'child_timeout')
        collect(mdo_log_path, result)
        expect(mdo.returncode == 0, 'session', 'monkeydo_failed')
        graceful_stop(sim)
    for proc in procs:
        expect(drain_session(proc.pid, CLEANUP_SECONDS), 'session', 'session_leak')


def collect(path, result):
    text = Path(path).read_text(errors='replace')
    result['lines'] = [line.rstrip('\r') for line in text.splitlines() if line.startswith('SPROBE ')]


def hard_stop(sim, result):
    """SIGKILL the simulator's own process group, after verifying it is one."""
    stat = proc_stat(sim.pid)
    verified = (sim.poll() is None and stat is not None and stat[0] not in ('Z', 'X') and stat[1] == sim.pid
                and stat[2] == sim.pid and os.getpgrp() != sim.pid and os.getsid(0) != sim.pid)
    expect(verified, 'session', 'kill_unverified')
    os.killpg(sim.pid, signal.SIGKILL)
    expect(wait_exit(sim, CLEANUP_SECONDS) is not None, 'session', 'kill_failed')
    expect(sim.returncode == -signal.SIGKILL, 'session', 'not_killed_by_sigkill')
    drained = drain_session(sim.pid, CLEANUP_SECONDS)
    closed = wait_until(lambda: LISTEN_PORT not in listening_ports(), [], CLEANUP_SECONDS) == 'ready'
    expect(closed, 'session', 'listener_open_after_kill')
    return {'signal': signal.SIGKILL, 'group_verified': True, 'sigterm_first': False, 'listener_closed': closed,
            'session_drained': drained}


def graceful_stop(sim):
    os.killpg(sim.pid, signal.SIGTERM)
    if wait_exit(sim, CLEANUP_SECONDS) is None:
        os.killpg(sim.pid, signal.SIGKILL)
        sim.wait()


def cleanup(procs, result):
    """Whatever is still running is ours: stop its group by pid and reap it."""
    forced = False
    for proc in procs:
        if proc.poll() is None:
            forced = True
            try:
                os.killpg(proc.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            proc.wait()
        if not drain_session(proc.pid, CLEANUP_SECONDS) and not result['failure']:
            result['failure'] = 'session_leak'
    return forced


# ---------------------------------------------------------------- runner

class Runner:
    """One workspace, display and set of builds: a positive run or one throwaway subcase."""

    def __init__(self, tools, invented, label, deadline):
        self.tools, self.invented, self.label, self.deadline = tools, invented, label, deadline
        self.ws = Workspace(os.environ.get('TMPDIR') or '/tmp')
        self.display = Display(self.ws, tools)
        self.builds = {}
        self.launches = 0
        self.resets = {}
        self.start_retries = 0
        self.display_restarts = 0
        self.cloned = []
        self.session_ids = []
        self.isolation = []
        self.seeds = {}
        self.key = None
        self.display_private = False
        self.private = stat.S_IMODE(os.stat(self.ws.root).st_mode) == 0o700

    def left(self):
        return max(1, self.deadline - time.monotonic())

    def setup(self, specs):
        """A throwaway HOME for the compiler, a disposable key, the builds and the display."""
        tool = Profile(self.ws, '_tool')
        tool.create(self.tools)
        self.key = make_key(self.ws, self.tools, tool.env(''))
        env = tool.env(self.key)
        for spec in specs:
            expect(time.monotonic() < self.deadline, f'build-{spec.name}', 'deadline')
            self.builds[spec.name] = build(self.ws, self.tools, self.key, self.invented, spec, env)
        self.display.start()
        self.display_private = True

    def close(self):
        """Stop the display, remove the workspace and report whether nothing was left behind."""
        reaped = not any(live_in_session(sid) for sid in self.session_ids)
        torn_down = self.display.stop(check=False)
        self.ws.destroy()
        return {'children_reaped': reaped, 'display_teardown': torn_down, 'workspace_removed': not self.ws.root.exists()}

    def session(self, case, profile, build_name, marker=None, armed=False):
        """One cold launch of a build against a profile, in a fresh isolated namespace.

        The simulator re-encrypts the installed executable on every install,
        and some installs make it delete the app's settings and data when the
        next build is installed over them. That is the simulator's install
        step, not the write under test. A launch with armed=True first
        requires the stored record to be on disk, so a record lost by an
        interruption fails the case. If it was on disk and the app then finds
        the attempt and record gone, that is SimulatorReset, and the case is
        repeated from a fresh install.

        A simulator that exits before it listens on every start try is
        blamed on the display and retried once on a new Xvfb.
        """
        try:
            return self.launch(case, profile, build_name, marker, armed)
        except ProbeFailure as failure:
            if failure.reason != 'simulator_exited':
                raise
        self.display_restarts += 1
        self.display.stop(check=False)
        self.display.start()
        return self.launch(case, profile, build_name, marker, armed)

    def launch(self, case, profile, build_name, marker, armed):
        ws = self.ws
        expect(time.monotonic() < self.deadline, case, 'deadline')
        if armed:
            expect(self.holds_state(profile), case, 'stored_state_missing_before_launch')
        self.launches += 1
        folder = ws.path('sessions', f'{self.launches:03d}')
        ws.contain(folder).mkdir(mode=0o700)
        pid_file = profile.home / f'Sim-{pwd.getpwuid(os.getuid()).pw_name}'
        if ws.exists(pid_file):
            ws.remove(pid_file)
        config = {'workspace': str(ws.root), 'prg': str(self.builds[build_name]), 'display': f':{self.display.number}',
                  'marker': marker, 'wait_for': self.tools.wait_for, 'result': str(ws.path(folder, 'result.json')),
                  'sim_log': str(ws.path(folder, 'sim.log')), 'mdo_log': str(ws.path(folder, 'mdo.log')),
                  'marker_seconds': min(MARKER_SECONDS, int(self.left())), 'exit_seconds': min(EXIT_SECONDS, int(self.left()))}
        ws.write(folder / 'config.json', json.dumps(config).encode())
        env = profile.env(self.key, self.display)
        command = ['unshare', '-rn', 'bash', '-c',
                   'ip link set lo up && exec unshare --map-user="$1" --map-group="$2" "${@:3}"', '_',
                   str(os.getuid()), str(os.getgid()), sys.executable, str(Path(__file__).resolve()), '--session',
                   str(folder / 'config.json')]
        errors = ws.contain(folder / 'session.log').open('wb')
        proc = subprocess.Popen(command, env=env, cwd=folder, stdin=subprocess.DEVNULL, stdout=errors,
                                stderr=subprocess.STDOUT, start_new_session=True)
        errors.close()
        try:
            finished = wait_exit(proc, self.left() + CLEANUP_SECONDS)
        finally:
            if proc.poll() is None:
                os.killpg(proc.pid, signal.SIGKILL)
                proc.wait()
        expect(finished is not None, case, 'session_timeout')
        expect(ws.exists(folder / 'result.json'), case, 'session_crashed')
        result = json.loads(ws.read(folder / 'result.json'))
        self.session_ids += [proc.pid] + result['sessions']
        self.isolation.append(result['isolation'])
        self.start_retries += result['start_retries']
        expect(not any(live_in_session(sid) for sid in self.session_ids), case, 'session_leak')
        if armed and any(RESET_STATE.fullmatch(line[len('SPROBE '):]) for line in result['lines']):
            raise SimulatorReset()
        expect(result['failure'] is None, case, result['failure'] or 'session_failed')
        expect(ws.exists(ws.contain(profile.drive)) and ws.exists(profile.settings_file), case, 'drive_not_created')
        return result, parse_events(result['lines'], case)

    def holds_state(self, profile):
        """Whether the armed profile's data file still holds the app's stored record, with every process stopped."""
        data = profile.drive / 'GARMIN/APPS/DATA' / f'{PACKAGE}.DAT'
        return self.ws.exists(data) and b'record' in self.ws.read(data)

    def inspect(self, profile, case):
        """What the settings file holds on disk: parsed value, raw marker bytes, stale tail."""
        data = self.ws.read(profile.settings_file)
        props, tail = parse_settings(data)
        value = props.get(SETTING_KEY)
        expect(value is not None, case, 'setting_missing')
        current = self.invented.value('current')
        state = 'empty' if value == '' else 'exact' if value == current else 'other'
        expect(state != 'other', case, 'unexpected_setting_value')
        return {'value': state, 'marker_bytes': bool(marker_in(data, current)),
                'fragment_bytes': bool(marker_in(data, self.invented.suffix[-24:])), 'stale_tail_bytes': tail,
                'digest': sha(data)}

    def seed(self, kind):
        """The SDK-written settings file for one invented value, with its positive control."""
        case = f'seed-{kind}'
        profile = Profile(self.ws, case)
        profile.create(self.tools)
        _, events = self.session(case, profile, case)
        expect(kinds(events) == ['seeded'], case, 'unexpected_probe_output')
        data = self.ws.read(profile.settings_file)
        value = self.invented.value(kind)
        expect(marker_in(data, value), case, 'positive_control_missed')
        expect(marker_in(data, value) == ['utf-8'], case, 'unknown_encoding')
        props, _ = parse_settings(data)
        expect(props.get(SETTING_KEY) == value, case, 'seed_value_differs')
        target = self.ws.path('seeds', f'{kind}.set')
        self.ws.write(target, data)
        self.seeds[kind] = target

    def arm(self):
        """A clean profile with a superseded number, a current attempt and the old record."""
        profile = Profile(self.ws, 'armed')
        profile.create(self.tools)
        _, events = self.session('arm', profile, 'arm')
        expect(kinds(events) == ['armed'], 'arm', 'unexpected_probe_output')
        profile.snapshot(self.ws.path('snaps', 'armed'))

    def prepare(self, stale=False):
        self.seed('current')
        if stale:
            self.seed('stale')
        self.arm()

    def clone(self, name, snapshot):
        """A new profile restored from a snapshot; reset() removes it."""
        profile = Profile(self.ws, name)
        profile.restore(snapshot)
        self.cloned.append(profile.root)
        return profile

    def restore(self, name):
        return self.clone(name, self.ws.path('snaps', 'armed'))

    def reset(self, case):
        """Throw away this attempt's profiles and arm again from a fresh install."""
        self.resets[case] = self.resets.get(case, 0) + 1
        for path in self.cloned + [self.ws.path('profiles', 'armed'), self.ws.path('snaps', 'armed'),
                                   self.ws.path('snaps', 'pre-match')]:
            if self.ws.exists(path):
                self.ws.remove(path)
        self.cloned = []
        self.arm()

    def attempt(self, case, run):
        """Run a case, repeating it from a fresh arm when the simulator reset the app's state."""
        for tries in range(RESET_RETRIES + 1):
            try:
                return run()
            except SimulatorReset:
                expect(tries < RESET_RETRIES, case, 'simulator_reset_persisted')
                self.reset(case)

    def replay(self, profile, kind, case):
        """Put only the SDK-written settings file back, with every process stopped."""
        self.ws.copy_file(self.seeds[kind], profile.settings_file)
        expect(sha(self.ws.read(profile.settings_file)) == sha(self.ws.read(self.seeds[kind])), case, 'replay_differs')


# ---------------------------------------------------------------- cases

ORIGIN_LABELS = ('origin-label-a', 'origin-label-b')
CLEAN_STATE = {'attempt_open': False, 'consumed_current': True, 'property_empty': True, 'calls': 0}


def emptied(runner, profile, case):
    """After a clean exit the serialized setting must parse as empty."""
    disk = runner.inspect(profile, case)
    expect(disk['value'] == 'empty', case, 'setting_not_empty_after_exit')
    return disk


def residue(disk):
    return {'marker_bytes': disk['marker_bytes'], 'fragment_bytes': disk['fragment_bytes'],
            'stale_tail_bytes': disk['stale_tail_bytes']}


def case_stale(runner):
    case = 'stale-number'
    profile = runner.restore('stale')
    runner.replay(profile, 'stale', case)
    _, events = runner.session(case, profile, 'read', armed=True)
    expect(kinds(events) == ['pre', 'cleared', 'state', 'done'], case, 'unexpected_event_order')
    expect(events[0][1] == ('1', 'stale'), case, 'unexpected_input')
    state = state_of(events, case)
    expect(state == {'attempt_open': True, 'consumed_current': False, 'record': 'old', 'property_empty': True, 'calls': 0},
           case, 'wrong_state')
    emptied(runner, profile, case)
    return {'counter_events': 0, 'setting_cleared': True, 'attempt_still_open': True, 'record': 'old'}


def case_match(runner):
    """A matching value is counted once; redelivery after exit and a second origin are inert or identical."""
    case = 'matching-save'
    staged = runner.restore('pre-match')
    runner.replay(staged, 'current', case)
    snapshot = runner.ws.path('snaps', 'pre-match')
    staged.snapshot(snapshot)
    runs = []
    for index in (1, 2):
        profile = runner.clone(f'match-{index}', snapshot)
        data = profile.drive / 'GARMIN/APPS/DATA' / f'{PACKAGE}.DAT'
        before = sha(runner.ws.read(profile.settings_file)) + sha(runner.ws.read(data))
        _, events = runner.session(case, profile, 'read', armed=True)
        runs.append((profile, before, events))
    (first, before_a, events_a), (second, before_b, events_b) = runs
    expect(kinds(events_a) == ['pre', 'consumed', 'cleared', 'check', 'counter-call', 'record written', 'state', 'done'],
           case, 'unexpected_event_order')
    expect(events_a[0][1] == ('1', 'current') and events_a[3][1] == ('1',), case, 'value_not_intact')
    expect(state_of(events_a, case) == {**CLEAN_STATE, 'record': 'new', 'calls': 1}, case, 'wrong_state')
    expect(counter_events(events_a) == 1, case, 'wrong_counter_events')
    emptied(runner, first, case)
    expect(before_a == before_b, 'origin-labels', 'snapshots_differ')
    expect(events_a == events_b, 'origin-labels', 'origins_distinguishable')
    emptied(runner, second, 'origin-labels')
    redelivery = 'redelivery'
    runner.replay(first, 'current', redelivery)
    _, again = runner.session(redelivery, first, 'read', armed=True)
    expect(kinds(again) == ['pre', 'cleared', 'state', 'done'] and again[0][1] == ('1', 'current'), redelivery,
           'unexpected_event_order')
    expect(state_of(again, redelivery) == {**CLEAN_STATE, 'record': 'new'}, redelivery, 'wrong_state')
    emptied(runner, first, redelivery)
    return ({'counter_events': 1, 'exact_suffix': True, 'consumed_before_clear': True, 'setting_empty_before_counter': True,
             'setting_empty_after_exit': True, 'input_between_launch_and_counter': False, 'record': 'new'},
            {'counter_events': 0, 'setting_cleared': True, 'consumed': True, 'record': 'new'},
            {'labels': list(ORIGIN_LABELS), 'same_executable': True, 'same_snapshot_bytes': True,
             'identical_observations': True, 'counter_events_each': 1, 'sender_authenticated_by_number': False})


def case_parser(runner):
    case = 'parser'
    profile = Profile(runner.ws, case)
    profile.create(runner.tools)
    _, events = runner.session(case, profile, 'parser')
    expect(kinds(events) == ['case'] * len(PARSER_CASES), case, 'unexpected_event_order')
    report = {}
    for (_, fields), (name, wanted) in zip(events, PARSER_CASES.items()):
        label, length, outcome, calls, attempt_open, replaced, empty = fields
        expect(label == name, case, 'unexpected_case_order')
        expect((int(length), outcome, int(calls), int(attempt_open), int(replaced), empty) == (*wanted, '1'),
               f'parser-{label}', 'wrong_parse')
        report[label] = {'length': int(length), 'outcome': outcome, 'counter_events': int(calls),
                         'attempt_still_open': attempt_open == '1', 'record_replaced': replaced == '1'}
    return report


def boundary(runner, point, stop_build):
    """Kill the simulator at one observed write boundary, then recover and replay."""
    case = f'boundary-{point.lower()}'
    profile = runner.restore(f'interrupt-{point.lower()}')
    runner.replay(profile, 'current', case)
    interrupted, events = runner.session(f'{case}-interrupt', profile, stop_build, marker=f'^SPROBE stop {point}$', armed=True)
    expect(kinds(events) == ['pre', *STOP_EVENTS[point], 'stop'] and events[0][1] == ('1', 'current')
           and events[-1][1] == (point,), case, 'unexpected_event_order')
    expect(counter_events(events) == STOP_COUNTER[point], case, 'wrong_counter_events')
    kill = interrupted['kill']
    expect(kill and kill['signal'] == signal.SIGKILL and kill['group_verified'] and not kill['sigterm_first']
           and kill['listener_closed'] and kill['session_drained'], case, 'kill_not_clean')
    disk = runner.inspect(profile, case)
    expect(point != 'A' or (disk['value'] == 'exact' and disk['marker_bytes']), case, 'control_marker_missing')
    on_disk = disk['value'] == 'exact'

    _, events = runner.session(f'{case}-restart', profile, 'read', armed=True)
    expect(kinds(events) == ['pre', *(['cleared'] if on_disk else []), 'state', 'done'], case, 'unexpected_event_order')
    expect(events[0][1] == (('1', 'current') if on_disk else ('0', 'none')), case, 'disk_and_probe_disagree')
    state = state_of(events, case)
    expect(state['record'] == STOP_RECORD[point], case, 'wrong_record')
    expect({k: v for k, v in state.items() if k != 'record'} == CLEAN_STATE, case, 'wrong_state')
    recovered = emptied(runner, profile, case)

    runner.replay(profile, 'current', case)
    _, events = runner.session(f'{case}-replay', profile, 'read', armed=True)
    expect(kinds(events) == ['pre', 'cleared', 'state', 'done'] and events[0][1] == ('1', 'current'), case,
           'unexpected_event_order')
    expect(state_of(events, case) == {**CLEAN_STATE, 'record': STOP_RECORD[point]}, case, 'wrong_state')
    replayed = emptied(runner, profile, case)
    return {'stop': STOPS[point],
            'interruption': {'counter_events': STOP_COUNTER[point], 'signal': 'SIGKILL', 'group_verified': True,
                             'sigterm_first': False, 'listener_closed': True, 'setting_value_on_disk': disk['value'],
                             **residue(disk)},
            'recovery': {'counter_events': 0, 'probe_saw_input': on_disk, 'disk_agrees_with_probe': True,
                         'input_matches_seed': on_disk, 'consumed': True, 'record': STOP_RECORD[point],
                         'setting_empty_after_exit': True, **residue(recovered)},
            'replay': {'counter_events': 0, 'input_matches_seed': True, 'consumed': True, 'record': STOP_RECORD[point],
                       'setting_empty_after_exit': True, **residue(replayed)},
            'total_counter_events': STOP_COUNTER[point]}


def run_positive(runner):
    runner.prepare(stale=True)
    stale = runner.attempt('stale-number', lambda: case_stale(runner))
    matching, redelivery, origins = runner.attempt('matching-save', lambda: case_match(runner))
    parser = case_parser(runner)
    boundaries = {point.lower(): runner.attempt(f'boundary-{point.lower()}',
                                                lambda point=point: boundary(runner, point, f'stop-{point.lower()}'))
                  for point in STOPS}
    return {'stale_number': stale, 'matching_save': matching, 'redelivery_after_exit': redelivery,
            'origin_labels': origins, 'parser': parser, 'boundaries': boundaries}


# ---------------------------------------------------------------- negative controls

def negative(tools, invented, name, expected, deadline, scenario, specs=()):
    """Run one expected failure in throwaway state; it must fail for exactly its reason."""
    runner = Runner(tools, invented, name, deadline)
    message = ''
    try:
        runner.setup(list(specs))
        scenario(runner)
    except ProbeFailure as failure:
        observed, message = failure.reason, str(failure)
    else:
        observed = 'unexpected_success'
    finally:
        flags = runner.close()
    case = 'negative-' + name
    expect(observed == expected, case, observed if observed == 'unexpected_success' else f'wrong_reason:{observed}')
    expect(not any(secret in message for secret in invented.secrets()), case, 'payload_exposed')
    expect(all(flags.values()), case, 'not_cleaned_up')
    return True


def refuse_escaping_path(runner):
    """A path outside the workspace, directly or through a link, is refused before any file is touched."""
    synthetic = Path('/raring-settings-probe-unused') / secrets.token_hex(8)
    link = runner.ws.path('profiles', 'escape')
    link.symlink_to(synthetic)
    for target in (synthetic / 'drive', link / 'drive'):
        try:
            runner.ws.write(target, b'')
        except ProbeFailure as failure:
            expect(not os.path.lexists(synthetic), 'negative-path', 'access_before_refusal')
            refusal = failure
        else:
            raise ProbeFailure('negative-path', 'unexpected_success')
    raise refusal


def exit_before_marker(runner):
    runner.prepare()
    runner.attempt('negative-marker', lambda: boundary(runner, 'A', 'fault-exit-a'))


def wrong_record(runner):
    runner.prepare()
    runner.attempt('negative-record', lambda: boundary(runner, 'C', 'fault-record-c'))


# ---------------------------------------------------------------- shipped projects

SHIPPED = ('watch/raring-app', 'watch/shared', 'watch/raring-face')


def git(*args):
    env = {**os.environ, 'GIT_OPTIONAL_LOCKS': '0'}
    return subprocess.run(['git', '-C', str(ROOT), *args], capture_output=True, env=env, check=True).stdout


def shipped_state():
    """Content digest and scoped status of the normal app, face and shared sources, without generated files."""
    names = git('ls-files', '-z', '--cached', '--others', '--exclude-standard', '--', *SHIPPED).split(b'\0')
    digest = hashlib.sha256()
    for name in sorted(n for n in names if n):
        path = ROOT / name.decode()
        digest.update(name + b'\0' + (path.read_bytes() if path.is_file() else b'<absent>') + b'\0')
    return digest.hexdigest(), git('status', '--porcelain=v1', '-z', '--', *SHIPPED)


def application_ids():
    ids = {}
    for manifest in sorted((ROOT / 'watch').glob('*/manifest.xml')):
        found = re.search(r'<iq:application\b[^>]*\bid="([0-9a-f]{32})"', manifest.read_text())
        ids[manifest.parent.name] = found[1] if found else None
    return ids


def project_exclusion():
    """Distinct application ids, and no shipping jungle path that reaches the probe."""
    ids = application_ids()
    distinct = (None not in ids.values() and ids.get('settings-probe') == PROBE_ID and len(set(ids.values())) == len(ids)
                and 'raring-app' in ids and 'raring-face' in ids)
    reached = False
    for app in ('raring-app', 'raring-face'):
        jungle = ROOT / 'watch' / app / 'monkey.jungle'
        for line in jungle.read_text().splitlines():
            for token in line.partition('=')[2].split(';'):
                token = token.strip()
                if token and '$(' not in token:
                    target = (jungle.parent / token).resolve()
                    reached |= target == PROBE or PROBE in target.parents
        reached |= 'settings-probe' in jungle.read_text()
    return {'distinct_application_ids': distinct, 'shipping_jungles_exclude_probe': not reached,
            'probe_has_no_checked_in_jungle': not list(PROBE.rglob('*.jungle'))}


def revision():
    commit = git('rev-parse', 'HEAD').decode().strip()
    dirty = bool(git('status', '--porcelain=v1', '--', 'watch/settings-probe', 'scripts/watch-settings-probe.py').strip())
    return {'commit': commit, 'probe_files_modified': dirty}


# ---------------------------------------------------------------- report

LIMITS = (
    'Simulator evidence only: the SDK simulator reads a foreground-only probe in AppBase.onStart. It is a simulated cold '
    'delivery, not a phone settings callback, the Garmin writer, the phone proxy, a Store-linked install or real hardware.',
    'The attempt number does not authenticate the sender: identical bytes and local state under different origin labels '
    'are indistinguishable to the app.',
    'Marker bytes or fragments left in the settings file are residue to investigate on the real route; a disappeared '
    'marker is not secure erasure, and a clean restart establishes no durability, atomicity or protection guarantee.',
    'The 265-character cap and the 256-character suffix are synthetic; nothing here shows a safe maximum key length or '
    'how a phone truncates input.',
)


def scrub(text, invented, roots):
    """Fail if the report holds an invented value or a host path."""
    expect(not any(secret in text for secret in invented.secrets()), 'report', 'payload_in_report')
    expect(not any(root and root in text for root in roots), 'report', 'host_path_in_report')


def assemble(tools, runner, cases, flags, negatives, trees, exclusion, started):
    sessions = runner.isolation
    isolation = {
        'workspace_private': runner.private,
        'loopback_only_namespace': all(s['only_loopback'] and s['no_routes'] and s['external_unreachable'] for s in sessions),
        'environment_private': all(s['environment_private'] and s['display_private'] for s in sessions),
        'private_display_cookie_auth': runner.display_private,
        'disposable_rsa4096_key': runner.key is not None,
        'drive_contained': runner.ws.refusals == 0 and all(s['drive_inside'] for s in sessions),
        'project_exclusion': exclusion['shipping_jungles_exclude_probe'] and exclusion['probe_has_no_checked_in_jungle'],
        'distinct_application_ids': exclusion['distinct_application_ids'],
        'unchanged_trees': trees[0][0] == trees[1][0],
        'unchanged_status': trees[0][1] == trees[1][1],
        **flags}
    expect(all(isolation.values()), 'isolation', 'isolation_check_failed')
    isolation['containment_checks'] = runner.ws.checks
    return {
        'schema': 1,
        'revision': revision(),
        'environment': {'sdk': tools.sdk_version, 'device': DEVICE},
        'app': {'id': PROBE_ID, 'package': PACKAGE, 'permissions': 0, 'settings': 1,
                'setting': 'empty-default password string'},
        'delivery': {'entry_point': 'AppBase.onStart', 'kind': 'simulated cold delivery in a foreground-only probe',
                     'phone_settings_callback': False, 'input_events_sent': 0},
        'launches': runner.launches,
        'installs_that_reset_state': dict(sorted(runner.resets.items())),
        'simulator_start_retries': runner.start_retries,
        'display_restarts': runner.display_restarts,
        'cases': {name: cases[name] for name in
                  ('stale_number', 'matching_save', 'redelivery_after_exit', 'origin_labels', 'parser')},
        'boundaries': cases['boundaries'],
        'negative_controls': {'path_refused': negatives['path'], 'missing_marker_detected': negatives['marker'],
                              'wrong_record_detected': negatives['record']},
        'isolation': isolation,
        'seconds': round(time.monotonic() - started),
        'limits': list(LIMITS),
    }


# ---------------------------------------------------------------- main

def deadline_hit(*_):
    raise ProbeFailure('run', 'deadline')


def terminated(*_):
    raise ProbeFailure('run', 'terminated')


def run(output):
    started = time.monotonic()
    deadline = started + RUN_SECONDS
    signal.signal(signal.SIGALRM, deadline_hit)
    signal.signal(signal.SIGTERM, terminated)
    signal.setitimer(signal.ITIMER_REAL, RUN_SECONDS)
    tools = resolve_tools()
    exclusion = project_exclusion()
    before = shipped_state()
    invented = Invented.generate()
    runner = None
    os.mkdir(output, 0o700)
    try:
        runner = Runner(tools, invented, 'positive', deadline)
        roots = [str(runner.ws.root), str(ROOT), str(Path.home()), (os.environ.get('TMPDIR') or '/tmp') + '/']
        runner.setup(BUILDS)
        cases = run_positive(runner)
        flags = runner.close()
        runner_for_report, runner = runner, None
        negatives = {
            'path': negative(tools, invented, 'path', 'path_escape', deadline, refuse_escaping_path),
            'marker': negative(tools, invented, 'marker', 'child_exited_before_marker', deadline, exit_before_marker,
                               [BUILDS[0], BUILDS[2], FAULT_BUILDS['exit-before-stop']]),
            'record': negative(tools, invented, 'record', 'wrong_record', deadline, wrong_record,
                               [BUILDS[0], BUILDS[2], BUILDS[3], FAULT_BUILDS['wrong-record']]),
        }
        report = assemble(tools, runner_for_report, cases, flags, negatives, (before, shipped_state()), exclusion, started)
        text = json.dumps(report, indent=2, sort_keys=True) + '\n'
        scrub(text, invented, roots)
        signal.setitimer(signal.ITIMER_REAL, 0)
        (output / 'results.json').write_text(text)
        print(f'settings probe passed: {output}/results.json')
    except BaseException:
        signal.setitimer(signal.ITIMER_REAL, 0)
        if runner is not None:
            runner.close()
        shutil.rmtree(output, ignore_errors=True)
        raise


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('output', type=Path, help='new directory for results.json; must not exist')
    output = parser.parse_args(argv).output.absolute()
    try:
        expect(output.parent.is_dir() and not os.path.lexists(output), 'output', 'not_a_new_directory')
        run(output)
    except ProbeFailure as failure:
        sys.exit(f'watch-settings-probe: FAIL {failure}')
    except Exception as error:
        sys.exit(f'watch-settings-probe: FAIL internal: {type(error).__name__}')


if __name__ == '__main__':
    if len(sys.argv) == 3 and sys.argv[1] == '--session':
        session_main(sys.argv[2])
    else:
        main(sys.argv[1:])
