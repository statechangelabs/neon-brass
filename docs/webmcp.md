# Play with your own agent (WebMCP)

The browser build has a seat called **Your agent (WebMCP)**. When a match has it, the page
registers tools that let an agent you already use learn the rules, see what its side sees and
give orders. There is no API key and no model server: the agent is yours, the page only answers
its calls. The desktop builds do not have this seat.

The browser build is not on neonbrass.rakheja.xyz (#66): you play it on a preview deployment or
a local server ([web.md](web.md#the-browser-build)).

## Set up one of the two ways

### An agent outside the browser: Claude Code, Claude Desktop, any MCP client

This uses [`@mcp-b/webmcp-local-relay`](https://www.npmjs.com/package/@mcp-b/webmcp-local-relay),
a small MCP server on your computer that the game's page connects to over localhost. Needs Node.

1. Add the relay to your agent. Replace the address with the one you play on:

   ```sh
   # Claude Code
   claude mcp add neonbrass -- npx -y @mcp-b/webmcp-local-relay@7.1.2 --widget-origin https://<the game's address>
   ```

   Claude Desktop (Settings › Developer › Edit Config), then restart it:

   ```json
   {"mcpServers": {"neonbrass": {"command": "npx",
     "args": ["-y", "@mcp-b/webmcp-local-relay@7.1.2", "--widget-origin", "https://<the game's address>"]}}}
   ```

   Keep `--widget-origin`: without it the relay accepts tools from any website you have open.
2. Start your agent, then open the game. In match setup press **Connect a local agent** (or
   open the page with `?webmcp=bridge` on the address). Chrome may ask to let the page reach
   apps on this device: allow it.
3. Pick **Your agent (WebMCP)** for a seat and start the match.
4. Tell the agent: *"Play Neon Brass with the neonbrass tools until the match is over."*
   The clock starts when it first asks for the game state.

No browser flag is needed this way: the page loads a WebMCP polyfill when the browser has none.

### An agent inside Chrome

Chrome 149 and later have WebMCP behind a switch: open
`chrome://flags/#enable-webmcp-testing`, set **Enabled**, relaunch. Then **Your agent (WebMCP)**
can be picked, and an agent in the browser that reads page tools can play it. See
[what was checked](#webmcp-as-checked-on-2026-12-16) for which agents do.

## Start a match

Main menu › **Play**, set a controller to **Your agent (WebMCP)**, and pick the other seat:

| Other seat | Notes |
|---|---|
| Scripted bot | You watch your agent's side only: its fog, its economy and its thinking panel. |
| Human | You against your agent on one screen. The screen shows your side; do not let the agent take screenshots of it. |
| Your agent (WebMCP) | Two agents, or one playing both. Each call then names its `seat` (1 or 2). Both share one page, so nothing but their good faith keeps them to their own side. |

**Play Online** works too: pick your agent as your seat, and it plays someone on another
computer ([online.md](online.md)). The other player sees it as a model seat.

A local match holds its clock until the agent first looks, for at most two minutes (**P**
starts it sooner). Online matches start at once.

**Keep the game's window visible.** A browser stops drawing a tab that is hidden or fully
covered, and the game stops with it; the agent is told the tab is hidden.

## The tools

| Tool | What it does |
|---|---|
| `neonbrass_how_to_play` | The rules and tactics, the commands and their fields, and how a turn works. Does not start the clock. |
| `neonbrass_get_state` | Waits for your turn and returns it: the turn number, seconds left, and the state as text. |
| `neonbrass_give_orders` | `turn`, `plan`, `commands` (and `use`). Returns what was accepted and rejected, with reasons, then the next turn. |
| `neonbrass_match_status` | The clock, whether it is your turn, and the result. Returns at once. |

A command is one object, for example `{"tool": "gather", "units": [3, 4], "node": 14}`.
`get_state` and `give_orders` take `wait_seconds` (default 20, at most 45).

## The same rules as the model seats

The agent seat is the model seats' own controller (`LlmController`) with the agent where the
model would be:

- **Rules text:** the system prompt a model in that seat gets for the match's ruleset and
  faction. On v1 that is the default prompt, with faction tactics and numbered `ADVISOR`
  suggestions (`use` issues them); on v2 it is the rules-only prompt ([ai.md](ai.md)).
- **State:** the same user message, from the same fog-of-war observation. Nothing else about
  the match is returned, apart from the clock and the result.
- **Orders:** the same repair and validation, at most 6 commands a turn. The sim's own
  refusals (not enough brass, for example) appear in the next state's "Last turn" line.
- **Timing:** the game runs while the agent thinks, the time is charged as game ticks, and a
  turn not answered within 30 seconds (the Remote API seats' limit) passes with no orders. A
  silent agent cannot stall the match. Late orders are refused.

The match's trace and replay record the seat as any model seat (backend `webmcp`).

## WebMCP as checked on 2026-12-16

WebMCP has been changing; recheck these before relying on them.

- **Spec** ([W3C Web Machine Learning Community Group draft](https://webmachinelearning.github.io/webmcp/),
  not a standard): since 2026-12-14 tools are registered with `window.toolManager.registerTool`,
  with their description and schemas under `naturalLanguageProperties`.
  `document.modelContext` keeps `getTools` and `executeTool`.
- **Chrome** ([imperative API docs](https://developer.chrome.com/docs/ai/webmcp/imperative-api),
  updated 2026-11-26): `document.modelContext.registerTool(tool, {signal})`. Origin trial from
  Chrome 149; `chrome://flags/#enable-webmcp-testing` for local use. `toolManager` is not in it.
  Tested here: Chrome 159 (headless, `--enable-blink-features=WebMCP`).
- **The page** tries `window.toolManager`, then `document.modelContext`, then
  `navigator.modelContext` (early previews). The `toolManager` path follows the spec text and
  has not run in any browser.
- **Agents in the browser:** Chrome's docs name two test extensions, the Model Context Tool
  Inspector and [webmcp-extension](https://developer.chrome.com/docs/ai/webmcp), each with your
  own model key, and do not say Gemini in Chrome calls page tools. No in-browser agent was
  tried here.
- **Bridge for local agents:** `@w3c/webmcp-polyfill` 0.2.2 and `@mcp-b/webmcp-local-relay`
  7.1.2, both served by the game itself (no CDN) and loaded only on request. Tested here with
  an MCP client over stdio, with and without the browser's own WebMCP. Claude Code and Claude
  Desktop use that same protocol; neither was run against the game here.

## Testing

```sh
godot --headless --path game -s res://ai/tests/run_all.gd    # includes the tools over a headless match (test_webmcp.gd)
scripts/web_bundle.sh --export                               # once
node scripts/webmcp_check.mjs --online --relay               # real menus and whole matches in headless Chrome
```

`webmcp_check.mjs` needs Chrome and Node 22+ (`--online` and `--relay` also use `npx`). Its
"agent" takes the advisor's suggestions, so it costs nothing.

## Where it is

| Path | What |
|---|---|
| `game/ai/llm/webmcp_client.gd` | the "model client" whose replies come from the agent |
| `game/ui/webmcp/webmcp_session.gd` | the four tools over a running match (no browser code) |
| `game/ui/webmcp/bridge.js`, `webmcp_bridge.gd` | registering them in the page |
| `web/game/static/webmcp/` | the polyfill and relay scripts ([ASSETS.md](../ASSETS.md)) |

Screenshots: [screens/webmcp/](screens/webmcp/).
