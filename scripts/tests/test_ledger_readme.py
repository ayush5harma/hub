"""The header rows in the ledger's README are the ones Code.gs looks for. Run: python3 -m unittest discover -s scripts/tests"""
import re
import unittest
from pathlib import Path

LEDGER = Path(__file__).resolve().parents[2] / "tools/hub-ledger"


class LedgerReadmeTests(unittest.TestCase):
    def test_the_header_rows_match_the_script(self) -> None:
        code = (LEDGER / "Code.gs").read_text()
        tabs = code[code.index("var TABS = {"):code.index("function doGet")]
        parts = re.split(r"name: '([^']+)'", tabs)[1:]
        wanted = {name: re.findall(r"\['[A-Za-z]+', '([^']+)'\]", body) for name, body in zip(parts[::2], parts[1::2])}
        readme = (LEDGER / "README.md").read_text()
        written = {name: line.split("\t") for name, line in re.findall(r"\*\*(\w+)\*\*\n\n```text\n(.+)\n```", readme)}
        # The script makes this tab and its header itself, so the README names its columns rather than
        # giving a line to paste.
        snapshot = wanted.pop("Snapshot")
        self.assertIn("Columns: " + ", ".join(f"**{column}**" for column in snapshot), readme)
        self.assertEqual(sorted(wanted), ["Agenda", "Inbox", "Leads"])
        self.assertEqual(written, wanted)


if __name__ == "__main__":
    unittest.main()
