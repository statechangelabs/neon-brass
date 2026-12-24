# Notes behind AGENTS.md

**Job:** an agent with no history opens this repository to change or run something, and
needs to get the game and harness running, know what must not break, and know where the
rest is written down. Read once per session, by every agent that works here.

Source: Ray Deck's task of 2026-12-12 (Orca task `task_f21d14f72c0d`): "write what a cold
agent or person needs: what the game and harness are, how the code is laid out, how to set
up, build, run and test it on macOS ... and what is unfinished or broken." Everything
below is the writer's (Claude's) reading of the repo at commit `fd2d724`, checked by
running it on an M3 Max Mac that day, unless marked otherwise.

## Ideas

- **The code is not on `main`.** `main` holds only the project brief. Work is a linear
  chain of `akshay-rakheja/*` branches; the newest tip on 2026-12-12 was
  `akshay-rakheja/increase-game-complexity-for`, which contains `lead` (PR #32),
  `spectator-ai-vs-ai`, `multi-agent-gameplay-design` and `nb-blender-models`. An agent
  that starts from `main` finds nothing to run. Goes stale when PR #32 or its successor
  merges. *Resolved 2026-12-13: #53 merged everything into `main`, which is now the
  integration branch.*
- **The sim's determinism is what everything else stands on.** Replays, trace validation,
  the v1 lock, cloud/local shard comparison and video export all re-run the sim and compare
  hashes. Integer math, own seeded RNG, ascending id order, no wall clock, no Node
  dependencies in `game/sim/`.
- **v1 is frozen bit for bit; new mechanics are v2.** `harness/v1_lock.py check` proves it
  (36 matches). Training data never mixes rulesets. Reason: v1 datasets and evals already
  exist and must stay comparable.
- **One action space.** A human click and a model tool call are the same command dict
  (spec §5). A feature only a human or only a model can use breaks the premise of the
  project.
- **`docs/spec.md` and `docs/spec-v2.md` are the contract between lanes;** lane docs
  describe what was built. On a disagreement the spec wins or is amended.
- **There is no CI** (the handoff rules it out to save Actions minutes), so the local
  suites are the only check and the pull request body carries their output. The one
  exception is `.github/workflows/web.yml` (#8), which deploys the browser build on pushes
  to `main` and on pull requests that touch `game/` or `web/`.
- **Godot's class cache.** `class_name` scripts resolve only after `--import`; a new
  script without it fails with a confusing "identifier not declared". `scripts/play.sh`
  re-imports when files are newer than the cache; direct `godot` invocations do not.
- **Secrets, weights, assets.** The repo is private today but written to go public (Halo
  submission needs a public fork). Keys only via env var names; GGUFs live in `user://`.
  Assets: licence list in README, every file logged in `ASSETS.md`.
- **Work lives in GitHub issues** with lane/status labels (docs/HANDOFF.md).
- **Things that cost money or publish:** `remote_api` players, `harness/cloud/*` (HF Jobs,
  Modal), Hugging Face uploads. The docs mark several as needing Akshay's go-ahead.

- **"The other player" may be three.** Added 2026-12-23 with #121 (two to four seats). The writer's (Claude's) own
  inference, not the owner's words; the owner asked for matches of up to four, 2 on 2 and everyone alone. Why it matters:
  before #121 nearly every part of the code said "the other one" as `1 - p`, `for p in 2`, `[0, 0]` or "2 means a draw" (the
  list is in #121). Such a line passes every two-player test, so nothing but a reader who knows better catches it. Code
  cannot hold it: `1 - p` is right in v1 and the microscenarios.
- **The source had fallen behind.** On 2026-12-23 `AGENTS.md` held several changes made in it directly (downloads, the
  online server, the audio checks, The Circuit). `annotated.md` was brought up to it, checked to compile to the same bytes,
  before #121's change.

## Not in the file (kept here)

- Halo competition detail (cutoff Dec 13 2026): `docs/submission-plan.md`. Dated; not for
  every reader.
- Measured timings on the M3 Max: import 6 s, bot-vs-bot headless match 6 s, sim selftest
  9 s, v2 selftest 22 s, AI tests 30 s, v1 lock 24 s, harness unittest 41 s.
- No cold read by a second agent was done for the first version (the writing task barred
  subagents). The first reconsideration should do one.
