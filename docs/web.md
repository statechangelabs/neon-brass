# Website

<https://neonbrass.rakheja.xyz> is a landing page (#66): one scroll through a match (the city
at night, the two sides, mining, building, the army, the fight, a model thinking), the seats,
playing online, a "take part" section and the Download buttons, plus a `/get-started` page
built from [get-started.md](get-started.md). It is served by Cloudflare Pages. A push to `main`
updates production, and every pull request that touches `web/` or the get-started doc gets its
own preview URL in a comment. Since #82 the page opens on a fight and every scene of the match
plays its own short loop recorded in the game ([Clips and posters](#clips-and-posters)).

The online section (#84) is a scene of its own after the seats, in the same form: a card over
a clip of the game's Play Online page showing a match code. It says what Create match, Join
with code and Quick match do, that each player brings their own seat and that keys and
prompts stay on their machine (only orders cross the network, [online.md](online.md)), and
links to `/get-started#play-someone-online`. The seats name the four API providers
(Anthropic, OpenAI, Google Gemini, OpenRouter, [ai.md](ai.md)), and the hero, the meta
description and the link preview text mention online play.

The repository is private, so the site links nowhere on GitHub: what a visitor needs to take
part is on the site itself, in `/get-started`.

Screenshots from 2026-12-14 (#82) are in [screens/landing/](screens/landing/): the top, the
fight and the downloads on a desktop, the top, the thinking scene and the downloads on a
phone, `/get-started` (2026-12-13), and two short screen recordings of scrolling the page
(`scroll_desktop.mp4`, `scroll_phone.mp4`). The online section (#84) is in
`desktop_online.jpg` and `phone_online.jpg`.

The browser build of the game (#8) used to be served at the site root. It came off the site in
#66: a browser tab cannot reach local model servers or the localhost API, so the desktop game
is the one to download. Its export and deploy code stay in the repo (see
[The browser build](#the-browser-build)).

## Quick start

```sh
scripts/web_deploy.sh --dry-run                 # stage web/.deploy/ (and build /get-started)
cd web/.deploy && npx wrangler@4 pages dev --port 8788    # http://127.0.0.1:8788/, functions included
```

Locally the R2 bucket is empty, so `/download/*` answers "not published yet".

To deploy from your own machine instead of GitHub Actions (after the one-time setup below,
with `npx wrangler@4 login` or the two `CLOUDFLARE_*` variables set):

```sh
scripts/web_deploy.sh                    # current branch: a preview
scripts/web_deploy.sh --branch=main      # production
```

## How it fits together

| Piece | What |
|---|---|
| `web/site/` | the landing page, as served: `index.html`, `style.css`, `main.js`, `img/`, `video/`, `fonts/`, `_headers`, `_routes.json`, `404.html` |
| `scripts/web_pages.py` | writes `get-started.html` (served at `/get-started`) from `docs/get-started.md` while staging; links to other docs become their file names, and it stops on Markdown it does not handle |
| `web/functions/download/[[path]].js` | the desktop downloads (#67): `/download/mac`, `/download/windows`, `/download/linux` and `/download/latest.json`, served from R2 ([downloads.md](downloads.md)) |
| `web/functions/video/[name].js` | serves the clips with byte ranges: Pages answers a Range request for a static file with the whole file (200), and Safari on iPhone and iPad plays video only from a server that answers 206 |
| `web/site/_routes.json` | sends only `/download/*` and `/video/*` to functions; Pages serves the rest as static files |
| `web/wrangler.toml` | the Pages project (`neon-brass`) and its R2 binding (`BUILDS` → `neon-brass-builds`), for #67's installers and the browser build |
| `web/online/` | not part of the site: the online match server, a Worker of its own that `online.yml` deploys ([online.md](online.md)); `web.yml` ignores changes there |
| `scripts/web_clips.sh` | records the clips and their posters from the game (#82): not part of a deploy, run it by hand ([Clips and posters](#clips-and-posters)) |
| `scripts/web_clips_menu.gd` | opens a page of the game's menus under Movie Maker for `web_clips.sh` (#84): the Play Online page with a match code. Not part of the game |
| `scripts/web_deploy.sh` | copies `web/site/` and `web/functions/` into `web/.deploy/`, builds `/get-started`, creates the project and bucket on first use, runs `wrangler pages deploy`, prints the URL |
| `.github/workflows/web.yml` | on a push to `main` or a pull request that touches `web/`, `docs/get-started.md` or the two scripts: stage, deploy, and post the preview URL on the pull request |

The landing page needs no build: edit the files in `web/site/` and deploy. To change
`/get-started`, edit `docs/get-started.md`. The script `main.js` plays the clips (below),
switches the scene behind the text as each step crosses the middle of the screen, counts the
HUD clock and resources to the values of that scene's first frame, types the two thinking
panels once, and highlights the visitor's platform among the Download buttons (iPhones, iPads
and Android phones get a note instead). It reads `/download/latest.json` to put the version
and size under each button, or, while no release is published, a line saying so. With
`prefers-reduced-motion` the scenes switch without fading, the HUD does not count and the text
appears whole. Without JavaScript every scene shows its poster and everything else still reads.

### Clips and posters

Every scene is a poster picture with a looping clip on top (#82): the hero, the city, the
Hackers' and the Suits' bases (the split "two sides" scene plays both), mining, building, the
army, the fight, the thinking scene and, after the seats, the online section (#84). Nothing on
the page is stock or generated footage.

How the page plays them (`main.js`):

- The hero's clip starts as soon as the script runs and pauses when the hero is scrolled off
  screen. Measured on the #82 preview with Chrome throttled to 10 Mbit/s and 40 ms, with the
  cache off, its first frame plays 0.45 to 0.6 s after navigation on a desktop and 0.35 to
  0.5 s at phone size. Only the hero's poster and the first scene's poster load with the page.
- A scene's poster and clip start downloading when its step comes within three quarters of a
  screen, and only after the hero's clip has started (or 2.5 s have passed), so nothing else
  shares the first second's bandwidth. Only the scene on screen plays; the others pause where
  they are, and every clip pauses when the match is off screen.
- The online section (`.scene` in the page) follows the same rules on its own: its clip loads
  when the section comes within three quarters of a screen, after the hero's, and plays only
  while the section is on screen. Its poster is an `<img loading="lazy">`, so it also shows
  without the script. On a desktop the card sits left of the game's page; below 1180 px the
  picture comes first and the card under it.
- A clip stays transparent until it really plays, so its poster shows while it loads, and
  stays up when the browser refuses autoplay (an iPhone in Low Power Mode, for example).
- Phones (up to 760 px wide) get 720x720 square cuts made around the action, for the squarish
  picture the phone layout shows; larger screens get 1280x720.
- With `prefers-reduced-motion`, or Save-Data (`navigator.connection.saveData`), no clip loads
  or plays: the posters stay. The fight keeps a Play button for those visitors, which also
  appears if autoplay is refused.
- Clips are muted and `playsinline`, and go through `web/functions/video/[name].js` for the
  206 answers Safari on iPhone needs.

How they are made: `scripts/web_clips.sh` renders each one with `scripts/make_video.sh` (Godot
Movie Maker at 1600x900, fixed camera, no HUD except in the thinking scene, no audio). It cuts
the first 4 s while the camera settles, cross-fades the last second into the first so the loop
has no seam, and turns the loop so it starts at the scene's tick. That first frame becomes the
posters (WebP at 1600 and 960 px, and 720x720). Then it encodes H.264 with the moov atom first.
The table at the top of the script holds each clip's tick, camera, speed and phone cut. The
replays:

- a scripted match, normal Hackers vs hard Suits, seed 7 on `district_one`, ruleset v1 (Rush), which
  the script plays headless itself (every scene but the thinking one);
- a recorded match between Claude Sonnet 5.5 (Hackers) and DeepSeek V4 Pro (Suits), seed 6,
  from the `openrouter_vs_deepseek` batch of 2026-12-08 (the thinking scene and the panel
  text, quoted as the models wrote it). It is not in the repository:
  `sonnet55_or_vs_dsv4pro__hs__s6.replay.json`, with its `.thinking.jsonl` sidecar unzipped
  next to it, was in the archived traces of that batch.

The online clip (#84) is not from a replay but from the game's menus: a "menu" row in the
table, recorded by `scripts/web_clips_menu.gd` under Movie Maker. It opens the main menu at
Play Online › Create match, presses CREATE MATCH › and records the page that shows the code,
with the city behind it. It needs a match server: `--online-server=<ws url>`, or else
`web_clips.sh` starts one on this machine with `scripts/online_server.sh` (port 8798, nothing
deployed) and stops it afterwards. Three things differ from the menu as played, and the script
says why: the backdrop's slow drift is held still (a moving camera would ghost in the loop's
cross-fade; the rain, smoke and lights still move), the page is drawn 260 px right of centre so
the card beside it on the page does not cover it, and each frame is held to real time so the
code's expiry countdown, which follows the wall clock, ticks once a second. The server hands
out a new code each time, so `web_clips.sh` prints it: put it in the online card's kicker in
`index.html` (now `45MK2E`), so the card and the clip show the same code.

To re-record them all, or some:

```sh
godot --headless --path game --import       # once in a fresh checkout
scripts/web_clips.sh --think-replay=<path>/sonnet55_or_vs_dsv4pro__hs__s6.replay.json
scripts/web_clips.sh --only=hero,fight --sheet    # a few, plus a contact sheet per loop to check the framing
scripts/web_clips.sh --only=online                # the online section (starts a local match server)
```

It writes `web/site/video/<name>-{1280x720,720x720}.mp4` and
`web/site/img/<name>-poster-{1600,960,720}.webp`, and keeps its work files in
`recordings/landing/` (gitignored). A match replays bit for bit, so the same table gives the
same pictures. When a tick changes, put that tick's clock, brass and population (from the
trace the script writes to `traces/landing/s7.jsonl`) in the step's `data-` attributes in
`index.html`.

| Scene | Tick (clock) | Speed | Desktop | Phone |
|---|---|---|---|---|
| hero | 4340 (03:37) | 1.5x | 964 KB | 737 KB |
| city | 220 (00:11) | 2x | 333 KB | 185 KB |
| hackers | 4800 (04:00) | 2x | 473 KB | 306 KB |
| suits | 2560 (02:08) | 2x | 491 KB | 335 KB |
| mine | 560 (00:28) | 2x | 348 KB | 224 KB |
| build | 960 (00:48) | 4x | 462 KB | 282 KB |
| army | 2680 (02:14) | 1.5x | 366 KB | 229 KB |
| fight | 5600 (04:40) | 1.5x | 776 KB | 595 KB |
| think | 4490 (03:44, other match) | 1x | 584 KB | 220 KB |
| online | Play Online page, code 45MK2E | 1x | 216 KB | 93 KB |

Each loop is 6 s at 30 fps. All ten come to 5.1 MB for desktops and 3.3 MB for phones; the
posters add 0.9 MB at 1600 px, 0.4 MB at 960 px and 0.4 MB at 720x720. A visit
fetches only the clips of the scenes it reaches. Fonts are the game's own: Audiowide is its
TTF file unchanged (the name is reserved under its licence, so a converted or subset copy
could not be called Audiowide), and Chakra Petch and JetBrains Mono are subset to Latin as
WOFF2. Their licences sit next to them. [ASSETS.md](../ASSETS.md) lists the files.

## The browser build

The Godot web export still works (`game/export_presets.cfg`, preset "Web", single-threaded and
without GDExtension), and in-game code still checks `OS.has_feature("web")`
(`MatchSetup.web_build()`): the window is not resized, the Quit button is hidden, "exit"
returns to the menu, and match setup offers Human, Scripted and **Your agent (WebMCP)** seats
([webmcp.md](webmcp.md), #86). To put it back on a Pages deployment (a preview; give it its own
`--branch=` name, or the landing page's preview of a pull request takes the same address):

```sh
scripts/web_bundle.sh --export                    # Godot web export, split for Pages and R2
python3 -m http.server 8060 --directory export/web   # plain local test: http://127.0.0.1:8060/
scripts/web_deploy.sh --game                      # a preview of the game instead of the landing page
```

| Piece | What |
|---|---|
| `web/game/static/webmcp/` | the WebMCP polyfill and local relay scripts, served next to the game ([webmcp.md](webmcp.md)) |
| `scripts/web_bundle.sh` | copies the export into `web/dist/` minus `index.wasm` and `index.pck`, writes those two to `web/r2/` under content-hash keys (the engine gzipped), and writes `web/generated/build.js` with the keys |
| `web/game/functions/[[path]].js` | streams `/index.wasm` and `/index.pck` from the R2 bucket, with the content hash as ETag so a repeat visit costs a 304 |
| `web/game/_routes.json` | sends those two paths and `/download/*` to functions |
| `scripts/web_deploy.sh --game` | stages `web/dist/`, `web/generated/` and both function folders, uploads the R2 objects, deploys |

The export needs Godot's web template: `web_nothreads_release.zip` from
`Godot_v4.7.2-stable_export_templates.tpz`, in
`~/Library/Application Support/Godot/export_templates/4.7.2.stable/` on macOS. Why R2: a
Pages file may be at most 25 MiB, and `index.wasm` is 39.5 MB and `index.pck` 62.3 MB. A first
visit downloads about 70 MB, of which roughly 41 MB is music (Ray Deck's three tracks, 12 MB, were restored in #109; `index.pck` about 62 MB -> 75 MB). Measured on 2026-12-13 (M4,
headless Chrome with ANGLE Metal): about 60 fps on the menu and in a scripted match. Safari
and phones were never tested with it.

## One-time Cloudflare setup

1. R2: in the dashboard, Storage & databases → R2 → Overview, and complete the sign-up.
   It asks for a payment method; usage within the free tier is billed $0.
2. An API token at <https://dash.cloudflare.com/profile/api-tokens> → Create Token → Custom
   token, with the permissions *Account · Cloudflare Pages · Edit* and *Account · Workers R2
   Storage · Edit*, limited to this account.
3. The account ID: the dashboard's Workers & Pages overview shows it in the sidebar.
4. Both as repository secrets, typed in your own terminal so the token never passes through
   a chat or a log:
   ```sh
   gh secret set CLOUDFLARE_API_TOKEN -R statechangelabs/neon-brass
   gh secret set CLOUDFLARE_ACCOUNT_ID -R statechangelabs/neon-brass
   ```
5. Run the workflow once (Actions → Web build → Run workflow on `main`, or merge a change),
   or run `scripts/web_deploy.sh --branch=main` locally. Either creates the bucket and the
   Pages project if they are missing.
6. Custom domain: Workers & Pages → `neon-brass` → Custom domains → Set up a custom domain →
   `neonbrass.rakheja.xyz`. The zone is on Cloudflare, so the DNS record is added for you.

## Costs

All within free tiers at current use: Pages allows 500 deployments a month and serves static
files for free; the download and clip functions count against the Workers free plan's 100,000
requests a day (per visit: one for `/download/latest.json`, and one to three for each clip the
visit plays, so up to about 25 for a visit that scrolls through every scene; two per download:
the redirect and the file). One workflow run takes under a minute of GitHub Actions time, since only one small page
is built. R2 holds the browser builds already uploaded (about 62 MB per changed build) and the
desktop downloads ([downloads.md](downloads.md)); 10 GB-month is free, then $0.015 per
GB-month.
