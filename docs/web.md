# Website

<https://neonbrass.rakheja.xyz> is a landing page (#66): one scroll through a match (the city
at night, the two sides, mining, building, the army, the fight, a model thinking), a "take
part" section and the Download buttons, plus a `/get-started` page built from
[get-started.md](get-started.md). It is served by Cloudflare Pages. A push to `main` updates
production, and every pull request that touches `web/` or the get-started doc gets its own
preview URL in a comment.

The repository is private, so the site links nowhere on GitHub: what a visitor needs to take
part is on the site itself, in `/get-started`.

Screenshots from 2026-12-13 are in [screens/landing/](screens/landing/): the top, the fight
and the downloads on a desktop, the top, the thinking scene and the downloads on a phone, and
`/get-started`.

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
| `web/functions/video/[name].js` | serves the fight clip with byte ranges: Pages answers a Range request for a static file with the whole file (200), and Safari on iPhone and iPad plays video only from a server that answers 206 |
| `web/site/_routes.json` | sends only `/download/*` and `/video/*` to functions; Pages serves the rest as static files |
| `web/wrangler.toml` | the Pages project (`neon-brass`) and its R2 binding (`BUILDS` → `neon-brass-builds`), for #67's installers and the browser build |
| `web/online/` | not part of the site: the online match server, a Worker of its own that `online.yml` deploys ([online.md](online.md)); `web.yml` ignores changes there |
| `scripts/web_deploy.sh` | copies `web/site/` and `web/functions/` into `web/.deploy/`, builds `/get-started`, creates the project and bucket on first use, runs `wrangler pages deploy`, prints the URL |
| `.github/workflows/web.yml` | on a push to `main` or a pull request that touches `web/`, `docs/get-started.md` or the two scripts: stage, deploy, and post the preview URL on the pull request |

The landing page needs no build: edit the files in `web/site/` and deploy. To change
`/get-started`, edit `docs/get-started.md`. The script `main.js`
switches the screenshot behind the text as each step crosses the middle of the screen, counts
the HUD clock and resources to the values of that frame, plays the fight clip while its step
is on screen, types the two thinking panels once, and highlights the visitor's platform among
the Download buttons (iPhones, iPads and Android phones get a note instead). It reads
`/download/latest.json` to put the version and size under each button, or, while no release
is published, a line saying so. With
`prefers-reduced-motion` the pictures switch without fading, the clip waits for its Play
button, and the text appears whole. Without JavaScript the first picture stays up and
everything else still reads.

### Pictures and the clip

Every picture is a frame of the game, captured with `scripts/make_video.sh --hud=none` (no
HUD) or `--hud=cinematic` (the thinking panels) from two replays on 2026-12-13:

- a scripted match, normal Hackers vs hard Suits, seed 7 on `district_one`, played headless
  by `make_video.sh` (the city, both bases, mining, building, the army and the fight);
- a recorded match between Claude Sonnet 5.5 (Hackers) and DeepSeek V4 Pro (Suits), seed 6,
  from the `openrouter_vs_deepseek` batch of 2026-12-08 (the thinking scene and the panel
  text, quoted as the models wrote it).

The HUD numbers in each step are that frame's brass and population from the match trace.
Frames are WebP at 1600 and 960 px wide (35-125 KB each). The fight clip is 6 s of H.264 with
no audio: 1280x720 (2.0 MB) and 768x432 (0.8 MB) for phones or Save-Data; it loads only when
its step is close. Fonts are the game's own: Audiowide is its TTF file unchanged (the name is
reserved under its licence, so a converted or subset copy could not be called Audiowide), and
Chakra Petch and JetBrains Mono are subset to Latin as WOFF2. Their licences sit next to them.
A visit that scrolls to the end loads about 1 MB of page, fonts and pictures, plus the clip; a
small low-density screen gets the 960 px pictures, about half that.
[ASSETS.md](../ASSETS.md) lists the files.

## The browser build

The Godot web export still works (`game/export_presets.cfg`, preset "Web", single-threaded and
without GDExtension), and in-game code still checks `OS.has_feature("web")`
(`MatchSetup.web_build()`): the window is not resized, the Quit button is hidden, "exit"
returns to the menu, and match setup offers Human and Scripted seats only. To put it back on a
Pages deployment:

```sh
scripts/web_bundle.sh --export                    # Godot web export, split for Pages and R2
python3 -m http.server 8060 --directory export/web   # plain local test: http://127.0.0.1:8060/
scripts/web_deploy.sh --game                      # a preview of the game instead of the landing page
```

| Piece | What |
|---|---|
| `scripts/web_bundle.sh` | copies the export into `web/dist/` minus `index.wasm` and `index.pck`, writes those two to `web/r2/` under content-hash keys (the engine gzipped), and writes `web/generated/build.js` with the keys |
| `web/game/functions/[[path]].js` | streams `/index.wasm` and `/index.pck` from the R2 bucket, with the content hash as ETag so a repeat visit costs a 304 |
| `web/game/_routes.json` | sends those two paths and `/download/*` to functions |
| `scripts/web_deploy.sh --game` | stages `web/dist/`, `web/generated/` and both function folders, uploads the R2 objects, deploys |

The export needs Godot's web template: `web_nothreads_release.zip` from
`Godot_v4.7.2-stable_export_templates.tpz`, in
`~/Library/Application Support/Godot/export_templates/4.7.2.stable/` on macOS. Why R2: a
Pages file may be at most 25 MiB, and `index.wasm` is 39.5 MB and `index.pck` 62.3 MB. A first
visit downloads about 70 MB, of which roughly 29 MB is music. Measured on 2026-12-13 (M4,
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
files for free; the download function counts against the Workers free plan's 100,000 requests
a day (per visit: one for `/download/latest.json` and two or three for the fight clip; two per
download: the redirect and the file). One workflow run takes under a minute of GitHub Actions time, since only one small page
is built. R2 holds the browser builds already uploaded (about 62 MB per changed build) and the
desktop downloads ([downloads.md](downloads.md)); 10 GB-month is free, then $0.015 per
GB-month.
