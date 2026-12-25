#!/usr/bin/env python3
"""Every key the Swift code asks for must exist in both languages, and unused keys are listed."""
import json, re, sys
from pathlib import Path

root = Path(__file__).resolve().parent.parent
table = json.loads((root / "Rekordo/Resources/Localizable.xcstrings").read_text())["strings"]
code = "\n".join(p.read_text() for p in sorted((root / "Rekordo").rglob("*.swift")))

def variants(key):
    return [key] if key in table else [k for k in (f"{key}_one", f"{key}_other") if k in table]

used, missing, patterns = set(), set(), []
literals = set(re.findall(r'"((?:[a-z][A-Za-z0-9]*)(?:\.(?:[A-Za-z0-9_]+|\\\([^"\n]*?\)))+)"', code))
prefixes = {k.split(".")[0] for k in table}
calls = set(re.findall(r'\bL(?:Rich)?\("((?:[^"\\]|\\\([^)]*\)+)+)"', code))
for key in literals | calls:
    if "\\(" in key:
        shape = re.sub(r"\\\((?:[^()]|\([^()]*\))*\)", "\0", key)
        patterns.append(re.compile("^" + "[^.]+".join(map(re.escape, shape.split("\0"))) + "(_one|_other|_zero)?$"))
        if key.split(".")[0] in ("recentFinds",): continue
        if not any(patterns[-1].match(k) for k in table): missing.add(key + "   (pattern)")
        continue
    found = variants(key)
    if found: used.update(found)
    elif key in calls or key.split(".")[0] in prefixes and not key.endswith((".json", ".db", ".csv")): missing.add(key)
for key, entry in table.items():
    langs = entry.get("localizations", {})
    if not {"en", "de"} <= set(langs): missing.add(f"{key}   (one language only)")
unused = [k for k in table if k not in used and not any(p.match(k) for p in patterns) and not k.endswith("_zero")]
if "--unused" in sys.argv: print("\n".join(unused))
print(f"{len(table)} keys, {len(unused)} unused, {len(missing)} missing")
for key in sorted(missing): print("  missing:", key)
sys.exit(bool(missing))
