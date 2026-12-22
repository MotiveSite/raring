#!/usr/bin/env python3
"""List/check statically named project calls from glance and service code.

Monkey C's compiler permits calls into code it strips from the glance or
background PRG.
This source check follows class/module annotations, local calls, constructors
and Owner.function calls. Dynamic object/SDK calls cannot be resolved here;
watch-app-shots.sh's glance fixture covers the actual reduced executable too.
"""
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
# Garmin calls these only in the foreground even though AppBase itself also
# loads in the glance process (see RaringApp.mc, Background process).
FOREGROUND = {"RaringApp.getInitialView", "RaringApp.onBackgroundData"}
# And this only in the glance process, never in the service.
GLANCE = {"RaringApp.getGlanceView"}
DECL = re.compile(r"(?P<annotations>(?:\s*\(:[^)]*\))*)\s*(?:(?:private|public|static)\s+)*(?P<kind>class|module|function)\s+(?P<name>\w+)[^{;]*\{")


def clean(source):
    return re.sub(r'//[^\n]*|/\*.*?\*/|"(?:\\.|[^"\\])*"',
                  lambda m: "\n" * m[0].count("\n") + " " * (len(m[0]) - m[0].count("\n")), source, flags=re.S)


def declarations(paths):
    functions, owners = {}, {}
    for path, source in paths:
        code = clean(source)
        scopes = []
        for match in DECL.finditer(code):
            start = match.end()
            depth, end = 1, start
            while depth and end < len(code):
                depth += (code[end] == "{") - (code[end] == "}")
                end += 1
            parents = [s for s in scopes if s[0] <= match.start() < s[1]]
            annotations = set(re.findall(r":(\w+)", match["annotations"]))
            for scope in parents:
                annotations |= scope[3]
            name = match["name"]
            if match["kind"] != "function":
                scopes.append((start, end, name, annotations))
                owners[name] = annotations
                continue
            owner = parents[-1][2] if parents else ""
            key = f"{owner}.{name}" if owner else name
            functions[key] = (owner, annotations, code[start:end - 1], path, source.count("\n", 0, match.start()) + 1)
    return functions, owners


def check(paths, verbose=False, process="glance"):
    """Calls from `process` code (glance or background) into code it lacks."""
    functions, owners = declarations(paths)
    allowed = {"glance", "background"} if process == "glance" else {"background"}
    skipped = FOREGROUND if process == "glance" else FOREGROUND | GLANCE
    errors = []
    for caller, (owner, annotations, body, path, line) in functions.items():
        if process not in annotations or caller in skipped:
            continue
        calls = set()
        for match in re.finditer(r"(?:(\w+)\s*\.\s*)?(\w+)\s*\(", body):
            target, method = match.groups()
            # If the match starts after '.', it is a dynamic call chain, not
            # a bare local method (e.g. Storage.getValue(...).toString()).
            if target:
                key = f"{target}.{method}"
            elif method in owners:
                key = method
            else:
                key = f"{owner}.{method}" if owner else method
            if key in functions:
                calls.add((key, frozenset(functions[key][1])))
            elif key in owners:
                calls.add((key, frozenset(owners[key])))
        for callee, available in sorted(calls):
            if verbose:
                print(f"{path}:{line}: {caller} -> {callee}")
            if not available & allowed:
                need = " or ".join(f"(:{name})" for name in sorted(allowed, reverse=True))
                errors.append(f"{path}:{line}: {caller} -> {callee}: missing {need}")
    return errors


def self_test():
    good = '''(:glance) module Plan { function glance() { return Edge.aimState(); } }
module Edge { (:glance) function aimState() { return 1; } }
(:glance) class Glance { function onUpdate(dc) { Plan.glance(); font(); }
function font() { return 0; } }'''
    assert not check([("fixture.mc", good)])
    bad = good.replace("(:glance) function aimState", "function aimState")
    assert any("Plan.glance -> Edge.aimState" in error for error in check([("fixture.mc", bad)]))
    assert not check([("fixture.mc", good.replace("(:glance) function aimState", "(:background) function aimState"))])
    bad = good + '\nmodule Hidden { function call() {} }\n(:glance) function outer() { Hidden.call(); }'
    assert any("outer -> Hidden.call" in error for error in check([("fixture.mc", bad)]))
    service = '''(:background) module Collect { function run() { Store.put(); } }
(:background) module Store { function put() {} }
module Store { function range() {} }'''
    assert not check([("fixture.mc", service)], process="background")
    bad = service.replace("Store.put();", "Store.put(); Store.range();")
    assert any("Collect.run -> Store.range" in error for error in check([("fixture.mc", bad)], process="background"))
    print("Glance checker mutation tests passed")


if __name__ == "__main__":
    self_test()
    def sources(*folders):
        return [(str(p.relative_to(ROOT)), p.read_text()) for folder in folders
                for p in sorted((ROOT / folder).glob("*.mc"))]
    shared = ("watch/raring-app/source", "watch/shared")
    errors = check(sources(*shared), "--list" in sys.argv)
    errors += check(sources(*shared), "--list" in sys.argv, process="background")
    if errors:
        sys.exit("\n".join(errors))
    print("Glance and service project calls retain their code annotations (dynamic/SDK calls require simulator coverage)")
