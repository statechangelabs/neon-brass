# Status: what works, what is unfinished

A snapshot from 2026-12-12 at commit `fd2d724`, written after building and running the
project on an M3 Max Mac. The live backlog is the
[GitHub issues](https://github.com/statechangelabs/neon-brass/issues); this page is the
map, and goes stale.

## Works, and was run that day

- Import, headless bot-vs-bot match with trace and replay, replay hash verification.
- All five headless test suites ([setup.md](setup.md) "Tests").
- Rendered spectate under ruleset v1 and v2: 3D city, units, combat effects, HUD, minimap,
  thinking panels.
- A local model as a player through Ollama (`qwen3.5:4b` and `qwen3.5:0.8b`), both headless
  single decisions and a rendered match with its plan streaming into the thinking panel.
- Match setup screen with the model picker, which found the installed Ollama models.
- macOS app export, and a model-vs-bot match inside the exported app.

## Present in the repo, not run that day

Taken from the lane docs; each names its own proof command.

- Human play end to end (`--play`), hotseat, the UI self-test.
- Replay playback and MP4 export (`scripts/make_video.sh`, [video.md](video.md)).
- Batches, leagues, Halo export, DAgger and GRPO tooling, cloud runs
  ([harness.md](harness.md), [data-v2.md](data-v2.md), [grpo_env.md](grpo_env.md)).
- llama-server and GGUF download, remote API players.

## Added after the snapshot

- Microscenarios (#58): four tactical drills, `--scenario=` in the CLI and the game, `harness/scenarios.py`
  ([scenarios.md](scenarios.md)). No LLM has been scored on them yet.
- Friction (#59): seeded late orders, production variance, production failures and building wear on ruleset v2,
  levels off/low/medium/high, `--friction=` in the CLI and the game, `friction_levels` in batches
  ([friction.md](friction.md)). Measured with scripted bots only; no LLM has played under friction yet.
- Voice orders (#61): speak live orders in a coached match. Local Whisper `small.en` through whisper-server (an
  optional 190 MB download), macOS Dictation as the fallback, microphone input opt-in ([voice.md](voice.md)).
  Checked with synthetic audio and WAV files; no one has spoken into a real microphone with it yet.
- Online matches (#74): Play Online in the menu, by match code or quick match, through a small Cloudflare match server
  (`web/online/`) and deterministic lockstep ([online.md](online.md)). Checked end to end with two headless games
  through a local copy of the server and through the deployed one (`online.neonbrass.rakheja.xyz`), and through
  the real menus. Two people on two real computers have not played each other yet.
- Maps made from a seed (#127): `"map": "new"`, New map in match setup, two to four seats ([generated-maps.md](generated-maps.md)).

## Unfinished or known wrong

| What | Where |
|---|---|
| The fine-tuned model is published (`akshayrakheja/neon-brass-gemma4-e2b-sft-v2g-c610-gguf`), but the "Neon Brass Commander" entries in the model picker still point at placeholder `TODO-neon-brass/...` repos. | #12, [ai.md](ai.md) "Models" |
| Halo competition: submitted on 2026-12-13 (SFT v2g c610). Results are announced on Dec 21. Until then, push nothing to the public fork `akshay-rakheja/halo` or to the Hugging Face repos of the entry. | #39–#48, [halo_submission/](halo_submission/) |
| Ruleset v2 is still being tuned against a depth scorecard; doctrine presets are reported as worth ≤ 0. | #50, [depth.md](depth.md) |
| Player orders (your strategy and live coaching for a model seat): built; adherence not measured, replays do not show orders, the fine-tuned model has never seen an ORDERS block. | #51, [orders.md](orders.md) "Not done yet" |
| Mechs built from parts: a prototype behind `--mechs` on v2 (one frame, four parts). It has no toggle in the match setup menu, no depth measurement yet, and no prompt room left for more parts. | #60, [mechs.md](mechs.md) |
| Look-dev pass in progress. | #49 |
| No in-game how-to-play screen beyond F1. | #31 |
| Thinking panel and match setup use hard-coded small font sizes. | #37 |
| Movie Maker always captures at 1600x900 and scales. | #21 |
| MLX backend and the remote API clients (Anthropic, OpenAI, Gemini, OpenRouter) and their list-models calls (#77) were only tested against mock servers; no real match has been played through OpenAI's Responses API or Gemini yet (OpenRouter's path is the one the Sonnet data was played on). The Anthropic and OpenAI clients do not stream their thinking. | [ai.md](ai.md) "Stubbed or untested" |
| Sim: units do not block each other's paths; in v1 only the HQ accepts brass; fog updates every 0.5 s. v2: sensor positions leak through placement errors. | [sim.md](sim.md) "Known limitations" |
| The website is at neonbrass.statechange.ai (`web/statechange/`, published by hand); neonbrass.rakheja.xyz keeps the page it has had since #84 (`web/site/`, finished files). The Download buttons of both lead to the desktop downloads (#67). The browser build of the game is off the site since #66; its export and deploy code stay (`scripts/web_deploy.sh --game`). | [web.md](web.md), #66, #67, #84 |
| `README.md` said the repo is public; it is private. It is written to go public for the Halo submission, so the no-secrets rule stands. | |
| Desktop downloads (macOS universal, Windows and Linux x86_64) are built and published by an hourly release check (once main has game changes and an hour of quiet; it also registers a GitHub Release) or by a tag or by hand, and served at `/download/*`. The desktop game checks for a newer version once per launch and updates itself when the player clicks Update (#104). They are not signed: the first launch warns about an unknown publisher until the project has an Apple Developer ID (and notarization) and a Windows code-signing certificate. The macOS build was checked by hand on one Mac; Windows and Linux are checked headless in CI, never on a desktop with a display. | [downloads.md](downloads.md), #67, #104 |
| The five sides are nearer to even and not there: after three rounds of changes the Caravan wins 58 percent over all, and six of ten pairings lie 1 to 4 points outside 40 to 60 (hard scripted bots, 2,000 matches). The bot's waves walk in straight steps and stop at the pit of `roundhouse`, where the Hackers win 15 percent. | [factions.md](factions.md) "What is still off" |
| Maps made from a seed are an experiment: the proof on 400 unused maps for two players was played and not passed. Between equal scripted bots one start won both matches of a pair 637 times in 1,162 (54.8 %, at most 605 allowed), and the plain and boom plans are called uneven. Three seats, four seats and teams were never counted. A few kinds of ground are not offered on small maps for three and four, and two not on huge ones for four alone. The frame rate on large maps was not measured. | #127, [generated-maps.md](generated-maps.md) |

## Found while setting up

- A fresh checkout of `main` has nothing to run, and nothing in it said where the code is.
  `README.md` and `AGENTS.md` now say so.
- The README's quick start named `qwen3:1.7b` as the model to use; it is the catalog
  default but has to be pulled first. Any installed Ollama tag works.
- The sim self-test has one wall-clock check (`headless sim >= 2000 ticks/s`,
  `game/sim/selftest.gd`). It failed once in five runs that day, while a rendered match and
  Ollama were busy on the same machine (the passing runs under that load measured 2,359 and
  2,615 ticks/s; an idle machine 3,214). The failing line was not captured, so the cause is
  inferred. Since December 24 the check compares the sim with a fixed piece of work timed
  between its steps (`game/sim/yardstick.gd`), so a busy machine no longer fails it.
- No build breakage: the project imported and ran unmodified on Godot 4.7.2.
