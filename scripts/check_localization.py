#!/usr/bin/env python3
"""Check that every Localizable.strings file has the same keys as English and
that each translation keeps the English placeholders (%@, %d, %.1f, ...) in order.

Usage: python3 scripts/check_localization.py   (exit code 1 on any problem)
"""
import glob
import os
import re
import sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
ENTRY = re.compile(r'^"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)";', re.M)
PLACEHOLDER = re.compile(r"%(?:\d+\$)?[-+ 0#]*\d*(?:\.\d+)?(?:@|d|i|u|f|ld|lu|s)")


def load(path):
    with open(path, encoding="utf-8") as handle:
        return dict(ENTRY.findall(handle.read()))


def placeholders(text):
    return PLACEHOLDER.findall(text.replace("%%", ""))


def main():
    files = sorted(glob.glob(os.path.join(ROOT, "Localization", "*.lproj", "Localizable.strings")))
    english_path = os.path.join(ROOT, "Localization", "en.lproj", "Localizable.strings")
    english = load(english_path)
    problems = []
    for path in files:
        name = os.path.relpath(path, ROOT)
        table = load(path)
        for key in sorted(set(english) - set(table)):
            problems.append(f"{name}: missing key {key!r}")
        for key in sorted(set(table) - set(english)):
            problems.append(f"{name}: key not in English {key!r}")
        for key in sorted(set(table) & set(english)):
            if placeholders(table[key]) != placeholders(english[key]):
                problems.append(f"{name}: placeholders differ for {key!r}")
    for problem in problems:
        print(problem)
    print(f"Checked {len(files)} files, {len(english)} keys: {len(problems)} problem(s).")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
