# Neon Brass

A steampunk-neon real-time strategy game for two to four players, where humans, scripted bots and LLM agents play each other through tool calls.

![A fight in Neon Brass: Hackers and Suits clash among brass-lit city blocks at night](docs/screens/readme/match.gif)

*A real match, captured in the game: Hackers against Suits in the Depth rules.*

## Play it

**Download the desktop game** for macOS, Windows or Linux at **<https://neonbrass.rakheja.xyz>**.
The builds are not signed yet, so your system warns about an unknown publisher the first time;
[docs/get-started.md](docs/get-started.md) shows how to open it.

**Your first match.** Open the game and choose **Play**: you against the scripted bot. Drag to
select, right-click to command, and press F1 for the controls. Build workers and a barracks,
gather brass, then take the other base. Choose **Spectate** to watch two bots, or set a seat to a
model ([Connect a model](docs/get-started.md#2-connect-a-model)): one running on your machine
through Ollama or llama.cpp, or one reached with your own API key. You can also play someone on
another computer ([docs/online.md](docs/online.md)).

**The browser build** is not on the website. It can be run locally, and it is the build where
your own agent can play a seat through WebMCP: see [docs/web.md](docs/web.md#the-browser-build).

## Research

Neon Brass started as a game and became a testbed for one question: how well can a language model
play a real-time game when it must use the same orders a person gives, and the clock does not wait
for it?

- **One action space.** A mouse click and a model's tool call are the same command, and one table
  generates both the UI's actions and the tool schema the model sees
  ([docs/ai.md](docs/ai.md)). Anyone can sit in a seat: a person, a scripted bot, a local model, a
  model through the Anthropic, OpenAI, Gemini or OpenRouter APIs, or your own agent through WebMCP
  ([docs/webmcp.md](docs/webmcp.md)). Seats can be mixed in one match.
- **Thinking costs game time.** In real-time play the game keeps running while a model thinks. In
  fast and headless runs, each decision's measured latency is charged to that player as game ticks.
  The model's reasoning shows in a thinking panel.
- **Matches make training data.** The headless harness plays seeded, deterministic matches and
  writes traces: each observation, the reply and the commands the game accepted
  ([docs/harness.md](docs/harness.md), [docs/halo.md](docs/halo.md)). A GRPO environment restores a
  saved game state, applies one model reply and plays on to score it ([docs/grpo_env.md](docs/grpo_env.md)).
- **Tests of robustness.** Friction (late orders, production and unit failures, wear) makes the
  battlefield unreliable, at three strengths (low, medium, high), and is off by default ([docs/friction.md](docs/friction.md)).
  Four small tactical drills (focus fire, hold a choke, mining under a raid, retreat a wounded unit)
  score one skill in seconds ([docs/scenarios.md](docs/scenarios.md)). Friction has been measured
  only on 40 scripted matches (10 per level): enough to see that its effects fire at their set
  rates, not to say how it changes the balance.
- **Overpressure** (an option of Depth, off): every workshop, tank and gun tower has a valve. Open, it works a third faster
  while its pressure climbs in everybody's sight, and in the end it bursts ([docs/pressure.md](docs/pressure.md)).

**Halo work.** With [White Circle's Halo](https://github.com/whitecircle/halo) framework we
post-trained Gemma 4 E2B to play, in five stages: SFT, DAgger, imitation of the hard bot, a second
DAgger round, then GRPO. It was an entry to the Halo competition, by Akshay Rakheja and Ray Deck
(co-author). Everything below is from the
[writeup](https://huggingface.co/spaces/akshayrakheja/neon-brass-halo-writeup)
(source: [docs/halo_submission/writeup.md](docs/halo_submission/writeup.md)).

- On the judged decision eval, which scores agreement with the scripted reference player on 300
  held-out game states with 3 seeds, the base model scores 0.080 and the submitted model 0.291.
  The paired gain is +0.211 (95% CI +0.174 to +0.248).
- The base model has not won a game in any of our runs. The submitted checkpoint won 7 of 60
  held-out games against the scripted bots, at real latency on an L4 GPU. Three of our checkpoints
  beat the scripted normal bot once each on the dev seeds, the first wins against normal in this
  project.
- The limits: ten games per cell is a small sample, and on the 30 eval-seed games the model won 2
  (both against easy) and lost every game against normal and hard. Scripted hard is unbeaten. The
  decision eval measures imitation of a scripted player, not strength. GRPO ran only 50 steps and
  barely moved.

Models, data and the announcement: the checkpoints
[SFT v2d](https://huggingface.co/akshayrakheja/neon-brass-gemma4-e2b-sft-v2d),
[v2f c360](https://huggingface.co/akshayrakheja/neon-brass-gemma4-e2b-sft-v2f-c360) and the
submitted [v2g c610](https://huggingface.co/akshayrakheja/neon-brass-gemma4-e2b-sft-v2g-c610)
(each also has `-merged` and `-gguf` repos), the
[agent trajectories](https://huggingface.co/datasets/akshayrakheja/neon-brass-halo-trajectories)
from building it, and the [announcement](https://x.com/akshayrakheja_/status/2132275343130308730).
The GGUF files have about 774 downloads in total (the three `-gguf` repos on Hugging Face, as of
2026-12-18).

Qwen models also play through Ollama (`qwen3:1.7b` is the catalog default), but Gemma 4 E2B is the
only model we have trained so far.

## Why it matters

Real-time strategy is an open-ended place to test agents: partial information, many decisions a
minute, and an opponent that keeps moving. Neon Brass makes that cheap to run and easy to inspect.

- It is an **open harness for training and evaluating agents** on real-time strategy: deterministic
  matches, replays that re-run to the same hash, batches, leagues and evals.
- Its **headless mode** runs matches at about 3,000 ticks a second and writes traces for
  fine-tuning.
- **WebMCP** lets your own agent play a seat in the browser build ([docs/webmcp.md](docs/webmcp.md)).
- **API seats** cover Anthropic, OpenAI, Gemini and OpenRouter, next to local models through
  Ollama, llama.cpp or any OpenAI-compatible server ([docs/ai.md](docs/ai.md)).

## Quick start

**Run the game from source.** You need [Godot 4.7](https://godotengine.org) (on macOS,
`brew install --cask godot`).

```sh
godot --headless --path game --import        # once per checkout
scripts/play.sh --play                       # you vs the scripted bot (scripts/play.sh alone opens the menu)
```

`scripts/play.sh --spectate` watches two bots. Setup, local models and the exported app are in
[docs/setup.md](docs/setup.md).

**Collect data headless.** You also need Python 3. From the repo root:

```sh
godot --headless --path game --import
godot --headless --path game -s res://runner/cli_main.gd -- --match=default --seed=7   # one match; prints one JSON line,
                                                                                       # writes traces/ and recordings/
godot --headless --path game -s res://runner/cli_main.gd -- --verify-replay=recordings/run_default.replay.json
python3 harness/validate_traces.py traces/run_default.jsonl --replays recordings/
python3 harness/run_batch.py harness/batches/bots.json --verify                        # 80 matches, replays verified
python3 harness/halo_export.py traces/bots --out traces/exports/bots_sft.jsonl         # training rows (about 1 GB)
```

Headless runs and the harness use ruleset v1 (Rush) unless a config says `"ruleset": "v2"`, so
data already collected stays comparable. [docs/harness.md](docs/harness.md) has the rest.

## Project status

- **Works today:** the desktop game with human, scripted-bot, local-model and API-model seats,
  thinking panels, spectating, replays and video export, online matches, the headless harness,
  microscenarios and friction, and WebMCP in a local browser build.
- **Rules:** the **Depth** rules (ruleset v2: counters, tech, expansions, masts to hold, larger
  maps) are the default. They take two, three or four players, everyone alone or two against two
  ([docs/seats.md](docs/seats.md)), on hand-made maps or, as an
  experiment, on a new one made for the match ([docs/generated-maps.md](docs/generated-maps.md)). **Rush** (ruleset v1: three units, three buildings, one map) is the original
  game, frozen so earlier data stays comparable; pick it in match setup or with `--ruleset=v1`.
- **Unfinished:** the desktop builds are unsigned, the browser build is not on the website, and the
  models we trained cannot yet beat the scripted hard bot. [docs/status.md](docs/status.md) and the
  [issues](https://github.com/statechangelabs/neon-brass/issues) track the rest.

## Contributing

Read [CONTRIBUTING.md](CONTRIBUTING.md) and [AGENTS.md](AGENTS.md). Branch from `main`, open pull
requests against `main`, and run the local suites AGENTS.md lists; there is no CI. The docs for each
area are indexed in CONTRIBUTING.md.

## License and credits

The code is released under the [MIT license](LICENSE). The MIT license covers the code only: the
art, models, sounds, music and fonts keep their own licenses, listed in [CREDITS.md](CREDITS.md)
(full log in [ASSETS.md](ASSETS.md)).
