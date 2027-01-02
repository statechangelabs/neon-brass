# Replays and video export

Neon Brass matches are deterministic, so a replay (`recordings/*.replay.json`, spec §13) is
only the match config plus the commands each player issued. Rendered playback rebuilds
`Sim(config)` and re-submits every action at its recorded tick. The thinking panels play
back from the `*.thinking.jsonl` sidecar. Videos are made by recording that playback with
Godot's Movie Maker and encoding it with ffmpeg.

## Quick start

```sh
# Play a new bot-vs-bot match headless (seed 7, scripted normal vs hard) and render a ~28 s clip:
scripts/make_video.sh
# -> recordings/videos/match_s7_<timestamp>.mp4   (path printed on stdout)

# Clip that ends on the result (HQ explosion + winner card):
scripts/make_video.sh --seed=7 --start=finale --duration=22

# Render an existing replay, the whole match, at 8x speed, 1080p:
scripts/make_video.sh --replay=recordings/run_default.replay.json --start=0 --duration=0 --speed=8 --res=1920x1080
```

`recordings/` and `traces/` are gitignored, so clips never end up in the repo.

## Options (`scripts/make_video.sh --help`)

| option | default | meaning |
|---|---|---|
| `--replay=<file>` | — | existing replay. Without it, a headless match is played first (`runner/cli_main.gd`) |
| `--seed= --p0= --p1= --f0= --f1= --map=` | `7`, `scripted:normal`, `scripted:hard`, `hackers`, `suits` | the match to play when no replay is given (same shorthands as the runner CLI, e.g. `llm:ollama:qwen3:4b`) |
| `--out=<file.mp4>` | `recordings/videos/<name>.mp4` | output |
| `--res=WxH` | `1280x720` | output and native capture resolution (see below) |
| `--fps=N` | `30` | frame rate; also the Movie Maker fixed fps |
| `--speed=X` | `4` | game speed during the clip (20 ticks/s × X) |
| `--cam=` | `follow` | `follow` (auto-director), `overview` (whole map), or `x,y[,dist]` (fixed tile + zoom) |
| `--start=` | `auto` | `auto`: about 8 s of game time before the first fight. `finale`: the match ends about 2.5 s before the clip does. `<tick>`: exact tick |
| `--duration=S` | `22` | gameplay seconds, not counting the cards; `0` = play to the end |
| `--intro=S --outro=S` | `3` / `3` | title card / result card (`0` disables) |
| `--title=<text>` | — | extra line on the intro card |
| `--hud=` | `cinematic` | `cinematic` (top bar, minimap, both thinking panels), `full` (play UI), `none` (world only) |
| `--crf=N` `--no-audio` `--keep-avi` | `20` | x264 quality, drop the audio track, keep the raw capture |
| env `GODOT` | `godot` | Godot 4.7 binary |

**Resolution:** Movie Maker fixes its recording size at engine startup from the project's
window-size override settings, not from Godot's `--resolution` flag. `make_video.sh` starts
Godot from a temporary project directory: `game/` entries are symlinked, `project.godot` is
copied with `application/config/project_settings_override` disabled so the player's
`user://engine_override.cfg` cannot change the capture size, and `override.cfg` keeps any
non-size settings from an existing `game/override.cfg` while replacing only
`display/window/size/window_width_override` and `window_height_override` with `--res` (and
neutralising any external override path set there). So
1920×1080, 1280×720 or any other even size is rendered and captured natively at that size.
The UI is still laid out on the 1600×900 logical canvas. ffmpeg only converts to yuv420p and
encodes; it does not scale. Normal game launches and `user://` settings/saves are unchanged.
`make_video.sh` needs `ffmpeg`, `ffprobe` and POSIX symlinks (on Windows use WSL or enable
symlinks in Git Bash); its temporary directory is removed on exit, failure or signal.

## What's in a clip

1. **Intro card** (the match is held): title, both players' faction and controller (scripted
   level / model + backend), map, seed, speed and start time, plus an optional `--title`.
2. **Gameplay** at `--speed`. The top bar shows resources and the clock, the minimap is
   bottom-left, and both thinking panels sit on the right with each decision's reasoning
   and its tool calls. Commands are taken from the replay's actions, from the decision's
   `apply_tick` up to the same player's next decision. The camera is the **Director**
   (`game/render/director.gd`):
   - Sim events are heat points that decay over about 4 s of game time. Each event type has
     a weight: shots, hits, deaths, hijacks, finished buildings and HQ kills.
   - The camera frames the hottest cluster and zooms out with its spread.
   - When nothing is fighting it frames the largest army, or else cuts between the bases.
   - It holds each shot for at least 2.5 s before cutting to new action, and drifts
     smoothly within a shot. It aims at the centre of the area the HUD leaves free.
3. **Outro card**: the winner (or "STANDINGS @ mm:ss" if the clip stops before the end) and
   each player's brass, units built, kills, units lost and HQ hp. When the match ends during
   the clip, the final explosion plays for 2 s before the card appears.

Game audio (music, SFX, ambience) is recorded by Movie Maker and encoded as AAC.

## Under the hood

```
make_video.sh
  ├─ [no --replay] godot --headless --path game -s res://runner/cli_main.gd -- --match=default --seed=… --replay-out=…
  ├─ godot --path <tmp>/game --write-movie <tmp>/capture.avi --fixed-fps <fps> --quit-after <cap> \
  │        -- --replay=<file> --movie --movie-cam=… --movie-speed=… --movie-duration=… \
  │           --movie-start=… --intro=… --outro=… --movie-hud=… [--title=…]
  └─ ffmpeg -i capture.avi -vf format=yuv420p -c:v libx264 -crf … -c:a aac out.mp4
```

- `<tmp>/game` holds symlinks to `game/` entries, a copy of `project.godot` with the user
  override path disabled, and an `override.cfg` with the window-size overrides for `--res`
  merged over any existing `game/override.cfg`; the real `game/` directory is never changed
  and the temporary tree is removed on exit.
- `--movie` (in `game/main.gd`) attaches `MovieMode` (`game/ui/movie_mode.gd`) to the game
  screen. It runs the intro → play → outro timeline and quits when done. With
  `--write-movie`, every frame advances exactly 1/fps, so a given replay and set of options
  always produce the same frames.
- `MatchDriver.seek(tick)` fast-forwards a replay without rendering. `first_combat_tick()`
  scans a separate Sim for the first fight (used by `--start=auto`).
- `--movie` also works with `--spectate`, which captures a live AI-vs-AI match. LLM latency is
  then wall-clock, so prefer replays for reproducible videos.

## Watching a replay interactively

```sh
godot --path game -- --replay=recordings/run_default.replay.json
```

This is the normal spectator UI:
- free camera (WASD / edge / drag / wheel), `+`/`-` speed, `P` pause
- `F2` cycles vision between all, P1 and P2
- `Tab` hides the thinking panels

Headless hash verification belongs to the runner:
`godot --headless --path game -s res://runner/cli_main.gd -- --verify-replay=<file>`.
