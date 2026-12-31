"""Reads the simulator's copy of an app's Application.Storage and its published complications.

Both are read only, so a check can see what a release build holds without changing it. The storage file is
a journal of serialized key and value pairs that keeps replaced copies; the index beside it names the live
ones by the offset of the 16 bytes before each pair.
"""
import collections
import re
import struct

STRINGS = bytes.fromhex('abcdabcd')
DATA = bytes.fromhex('da7ada7a')


def _section(data, at):
    size = struct.unpack('>I', data[at + 4:at + 8])[0]
    return data[at + 8:at + 8 + size], at + 8 + size


def _strings(table):
    out, at = {}, 0
    while at < len(table):
        size = struct.unpack('>H', table[at:at + 2])[0]
        out[at] = table[at + 2:at + 1 + size].decode(errors='replace')
        at += 2 + size
    return out


def _tree(body, table):
    """One Monkey C value. Containers' members follow the containers, breadth first."""
    at = 0
    fixed = {1: '>i', 2: '>f', 0x0e: '>q', 0x0f: '>d'}

    def one():
        nonlocal at
        kind = body[at]
        at += 1
        if kind == 0:
            return None
        if kind in fixed:
            value = struct.unpack_from(fixed[kind], body, at)[0]
            at += struct.calcsize(fixed[kind])
            return value
        if kind in (3, 5, 0x0b):
            number = struct.unpack_from('>I', body, at)[0]
            at += 4
            return table[number] if kind == 3 else (kind, number, [])
        if kind == 9:
            at += 1
            return body[at - 1] != 0
        raise ValueError(f'unknown value type {kind}')

    root = one()
    queue = collections.deque([root] if isinstance(root, tuple) else [])
    while queue:
        kind, count, members = queue.popleft()
        for _ in range(count * (2 if kind == 0x0b else 1)):
            value = one()
            members.append(value)
            if isinstance(value, tuple):
                queue.append(value)

    def build(value):
        if not isinstance(value, tuple):
            return value
        kind, _, members = value
        if kind == 5:
            return [build(v) for v in members]
        return {build(members[i]): build(members[i + 1]) for i in range(0, len(members), 2)}

    return build(root)


def _object(data, at):
    table = {}
    if data[at:at + 4] == STRINGS:
        raw, at = _section(data, at)
        table = _strings(raw)
    if data[at:at + 4] != DATA:
        raise ValueError('no value here')
    body, at = _section(data, at)
    return _tree(body, table), at


def decode(data, index):
    """{key: value} for the live pairs of one storage file and its index."""
    out, at = {}, 0
    while (at := data.find(STRINGS, at)) >= 0:
        if at < 16 or struct.pack('<I', at - 16) not in index:
            at += 4
            continue
        try:
            key, middle = _object(data, at)
            value, end = _object(data, middle)
        except (ValueError, KeyError, IndexError, struct.error):
            at += 4
            continue
        out[key] = value
        at = end
    return out


def apps_dir(tmp):
    return tmp / 'com.garmin.connectiq/GARMIN/APPS'


def storage(tmp, name='RARING-APP'):
    """The app's stored values under the simulator's temporary folder; {} before any are written."""
    base = apps_dir(tmp) / 'DATA'
    try:
        data, index = (base / f'{name}.DAT').read_bytes(), (base / f'{name}.IDX').read_bytes()
    except OSError:
        return {}
    return decode(data, index)


def publications(tmp, name='RARING-APP'):
    """{complication id: published text}, the values a face reads."""
    out = {}
    for path in sorted((apps_dir(tmp) / f'DATA/MEDIA/OBJSTORE/{name}/comp').glob('*.cmp')):
        try:
            data = path.read_bytes()
        except OSError:
            continue
        match = re.search(rb'1\|\d{9,}\|.*?(?=@\xc4|$)', data, re.DOTALL)
        if match:
            out[int(path.stem)] = match[0].decode(errors='replace')
    return out
