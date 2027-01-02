"""Tests for structural validation of the recovered migration archive."""
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from scripts.validate_recovered_baseline import validate_archive


class RecoveredBaselineTests(unittest.TestCase):
    def test_accepts_complete_ordered_archive(self):
        with TemporaryDirectory() as directory:
            path = Path(directory) / "baseline.md"
            fence = "`" * 3
            headings = []
            for index in range(69):
                version = str(int("20261211190512") + index)
                headings.append(f"## {version} — migration_{index}")
            headings[-1] = "## 20261212175705 — migration_68"
            content = "# Reference archive\n" + "\n".join(
                heading + "\n\n" + fence + "sql\nSELECT 1;\n" + fence
                for heading in headings
            )
            path.write_text(content, encoding="utf-8")
            versions = validate_archive(path)
            self.assertEqual(len(versions), 69)

    def test_rejects_missing_record(self):
        with TemporaryDirectory() as directory:
            path = Path(directory) / "baseline.md"
            fence = "`" * 3
            path.write_text(
                "## 20261211190512 — first\n\n" + fence + "sql\nSELECT 1;\n" + fence,
                encoding="utf-8",
            )
            with self.assertRaisesRegex(ValueError, "Expected 69"):
                validate_archive(path)


if __name__ == "__main__":
    unittest.main()
