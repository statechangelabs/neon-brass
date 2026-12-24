# Website

One landing page and two pages built from documents, `/get-started` ([get-started.md](get-started.md)) and `/credits`
([CREDITS.md](../CREDITS.md)), served at two addresses from the same files:

| Address | Served by | Built | Downloads |
|---|---|---|---|
| <https://neonbrass.statechange.ai> | Netlify, site `neonbrass` | by hand, with `scripts/web_publish.sh` ([Publishing](#publishing)) | `/download/*` leads to the address below (`netlify.toml`) |
| <https://neonbrass.rakheja.xyz> | Cloudflare Pages, project `neon-brass` | from `main` by `.github/workflows/web.yml`; pull requests get no preview by themselves | the R2 bucket ([downloads.md](downloads.md)) |

The downloads at both are always the newest release. The page names its version and date when it
is opened, from `/download/latest.json`, so a release needs no new publish of the site. The first address needs the second for the files. An installed
game looks for updates at the second ([downloads.md](downloads.md#the-game-updates-itself)).

## Quick start

```sh
scripts/web_deploy.sh --dry-run                            # stage web/.deploy/ and build the two pages
cd web/.deploy && npx wrangler@4 pages dev --port 8788     # http://127.0.0.1:8788/, functions included
```

The page needs no build: edit the files in `web/site/`. `/get-started` and `/credits` change
with their documents. To deploy to Cloudflare from your own machine (after the one-time setup
below, with `npx wrangler@4 login` or the two `CLOUDFLARE_*` variables): `scripts/web_deploy.sh`
for a preview of the current branch, `--branch=main` for production.

## Publishing

```sh
scripts/web_publish.sh            # shows what it would do and to which address; sends nothing
scripts/web_publish.sh --draft    # a preview at an address of its own; the live site stays as it is
scripts/web_publish.sh --live     # https://neonbrass.statechange.ai
scripts/web_publish.sh --check    # does the live site serve what this checkout builds?
```

Publishing is the last step after a site change was merged. Both forms build the site, send it and
then check the published address: every page as built, the downloads leading to the newest release.

A merge changes nothing at neonbrass.statechange.ai: automatic builds are off there. `--live` works
only from a clean checkout of `main` as it is on GitHub, after the merge. It needs one sign-in to
the Netlify account on that machine; no secret is in the repository or in GitHub.

## The flight

The visitor scrolls and flies over a real map of the game, from one base to the other. The
flight stops five times, at pictures of the game's own screen: building, fighting, the thinking
panel, an order to a model, the replay. Nothing is modelled or drawn for the page. At a stop the
camera takes the pose the picture was taken from, with the game's own lens (`CameraRig`), so the
picture lies on the city and the city goes on around it.

**The light.** The day passes on the way: dusk at the opening, night and rain in the middle, grey
before morning, and dawn over the same place at the end. The city is therefore photographed twice
by the game's renderer: in plain even light with every lamp out, and by its own lamps, signs and
windows alone. `flight.js` puts sun, sky, shadows and weather between the two. The lights are a
handful of numbers in one file that the game and the page share: `game/data/light.json` once the
game has it, until then `web/flight/light.json`. `plan.json` gives every stop one of them, or a mix
of two, and `scripts/web_light.gd` sets the same light on the game's world when it photographs the
screen for that stop.

**Take it again from the game as it is now:**

```sh
scripts/web_flight.sh                    # match, screens, city, packing, first view: no window opens
scripts/web_flight.sh --only=live        # the two pictures with a model: a real match with a local model
node web/flight/look.mjs /tmp/look       # look at it in Chrome without a window, at desktop and phone size
```

`web/flight/plan.json` says which match, which moments, where the camera looks and which part of
each picture phones get. `web/flight/live.json` is the match with the model and the orders typed
to it. That match runs in real time and never twice the same, so its pictures are chosen by hand:
`plan.json` names them under `live`. A scripted bot plays the opening of that match at high speed and
then hands its side to the model, so that the model decides over two armies and not over an empty street.
From there on every plan, command and second on the screen is the model's own.
The match on the page is kept as `web/flight/coached.replay.json`, and the replay stop shows it again:
what became of the order.

| Piece | What |
|---|---|
| `web/site/index.html`, `style.css` | the page, written first as a calm one: still pictures with words beside them |
| `web/site/flight-on.js` | before the first paint: lays the page out for flying, unless the visitor asked for reduced motion or less data, or has no WebGL 2 |
| `web/site/main.js` | the download buttons, the version and date, and starting the flight; back to the calm page if it fails |
| `web/site/flight.js` | the flight: camera, city, units, shots, lamps, steam and rain, in WebGL 2 without a library |
| `web/site/flight/` | what the bake wrote (below); `stops.js` holds the poses |
| `scripts/web_bake.gd` | photographs the map through `WorldView`, from the game's camera angle, in two lights and two layers (the street; what stands on it), copies the shape of what stands, photographs every unit from eight sides, and writes down where the units of a match went |
| `scripts/web_shots.gd` | photographs the game's screen at the plan's moments, as the person in a seat sees it or as a replay; `--live` plays a match with a coached model and types it orders |
| `scripts/web_light.gd` | sets one of the shared lights on the game's world from outside, until `WorldView.set_light` does it |
| `web/flight/pack.mjs` | simplifies the shape, compresses the pictures, writes the stops |
| `scripts/godot_offscreen.py` | runs Godot with real rendering and no window, for these and for `scripts/make_video.sh` (`GODOT=scripts/godot_offscreen.py`) |

**How it stays quick.** The flight's own first view, a still picture, shows at once
(`img/flight-first-*.webp`). The whole map in small and its shape come first and are enough to
fly; the sharp sheets follow, two at a time, nearest first, and the ones left behind give their
place back. When frames come slowly the flight draws fewer pixels. When nobody scrolls it draws
half the frames.

**A change of the look** needs only `scripts/web_flight.sh`, as long as `WorldView` builds the map
and `EntityVisual` the units. Everything keeps its name; `flight.js` asks for the files with their
version (`?v=`), so nobody sees half of an old city.

The words are by two language models that judged each other's; pull request 125 keeps both
versions and the choice.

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
files for free; the download function counts against the Workers free plan's 100,000 requests a
day (one per visit, for `/download/latest.json`, and two per download: the redirect and the
file). Netlify serves the new address within the plan its owner already has and builds nothing. One workflow run takes under a minute of GitHub Actions time, since only one small page
is built. R2 holds the browser builds already uploaded (about 62 MB per changed build) and the
desktop downloads ([downloads.md](downloads.md)); 10 GB-month is free, then $0.015 per
GB-month.
