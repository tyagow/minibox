#!/usr/bin/env python3
"""Stamp docs/BUILDS.md for one build.

usage: build-notes.py SOURCE DEST BUILD DATE [--fresh]

"## Próximo build" becomes "## Build BUILD · DATE" when it has at least one item.
With --fresh an empty "## Próximo build" goes back on top for the next install.
Prints "empty" when "Próximo build" had nothing written, else "stamped".
"""
import sys

NEXT = "## Próximo build"
TEMPLATE = f"{NEXT}\n\n### O que mudou\n\n### Como testar\n\n"


def main() -> int:
    if len(sys.argv) < 5:
        print(__doc__, file=sys.stderr)
        return 2
    source, dest, build, date = sys.argv[1:5]
    fresh = "--fresh" in sys.argv[5:]
    text = open(source, encoding="utf-8").read()
    lines = text.split("\n")
    try:
        start = lines.index(NEXT)
    except ValueError:
        open(dest, "w", encoding="utf-8").write(text)
        print("empty")
        return 0
    end = next((i for i in range(start + 1, len(lines)) if lines[i].startswith("## ")), len(lines))
    body = lines[start + 1:end]
    has_items = any(l.strip().startswith(("- ", "* ")) or l.strip()[:1].isdigit() for l in body)
    if not has_items:
        open(dest, "w", encoding="utf-8").write(text)
        print("empty")
        return 0
    stamped = [f"## Build {build} · {date}"] + body
    head = "\n".join(lines[:start]) + "\n"
    if fresh:
        head += TEMPLATE
    out = head + "\n".join(stamped + lines[end:])
    open(dest, "w", encoding="utf-8").write(out)
    print("stamped")
    return 0


if __name__ == "__main__":
    sys.exit(main())
