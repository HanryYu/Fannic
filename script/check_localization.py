#!/usr/bin/env python3
"""Check source-key coverage and format compatibility without requiring Xcode."""
import json
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parent.parent
RESOURCES = ROOT / "Sources/FanlineCore/Resources"
ENTRY = re.compile(r'^\s*("(?:[^"\\]|\\.)*")\s*=\s*("(?:[^"\\]|\\.)*");\s*$')
PLACEHOLDER = re.compile(r'%(?:\d+\$)?[0-9.]*[a-zA-Z@]')


def catalog(path):
    result = {}
    for number, line in enumerate(path.read_text().splitlines(), 1):
        if not line.strip() or line.lstrip().startswith("//"):
            continue
        match = ENTRY.fullmatch(line)
        assert match, f"{path}:{number}: invalid strings entry"
        key, value = map(json.loads, match.groups())
        assert key not in result, f"{path}:{number}: duplicate key {key}"
        result[key] = value
    return result


def main():
    english = catalog(RESOURCES / "en.lproj/Localizable.strings")
    for path in sorted(RESOURCES.glob("*.lproj/Localizable.strings")):
        localized = catalog(path)
        assert localized.keys() == english.keys(), f"{path}: language keys differ"
        for key, value in localized.items():
            assert value, f"{path}: empty translation for {key}"
            assert sorted(PLACEHOLDER.findall(key)) == sorted(PLACEHOLDER.findall(value)), f"{path}: placeholders differ for {key}"
    used = set()
    for source in (ROOT / "Sources").rglob("*.swift"):
        for literal in re.findall(r'L10n\.tr\(("(?:[^"\\]|\\.)*")', source.read_text()):
            assert r'\(' not in literal, f"{source}: use a format placeholder, not an interpolated key"
            used.add(json.loads(literal))
    assert not (used - english.keys()), f"Missing translations: {sorted(used - english.keys())}"
    print(f"PASS: {len(english)} entries per language, {len(used)} literal source keys, matching placeholders")


if __name__ == "__main__":
    main()
