#!/usr/bin/env python3
"""Reject clipped labels in face source and probe-drawn text.

Usage: scripts/watch-text-check.py [matrix-log-or-directory ...]
"""
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
SOURCE = [ROOT / 'watch/raring-face/source', ROOT / 'watch/shared']
ELLIPSIS = re.compile(r'…|\.\.\.|\\u2026', re.I)
CONDITIONS = set(re.findall(r'"([^"]+)"', (ROOT / 'watch/raring-face/source/Data.mc').read_text().split('const CONDITIONS = [', 1)[1].split('];', 1)[0]))


def literals(source):
    """Yield Monkey C quoted strings, not comments (including block comments)."""
    pattern = re.compile(r'"(?:\\.|[^"\\])*"|/\*[\s\S]*?\*/|//[^\n]*')
    for match in pattern.finditer(source):
        if match.group().startswith('"'):
            yield match.group()


def check_log(path):
    errors = []
    keys = {}
    for number, line in enumerate(path.read_text(errors='replace').splitlines(), 1):
        case = re.match(r'MATRIX (\d+) (\S+)', line)
        if case:
            keys[case.group(1)] = case.group(2)
        box = re.match(r'BOX (\d+) (.*?)\|', line)
        if box and ELLIPSIS.search(box.group(2)):
            errors.append(f'{path}:{number}: ellipsis in drawn text')
        if box and keys.get(box.group(1)) == 'weather' and '°' in box.group(2):
            label = box.group(2)
            parts = re.fullmatch(r'-?\d+°(?: (.*))?', label)
            if not parts or (parts.group(1) and parts.group(1) not in CONDITIONS):
                errors.append(f'{path}:{number}: weather is not a full condition: {label}')
        if line.startswith('EVENT '):
            match = re.match(r'EVENT (.*?)\|(.*)$', line)
            if match:
                drawn, title = match.groups()
                time, _, words = drawn.partition(' ')
                if not re.fullmatch(r'\d\d:\d\d', time) or (words and not title.startswith(words)) or (words and len(title) > len(words) and title[len(words)] != ' '):
                    errors.append(f'{path}:{number}: event title is not a whole-word prefix')
    return errors


def main():
    errors = []
    for directory in SOURCE:
        for path in directory.glob('*.mc'):
            for literal in literals(path.read_text()):
                if ELLIPSIS.search(literal):
                    errors.append(f'{path.relative_to(ROOT)}: ellipsis in string literal {literal}')
    for arg in sys.argv[1:]:
        path = Path(arg)
        for log in path.rglob('*.log') if path.is_dir() else [path]:
            errors += check_log(log)
    for error in errors:
        print(error)
    print(f'text check: {"FAIL" if errors else "PASS"} ({len(errors)} errors)')
    return bool(errors)


if __name__ == '__main__':
    sys.exit(main())
