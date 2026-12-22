#!/usr/bin/env bash
# Tests and test tools wait for a condition or drive a clock, not a fixed sleep.
# A bounded poll interval, deliberate fixture delay or device wait with no
# observable signal needs a `no-sleeps: <why>` comment on the wait's line or
# immediately above it. Stale markers fail. The ceiling is the exact number
# of reviewed waits: only lower it as waits are removed; never raise it.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
readonly marker_ceiling=95
# Compare with the lowest ceiling in the first-parent history. A batch
# of commits can raise the ceiling and then lower it only partway in its next commit.
ceiling_file=scripts/check-no-sleeps.sh
ceiling_line='^readonly marker_ceiling=[0-9]+$'
prior_ceilings=()
if git rev-parse --verify --quiet HEAD >/dev/null; then
  changes=$(git log --first-parent --format=%H -G "$ceiling_line" -- "$ceiling_file")
  mapfile -t refs <<<"$changes"
  for ref in HEAD "${refs[@]}"; do
    [ -n "$ref" ] || continue
    if line=$(git show "$ref:$ceiling_file" 2>/dev/null | grep -E "$ceiling_line"); then
      prior_ceilings+=("${line#*=}")
    fi
  done
fi
exec python3 - "$marker_ceiling" "${prior_ceilings[@]}" <<'PY'
from pathlib import Path
import re
import sys

JS = {'.mjs', '.cjs', '.js', '.mts', '.cts', '.ts', '.tsx', '.jsx'}
SHELL = {'.sh', '.bash'}
SCRIPT = JS | SHELL | {'.py', '.java', '.kt', '.rs', '.mc'}
SHEBANG = re.compile(r'^#!.*[/\s]((?:a|ba|da|z|k)?sh|fish|node(?:js)?|bun|deno|python[\d.]*)(?=\s|$)')
RUST_TEST = re.compile(r'^\s*#\[(?:tokio::)?test\b', re.M)
SHELL_WAIT = re.compile(r'''(?<![\w.$-])sleep[ \t]+(?:[\d.'"$]|infinity\b)''')
NAMED_WAIT = re.compile(r'\b(?:thread::sleep|time::(?:sleep|sleep_until)|(?:time|asyncio)\.sleep|Thread\.sleep|TimeUnit\.[A-Z]+\.sleep|SystemClock\.sleep|waitForTimeout|Atomics\.wait|scheduler\.wait)\s*\(')
PY_WAIT = re.compile(r'\b(?:sleep|sleep_until)\s*\(')
TIMERS_MODULE = r'''['"](?:node:)?timers/promises['"]'''
JS_TIMER_IMPORT = re.compile(rf'\bimport\s+(\w+|\{{[^}}]*\}}|\*\s+as\s+\w+)\s+from\s*{TIMERS_MODULE}')
JS_TIMER_LOAD = rf'\b(?:require|(?:await\s+)?import)\s*\(\s*{TIMERS_MODULE}\s*\)'
JS_TIMER_BINDING = re.compile(rf'\b(?:const|let|var)\s+(\w+|\{{[^}}]*\}})\s*=\s*{JS_TIMER_LOAD}')
UTIL_MODULE = r'''['"](?:node:)?util['"]'''
PROMISIFY_TIMER = (
    rf'\b(?:(?:require\s*\(\s*{UTIL_MODULE}\s*\)|\w+)\s*\.\s*)?promisify\s*\(\s*setTimeout\s*\)'
)
JS_TIMER_CALL = re.compile(rf'(?:{JS_TIMER_LOAD}\s*\)?\s*\.setTimeout|{PROMISIFY_TIMER})\s*\(')
RUST_SLEEP_IMPORT = re.compile(r'\buse\s+(?:std::thread|tokio::time)::([^;]+);')
RUST_GROUPED_SLEEP_IMPORT = re.compile(
    r'\buse\s+(?:std::\{[^;]*?\bthread|tokio::\{[^;]*?\btime)::(\{[^}]*\}|sleep(?:_until)?\b(?:\s+as\s+\w+)?)'
)
HELPER = re.compile(r'\b(?:(?:const|let)\s+(\w+)\s*=|(?:async\s+)?function\s+(\w+)\s*\()')
PROMISE = re.compile(r'\bnew\s+Promise(?:<[^>\n]+>)?\s*\(')
TIMER = re.compile(r'\bsetTimeout\s*\(')
MARKER = re.compile(r'\s*no-sleeps:\s+(\S.*)')


def scripts():
    for path in Path('scripts').rglob('*'):
        if not path.is_file():
            continue
        if path.suffix in SCRIPT:
            yield path, path.suffix
            continue
        with path.open('rb') as source:
            match = SHEBANG.match(source.readline(256).decode(errors='replace'))
        if match:
            interpreter = match[1]
            yield path, '.py' if interpreter.startswith('python') else '.js' if interpreter in {'node', 'nodejs', 'bun', 'deno'} else '.sh'


def files():
    for path in Path('app/src/scripts').rglob('*.mjs'):
        yield path, path.suffix
    for path in Path('app/src/lib').rglob('*.test.*'):
        if path.suffix in JS:
            yield path, path.suffix
    for path in Path('crates').rglob('*.rs'):
        if {'tests', 'examples'}.intersection(path.parts) or RUST_TEST.search(path.read_text()):
            yield path, '.rs'
    for path in Path('app/src-tauri/src').rglob('*.rs'):
        yield path, '.rs'
    for path in Path('app/src-tauri/gen/android').rglob('*.kt'):
        if 'androidTest' in path.parts:
            yield path, '.kt'
    yield from scripts()


def marker_comment(line, lang):
    # Treat a marker as a comment, not as text printed by a fixture. Only do
    # this lexical pass on candidate lines; wait detection also sees embedded
    # scripts in test fixtures (e.g. a shell payload passed to bash -c).
    if 'no-sleeps:' not in line:
        return None
    quote = None
    escaped = False
    leaders = ('#',) if lang in SHELL | {'.py'} else ('//',)
    for i, c in enumerate(line):
        if escaped:
            escaped = False
        elif c == '\\' and quote != "'":
            escaped = True
        elif quote:
            if c == quote:
                quote = None
        elif c in "'\"`":
            quote = c
        elif line.startswith(leaders, i) and not line.startswith(('#!', '#['), i):
            match = MARKER.fullmatch(line[i + len(leaders[0]):].rstrip())
            return (i, match[1]) if match else None
    return None


def aliases(imports, member):
    for spec in imports:
        for name, alias in re.findall(rf'\b({member})\b(?:\s+as\s+(\w+))?', spec):
            yield alias or name


def calls(names):
    if names:
        return re.compile(r'(?<![\w.$:])(?:' + '|'.join(map(re.escape, sorted(names))) + r')\s*\(')
    return re.compile(r'(?!)')


def js_timer_names(source):
    for spec in JS_TIMER_IMPORT.findall(source) + JS_TIMER_BINDING.findall(source):
        if spec.startswith('{'):
            for alias, binding in re.findall(r'\bsetTimeout\b(?:\s+as\s+(\w+)|\s*:\s*(\w+))?', spec):
                yield alias or binding or 'setTimeout'
        else:
            yield f'{spec.split()[-1]}.setTimeout'
    yield from re.findall(rf'\b(?:const|let|var)\s+(\w+)\s*=\s*{PROMISIFY_TIMER}(?!\s*\()', source)


def timer_callback(args, name, *, skip_false=False):
    if not name:
        return False
    name = re.escape(name)
    wrapper = r'(?:\(\s*\)\s*=>\s*\{?|function\s*\(\s*\)\s*\{)'
    value = r'(?!\s*false\s*\))' if skip_false else ''
    return re.match(rf'\s*(?:{name}\s*,|{wrapper}\s*{name}\s*\({value})', args)


def promise_delay(lines, index):
    text = lines[index]
    for match in PROMISE.finditer(text):
        # Look within the Promise expression, including a callback on the next
        # few lines. Don't pair it with a later timer outside the expression.
        tail = '\n'.join([text[match.end():], *lines[index + 1:index + 5]])
        # An async executor is still an executor: without this "async" was read
        # as the resolve parameter's name, and the timer that resolved it was
        # never paired with it.
        executor = re.match(r'\s*(?:async\s+)?(?:function\s*)?\(?\s*(\w+)(?:\s*,\s*(\w+)\s*\))?', tail)
        resolve, reject = executor.groups() if executor else (None, None)
        depth, pos = 1, 0
        for timer in TIMER.finditer(tail):
            for token in re.finditer(r'[()]', tail[pos:timer.start()]):
                depth += 1 if token[0] == '(' else -1
                if depth == 0:
                    break
            if depth == 0:
                break
            args = tail[timer.end():]
            if not timer_callback(args, reject) and (
                '\n' not in tail[:timer.start()] or timer_callback(args, resolve, skip_false=True)
            ):
                return True
            pos = timer.start()
    return False


def inspect(path, lang):
    source = path.read_text()
    original = source.splitlines()
    code = []
    markers = {}
    block = False
    for i, line in enumerate(original):
        trimmed = line.lstrip()
        if block:
            _, end, line = trimmed.partition('*/')
            block = not end
            code.append(line)
            continue
        if lang not in SHELL | {'.py'} and trimmed.startswith('/*'):
            _, end, line = trimmed[2:].partition('*/')
            block = not end
            code.append(line)
            continue
        marker = marker_comment(line, lang)
        if marker:
            markers[i] = marker[0]
            line = line[:marker[0]]
        trimmed = line.lstrip()
        if trimmed.startswith('//') or (lang in SHELL | {'.py'} and trimmed.startswith('#') and not trimmed.startswith('#!')):
            line = ''
        code.append(line)

    real_waits = set()
    imported = set()
    if lang == '.rs':
        specs = RUST_SLEEP_IMPORT.findall(source) + RUST_GROUPED_SLEEP_IMPORT.findall(source)
        imported.update(aliases(specs, 'sleep(?:_until)?'))
    if lang in JS:
        imported.update(js_timer_names(source))
    imported_call = calls(imported)
    for i, line in enumerate(code):
        if NAMED_WAIT.search(line) or SHELL_WAIT.search(line) or imported_call.search(line) or (
            lang == '.py' and PY_WAIT.search(line) or lang in JS and (JS_TIMER_CALL.search(line) or promise_delay(code, i))
        ):
            real_waits.add(i)
    if lang in JS:
        # A named helper is not a whole-file exemption. Catch its awaited
        # callers as well, including aliases such as pause and delay.
        helpers = {'sleep'}
        for i in sorted(real_waits):
            helper = HELPER.search(code[i])
            if helper:
                helpers.add(helper[1] or helper[2])
        await_helper = re.compile(r'\bawait\s+(?:' + '|'.join(map(re.escape, sorted(helpers))) + r')\s*\(')
        real_waits.update(i for i, line in enumerate(code) if await_helper.search(line))

    problems = []
    for i in sorted(real_waits):
        if i not in markers and not (i - 1 in markers and not code[i - 1].strip()):
            problems.append(f'FAIL {path}:{i + 1} waits on a fixed sleep: {original[i].strip()[:88]}')
    for i, offset in markers.items():
        if i not in real_waits and not (not original[i][:offset].strip() and i + 1 in real_waits):
            problems.append(f'FAIL {path}:{i + 1} stale no-sleeps marker (no wait on this or its next line)')
    return problems, len(markers)


ceiling = int(sys.argv[1])
count = 0
problems = []
for path, lang in sorted(set(files())):
    findings, markers = inspect(path, lang)
    problems.extend(findings)
    count += markers
prior_ceiling = min(map(int, sys.argv[1:]))
if ceiling > prior_ceiling:
    problems.append(f'FAIL no-sleeps marker ceiling raised from {prior_ceiling} to {ceiling}; replace a wait, do not raise the ceiling')
if count > ceiling:
    problems.append(f'FAIL no-sleeps marker count {count} exceeds ceiling {ceiling}; replace a wait, do not raise the ceiling')
elif count < ceiling:
    problems.append(f'FAIL no-sleeps marker count {count} is below ceiling {ceiling}; lower the ceiling to {count}')
if problems:
    print('\n'.join(problems))
    print('Wait on the condition with a deadline or drive a test clock.')
    sys.exit(1)
print(f'ok   no unreviewed waits; {count} no-sleeps markers (ceiling {ceiling})')
PY
