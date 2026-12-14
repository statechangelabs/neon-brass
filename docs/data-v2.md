# Ruleset v2 SFT data: plan and production run (Halo entry, 2026-12-11)

Status: **approved and run.** Akshay approved this plan and the pilot rows on 2026-12-11. The 20,000 games ran and were
audited the same day at the frozen commit e1848e0 (§7). Akshay chose the paced-median opponent cut (§7.4) on
2026-12-11: the training set is `sft_v2d_cmed` (54,931 train / 1,411 val rows).

The Halo entry trains and is judged on ruleset v2 (decision of 2026-12-11). v1 rows (SFT v1–v3) don't carry over:
- the rules prompt differs;
- stats and costs differ;
- the state lists labs, research, doctrines, bases, masts and sensors;
- the tool list has 14 tools (`research` is new).

So the first training run is SFT from base `gemma-4-E2B-it` on fresh v2 games.

## 1. Freeze

- The rules, maps and both bots are frozen at the commit that closes the balance round (#50).
- Games run from that commit in the worktree, with a clean tree. Every trace's `match_start` and every row's
  `metadata.git_sha` carries the commit.
- Any later change under `game/data/v2`, `game/sim` or `game/ai` makes a new data version. Rows from two versions are
  never mixed.

## 2. Who plays

- **500 recording variants:** `variant_league.py gen --ruleset v2 --diverse`.
  - Picked by farthest-point spread over the 12 v2 archetypes: rush, timing, boom, turtle, the four doctrine archetypes,
    masts, harass, adaptive and wild. That gives 41–42 per archetype.
  - Every variant records the rules-only prompt the student gets.
  - Each plays at a decision interval of 60–150 ticks, weighted toward Gemma's ~100.
  - The doctrine archetypes keep their faction: Swarm and Overclock play Hackers, Fortress and Drone Wing play Suits.
- **Anchors:** scripted easy, normal and hard, so ratings sit on the usual scale (normal = 1000).

## 3. Schedule

`gen --balanced`, 20,000 games, training seeds from 60,000. The reserved eval block 900000–909999 is skipped by the
seed stream and checked again by the exporter and the validator.

- **Focus games:** each variant is the focus seat of 40 games.
- **Sides:** its focus games are split 20 Hackers / 20 Suits. Pinned archetypes play their own side.
  - A pinned opponent fixes both sides, so the schedule picks opponents that let the variant play the side it has played
    less.
- **Maps:** the three maps rotate, 13–14 games each.
- **Opponents:** they go archetype by archetype in a shuffled cycle, so no archetype repeats before all 12 have come up.
  Five of each variant's 40 focus games (12.5%) are against normal or hard, in turn, which anchors the ratings.
- **Recording:** both seats record whenever both are variants. That's about 74 recorded seat-games per variant.
- **Speed:** about 41 games/min on this Mac at `--parallel 8` (~8 h alone). With the cloud runner
  (`harness/cloud/hf_batch.py`: Mac plus 8 HF cpu-xl jobs, determinism-gated by canary games played on both) it takes
  ~1¼ h for ~$8–10.
  - The run goes in two halves of 10k. The first half is audited before the second starts.
  - Traces are gzipped as games finish; 20k games are ~9 GB locally, ~6 GB uploaded.

Command (generated and audited 2026-12-11; regenerate at the frozen commit, which gives the same file because `gen`
is unchanged):
`python3 harness/variant_league.py gen --ruleset v2 --diverse --balanced --variants 500 --games 20000 --anchor-frac 0.15
--seed 61 --seed-start 60000 --batch-id league_v2d --out harness/batches/league_v2d.json`
The file is 66 MB, too big to commit, so it is regenerated where it runs. Regenerated at 9036e9e it is
byte-identical to the audited one: sha256 `24d4192aea53e60f87e4c3c78ad3e5d286ef61f99050348602b90affb2e31a79`.
The run checks that hash before any game starts.

Audit of that file: 20,000 games; 500 recording variants plus the 3 anchors; 41–42 variants per archetype; decision
intervals 60/80/100/120/150 ticks for 84/84/168/84/80 variants; 40 focus games per variant, 13/13/14 per map; pinned
variants 40 on their own side; 329 of 333 unpinned variants 20/20 and 4 at 21/19 (pinned opponents force a side), 6,662
Hackers vs 6,658 Suits overall; 2–3 games against each opponent archetype; seeds 60000–79999, unique, none in the eval
block; focus seat 0 in exactly half; both seats record in 17,500 games.

The batch file is audited before any game runs: focus games per variant, side and map split per variant, opponent
archetypes, anchor share, seeds. `harness/tests/test_league_v2.py::test_balanced` pins these properties.

## 4. From games to rows

1. **Check traces:** `validate_traces` on every trace. Replay-verify a random sample of 40 games (determinism).
2. **Rate:** `variant_league.py rate` (Bradley–Terry over all games).
3. **Harvest:** `variant_league.py harvest --keep-wait-only` runs `halo_export --winner-only --controller-type scripted
   --plan-placement split --thinking-style none --ruleset v2` and the select filters. It keeps:
   - only recorded seats, only in games that seat won;
   - only games where the opponent is rated at least 1000;
   - rejected commands dropped from the target;
   - `wait()` stripped from mixed turns;
   - a wait-only turn kept as one `wait(20)`, because SFT v3 never learned to hold when broke (v3b);
   - no target naming an id that the state cut from its lists ("...", "(+N more)"): the teacher sees the whole game,
     the student only the state, and the rules say to use only listed ids. The 24-game pilot dropped 4 of 3,692
     harvested rows (4 attacks on an enemy past a cut list, 1 gather on an unlisted node);
   - no exact duplicates.
4. **Select:** `select --cap-per-variant C --balance-factions`.
   - Proposed C = 150, giving a target of ~60k train rows (SFT v3 had 44k).
   - Rows are ~6.5k Gemma tokens, not the ~3.5k estimated from characters: the chat template also renders the 14 tool
     schemas (§7.5). `max_length` must be at least the longest row (7,403), or a cut row loses its answer (§7.5).
5. **Split:** validation is held out by whole game (~2.5%), so no game has rows on both sides.

What a row says:
- **PLAN line:** the bot's intent in plain words. It states only what the player can see (v3b): no private wave size or
  knob values.
  - Military parts are ordered defence, then the main army's order, then squads, then gathering; at most three. The PLAN
    line must not leave out the main army's order.
  - An empty army is never "gathered".
  - Reasons of commands cut by the 12-command cap are left out.
  - Every reason that comes with an order says something. The 2026-12-11 pilot audit (every reason from 24 games
    through `plan_text`) found three silent ones: focus fire, escorts and a worker resuming a site. 45 of 208 rows
    with an attack order had a PLAN line without it, some saying "Nothing needs new orders". Fixed in 7aa07ea
    (text only: the 24 games replay with the same commands, results and final hashes).
- **Tool calls:** the commands the sim accepted, 1–12 per row.
- **Build tiles:** the bot often builds on tiles that the state doesn't list. In 539 builds from 40 league games,
  394 (73%) were unlisted: all sensors, 87% of turrets and about 60% of home buildings. The sim accepts them, because
  v2 placement only needs the footprint in the map, explored, and clear of terrain, buildings and brass nodes. The v2
  rules used to say "Use only the ... build spots ... it lists", which these rows would contradict. Decided
  2026-12-11: the v2 rules now state the real placement rule, and the turn line says "Use only the ids and brass nodes
  it lists; build where the placement rule allows". The bot and the sim are unchanged, so balance is unaffected. The
  v2 system prompt is 9,683 chars (~2,420 tokens at chars/4) at the frozen commit. The judged scorer checks the same rule instead of
  treating every unlisted tile as bad.
- **Metadata:** match id, seed, map, ruleset, git sha, variant, archetype, faction, opponent and its rating, tick,
  decision interval, won.

## 5. Checks before training (all must pass; numbers go in the dataset card)

- `validate_sft.py --ruleset v2 --rules --allow-wait-only` on train and val. It requires:
  - one system prompt, byte-identical to the game's;
  - the side line and the PLAN request;
  - the v2 tool list (14 tools);
  - every call fitting its schema;
  - no eval seed;
  - no advisor, cheat sheet or cost line.
- Template parity (`template_parity.py`): the HF chat template render equals llama-server's render of the GGUF, on v2
  rows.
- Distribution report: rows by archetype, faction, map, game phase, tool and wait-only share, with any skew named.
- 30 random rows printed for Akshay to read before launch.

## 6. Train and evaluate

- **Training:** SFT from base on HF Jobs with the SFT v3 recipe:
  - 1 epoch;
  - lr 5e-5, cosine schedule;
  - 32 rows per step;
  - `max_length` 8192, not v3's 6144: v2 rows are ~6.5k tokens and 6144 cuts the answer off ~70% of them (§7.5).
    8192 is a truncation cap, not a model limit (Gemma 4 E2B takes 131,072 positions). With packing off a batch pads
    only to its longest row, so the cap doesn't change the cost; the rows' length does (~2.4× SFT v3's tokens).

  A cost estimate comes before launch.
- **Eval, in game:** normal and hard, seeds 900000–900004, both orders, 10 games each (the standing baseline), now on v2.
- **Eval, judged:** the Halo decision items are rebuilt from v2 games on the eval seeds. This needs the Halo folder's
  v2 port: tool schema, items, scorer, exporter, game copy.

## 7. Production run (2026-12-11)

Everything ran at the frozen commit e1848e0 on a clean tree. The record is in `harness/batches/league_v2d/`: ledgers,
audits, ratings, reports, hashes and the scripts. The data lives in `traces/league_v2d_run/` (gitignored) and is pinned
by the sha256 sums there.

### 7.1 Games

The batch (sha256 `24d4192a…`) ran in two halves of 10,000 pairings. Each half was audited before the next step.

| | h1 (g00000–g09999) | h2 (g10000–g19999) |
|---|---|---|
| Run | league_v2d-1211-1516 | league_v2d-1211-1552 |
| Where | 8 HF cpu-xl jobs + 1,339 games on the Mac | 10 cpu-xl jobs; the Mac played only the 48 canaries (disk) |
| Cloud cost | $3.82 (229 billed min) | $4.50 (270 billed min) |
| Games ok | 10,000 / 10,000, 27 draws | 10,000 / 10,000, 21 draws |
| Determinism gate | 48/48 canaries identical (8 shards) | 48/48 identical (10 shards) |
| validate_traces | 0 errors in 3,570,003 decisions | 0 errors in 3,746,375 decisions |
| Replays re-run on the frozen tree | 40/40 same final hash (all 9 shards) | 40/40 (all 10 shards) |
| End reasons | HQ 8,279, elimination 875, mast 716, tick cap 130 | HQ 8,408, elimination 823, mast 656, tick cap 113 |
| Median length | 11.5 min | 11.3 min |
| Suits share of decisive games | 54.6% | 54.7% |

Every trace starts with the frozen sha, ruleset v2 and its pairing's seed; no seed is in the eval block; every pairing
has exactly one ok game; every variant has 20 focus games per half. Total cloud cost $8.32. The halves are cut by
pairing index, so h2 holds 1,500 of the 2,500 anchor games.

### 7.2 Harvest

Each half was harvested from a `git archive` of e1848e0 with no rating cut (the cut is applied once, over both halves,
with the 20k ratings). The rows go through gzip as they are written: plain, a half is ~30 GB, because every row repeats
the system prompt.

| | h1 | h2 |
|---|---|---|
| Rows kept | 1,466,826 from 9,048 games | 1,386,666 from 8,547 games |
| Target names an id the state cut | 2,467 dropped | 2,850 dropped |
| Exact duplicates | 11,409 dropped | 10,680 dropped |
| Wait-only turns kept as one wait(20) | 291,225 (19.9%) | 278,496 (20.1%) |
| File | rows_h1.jsonl.gz, 558 MB | rows_h2.jsonl.gz, 527 MB |

Games with rows match the games a recording seat won (9,087 and 8,650), less those whose every row was filtered.

### 7.3 Ratings

Bradley–Terry over all 20,000 games, scripted normal = 1000. The table rates 502 players: the 500 paced variants,
normal (1,286 wins, 214 losses) and hard (1,147; 929–71). Easy is listed in the batch but has no games.

- Paced variants: quartiles 513 / 632 / 761, range −41 to 1,140. Only 6 are rated ≥ 1000, 31 ≥ 900, 82 ≥ 800.
- Archetype medians: boom 781, overclock 757, timing 743, fortress 737, rush 668, adaptive 605, turtle 588, masts 561,
  drone wing 532, swarm 527, harass 518, wild 422.

The paced bots decide every 60–150 ticks, like the student; the anchors don't. So nearly the whole paced field rates
below scripted normal.

### 7.4 The opponent cut

§4's harvest keeps only wins over opponents rated ≥ 1000, a number carried over from the v1 league. On v2 it keeps the
wins over normal, hard and 6 variants: 327 games. That conflicts with the plan's own aims (~60k rows, every bot type),
which Akshay approved together with it. Both sets are built; nothing else differs (cap 150, factions balanced, seed
1211, whole-game val 2.5%).

| | Cut 1000 (approved) | Cut 632.1 (paced median) |
|---|---|---|
| Rows (train / val) | 22,606 (22,074 / 532) | 56,342 (54,931 / 1,411) |
| Games (train / val) | 327 (319 / 8) | 6,071 (5,920 / 151) |
| Variants with rows | 177 of 500 | 486 of 500 |
| Rows per variant | median 150; 97 at the cap | median 131; 192 at the cap; 51 under 50 |
| Rows per archetype | 235 (turtle) to 4,122 (rush) | 2,637 (drone wing) to 6,026 (overclock) |
| Opponent rating quartiles | 1000 / 1000 / 1023 | 678 / 734 / 783 |
| Rows against normal or hard | 20,180 (89.3%) | 2,097 (3.7%) |
| Wait-only share (train) | 17.9% | 16.3% |
| Val sides (Suits / Hackers) | 428 / 104 | 659 / 752 |

Projected from the games (before faction balance): cut 900 → ~41k rows, 229 variants without rows; 800 → ~58k, 115;
700 → ~70k, 31; 0 → ~75k, 0.

Recommended and chosen (Akshay, 2026-12-11): the median. It is still "wins over the stronger half of the field", and
it is the only one of the two that meets the plan's aims. Any other cut is a ten-minute rebuild (`finish.sh CUT NAME`).

### 7.5 Checks (both sets)

- `validate_sft --ruleset v2 --rules --allow-wait-only`: 0 error rows in train and val; one system prompt; 0 duplicates.
- `check_rows.py`: PASS. Every row carries git_sha e1848e0, ruleset v2, a won game, an opponent at or above the cut and a
  training seed. Its seed and seats match its pairing. No game is in both splits. At most 150 rows per variant. Hackers
  and Suits rows are equal. No duplicate state + answer across the splits. Every row is a PLAN message, then 1–12 calls.
- Template parity: the HF render equals llama-server's render of the GGUF on 21 rows each of median train, median val and
  1000 train (prompt and full).
- **Tokens per row** (Gemma tokenizer, full render): median 6,451, p95 6,902, max 7,403. The system prompt is 3,122
  tokens, the 14 tool schemas 1,680, the state ~1,700 and the answer ~120. About 70% of rows exceed v3's `max_length`
  6144, so training uses 8192: the smallest round cap above the longest row, and the context the game gives
  llama-server (`game/ai/model_downloader.gd`), so training rows fit the window the model plays in.
- The prompt budget (docs/depth.md P5; "≤ 2,500 tokens" then, 3,000 since #71) has always been counted as chars/4:
  v1's "1,040 tokens" is 4,141 chars. By that count v2 is 2,420. By Gemma's tokenizer v1 is 1,329 tokens and v2 is
  3,122.

## Dependencies and gates

Nothing starts before its inputs are done. Work that runs early is preparation only (code, tests, plans) and is
redone or re-checked on the frozen commit.

| Step | Waits for | Runs early as preparation (redone after the freeze) |
|---|---|---|
| **Freeze v2** | Balance round decided; full validation and every gate passing on the exact final tree; player-orders merged only if benchmark-mode prompts are proven byte-identical (else merged after the data run) | — |
| Pilot (~20 games → rows → validator) | Freeze | Pipeline smoke on old v2 traces (done: 535 rows valid) |
| Production games (local + cloud) | Freeze; Akshay approves this plan and the pilot rows; cloud determinism re-checked on the frozen sha (cloud games are used only if identical to local) | Cloud runner built and smoke-tested on pre-freeze code |
| Dataset build and checks | All production games collected (ledger complete, every pairing once) | — |
| SFT launch | Dataset checks pass; Akshay reads the sample rows; cost estimate given | Training config |
| v2 eval items (judged eval) | Freeze; halo_task v2 port merged; built from frozen-commit games on eval seeds into a new versioned path | Port code and tests (no hardcoded rule values) |
| GRPO run | SFT checkpoint evaluated; pool rebuilt from frozen-commit traces | Env port and small noise study on pre-freeze rules (indicative only) |
| Sonnet scoreboard (~50 games) | Freeze; a trained checkpoint to rank | Plan and cost estimate |
| Submission and publishing | Final checkpoint chosen; Akshay's word to publish | Compliance checklist, writeup outline, partner-track research |

The final validation and the gates run on a copy of the repo at the exact final commit (`git archive`), not on the
balance-round scratch copies. Those were built from d04d009 plus data edits and lack the later bot-code changes.

Follow-ups found by the player-orders merge check (`harness/prompt_identity.py`, branch akshay-rakheja/orders-merge):
- **Orders games in an export.** `halo_export` must skip or tag decisions whose orders mode isn't benchmark before any
  strategy or coached games share an exported directory. Row metadata doesn't record the mode today.
- **Command limit for LLM seats.** Every LLM seat in evals and on the scoreboard must use `max_commands` 12, as the
  teachers do. The default of 6 renders a different system prompt from the one the model was trained on.
- **Re-check after the balance commit.** Rerun `prompt_identity.py` comparing the new head with the re-merged tree.

## Open for Akshay

- **SFT spend.** The estimate comes before launch. Rows are ~2.4× SFT v3's tokens; `max_length` 8192 itself adds no cost.
- Decided 2026-12-11: 20k games; cap 150 per variant; PLAN line style as in the pilot rows; opponent cut at the paced
  median (632.1), so the training set is `sft_v2d_cmed`.
