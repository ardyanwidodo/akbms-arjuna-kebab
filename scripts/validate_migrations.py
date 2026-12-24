#!/usr/bin/env python3
"""Validate the canonical Supabase migration directory before CI/release."""
from __future__ import annotations

import argparse
import re
from pathlib import Path
from typing import Callable

from pglast import parse_sql


class MigrationValidationError(ValueError):
    """Raised when migration files violate repository conventions."""


def validate_migrations(
    root: Path, parser: Callable[[str], object] = parse_sql
) -> list[Path]:
    """Validate migration placement, unique versions, and PostgreSQL syntax."""
    legacy_dir = root / "migrations"
    legacy_files = sorted(legacy_dir.glob("*.sql")) if legacy_dir.exists() else []
    if legacy_files:
        names = "\n".join(f"  - {path.relative_to(root)}" for path in legacy_files)
        raise MigrationValidationError(
            "Non-canonical root migrations/ directory detected. "
            "Reconcile these files into supabase/migrations/ with unique "
            "ordered timestamps before release:\n" + names
        )

    canonical_dir = root / "supabase" / "migrations"
    files = sorted(canonical_dir.glob("*.sql"))
    if not files:
        raise MigrationValidationError(
            "No migration files found in supabase/migrations/"
        )

    # Supabase migration names use a 14-digit version followed by a
    # non-empty, filename-safe description. Reject whitespace, path
    # punctuation, and empty descriptions before duplicate checks/parsing.
    filename_pattern = re.compile(r"\d{14}_[a-z0-9][a-z0-9_-]*\.sql")
    invalid_names = [
        path.name for path in files
        if filename_pattern.fullmatch(path.name) is None
    ]
    if invalid_names:
        raise MigrationValidationError(
            "Migration filenames must use a 14-digit timestamp prefix, "
            "underscore, and non-empty lowercase alphanumeric description "
            "(hyphens/underscores allowed): " + ", ".join(invalid_names)
        )

    versions = [path.name.split("_", 1)[0] for path in files]
    seen: set[str] = set()
    duplicates: set[str] = set()
    for version in versions:
        if version in seen:
            duplicates.add(version)
        seen.add(version)
    if duplicates:
        raise MigrationValidationError(
            "Duplicate migration version prefixes detected: "
            + ", ".join(sorted(duplicates))
        )

    for path in files:
        try:
            parser(path.read_text(encoding="utf-8"))
        except Exception as exc:
            raise MigrationValidationError(
                f"Invalid SQL in {path.relative_to(root)}: {exc}"
            ) from exc
    return files


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path.cwd())
    args = parser.parse_args()
    files = validate_migrations(args.root)
    for path in files:
        print(f"OK {path.relative_to(args.root)}")
    print(f"Validated {len(files)} canonical migration files")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
