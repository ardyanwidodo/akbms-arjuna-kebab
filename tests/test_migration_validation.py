"""Unit tests for the canonical Supabase migration validator."""
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from scripts.validate_migrations import MigrationValidationError, validate_migrations


class ValidateMigrationsTests(unittest.TestCase):
    def setUp(self):
        self.temp = TemporaryDirectory()
        self.root = Path(self.temp.name)
        (self.root / "supabase" / "migrations").mkdir(parents=True)

    def tearDown(self):
        self.temp.cleanup()

    def write_migration(self, name: str, sql: str = "SELECT 1;") -> Path:
        path = self.root / "supabase" / "migrations" / name
        path.write_text(sql, encoding="utf-8")
        return path

    def test_accepts_valid_canonical_migration(self):
        path = self.write_migration("20261219000100_example.sql")
        self.assertEqual(validate_migrations(self.root), [path])

    def test_accepts_hyphenated_and_underscored_descriptions(self):
        path = self.write_migration("20261219000100_example-name_v2.sql")
        self.assertEqual(validate_migrations(self.root), [path])

    def test_rejects_legacy_root_migrations(self):
        legacy = self.root / "migrations"
        legacy.mkdir()
        (legacy / "20261219000100_legacy.sql").write_text("SELECT 1;", encoding="utf-8")
        self.write_migration("20261219000200_example.sql")
        with self.assertRaisesRegex(MigrationValidationError, "Non-canonical"):
            validate_migrations(self.root)

    def test_rejects_duplicate_version_prefixes(self):
        self.write_migration("20261219000100_first.sql")
        self.write_migration("20261219000100_second.sql")
        with self.assertRaisesRegex(MigrationValidationError, "Duplicate"):
            validate_migrations(self.root)

    def test_rejects_malformed_migration_filenames(self):
        invalid_names = (
            "not-a-timestamp_example.sql",
            "2026121900010_short.sql",
            "202612190001000_long.sql",
            "20261219000100_.sql",
            "20261219000100_bad description.sql",
            "20261219000100_bad.description.sql",
            "20261219000100_Uppercase.sql",
            "٢٠٢٦١٢١٩٠٠٠١٠٠_example.sql",
        )
        for name in invalid_names:
            with self.subTest(name=name):
                self.write_migration(name)
                with self.assertRaisesRegex(
                    MigrationValidationError, "Migration filenames"
                ):
                    validate_migrations(self.root)
                (self.root / "supabase" / "migrations" / name).unlink()

    def test_rejects_invalid_postgresql_syntax(self):
        self.write_migration("20261219000100_invalid.sql", "SELEC broken;")
        with self.assertRaisesRegex(MigrationValidationError, "Invalid SQL"):
            validate_migrations(self.root)

    def test_rejects_empty_canonical_directory(self):
        with self.assertRaisesRegex(MigrationValidationError, "No migration files"):
            validate_migrations(self.root)


if __name__ == "__main__":
    unittest.main()
