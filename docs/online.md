# Online matches

Two people on two computers play one match (#74). Each picks their own seat on their own
machine: play by hand, or field a scripted bot, a local model, a Remote API model with their
own key, or a bot profile. A small match server pairs them by a match code or a quick-match
queue and passes their orders back and forth. It never runs the game.

**Status (2026-12-14):** the server runs at `wss://online.neonbrass.rakheja.xyz` (the game's
default) and at `neon-brass-online.mimic-tide.workers.dev`. Two headless games have played a
match to the end through each address, with one reconnect, and agreed on the result.

## Play

Main menu › **Play Online**. The page checks that the server answers and shows how many
players are waiting for a quick match. The address of the server is on that page too.

| Choice | What happens |
|---|---|
| **Create match** | Pick your seat, the rules (Depth v2, the default, or Rush v1), the map and the seed. You get a six-character code to share; it expires after 10 minutes if nobody uses it. Copy code puts it on the clipboard. |
| **Join with code** | Pick your seat and type the code. The creator's rules and map apply. |
| **Quick match** | Pick your seat and wait in the queue: the server pairs the first two players waiting. It uses the Depth rules on the Depth default map with a random seed, and gives up after 10 minutes. |

Every page has a Cancel or Back button, and a code or queue place you cancel is freed at once.

For a scripted seat, the client loads the Depth bot's script before it connects. Otherwise the other player can run
out of confirmed orders while the first turn loads the script. A creator who picks Rush skips this work. A player
joining by code learns the rules only at match start, so the client prepares for Depth but still lets the first
observation decide which bot to run.

In the match:

- Both games run one clock, so the speed is always 1x and nobody can pause (P, + and - do
  nothing).
- If your seat is an AI, you watch it through its own fog, and F2 does not lift it. The other
  player's seat has no thinking panel, because what it thinks stays on their machine.
- A line under the top bar says when the game is waiting: for the other player's orders, for
  the other player to reconnect (with a countdown), or for your own connection to come back.
- Surrender / Quit to menu, Exit game and closing the window all forfeit the match.
- The end screen says why the match ended (an HQ destroyed, a forfeit, a disconnect). There
  is no Rematch: create or join a new code instead.

From a terminal, without the menu (two windows on one machine, for example):

```sh
godot --path game -- --online=create --online-server=ws://127.0.0.1:8799           # prints the code
godot --path game -- --online=join:K7Q2MX --online-server=ws://127.0.0.1:8799 --p0=scripted:hard --f0=suits
godot --path game -- --online=quick                                                # the server from online.json
```

`--p0` is your seat in the `runner/cli.gd` shorthand (default `human`), and `--f0` is your faction.

## What crosses the network

Each player's machine sends the server only:

- its **seat summary**: faction, seat type (human, scripted, llm, remote_api, profile), a short
  label, the model's name or the bot level, and the game version. The fields are a fixed list in
  `OnlineClient.seat_summary` (the client) and `sanitizeSeat` (the server), and anything else is
  dropped.
- the creator's **rules**: ruleset, map, seed, tick limit, input delay. The server clamps them.
- its **orders**: the same command dicts the sim takes, each with the tick it applies at.
- a **hash of the game state** at tick 0 and every 200 ticks (10 seconds).
- pings, and the result when the match ends.

A controller config never leaves the machine, so neither do API keys, the names of the
environment variables that hold them, server addresses, prompts, a model's output, or traces.
`harness/tests/test_online.py` plays a match whose seat config carries a fake key, an env var
name and a private address, and checks that none of them appears in any frame either client sent.

## Traces and replays

Each machine writes its own trace (`traces/online/online_<code>_p<seat>_<time>.jsonl`) and
replay (`recordings/online/...replay.json`), as a local match does. The replay holds both
seats' commands and verifies with `--verify-replay` like any other. The trace records both
seats too: your seat's decisions with their thinking, and the other seat's commands with
controller `"online"` and no thinking. The config in both carries
`"online": {code, mode, seat, input_delay, proto}`. The two players' replays of one match hold
the same actions and end on the same state hash.

## How it works: lockstep

Both machines run the whole simulation. Neither sends game state; each sends only its
orders, stamped with the tick they apply at:

1. Orders are stamped at least **5 ticks (250 ms) ahead** (the input delay), so that network
   latency hides behind the delay.
2. Every 2 ticks each client sends a batch: the orders due at future ticks and a promise of
   the form "nothing more from me up to tick H".
3. A client steps tick T only when the other player's promise has reached T. At each tick it
   applies seat 0's orders first, then seat 1's, each in the order they were sent, through
   the same `sim.submit` a local match uses.
4. The simulation is deterministic ([sim.md](sim.md)): the same start and the same commands at
   the same ticks give the same game, bit for bit, on both machines. The state hashes prove it.
   If they ever differ (two different game versions, a bug), the match ends with no result and
   the reason `desync`. A mismatch at tick 0 says the two players are on different versions.

When the other player's orders are late, the game waits for them and the line under the top
bar says so. When the round trip is under 250 ms, nobody waits.

**Model seats do not hold anyone up.** Every seat plays in realtime mode, as in a local
rendered match: the game does not wait for a model's answer. Once the answer arrives, its
orders apply at the first tick this player has not yet promised. A slow model costs its own
side time, exactly as it does locally; the other player's game keeps going. The end-to-end test
checks this with a mock model that takes 2 seconds per turn: neither game waited even 1 second.

### Why lockstep

The other way to run a networked RTS is a server that runs the simulation and sends each
player only what they can see. Lockstep was chosen instead because:

- the simulation is GDScript inside Godot, so a server would have to run Godot all the time.
  That costs money and upkeep, and Cloudflare Workers cannot run it. The lockstep server is a
  few hundred lines of JavaScript that never runs the game.
- orders are a few hundred bytes a second, while a state stream would be far more.
- the determinism already exists and is tested: replays, trace validation and the cloud runs
  all depend on it.
- a model seat runs on its owner's machine with their key, so the server never handles keys or
  model calls.

**The cost is fog of war.** Each machine holds the whole state, so a modified game could show
the opponent's units, buildings and resources, seeing through the fog. The game as shipped
shows each player only their own side, but nothing on the server can stop a modified build.
Quick matches always use the default map. A map made from a seed is an experiment (not shown to be fair,
[generated-maps.md](generated-maps.md)) and comes up only when somebody picks it for a match by code; both players see
the word beside its name.

Play people you trust. Nothing here keeps ratings or rankings that cheating would distort, and
hiding the fog for real would need a server that runs the simulation.

## Disconnects

| What happens | Result |
|---|---|
| Your connection drops | The game reconnects by itself every 1.5 s with its seat ticket. The server sends what you missed, and the game resends what the server did not get. The match carries on from where it was. |
| The other player's connection drops | Your game waits at the last tick it has their orders for, and says how long they have left. |
| They are not back within **30 seconds** | The server ends the match: you win, reason `disconnect`. Their game, if it is still running, says they were disconnected for too long. |
| A connected player sends nothing for 20 seconds | The server counts them as dropped (games ping every 2 s). |
| A player leaves (Surrender, Quit, Exit, closing the game) | The other player wins, reason `forfeit`. |
| Both players are gone | The match is aborted with no result. |
| The match server restarts (a new version of it goes live) | It no longer has the orders, so the match has no result. Everybody who comes back within the window is told so. |
| Your game cannot reach the server for the whole window | Your game ends the match as a loss, reason `disconnect`. |
| One game reports the end and the other does not within 15 s | The server records the reported result. |
| Both report the end | The server compares the two (winner, tick, state hash) and records `finished` with `agree: true`, or `desync`. |

## Three and four

Whoever makes a match code may ask for three or four seats, or two against two (rules `seats` and `teams`, Depth only;
[seats.md](seats.md)). Quick match pairs two.

- The code stays open until every seat is taken. Seats 1 and 2 play against 3 and 4 in teams, in the order people join.
- The server relays each batch to all others and adds its sender's seat (`"s"`). A tick is stepped once every other seat
  has promised it, so the slowest connection sets the pace.
- **Somebody leaves, or does not come back in time:** the match goes on. The server adds a `surrender` to that seat's
  batches at the first tick it had not promised, and promises the rest of the match for it. So every copy of the game
  takes that side out at the same tick, and replays show it as an order.
- Nobody waits for a seat that is out of the match, and orders it still sends are not played. Whoever is out may stay
  and watch, with any connection.
- The match is over when everybody still in the room has reported the same end. If some stay silent for 15 s, the end
  that more than half of them reported counts (of two, the one that was reported); a single report among more does not.
- If everybody drops at once, or the last player does, the room keeps their 30 seconds.
- A room of two sends exactly the messages it always did, so installed games keep working with a new server.
- A game says when it connects how many seats it can play (`&seats=4`). One from before three and four does not, and is told
  at the door of such a match to update. Its seat stays free and the others do not notice.

## The server

`web/online/` is a Cloudflare Worker with two Durable Object classes:

| File | What |
|---|---|
| `src/core.js` | all of the logic: codes, rooms, the queue, relaying, reconnects, timeouts, the end. No Cloudflare APIs, so the tests drive it with fake sockets and a fake clock. |
| `src/worker.js` | the routes, and the `Room` and `Lobby` Durable Objects that wrap the classes in core.js |
| `test/core.test.js` | the unit tests (`npm test`, or `node --test 'test/*.test.js'`) |
| `wrangler.toml` | the Worker `neon-brass-online` and its two SQLite-backed Durable Object classes (the free plan includes these) |

| Route | What |
|---|---|
| `GET /v1/status` | `{ok, service, proto, searching}`; the Online page calls it |
| `WS /v1/create?proto=1` | a new room with a fresh code; this socket is seat 0 |
| `WS /v1/join/<code>?proto=1` | seat 1 of that code's room |
| `WS /v1/quick?proto=1` | the quick-match queue; on a pair it sends `{code, seat, ticket}` |
| `WS /v1/room/<code>?ticket=<t>&proto=1` | (re)connect to a seat with its ticket: quick-match seats, and every reconnect |

There is one `Room` per match code. It holds the two seats, the rules, both players'
input batches (so a player who drops can catch up), and the timers. The single `Lobby` is the
quick-match queue. A room's storage is deleted when its match ends or its code expires.

Limits (`LIMITS` in core.js):

| Limit | Value |
|---|---|
| unused match code | 10 minutes |
| a quick-match room both players must connect to | 60 seconds |
| reconnect window | 30 seconds |
| silence before a player counts as dropped | 20 seconds |
| wait for the second end report | 15 seconds |
| longest match | 4 hours |
| quick-match wait | 10 minutes |
| one message | 64 KB |
| rules | tick limit 1,000 to 144,000; input delay 2 to 40 ticks; speed 0.25x to 32x |

If Cloudflare restarts a room (a deploy can), the sockets drop and the input log held in its
memory is gone. A match in progress ends with no result (`aborted`), and a player waiting
with a code has to create a new one.

The protocol has a version (`PROTO` in core.js and `OnlineClient.PROTO`). A game whose
version differs from the server's is refused with a message telling the player to update.
Bump both when the message format changes.

### Cost

Both halves fit the Cloudflare Workers Free plan
([Durable Objects pricing](https://developers.cloudflare.com/durable-objects/platform/pricing/)).
A 20-minute match sends about 24,000 messages to its room (each game sends 10 a second). These
are billed at 20 messages per request, so about 1,200 requests. The room is active the whole
time, which comes to 1,200 s × 128 MB, about 150 GB-s. The free plan allows 100,000 requests and
13,000 GB-s a day, which is about 80 twenty-minute matches a day. Past that, the server refuses
connections until the daily limits reset, and the Online page says it cannot reach the server. On the
paid plan the same match would cost about $0.002 beyond the included amounts.

## Deploy

`.github/workflows/online.yml` runs the unit tests, then `wrangler deploy`, then checks that
the game's address answers. It runs on a push to `main` that changes `web/online/`, or by hand
(Actions › Match server › Run workflow). It uses the same two repository secrets as the
website, `CLOUDFLARE_API_TOKEN` and `CLOUDFLARE_ACCOUNT_ID`. The token needs
**Account › Workers Scripts › Edit**. Changing the custom domain also needs
**Zone › Workers Routes › Edit** on `rakheja.xyz`. The website's Pages permissions alone are
not enough: the first deploy, before the token had these, failed with "No access to the
specified resource".

`online.neonbrass.rakheja.xyz` is a Workers Custom Domain, set under `routes` in
`web/online/wrangler.toml`. Cloudflare made its DNS record and certificate; the certificate
took about four minutes after the first deploy. The `workers.dev` address stays on as well.

The game reads the address from one setting, `"server"` in `game/data/online.json`.
`$NB_ONLINE_SERVER` overrides it for one run, and the Server field on the Play Online page
overrides it for one session. To move the server to another hostname, change the route in
`wrangler.toml` and that setting.

## Run a server yourself

```sh
scripts/online_server.sh            # ws://127.0.0.1:8799, the same Worker under `wrangler dev` (Node 20+)
HOST=0.0.0.0 scripts/online_server.sh   # let other machines on your network in: ws://<your address>:8799
GRACE_MS=10000 scripts/online_server.sh # a 10 s reconnect window (tests)
```

Nothing is deployed and nothing costs money. Then type the address in the Server field on
the Online page, or start the game with `NB_ONLINE_SERVER=ws://127.0.0.1:8799`. Two windows
on one machine can play each other through it.

## Tests

| What | Command |
|---|---|
| server logic | `cd web/online && npm test` (17 tests, Node 20+) |
| two headless games through a local server: a code match played to the end with one reconnect, quick match with a forfeit, a disconnect past the window, a slow model seat, a bad code | `python3 -m unittest discover -s harness/tests -t harness/tests -p test_online.py` (needs `npx`; skipped with `NB_SKIP_GODOT=1` or `NB_SKIP_ONLINE=1`) |
| the menus through real input: Play Online, Create match, the code, a headless second player joins, train a worker, the other player drops and the match ends, then Quick match and Cancel | `godot --path game -- --online-check=<dir for screenshots> --online-server=ws://127.0.0.1:8799` with `GRACE_MS=10000 scripts/online_server.sh` running (without `--online-server` it uses the deployed server and waits out its 30 s window) |

The same two headless clients can play through the deployed server:
`--server=wss://online.neonbrass.rakheja.xyz` on both, `--create` on one and `--join=<code>` on
the other. That match is free on the free plan, but it uses some of the daily allowance.

`runner/online_cli.gd` is the headless client the tests use. It plays one seat and prints
JSON lines. Its options are listed at the top of the file.

## Not done

- No accounts, ratings, chat or spectators. There are two ways to meet: a code or the queue.
- The fog caveat above.
- Reconnecting works within one run of the game. Quitting the game forfeits the match.
- The browser build offers human, scripted and agent seats ([webmcp.md](webmcp.md)). An agent
  seat has played a desktop game online in headless Chrome (`scripts/webmcp_check.mjs
  --online`), with matching state hashes; the other player sees it as a model seat. The online
  menus themselves have not been clicked through in the browser.
- The input delay is fixed at 5 ticks in the menu. `online_cli.gd --input-delay` can change it
  for tests, and players far apart may want a longer one.
