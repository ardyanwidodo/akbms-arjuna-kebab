"""Tests for structural validation of the recovered migration archive."""
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from scripts.validate_recovered_baseline import validate_archive


class RecoveredBaselineTests(unittest.TestCase):
    def test_accepts_complete_ordered_archive(self):
        with TemporaryDirectory() as directory:
            path = Path(directory) / "baseline.md"
            headings = []
            blocks = []
            for index in range(69):
                version = f"20261211{index:06d}"
                headings.append(f"## {version} — migration_{index}")
                blocks.append("SELECT 1;")
            content = (
                "# Reference archive\n"
                + "\n".join(
                    heading + "\n\n\`\`\`sql\n" + block + "\n\`\`\`"
                    for heading, block in zip(headings, blocks)
                )
            )
            # Use the real documented boundaries in this isolated fixture.
            content = content.replace("20261211000000", "20261211190512", 1)
            content = content.replace("20261211000068", "20261212175705", 1)
            path.write_text(content, encoding="utf-8")
            versions = validate_archive(path)
            self.assertEqual(len(versions), 69)

    def test_rejects_missing_record(self):
        with TemporaryDirectory() as directory:
            path = Path(directory) / "baseline.md"
            path.write_text(
                "## 20261211190512 — first\n\n\`\`\`sql\nSELECT 1;\n\`\`\`",
                encoding="utf-8",
            )
            with self.assertRaisesRegex(ValueError, "Expected 69"):
                validate_archive(path)


if __name__ == "__main__":
    unittest.main()
