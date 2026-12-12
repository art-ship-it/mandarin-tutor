#!/usr/bin/env python3
"""Build a byte-offset index for the bundled Make Me a Hanzi graphics data."""

import argparse
import json
from datetime import date
from pathlib import Path


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("graphics_file", type=Path)
    parser.add_argument("index_file", type=Path)
    parser.add_argument("--source-revision", required=True)
    parser.add_argument("--modified-on", required=True, type=date.fromisoformat)
    args = parser.parse_args()

    entries: dict[str, int] = {}
    offset = 0
    with args.graphics_file.open("rb") as graphics:
        for line in graphics:
            row = json.loads(line)
            character = row.get("character")
            if not isinstance(character, str) or len(character) != 1:
                raise ValueError(f"Invalid character at byte offset {offset}")
            if character in entries:
                raise ValueError(f"Duplicate character {character!r}")
            entries[character] = offset
            offset += len(line)

    index = {
        "source": "Make Me a Hanzi graphics.txt",
        "sourceRevision": args.source_revision,
        "modifiedOn": args.modified_on.isoformat(),
        "modificationNotice": (
            f"Modified on {args.modified_on.isoformat()} by scripts/build-stroke-order-index.py; "
            "maps each character to its UTF-8 byte offset in graphics.txt."
        ),
        "entries": entries,
    }
    args.index_file.parent.mkdir(parents=True, exist_ok=True)
    args.index_file.write_text(
        json.dumps(index, ensure_ascii=False, separators=(",", ":"), sort_keys=True) + "\n",
        encoding="utf-8",
    )
    print(f"Indexed {len(entries)} characters from {args.graphics_file}")


if __name__ == "__main__":
    main()
