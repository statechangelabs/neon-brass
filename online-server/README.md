# Local Neon Brass match server

Run matches on one computer through an ordinary Node process. The host imports
[`RoomCore` and `LobbyCore`](../web/online/src/core.js) directly. The game still uses its
configured server unless a player selects this one. No change to the deployed Worker is required.

## Start

With Node 22.13 or newer, from the repository root run

```sh
npm ci --prefix online-server
npm start --prefix online-server
```

In **Play Online**, set **Server** to `ws://127.0.0.1:8799` in each client. The server binds only
to loopback. The command also accepts `--port` and `--state`, for example
`npm start --prefix online-server -- --port 8800 --state ./state`. Stop with Ctrl+C.

| Route | Use |
|---|---|
| `GET /` or `GET /v1/status` | Service name, protocol version and number searching for a quick match |
| `/v1/create` | Create a room and receive a code |
| `/v1/join/<code>` | Join by code |
| `/v1/quick` | Enter the two-player queue |
| `/v1/room/<code>?ticket=…` | Take a quick-match seat or reconnect |

WebSockets carry `proto=1` and, where supported, `seats`. The shared core handles matching, the
reconnect window, catch-up, surrender and the final verdict. See [online play](../docs/online.md)
for the rules. The host runs no simulation or models.

## Room state

Use a private state directory dedicated to one process. Its small records contain seat tickets.
Keep it out of source control, HTTP serving and logs. The server writes the metadata on room
changes by replacing one file per room. Input batches stay in process memory.

A client that briefly disconnects can retrieve missed batches in order. If the process restarts,
reuse the same directory and port. Open rooms retain their codes until expiry. A running match
has lost its input history, so the shared core returns `server restarted` with no winner. The
quick queue is in memory. Finished rooms leave no disk record and retain a short-lived verdict
in memory for a returning seat.

## Test

```sh
node --test 'online-server/test/*.test.js' 'web/online/test/*.test.js'
NB_ONLINE_RUNTIME=node python3 -m unittest discover -s harness/tests -t harness/tests -p test_online.py -v
npm run measure --prefix online-server
```

The second command needs Godot and launches real headless clients with a local mock model.
It uses a temporary state directory and an ephemeral port. The default harness command without
the environment variable continues to use the Worker. The Node run also starts four seats and
checks a process restart after reconnecting in games of two, three and four.

The measurement starts a fresh Node child per seat count. Only that process is measured.
Six rooms stay open while clients send empty command batches with periodic state hashes.
Each group drains before the next starts. The report gives the initial process footprint and
per-room increases in JavaScript heap and resident memory at 0, 600 and 12,000 batches per seat.
At ten batches per second those counts represent the start, one minute and twenty minutes of
history. The test sends the batches faster than real time. A match with many commands can use
more memory. Resident memory includes buffers and runtime allocation retained after a burst.
