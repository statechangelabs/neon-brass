"""Replay joins, audience and training boundaries. No live model calls."""
import json
import os
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from helpers import decision, make_trace, write_rows
import halo_export
import run_batch
import training_record as tr
from common import find_godot, read_jsonl

GODOT = None if os.getenv("NB_SKIP_GODOT") else find_godot()


def event(tick, kind, source, target, **kw):
    return {"tick": tick, "type": "event", "event": kind, "from": source, "to": target, **kw}


def actions(decs):
    return [{"type": "action", "tick": o["tick"], "n": i, "seat": o["seat"], "cmd": o["cmd"], "ok": o["ok"]}
            for i, o in enumerate(tr.commands(decs))]


class RecordTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.trace = self.root / "tr" / "episode.jsonl"
        self.rows = make_trace()
        write_rows(self.trace, self.rows)

    @unittest.skipUnless(GODOT, "the game links orders")
    def test_later_fight_and_taking_a_mast(self):
        ds = tr.decisions([decision(2, 4, cmds=[dict(tool="train", building=3, unit="infantry", count=2)]),
                           decision(2, 9, cmds=[dict(tool="attack_move", units=[8, 9], x=28.0, y=4)]),
                           decision(2, 10, cmds=[dict(tool="move", units=[9, 8], x=30, y=3)],
                                    results=[dict(ok=True, skipped=[8])])])
        a, b, c = actions(ds)
        b["cmd"]["x"] = 28
        w = [a, event(5, "train_done", 3, 8, unit_type="infantry"), event(6, "train_done", 3, 9, unit_type="infantry"),
             b, c, event(15, "mast_capture", None, 7, owner=2, by_units=[8, 9]),
             dict(tick=26, type="shots", pairs=[[8, 19, 1, 72]]),
             event(26, "death", None, 19, unit_type="siege", owner=3, by_units=[8]),
             event(40, "death", None, 8, unit_type="infantry", owner=2),
             dict(tick=55, type="state", masts=[dict(id=7, seat=2)])]
        train, attack, move = tr.orders(ds, w)
        self.assertEqual([(f["what"], f["tick"], f["link"]) for f in train["facts"]],
                         [("trained", 5, "id"), ("trained", 6, "id"), ("hit_on_death", 26, "id"), ("fell", 40, "id")])
        self.assertEqual([f["unit"] for f in attack["facts"] if f["what"] == "replaced"], [9])
        self.assertEqual([f["link"] for f in attack["facts"] if f["what"] == "hit_on_death"], ["while"])
        self.assertEqual([f["what"] for f in move["facts"]], ["mast_taken", "mast_held"])
        self.assertEqual(move["facts"][0]["units"], [9])
        lose = event(60, "mast_capture", None, 7, owner=3, by_units=[20])
        self.assertEqual(tr.orders(ds, w + [lose])[-1]["facts"][-1]["what"], "mast_lost")

    @unittest.skipUnless(GODOT, "the game links orders")
    def test_two_sites_same_builder_same_tick_and_income(self):
        ds = tr.decisions([decision(0, 10, cmds=[dict(tool="build", unit=3, building=k, x=i, y=7)
                                                for i, k in enumerate(("factory", "depot"))])])
        w = [*actions(ds), event(10, "build_start", 3, 57, owner=0, unit_type="factory", resume=True),
             event(10, "build_start", 3, 87, owner=0, unit_type="depot"), event(12, "build_done", 3, 87, unit_type="depot"),
             event(25, "deposit", 4, 87, damage=12), event(35, "death", None, 57, unit_type="factory", owner=0)]
        factory, depot = tr.orders(ds, w)
        self.assertEqual({f.get("entity") for f in factory["facts"]}, {None, 57})
        self.assertEqual([f["what"] for f in depot["facts"]], ["site_placed", "finished", "banked_here"])
        self.assertEqual(depot["facts"][-1]["brass"], 12)

    @unittest.skipUnless(GODOT, "the game links orders")
    def test_queue_and_unapplied_commands(self):
        cmd = dict(tool="train", building=10, unit="worker")
        ds = tr.decisions([decision(0, 2, cmds=[cmd, cmd]), decision(0, 3, cmds=[dict(tool="cancel", building=10)]),
                           decision(0, 8, cost=20, cmds=[cmd], results=[dict(ok=False, error="not_applied")])])
        w = [*actions(ds)[:3], event(6, "train_done", 10, 20, unit_type="worker")]
        a, b, _, d = tr.orders(ds, w)
        self.assertEqual(a["facts"][0]["what"], "cancelled")
        self.assertEqual(b["facts"][0]["entity"], 20)
        self.assertNotIn("n", d)
        for bad in [w[1:], [*w, w[0]], [dict(w[0], ok=False), *w[1:]]]:
            with self.assertRaises(SystemExit):
                tr.orders(ds, bad)

    def test_reports_and_visibility_are_independent(self):
        state = {"entities": [dict(id=3, type="decoy_tank", x=1, y=2, seat=1, seen_by=[0]),
                              dict(id=4, type="tank", x=4, y=3, seat=1, seen_by=[1]),
                              dict(id=5, type="hq", x=8, y=7, seat=2, seen_by=[2])]}
        obs = {"visible_enemies": [dict(id=3, type="tank", x=1, y=2)],
               "reports": [dict(id=4, type="tank", x=1, y=2), dict(id=6, type="tank")],
               "known_enemy_buildings": [dict(id=5, type="hq", x=8, y=7)]}
        self.assertEqual([e["id"] for e in tr.unseen(state, 0)], [4, 5])
        self.assertEqual([e["status"] for e in tr.compare_reports(obs, state)], ["decoy", "as_told", "moved", "gone"])
        self.assertNotIn("decoy", json.dumps(obs))

    def test_messages_can_have_multiple_listeners_or_none(self):
        ds = tr.decisions(self.rows)
        path = tr.beside(self.trace, "talk")
        say = {"type": "say", "tick": 1, "from": "seat:2", "to": [0, 1], "heard_by": [0, 1], "kind": "order"}
        lines = [dict(type="talk_start", talk_v=1, match_id="m1"), dict(say, id="t0", text="Wait"),
                 dict(say, id="t1", text="Go"), dict(type="seen", say="t1", seat=0, decision="s0.d1", tick=10, apply_tick=12),
                 dict(type="seen", say="t1", seat=1, decision="s1.d2", tick=20, apply_tick=22), dict(type="talk_end", tick=35)]
        write_rows(path, lines)
        wait, go = tr.talk(self.trace, ds, self.rows)
        self.assertIsNone(wait["first_seen"])
        self.assertEqual(go["seen_by"]["1"]["decision"], "s1.d2")
        self.assertEqual(go["first_seen"]["tick"], 10)
        for bad in (lines[:-1], [dict(lines[0], match_id="other"), *lines[1:]],
                    [*lines[:3], dict(lines[3], seat=2), *lines[4:]]):
            write_rows(path, bad)
            with self.assertRaises(SystemExit):
                tr.talk(self.trace, ds, self.rows)

    def test_old_prompts_ignore_newer_stamp(self):
        ds = tr.decisions(self.rows)
        ds[0]["rec"]["prompt_meta"].update(order_tick=3, order="Later", orders_block="- Strategy: Rush.")
        for d in ds[1:3]:
            d["rec"]["prompt_meta"]["user_prompt"] = "- Strategy: Rush.\n- Latest order (given at tick 3, 0 s ago): Later"
        strategy, order = tr.talk(self.trace, ds)
        self.assertEqual(strategy["first_seen"]["decision"], "s0.d0")
        self.assertEqual(order["first_seen"], dict(tick=10, apply_tick=12, decision="s0.d1"))
        self.assertEqual(tr.beside("x.jsonl.gz", "world"), Path("x.world.ndjson"))

    def test_bad_replay_preserves_previous_record(self):
        path = tr.beside(self.trace, "world")
        path.write_text("previous")
        self.rows[-1]["final_hash_hex"] = "123"
        write_rows(self.trace, self.rows)
        start = dict(type="world_start", scope="world", world_v=1, seed=7)
        end = dict(type="world_end", scope="world", tick=35, final_hash_hex="123", ok=True)
        for bad in (dict(end, ok=False), dict(end, tick=32), dict(end, final_hash_hex="456"), dict(end, scope="seat")):
            with patch.object(tr, "play_again", return_value=[start, bad]), self.assertRaises(SystemExit):
                tr.make(self.trace, Path("fake"))
            self.assertEqual(path.read_text(), "previous")
            self.assertFalse(tr.beside(self.trace, "orders").exists())

    def export(self, fmt, *extra):
        out = self.root / "out.jsonl"
        args = halo_export.make_parser().parse_args([str(self.trace.parent), "--out", str(out), "--format", fmt,
                                                      "--min-group", "1", *extra])
        info = halo_export.export(args.paths, args)
        return out.read_bytes(), info

    def test_all_existing_formats_ignore_all_sidecars(self):
        formats = ("sft", "neutral", "kto", "grpo")
        before = {fmt: self.export(fmt) for fmt in formats}
        for kind in ("world", "talk", "orders"):
            tr.beside(self.trace, kind).write_text("not even JSON")
        for fmt in formats:
            self.assertTrue(before[fmt][0])
            self.assertEqual(before[fmt], self.export(fmt))

    def test_exclude_the_whole_film_take_even_when_relocated(self):
        self.rows[1]["raw"] = {"level": "hard"}
        write_rows(self.trace, self.rows)
        data, info = self.export("neutral", "--include-orders", "--include-hosted")
        self.assertEqual((data, info["mislabeled_matches"], info["bot_turns_under_a_models_name"]), (b"", 1, 1))
        self.rows[1]["raw"]["backend"] = "ollama"
        write_rows(self.trace, self.rows)
        self.assertEqual(self.export("neutral")[1]["records"], 6)

    def test_hosted_responses_opt_in(self):
        self.rows[0]["controllers"][0]["base_url"] = "https://external.example/v1"
        write_rows(self.trace, self.rows)
        self.assertEqual(self.export("neutral")[1]["hosted_decisions_skipped"], 3)
        self.assertEqual(self.export("neutral", "--include-hosted")[1]["records"], 6)

    @unittest.skipUnless(GODOT, "godot not available")
    def test_scripted_replay(self):
        run_batch.ensure_imported(GODOT)
        replay = self.root / "short.replay.json"
        import subprocess
        args = ["--match=default", "--ruleset=v2", "--max-ticks=300", "--seed=7", f"--trace={self.trace}",
                f"--replay-out={replay}", "--p0=scripted:hard", "--p1=scripted:normal"]
        subprocess.run(run_batch.godot_cmd(GODOT, args), capture_output=True, check=True, timeout=180)
        before = self.trace.read_bytes()
        r = tr.make(self.trace, replay)
        self.assertTrue(r["world"][-1]["ok"])
        self.assertEqual(r["world"][-1]["final_hash_hex"], r["trace"][-1]["final_hash_hex"])
        self.assertTrue(r["orders"])
        self.assertTrue(all(d["rec"]["tick"] in tr.states(r["world"]) for d in r["decisions"]))
        self.assertEqual(r["orders"], tr.make(self.trace, None)["orders"])
        self.assertEqual(before, self.trace.read_bytes())
        for kind in ("world", "orders"):
            self.assertTrue(all(w["scope"] == "world" for w in read_jsonl(tr.beside(self.trace, kind))))
        self.assertFalse(tr.beside(self.trace, "talk").exists())
