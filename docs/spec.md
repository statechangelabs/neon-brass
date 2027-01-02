# Neon Brass — interface spec (v1)

This is the contract between lanes. Change it only through the lead (open a note in your final report if you need a change). Godot 4.7, GDScript, typed where practical.

## 0. Layout and ownership

```
game/                    Godot project (project.godot at game/)
  sim/        [SIM]      deterministic simulation, no Node/SceneTree deps (RefCounted/Resource only)
  data/       [SIM]      units.json, buildings.json, maps/*.json  (data-driven stats)
  ai/         [AI]       controllers, scripted bot, LLM clients, model catalog/downloader, prompt
  render/     [UI]       scenes/nodes that draw sim state, VFX, camera, minimap
  ui/         [UI]       HUD, menus, thinking panel, input handling, audio manager
  assets/     [ASSETS]   downloaded third-party assets (+ .import files)
  runner/     [HARNESS]  headless/rendered match runner, trace writer, replay player entry points
  main.tscn / main.gd [UI]   entry; dispatches on CLI args (see §7)
harness/      [HARNESS]  Python: batch runner, trace validation, HALO export, tests
docs/         lead owns spec.md; lanes may add docs/<lane>.md
ASSETS.md     [ASSETS]   licence log
scripts/      [REPLAY]   make_video.sh etc.
```
Lanes edit only their own directories. Need something in another lane's dir → work against the interface here, or tell the lead.

## 1. Time

- Fixed tick: **20 ticks/s** (`TICK_MS = 50`). All sim time is integer ticks. 1 game minute = 1200 ticks.
- Sim never reads wall-clock or global RNG. RNG = own `RandomNumberGenerator` seeded from config `seed` (`rng.seed`, advance only inside `step()` in a fixed order).
- Positions are **integer milli-tiles** (1 tile = 1000). Math is integer-only (use integer sqrt helper, no float in sim state). Entities are processed in ascending id order.
- Map: 64×64 tiles, tile coords 0..63.

## 2. Sim API (`game/sim/sim.gd`, `class_name Sim`)

```gdscript
func _init(config: Dictionary)          # §6 match config (map, seed, players[].faction)
func step() -> void                     # advance exactly one tick; applies queued commands due at this tick, then simulates
var tick: int
func submit(player: int, cmd: Dictionary, apply_tick: int = -1) -> Dictionary
    # validates + queues cmd (apply_tick -1 = next step). Returns {"ok": bool, "error": String?}
    # Invalid commands are rejected with a stable error code and never mutate state.
func observe(player: int) -> Dictionary # §3, fog-filtered, JSON-safe (ints/floats/strings/arrays/dicts only)
func view(player: int) -> Dictionary    # for rendering: {"entities":[...], "visible": PackedByteArray, "explored": PackedByteArray}; player -1 = omniscient (spectate)
func events_since(tick: int) -> Array   # transient VFX/audio events, §4
func winner() -> int                    # -1 running, 0/1 = winning player, 2 = draw (tick cap)
func state_hash() -> int                # hash of full state; used by replay/determinism tests
func action_log() -> Array              # [{ "tick": int, "player": int, "cmd": Dictionary }] actually applied, in order
func stats() -> Dictionary              # per-player: resources_gathered, units_built, units_lost, kills, buildings_built, hq_hp
```
Entity dict (used in `view()`): `{id, owner, kind: "unit"|"building"|"resource", type, x, y (float tiles), hp, max_hp, facing (radians), state: "idle"|"moving"|"attacking"|"gathering"|"building"|"constructing"|"training", target: id|-1, progress (0..1 for construction), carrying: int}`.

Sim must provide a headless self-test: `godot --headless --path game -s res://sim/selftest.gd` (determinism: two runs, same seed + action log ⇒ identical `state_hash()` each 100 ticks).

## 3. Game content (v1 slice)

One resource: **brass** (from `brass_node` resource entities, finite, e.g. 3000 each). Start 500 brass, 4 workers, 1 HQ. Population cap: 8 per HQ + 8 per `depot`(not in slice, cap fixed 40). Tech/research is out of the slice.

Ids are fixed; display names/flavour are ours (original). Stats live in `game/data/*.json`; SIM lane may tune numbers but must keep these ids and roles.

| id | role | Hackers (display) | Suits (display) |
|---|---|---|---|
| `hq` | win condition, trains `worker`, accepts brass | Signal Den | Corporate Tower |
| `barracks` | trains `infantry` | Rig Shop | Security Lobby |
| `factory` | trains `tank` (requires barracks) | Boiler Garage | Armour Works |
| `worker` | gather, build | Tinker | Clerk-Unit |
| `infantry` | cheap ranged | Cutout (fast, cheap, low hp) | Enforcer (sturdier) |
| `tank` | heavy, splash | Rattletrap (fast, fragile, EMP-slow shot) | Brassback (slow, heavy armour) |

Faction asymmetry: Hackers = cheaper/faster/weaker units; Suits = pricier/tougher, +income (workers carry more). Ability hook `use_ability` exists in the schema; slice implements one: Hacker `infantry` `hijack` (convert enemy worker at range, long cooldown). Suits: none yet (returns `error:"no_ability"`).

Win: destroy enemy `hq`. Tick cap 60 min (72000 ticks) ⇒ draw / winner by HQ hp %.

Fog of war: per-player visibility from unit/building vision radius; buildings once seen stay "explored" (last-known shown in `view`, not in `observe` enemy list). `observe` lists only currently visible enemies.

## 4. Events (`events_since`)

`{ "tick", "type": "shot"|"hit"|"death"|"build_start"|"build_done"|"train_done"|"gather"|"deposit"|"ability"|"hq_destroyed"|"alert", "x","y" (float tiles), "from": id?, "to": id?, "unit_type": String?, "owner": int?, "damage": int? }`
Render/audio consume these; they are not part of `state_hash` inputs.

## 5. Command schema = tool schema (one action space for humans and AIs)

Every command is `{"tool": String, ...args}`. Humans' UI produces exactly these. Unit ids reference `observe()` ids. The same JSON-Schema list is exposed to LLMs as tools (`game/ai/tools.gd` builds OpenAI-style `tools` from this; names below are the function names, args are the parameters).

| tool | args | semantics |
|---|---|---|
| `move` | `units:[id]`, `x:float`, `y:float` | move to tile coords |
| `attack` | `units:[id]`, `target:id` | chase and attack |
| `attack_move` | `units:[id]`, `x`, `y` | move, engaging anything visible en route |
| `stop` | `units:[id]` | |
| `gather` | `units:[id]` (workers), `node:id` | auto-loop gather→deposit at nearest HQ |
| `build` | `unit:id` (worker), `building:"barracks"\|"factory"`, `x:int`, `y:int` | places footprint at tile (top-left), worker walks and constructs; cost charged at placement |
| `train` | `building:id`, `unit:"worker"\|"infantry"\|"tank"`, `count:int=1` | queue (max 5) |
| `cancel` | `building:id`, `index:int` | cancel queue slot, refund |
| `set_rally` | `building:id`, `x`, `y`, `node:id?` | rally point (a brass node ⇒ workers auto-gather) |
| `use_ability` | `unit:id`, `ability:String`, `target:id?`, `x?`, `y?` | |
| `group` | `op:"set"\|"recall"`, `slot:0-9`, `units:[id]?` | control groups (stored in sim per player; recall returns ids in the result only, selection is a UI matter) |
| `wait` | `ticks:int` (1..200) | AI-only: "do nothing, call me again in N ticks"; never queued to sim |

`submit` result error codes (stable): `bad_tool`, `bad_args`, `not_owner`, `no_such_entity`, `not_visible`, `cant_afford`, `pop_cap`, `bad_placement`, `requires_building`, `queue_full`, `no_ability`, `on_cooldown`, `dead`.
Multi-unit commands skip dead or unknown ids and report them as `"skipped":[ids]` on an ok result. They fail with `dead` or `no_such_entity` only when no listed unit is left (see docs/sim.md, "Commands").

## 6. Match config (JSON; `game/runner` and `Sim._init` share it)

```json
{
  "seed": 1234,
  "map": "res://data/maps/district_one.json",
  "max_ticks": 72000,
  "players": [
    {"faction": "hackers", "controller": {"type": "scripted", "level": "normal"}},
    {"faction": "suits",   "controller": {"type": "llm", "backend": "ollama", "model": "gemma3:4b", "base_url": "http://127.0.0.1:11434", "think_ms_per_tick": 50, "max_think_ms": 20000}}
  ],
  "time_mode": "realtime" | "fast" | "fixed",
  "speed": 1.0,
  "fixed_latency_ticks": 0,
  "thinking_cost": "clock" | "tokens" | {"mode":"tokens","tokens_per_second":50,"ticks_per_decision":2,"fallback_tokens":128,"failed_ticks":20},
  "trace_path": "traces/run_0001.jsonl",
  "replay_path": "recordings/run_0001.replay.json",
  "headless": true
}
```
Controller types: `human`, `scripted` (levels `easy|normal|hard`), `llm` (backends `ollama|llama_server|mlx|openai_compat`), `webmcp` (browser build only: the player's own agent answers a model seat's turns through WebMCP tools, [webmcp.md](webmcp.md)), `remote_api` (`provider` `anthropic|openai|gemini|openrouter`, or another OpenAI-compatible host given by `base_url`; key from env var named in `api_key_env`, never in config files; see [ai.md](ai.md), Remote providers).
`online` is the other player's seat in an online match ([online.md](online.md)): no controller runs it; its commands arrive from the match server and apply at the tick they are stamped with. Such a config also carries `"online": {code, mode, seat, input_delay, proto}`; the Sim never reads it.
A bot profile (`game/ai/profiles/<name>.md`, [profiles.md](profiles.md)) resolves to an `llm` or `remote_api` dict with the rules-only eval seat's prompt settings, its mode and strategy, and `"profile": "<name>"`; controllers ignore that key, traces and the harness's labels use it.

Map JSON (`game/data/maps/*.json`): `{name, width, height, starts:[{x,y},{x,y}], tiles:[ "string per row, chars: . open, # blocked, ~ decoration-only" ], resources:[{type:"brass_node",x,y,amount}]}` — symmetric starts, ≥3 brass nodes per side + 2 contested in the middle.

## 7. CLI entry (`godot --path game [--headless] -- <args>`)

Handled in `game/main.gd`, which delegates to `runner/`:
- `--match=<config.json>`: run a match per config (headless or rendered), write trace/replay, print one JSON summary line to stdout: `{"winner":0,"ticks":9120,"wall_ms":8450,"trace":"...","replay":"..."}`; exit code 0.
- `--replay=<replay.json>`: play a replay (rendered), `--spectate` = rendered watch mode with no human.
- `--movie=<out.avi|png dir>`: combine with Godot `--write-movie` for video (REPLAY lane).
- no args: main menu → match setup (pick faction + controller per slot, model picker) → play.
Config overrides: `--seed=`, `--p0=<controllerjson-or-shorthand>`, `--p1=…`, `--speed=`, `--time-mode=`. The shorthand `profile:<name>` plays a bot profile; an unknown or invalid one stops the match with the reason. `remote:<provider>:<model>` (also `llm:remote:…`, `remote_api:<provider>:<model>`) plays a Remote API seat with that provider's key variable; `remote_api:<model>` alone keeps its old meaning (`claude-*` on Anthropic, anything else on OpenAI).

## 8. Controller interface (`game/ai/controller.gd`, `class_name Controller`, extends RefCounted)

```gdscript
var player: int
func decide(obs: Dictionary, ctx: Dictionary) -> Dictionary   # coroutine-capable: callers always `await` it
# ctx = {"tick":int, "last_cost": {"ms":int,"ticks":int}, "time_mode":String}
# returns {
#   "commands": [cmd,...],      # §5 commands (wait is returned as {"tool":"wait","ticks":n})
#   "thinking": String,          # reasoning text for the thinking panel (may be "")
#   "latency_ms": int,           # wall-clock of the model call(s); 0 for scripted
#   "tokens": {"prompt":int,"completion":int,"reasoning":int}?,
#   "raw": Variant?              # opaque, goes in the trace
# }
```
Humans are a Controller too only for tracing; the UI submits commands directly to `Sim.submit` and the runner logs them.

### Think-time rules (authoritative)
A **decision** = one `decide` call. The runner (`runner/match_runner.gd`) owns scheduling:
- Each agent has `ready_tick`. At the tick `T == ready_tick` it receives `observe(player)` and `await decide`.
- Cost in ticks: `cost = ceil(latency_ms * 1.0 / TICK_MS)` in `fast`/`realtime` mode (so a 3 s call costs 60 ticks of game time). In `fixed` mode `cost = fixed_latency_ticks` regardless of latency (deterministic; used for replays/tests/scripted). Scripted bots: cost 0, but they return at most one decision per 10 ticks (`wait` 10).
- Commands from a decision are applied at tick `T + cost` (`apply_tick`), then the agent's next `ready_tick = max(T + cost, T + 1)` plus any `wait` ticks; for a model seat `max(T + cost + 1, T + 1)` plus `wait`, so its next observation shows the commands applied (they take effect in tick `apply_tick`'s step; since 2026-12-12).
- `realtime` mode: the game keeps ticking at `speed` while the call is in flight (the await is non-blocking); commands applied at the first tick ≥ T + cost, which is naturally "when the answer arrives". `fast` mode: the sim is paused during a call (wall-clock irrelevant to sim speed), and the *measured* latency is charged as above, so traces reproduce the cost of thinking. `max_think_ms` aborts a call (cost = max, commands = `[]`).
- Opt-in token cost (#119, docs/harness.md Scheduling): match config `"thinking_cost": "tokens"` (or `{"mode":"tokens", tokens_per_second, ticks_per_decision, fallback_tokens, failed_ticks}`) charges a non-scripted decision `ticks_per_decision + ceil(completion_tokens * 1000 / (tokens_per_second * TICK_MS))` instead of elapsed time; missing completion counts use `fallback_tokens`, failed/timeout calls pay `failed_ticks`, scripted seats stay free, and `max_think_ms` remains the wall-clock guard. Absent or `"clock"` is the unchanged wall-clock rule and records nothing new.
- The next observation includes `"last_decision": {"cost_ticks": n, "cost_ms": n, "thinking_tokens": n}` and the system prompt states the rule: *"The game keeps running while you think. Each second of thinking = 20 ticks that your units act without new orders. Think briefly when under pressure."*
- Action log records `apply_tick`, so replay doesn't need the models.

## 9. Observation JSON (`Sim.observe`)

```json
{
  "tick": 1840, "clock": "01:32", "you": 0, "faction": "hackers", "map": {"name":"district_one","w":64,"h":64},
  "resources": {"brass": 340, "pop": 11, "pop_cap": 40},
  "last_decision": {"cost_ticks": 12, "cost_ms": 580, "thinking_tokens": 210},
  "own": {
    "hq": {"id": 3, "x": 8, "y": 8, "hp": 1500, "max_hp": 1500, "queue": ["worker"]},
    "buildings": [{"id":9,"type":"barracks","x":12,"y":10,"hp":400,"max_hp":400,"done":true,"queue":[{"unit":"infantry","left_ticks":120}],"rally":{"x":14,"y":12}}],
    "units": [{"id":21,"type":"worker","x":9.5,"y":11.0,"hp":40,"max_hp":40,"state":"gathering","target":55,"carrying":8,"orders":"gather"}]
  },
  "visible_enemies": [{"id":88,"type":"infantry","x":22.0,"y":19.5,"hp":30,"max_hp":45,"owner":1}],
  "visible_resources": [{"id":55,"type":"brass_node","x":11,"y":13,"amount":2210}],
  "known_enemy_buildings": [{"id":70,"type":"hq","x":55,"y":55,"last_seen_tick":900}],
  "summary": {"own_army_supply": 6, "idle_workers": [22], "idle_buildings": [9], "threats_near_hq": 0},
  "available": {"train": {"3": ["worker"], "9": ["infantry"]}, "build": ["barracks"]},
  "events": ["tank 31 destroyed at (20,18)", "barracks 9 finished"]
}
```
Floats rounded to 0.1 tile. Keep it compact (< ~3k tokens typical): group own units by type when > 30 units (`{"type":"infantry","count":24,"ids":[..],"center":[x,y]}`), cap lists, but ids always resolvable.

## 10. LLM tool-call contract

- OpenAI-style `tools` (function calling) generated from §5. Models without native tool support: parse `<tool_call>{"name":...,"arguments":{...}}</tool_call>` blocks or JSON in a ```json fence (client has a fallback parser).
- Thinking capture: use `reasoning_content` / `thinking` field when the backend provides it (Ollama `think` mode, llama-server `reasoning_format`); else text inside `<think>…</think>`; else the assistant's visible prose before tool calls.
- Max commands per decision: 12. Extra ignored and logged.
- Each decision is single-shot (observation in, one assistant turn out; no multi-turn tool loop). Short rolling memory: the last 3 own decisions' `thinking` summaries are included in the prompt (`"notes"` field the model may set via a `note` field in any tool response: `{"tool":"note","text":"≤200 chars"}` — extra tool, not sent to sim).

## 11. Trace format (JSONL, one object per line, UTF-8; written by runner)

Line types, all with `"v":1`, `"match_id"`:
1. `{"type":"match_start", "config":{...}, "seed":int, "factions":[..], "controllers":[..], "git_sha":String, "map":String}`
2. `{"type":"decision", "player":0, "tick":T, "apply_tick":T2, "obs":{...§9...}, "prompt_meta":{"system_hash":..., "model":..., "backend":...}, "thinking":String, "commands":[...], "results":[{"ok":bool,"error":String?}...], "latency_ms":n, "cost_ticks":n, "tokens":{...}, "reward":{"step":float,"shaping":{...}}}`
3. `{"type":"match_end", "winner":0|1|2, "ticks":n, "stats":{...}, "returns":[r0,r1], "wall_ms":n}`

Reward: terminal ±1 (win/loss), 0 draw; step reward = shaping delta over the decision interval: `0.0001*(Δbrass_gathered) + 0.01*(Δenemy_value_destroyed − Δown_value_lost)/100` where value = unit cost; plus `−0.0002 * cost_ticks` think-time penalty. Components logged under `shaping`.
Trace dir default `traces/` (gitignored).

## 12. HALO export (`harness/halo_export.py`)

Converts traces → chat-format SFT/RL records: `{"messages":[system,user(obs json),assistant(thinking+tool_calls)], "tools":[...], "reward":float, "return":float, "metadata":{match_id, player, tick, faction, winner, model}}` as JSONL, with winner-only / reward-threshold filters. Exact HALO schema is verified by the HARNESS lane against White Circle's published docs; if undocumented, keep a thin adapter layer (`harness/halo_adapter.py`) so a format change is a one-file edit.

## 13. Replay format

`recordings/*.replay.json`: `{"v":1,"config":{...match config...},"actions":[{tick,player,cmd}],"final_hash":int,"ticks":n}`. Replay = rebuild `Sim(config)`, apply actions at their ticks, verify `final_hash`. Thinking text per decision is stored in a sidecar `*.thinking.jsonl` (`{tick,player,thinking}`) so playback can show thinking panels.

## 14. Platform notes

- Godot binary: `/opt/homebrew/bin/godot` (4.7.2). Headless: `godot --headless --path game ...`.
- Ollama on `127.0.0.1:11434` (model installed: `qwen2.5:7b-instruct`; a Gemma, e.g. `gemma3:4b`, can be pulled), `llama-server`, MLX server may exist. Never commit weights/keys.
- Local checks only; do not add GitHub Actions that burn minutes.
- Commit in your branch often with clear messages; do not push to `main`.

## 15. Amendments (lead, after harness lane)
- AI factory: `game/ai/controller_factory.gd` with `static func create(cfg: Dictionary, player: int) -> Controller` (cfg = the §6 controller dict). Runner loads it.
- `decide()` should also return `prompt_meta: {model, backend, system_hash, system_prompt?, user_prompt?|messages?}` so HALO export can reproduce the exact prompt; Controller gets optional `cancel()` (runner calls it on `max_think_ms`). Export `game/ai/tools.json`.
- `main.gd` must start with: `if Runner.run_from_args(OS.get_cmdline_user_args()): return`. Rendered matches use `Runner.prepare_match(...)` (docs/harness.md).
- Replay `actions[].tick` = sim.tick at submission, applied by next `step()`; replay stores `final_hash_hex`.
- Reward: brass shaping weight is 0.0001 per brass (not 0.001).

## 16. Microscenarios (#58, docs/scenarios.md)
- Match config key `"scenario"`: a scenario name (`game/data/scenarios/<name>.json`), a path, or the scenario object. With it, `Sim._init` takes the ruleset, rules, map, `max_ticks` (= `tick_limit`) and factions from the scenario and spawns its units and buildings in place of the normal start; the runner inlines the object into the config, so traces and replays carry it. Without it nothing changes.
- A scenario match ends by the scenario only: `winner` 0 (seat 0 met the goal), 1 (a fail condition) or 2 (the tick limit), and `sim.win_reason()` = `"scenario"`. HQ, elimination, mast and tick-cap endings are off. `sim.scenario_result()` = `{name, title, skill, goal, result: "win"|"lose"|"timeout"|"" , reason, score 0-100, tick_limit, ticks, progress, preserved, held?}` for seat 0 (`{}` without a scenario).
- `observe(p)["scenario"]` (scenario matches only): seat 0 gets `role: "player"` with brief, goal and fail texts, zones, tags, targets, protect and status; seat 1 gets `role: "opponent"`, tags and the clock.
- Controller type `scenario` (`policy: script | naive | idle`; shorthand `scenario[:policy]`), zero think cost like `scripted`.
- CLI: `--scenario=<name|path>` runs one headless (default `--p0` is `scenario:naive`, seat 1 the scenario's opponent unless `--p1`); with `--play` or `--spectate` it opens in the game.
- Runner summary and trace `match_end`: `"scenario": sim.scenario_result()` and `"end_reason": "scenario"`.
