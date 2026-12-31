#!/usr/bin/env python3
"""Check structural integrity of the recovered production migration archive.

This is deliberately not a migration replay: the archive is a historical
reference and must never be applied directly.
"""
from __future__ import annotations

import re
from pathlib import Path

HEADING = re.compile(r"^## ([0-9]{14}) — ([a-z0-9][a-z0-9_-]*)$", re.MULTILINE)
EXPECTED_COUNT = 69
EXPECTED_FIRST = "20261211190512"
EXPECTED_LAST = "20261212175705"


def validate_archive(path: Path) -> list[str]:
    content = path.read_text(encoding="utf-8")
    versions = HEADING.findall(content)
    fence = "`" * 3
    block_pattern = r"^" + re.escape(fence) + r"sql\s*\n(.*?)^" + re.escape(fence) + r"\s*$"
    sql_blocks = re.findall(block_pattern, content, re.MULTILINE | re.DOTALL)
    if len(versions) != EXPECTED_COUNT:
        raise ValueError(f"Expected {EXPECTED_COUNT} migration headings, found {len(versions)}")
    if len(sql_blocks) != EXPECTED_COUNT:
        raise ValueError(f"Expected {EXPECTED_COUNT} fenced SQL blocks, found {len(sql_blocks)}")
    if versions[0][0] != EXPECTED_FIRST or versions[-1][0] != EXPECTED_LAST:
        raise ValueError("Recovered migration version boundaries do not match the recovery metadata")
    ordered = [version for version, _ in versions]
    if any(left >= right for left, right in zip(ordered, ordered[1:])):
        raise ValueError("Recovered migration versions are not strictly increasing")
    if any(not block.strip() for block in sql_blocks):
        raise ValueError("Recovered archive contains an empty SQL block")
    return ordered


def main() -> int:
    root = Path(__file__).resolve().parents[1]
    archive = root / "docs" / "recovered-production-migration-baseline.md"
    versions = validate_archive(archive)
    print(f"Validated archive structure: {len(versions)} ordered SQL records")
    print(f"Version range: {versions[0]} .. {versions[-1]}")
    print("NOTE: structural integrity only; this does not validate executability or replay.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
