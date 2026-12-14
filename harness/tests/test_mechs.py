"""The v2 mechs prototype (docs/mechs.md) in the harness: tool_schema reads the mechs export for a match with the
setting, and validate_traces checks a mechs trace against it. Plain v2 and v1 are pinned next to it."""
import tempfile
import unittest
from pathlib import Path

from helpers import write_rows

import tool_schema
import validate_traces as vt
from test_v2_harness import v2_trace


class ToolSchemaMechsTest(unittest.TestCase):
    def test_mechs_schema(self):
        e = tool_schema.tool_enums("v2", mechs=True)
        self.assertIn("mech", e["train.unit"])
        props = next(t["function"]["parameters"]["properties"] for t in tool_schema.load_tools(None, "v2", mechs=True)
                     if t["function"]["name"] == "train")
        self.assertEqual(props["loadout"]["items"]["enum"], ["gatling", "lance", "plating", "servos"])
        self.assertEqual(props["loadout"]["maxItems"], 3)

    def test_plain_v2_and_v1_unchanged(self):
        self.assertEqual(tool_schema.load_tools(None, "v2", mechs=False), tool_schema.load_tools(None, "v2"))
        self.assertNotIn("mech", tool_schema.tool_enums("v2")["train.unit"])
        self.assertEqual(tool_schema.load_tools(None, "v1", mechs=True), tool_schema.load_tools(None, "v1"))

    def test_without_the_export_falls_back_to_plain_v2(self):
        missing = Path(tempfile.mkdtemp()) / "none.json"
        self.assertIs(tool_schema.load_tools(missing, "v2", mechs=True), tool_schema.FALLBACK_TOOLS_V2)


class ValidateMechsTest(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.cmds = [{"tool": "train", "building": 3, "unit": "mech", "loadout": ["lance", "plating"], "count": 1}]

    def check(self, rows):
        return vt.validate_trace(write_rows(self.tmp / "t.jsonl", rows))

    def test_mechs_trace(self):
        rows = v2_trace(cmds=self.cmds)
        rows[0]["mechs"] = True
        rows[0]["config"]["mechs"] = True
        self.assertEqual(self.check(rows)[:2], ([], []))

    def test_mech_in_a_plain_v2_trace_warns(self):
        errs, warns, _ = self.check(v2_trace(cmds=self.cmds))
        self.assertEqual(errs, [])
        self.assertTrue(any("train.unit 'mech' not in the v2 schema" in w for w in warns), warns)


if __name__ == "__main__":
    unittest.main()
