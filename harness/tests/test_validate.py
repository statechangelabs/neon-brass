import json
import tempfile
import unittest
from pathlib import Path

from helpers import make_trace, write_rows

import validate_traces as vt


class ValidateTraceTest(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())

    def check(self, rows):
        errs, warns, info = vt.validate_trace(write_rows(self.tmp / "t.jsonl", rows))
        return errs, info

    def test_valid_trace(self):
        errs, info = self.check(make_trace())
        self.assertEqual(errs, [])
        self.assertEqual(info["decisions"], 6)
        self.assertEqual(info["winner"], 0)

    def test_truncated_trace(self):
        errs, _ = self.check(make_trace()[:-1])
        self.assertTrue(any("last line must be match_end" in e for e in errs))

    def test_missing_field_and_bad_types(self):
        rows = make_trace()
        del rows[1]["obs"]
        rows[2]["tick"] = "5"
        errs, _ = self.check(rows)
        self.assertTrue(any("missing 'obs'" in e for e in errs))
        self.assertTrue(any("'tick' must be int" in e for e in errs))

    def test_apply_before_tick(self):
        rows = make_trace()
        rows[1]["apply_tick"] = rows[1]["tick"] - 1
        errs, _ = self.check(rows)
        self.assertTrue(any("apply_tick" in e for e in errs))

    def test_results_mismatch_and_pending(self):
        rows = make_trace()
        rows[1]["results"] = rows[1]["results"][:1]
        rows[2]["results"][0] = {"ok": False, "error": "pending"}
        errs, _ = self.check(rows)
        self.assertTrue(any("commands but" in e for e in errs))
        self.assertTrue(any("pending" in e for e in errs))

    def test_returns_must_match_rewards(self):
        rows = make_trace()
        rows[-1]["returns"] = [5.0, 0.0]
        errs, _ = self.check(rows)
        self.assertTrue(any("returns[0]" in e for e in errs))

    def test_first_shift_human_commands_have_no_decision_reward(self):
        for winner, terminal in [(0, 1), (1, -1), (2, 0)]:
            with self.subTest(winner=winner):
                rows = make_trace(winner=winner)
                rows[0]["controllers"][0] = {"type": "human"}
                for d in rows[1:-1]:
                    if d["player"] == 0:
                        d.update(controller="human", obs={}, reward={"step": 0.0, "shaping": {}})
                rows[-1].update(end_reason="scenario", returns=[terminal, rows[-1]["returns"][1]])
                self.assertEqual(self.check(rows)[0], [])
                rows[-1]["returns"][0] = terminal + 1
                self.assertTrue(any("returns[0]" in e for e in self.check(rows)[0]))
                rows[1]["reward"]["step"] = 1.0
                self.assertTrue(self.check(rows)[0], "an invented step reward cannot explain a bad return")

    def test_human_team_win_and_lower_places_in_a_draw(self):
        rows = make_trace(n=1)
        rows[0].update(teams=["a", "b", "a", "c"], factions=["hackers", "suits"] * 2,
                       controllers=[{"type": "human"}] * 4)
        rows[1:-1] = [dict(rows[1], player=p, controller="human", obs={},
                           reward={"step": 0.0, "shaping": {}}) for p in range(4)]
        rows[-1].update(winner=0, winners=[0, 2], places=[1, 2, 1, 3], returns=[1, -1, 1, -1])
        self.assertEqual(self.check(rows)[0], [])
        rows[-1].update(winner=4, winners=[], places=[1, 1, 1, 4], returns=[0, 0, 0, -1])
        self.assertEqual(self.check(rows)[0], [])
        rows[-1]["returns"][3] = 0
        self.assertTrue(any("returns[3]" in e for e in self.check(rows)[0]))

    def test_online_peer_uses_the_same_immediate_command_path(self):
        rows = make_trace(n=1)
        rows[0]["controllers"][1] = {"type": "online"}
        rows[2].update(controller="online", obs={}, reward={"step": 0.0, "shaping": {}})
        rows[-1]["returns"][1] = -1
        self.assertEqual(self.check(rows)[0], [])
        rows[-1]["returns"][1] = 0
        self.assertTrue(any("returns[1]" in e for e in self.check(rows)[0]))

    def test_human_without_orders_still_gets_the_outcome(self):
        rows = make_trace(n=1)
        rows[0]["controllers"][0] = {"type": "human"}
        del rows[1]
        rows[-1]["returns"][0] = 1
        self.assertEqual(self.check(rows)[0], [])
        rows[-1]["returns"][0] = 0
        self.assertTrue(any("returns[0]" in e for e in self.check(rows)[0]))

    def test_match_id_change(self):
        rows = make_trace()
        rows[3]["match_id"] = "other"
        errs, _ = self.check(rows)
        self.assertTrue(any("match_id changes" in e for e in errs))

    def test_gzipped_trace(self):
        # finished leagues may keep traces as .jsonl.gz; the validator reads them like plain ones
        import gzip
        plain = write_rows(self.tmp / "t.jsonl", make_trace())
        gz = self.tmp / "t.jsonl.gz"
        with open(plain, "rb") as f, gzip.open(gz, "wb") as g:
            g.write(f.read())
        errs, _, info = vt.validate_trace(gz)
        self.assertEqual(errs, [])
        self.assertEqual(info["decisions"], 6)

    def test_lean_trace_may_drop_obs_of_unrecorded_turns(self):
        # config "trace_lean": a decision with no prompt_meta.system_prompt is written without obs
        rows = make_trace()
        rows[0]["config"]["trace_lean"] = True
        del rows[1]["obs"]
        errs, _ = self.check(rows)
        self.assertEqual(errs, [])
        rows[2]["prompt_meta"]["system_prompt"] = "rules"      # a recorded turn must keep its obs
        del rows[2]["obs"]
        errs, _ = self.check(rows)
        self.assertTrue(any("missing 'obs'" in e for e in errs))
        rows = make_trace()                                     # not lean: obs is required
        del rows[1]["obs"]
        errs, _ = self.check(rows)
        self.assertTrue(any("missing 'obs'" in e for e in errs))

    def test_missing_last_decision(self):
        rows = make_trace()
        del rows[1]["obs"]["last_decision"]
        errs, _ = self.check(rows)
        self.assertTrue(any("last_decision" in e for e in errs))

    def test_replay_validation(self):
        good = {"v": 1, "config": {}, "actions": [{"tick": 0, "player": 0, "cmd": {"tool": "stop", "units": [1]}},
                                                  {"tick": 3, "player": 1, "cmd": {"tool": "stop", "units": [2]}}],
                "final_hash": 123, "ticks": 10}
        p = self.tmp / "a.replay.json"
        p.write_text(json.dumps(good))
        self.assertEqual(vt.validate_replay(p), [])
        good["actions"].reverse()
        p.write_text(json.dumps(good))
        self.assertTrue(vt.validate_replay(p))

    def test_cli_exit_codes(self):
        write_rows(self.tmp / "ok" / "a.jsonl", make_trace())
        self.assertEqual(vt.main([str(self.tmp / "ok")]), 0)
        write_rows(self.tmp / "bad" / "b.jsonl", make_trace()[:-1])
        self.assertEqual(vt.main([str(self.tmp / "bad")]), 1)


if __name__ == "__main__":
    unittest.main()
