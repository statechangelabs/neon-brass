# Neon Brass in The Circuit

The Circuit is a league in which the same contestants play many different games. Neon Brass takes part through three
things: [`circuit.json`](../circuit.json), which describes the game; one command that plays one match from a match
file; and the events, result and replay it leaves behind. Code: `harness/circuit.py`, `game/runner/circuit_replay.gd`.

The league's shared agreement is still being written. These formats follow its outline, and `"contract": "outline"`
marks them until it is published.

## Play a match

```sh
godot --headless --path game --import                                 # once per checkout
python3 harness/circuit.py circuit/matches/bots.json                  # two scripted contestants, no window
python3 harness/circuit.py circuit/matches/local-models.json          # two local models (Ollama running, models pulled)
python3 harness/circuit.py circuit/matches/play.json --window         # you against a bot
python3 harness/circuit.py circuit/matches/coach.json --window        # you coach a local model
scripts/play.sh --replay=$PWD/traces/circuit/bots/replay.json         # watch a finished match
```

| Option | Meaning |
|---|---|
| `--out <folder>` | Where the match goes. Default `traces/circuit/<match id>/`. An earlier match there is replaced. |
| `--window` | Play on screen, in real time. Needed whenever a person plays or coaches. |
| `--close-after S` | With `--window`: close S seconds after the match is decided. Without it the window stays on the result. |
| `--silent` | With `--window`: no sound. |
| `--allow-paid` | Let hosted models play. They cost money for every decision and are refused without it. |

| Exit code | Meaning |
|---|---|
| 0 | The match was played, its replay reproduced it, and it counts. |
| 1 | It could not be set up or run. The reason is printed. |
| 3 | The replay did not reproduce the match. |
| 4 | It was played but does not count; `why_not` in the result says why. |

## The match file

```json
{
  "game": "neon-brass",
  "id": "coach",
  "seed": 7,
  "rules": {"ruleset": "v2", "map": "pool", "friction": "off", "max_ticks": 72000},
  "seats": {
    "p1": {"role": "hackers", "contestant": "../contestants/little-rusher.json", "coach": "person"},
    "p2": {"role": "suits", "contestant": "../contestants/tin-soldier.json"}
  }
}
```

- `rules` may be left out, whole or in part; the values above are the defaults. Ruleset v2 is Depth and v1 is Rush.
- Both seats are needed. Either role can sit in either seat.
- A seat holds a `contestant` (a file, relative to the match file, or the same object written inline) or a `person`
  (their name).
- `"coach": "person"` lets someone at the screen give live orders, typed, clicked or spoken, exactly as in a coached
  match started from the menu ([orders.md](orders.md)).
  `"coach": {"orders": [{"at": 60, "text": "Attack now."}]}` gives written orders at those seconds of game time, with
  or without a window.

## A contestant

```json
{
  "name": "Little Rusher",
  "maker": "Neon Brass",
  "version": "1",
  "model": {"vendor": "ollama", "name": "qwen3.5:4b"},
  "prompt": "Rush. Keep 6 to 8 workers on brass, ...",
  "settings": {"temperature": 0.4, "max_think_ms": 20000}
}
```

The command turns a contestant into an ordinary bot profile and lets the game check it, so everything in
[profiles.md](profiles.md) holds: the prompt goes to the model as its strategy, the rules prompt is the same for
everyone, and the prompt may be at most 600 characters. A longer one is refused, never cut.

| `vendor` | `name` |
|---|---|
| `neon-brass` | the game's own players: `scripted:easy`, `scripted:normal`, `scripted:hard`, or `profile:<name>` for a bot profile |
| `ollama` | an Ollama tag |
| `openai_compat`, `mlx` | a model on an OpenAI-compatible server; set `base_url` in `settings` |
| `catalog`, `local` | a model from the game's catalog, or a `.gguf` file in its local models folder |
| `anthropic`, `openai`, `gemini` (or `google`), `openrouter` | a hosted model; `api_key_env` in `settings` names the environment variable that holds the key |

An outside agent takes a seat by answering OpenAI-style chat completions: vendor `openai_compat` and its `base_url`.

`settings` takes `base_url`, `api_key_env`, `backend`, `decision_interval`, `max_think_ms` and `temperature`. Any other
setting is refused, and so is a key itself.

## What a match leaves behind

`events.jsonl` has one event per line, in the order they happened:

| `kind` | What | `seen_by` |
|---|---|---|
| `thought` | what a player was thinking, with how long the answer took | the audience |
| `speech` | a coach's order; the two players cannot talk to each other | the seat it was given to, and the audience |
| `action` | an order to the game, and whether the rules accepted it | the seat that gave it, and the audience |
| `world` | a building finished, a unit lost, a mast captured | whoever had it in sight, and the audience |

`at` is seconds of game time. An order is private in a game with fog of war: the opponent sees only what comes of it.
That is why there are `world` events. The replay is run again and the simulation itself is asked, at that moment, which
players could see the spot.

`result.json` gives each seat's place and score (1, 0.5 or 0), the game's measures (named in `circuit.json`), the
number of decisions, the time spent thinking and the tokens used. A match does not count when it was stopped early,
when the replay does not reproduce it, or when a model seat never answered: a contestant whose server was down has not
lost.

`replay.json` replays the match exactly. The folder also holds `match.json` (the match with its contestants written out),
`trace.jsonl` (the game's own full record), the profiles that were made and the game's log.

## Good to know

- **Thinking time is real time.** A model's answer is charged at the time it took on this machine, so a busy computer
  makes every model on it play worse. Compare contestants only from matches played under like conditions; `thinking_ms`
  and `decisions` show what each one got.
- **The clock differs with and without a window.** Without one, the game waits for an answer and then charges it, so two
  models on one computer never compete for it. In a window, the game runs on while both think at once.
- **The seed fixes the battlefield, not the players.** The same seed gives the same map and luck. A model may still
  answer differently, so running a match again gives a new match; its replay is what repeats it.
