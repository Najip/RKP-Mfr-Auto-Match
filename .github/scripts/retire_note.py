#!/usr/bin/env python3
# Strips the temporary companion note from the source once it has run its course.
# Removes everything between rec-note:start / rec-note:end markers (inclusive) and
# drops the now-orphaned rec.privateNote WebUI string in every language.
import sys

TARGETS = [
    "README.md",
    "README.zh-CN.md",
    "module/webroot/index.html",
]

changed = False
for path in TARGETS:
    try:
        with open(path, encoding="utf-8") as fh:
            original = fh.read()
    except FileNotFoundError:
        continue

    out, skip = [], False
    for line in original.split("\n"):
        if "rec-note:start" in line:
            skip = True
            continue
        if "rec-note:end" in line:
            skip = False
            continue
        if skip:
            continue
        if '"rec.privateNote"' in line:  # orphaned i18n string, both langs
            continue
        out.append(line)

    updated = "\n".join(out)
    if updated != original:
        with open(path, "w", encoding="utf-8") as fh:
            fh.write(updated)
        changed = True
        print("cleaned", path)

print("changed" if changed else "nothing to do")
