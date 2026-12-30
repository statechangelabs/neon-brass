# Website

Two addresses, two pages, each with a folder of its own:

| Address | Files | Served by | Published | Downloads |
|---|---|---|---|---|
| <https://neonbrass.statechange.ai> | `web/statechange/`, with `/get-started` built from [get-started.md](get-started.md) and `/credits` from [CREDITS.md](../CREDITS.md) | Netlify, site `neonbrass` | by hand, with `scripts/web_publish.sh` ([Publishing](#publishing)) | a storage of ours (`netlify.toml`, [release-command.md](release-command.md#where-it-goes)) |
| <https://neonbrass.rakheja.xyz> | `web/site/`, and `web/functions/` for the downloads | Cloudflare Pages, project `neon-brass` | from `main` by `.github/workflows/web.yml`; pull requests get no preview by themselves | the R2 bucket ([downloads.md](downloads.md)) |

**The older address keeps its page.** `web/site/` holds the page of #66, #82 and #84 as finished files. Its `get-started.html` is
one of them: whatever the comment in it says, it is no longer built from the document, so that a change for the new page does not
reach the older one. How that page works and how its clips were taken (`scripts/web_clips.sh`) is in
[this document as it was](https://github.com/statechangelabs/neon-brass/blob/4f679c65/docs/web.md). The rest of this one is about
the new page.

The new page reads `/download/latest.json` on each visit. It shows the current version, date and sizes, and checks
`signed.mac` and `signed.windows` separately for first-launch notices. Its download buttons use stable package URLs
so the next release needs no site change.

Installed games use the update address they shipped with. Keep the older address serving the manifest and packages
directly for copies that still ask it, including 0.1.19. They need an update to a build that asks the new address
before they can follow releases there. See [the updater](downloads.md#the-game-updates-itself).

## Quick start

```sh
scripts/web_publish.sh                                # stage web/.publish/ with the two built pages; sends nothing
node web/flight/look.mjs /tmp/look                    # look at the page in Chrome without a window
```

The page needs no build: edit the files in `web/statechange/`. `/get-started` and `/credits` change
with their documents.

The older address: `scripts/web_deploy.sh --dry-run`, then `cd web/.deploy && npx wrangler@4 pages dev --port 8788` shows it
with its functions. To deploy it from your own machine (after the one-time setup below, with `npx wrangler@4 login` or the two
`CLOUDFLARE_*` variables): `scripts/web_deploy.sh` for a preview of the current branch, `--branch=main` for production.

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

**A tested draft can go live as it is,** also before its merge, so that what was tested is what visitors get. Note the deploy
that is live first: the same command with its id is the way back.

```sh
npx --yes netlify-cli@27.33.0 api getSite --data '{"site_id":"3bb810ea-58b8-47ce-be98-f1140896d8db"}'    # published_deploy.id
npx --yes netlify-cli@27.33.0 api restoreSiteDeploy --data '{"site_id":"3bb810ea-58b8-47ce-be98-f1140896d8db","deploy_id":"<the draft>"}'
scripts/web_publish.sh --check
```

While the live page is ahead of `main`, `--live` from `main` would put the older page back.

## The flight

The visitor scrolls and flies over a city at war: six battles at night and in rain, with a heavy dusk at the opening and a
short break of light at the end. Between them the flight stops five times, at pictures of the game's own screen: building,
fighting, the thinking panel, an order to a model, the replay. Nothing is modelled or drawn for the page.

**The battles are real.** `web/flight/war.json` prepares them: which sides, who stands where, who is told what and when.
The simulation plays them (`scripts/web_war.gd`), the game draws them in its own look, and what falls, falls by its rules.

**How one can fly over a film.** The game's camera never turns, so everything is drawn to be seen from one angle.
`web_war.gd` films a battle from that angle through a very long lens, which makes the picture as flat as a map, and films
beside it how high every point stands above the street. `flight.js` follows the line of sight of every point of the window
down through those heights. So gunships float, houses hide what is behind them, and the visitor steers the camera while the
film runs on. Round each film lies the same place, empty, in the same light. Soldiers and machines have no height of their
own there: at the size they have, each rivet with a height only tore them apart. Rain, mist, clouds and lightning are made
in the page. A film begins again under a flash of lightning.

**What is on the page is in the released game.** All five sides are in it since 0.1.18, and the pictures at the five stops were
taken from the code of that release. The films are of December 25, from the branch that brought the new look. The same battles
played on 0.1.18 end with the same falls and look slightly different (reflections, lamps, the Lamplighters' edge of light).
What the page says about each side are the game's own words: `how` in
`game/data/v2/factions.json`, which match setup shows too. The numbers in the text beside a picture (brass, seconds, ticks) are read
off that picture: whoever takes it again reads them again.

**Take it again from the game as it is now:**

```sh
scripts/web_flight.sh                    # match, cards, battles, films, first view: no window opens
BATTLE=tower scripts/web_flight.sh --only=war,films     # one battle
node web/flight/look.mjs /tmp/look       # look at it in Chrome without a window, at desktop and phone size
scripts/godot_offscreen.py --fixed-fps 30 --path game -s "$PWD/scripts/web_war.gd" -- --look=foundry \
    --war="$PWD/web/flight/war.json" --battle=tower --out=/tmp/tower --clip     # the same battle as a clip of its own, 1920 by 1080
```

`web/flight/trailer.json` holds four more battles for the trailer. Use `fall` for the burning airship, `wrecks` for the
Breakers, `chain` for the Lamplighters and `walk` for the Caravan. Each battle has two camera paths. `--clip` follows
`clip` at 1920 by 1080. `--clip=upright` follows `upright` at 1080 by 1920. Each path gives the start and end as
`[x, y, distance]`. Film the two views into separate directories. The `said` arrays in their `battle.json` files
should match, down to the time and place of each fall.

`web/flight/cards.json` says which matches and which moments the pictures of the interface show, and which part of each phones
get. The three with a model come from one match, kept as `web/flight/coached.replay.json`: a local model decided it, a scripted
bot had played its opening, and the order in it was typed by a person's stand-in. `web/flight/live.json` is the recipe for such
a match (`web_shots.gd --live`); it runs in real time and never twice the same.

| Piece | What |
|---|---|
| `web/statechange/index.html`, `style.css` | the page, written first as a calm one: still pictures with words beside them |
| `web/statechange/flight-on.js` | before the first paint: lays the page out for flying, unless the visitor asked for reduced motion or less data, or has no WebGL 2 |
| `web/statechange/main.js` | the download buttons, the version and date, and starting the flight; back to the calm page if it fails |
| `web/statechange/flight.js` | the flight: camera, films, heights and weather, in WebGL 2 without a library |
| `web/statechange/flight/` | the films and places (`films.mjs` wrote them); `war.json` with the way of the camera; `stops.js` |
| `scripts/web_war.gd` | plays and films the battles, for the page or as clips |
| `scripts/web_shots.gd` | photographs the game's screen, as the person in a seat sees it, as a coach does, or as a replay |
| `web/flight/films.mjs`, `cards.mjs` | pack films and pictures for the page |
| `scripts/godot_offscreen.py` | runs Godot with real rendering and no window, for these and for `scripts/make_video.sh` (`GODOT=scripts/godot_offscreen.py`) |

**The films are not in the repository:** they weigh about 60 MB and are new with every change of the look. `war.json` holds
their checksums, and `scripts/web_films.py`, which `scripts/web_publish.sh` runs, fetches the right ones from the live site where they
are missing. Without them the page flies over the first picture of each battle.

**How it stays quick and light.** Netlify charges for every gigabyte the site sends, so a visit loads what is looked at and
nothing else. The flight's own first view, a still picture, shows at once (`img/flight-first-*.webp`). The heights of the city,
the first place and the first picture of its film are enough to begin: at the opening the battle stands still, while rain,
clouds and the camera move and its fires flicker. The first scroll sets it going. From then on `keep` in `flight.js` fetches the
film of a battle when somebody flies toward it, not when the page rushes past it, and the pictures of a stop when it comes near
(`data-near`). A link to a part below the flight goes there at once. Films left behind are given back. The flight stands still
while the trailer plays. Phones get smaller films. When frames come slowly the flight draws fewer pixels. Where a browser will
not play a film by itself, its first picture stays.

| One visit in Chrome, December 27 | desktop, before | now | phone, before | now |
|---|---|---|---|---|
| opened, not scrolled | 10.4 MB | 0.6 MB | 6.8 MB | 0.5 MB |
| flown to the end | 30.3 MB | 17.2 MB | 18.2 MB | 13.6 MB |

A Mac or an iPhone that cannot decode AV1 in hardware takes the HEVC films: 25 instead of 38 MB to the end, 18 instead of 26 on
a phone. Measure on a copy on your own machine, never on the live address. The films of December 27 were pressed from the
finished ones of December 24 with the settings that are now in `films.mjs`; those heavier ones are still on deploy
`6b2f475dd89b1c053d1266c1`.

**The 73-second trailer** is on YouTube (`https://youtu.be/iW3ofNpNU1U`). The links with `data-trailer`, in the opening and below the
flight, open it over the page in a `<dialog>`. Without that, or with a key held for a new tab, they lead to YouTube. Nothing is
asked of YouTube before somebody presses play, and `web/statechange/_headers` allows a frame from `www.youtube-nocookie.com` and
nowhere else. For another trailer update both links, the duration in the heading and the play label, and the two
`img/trailer-*.webp` covers. Use the new video ID in the image URLs so a browser with the previous cover cached for a week gets the new one.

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
file). Netlify serves the new address within the plan its owner already has and builds nothing. One workflow run takes under a minute of GitHub Actions time, since nothing
is built. R2 holds the browser builds already uploaded (about 62 MB per changed build) and the
desktop downloads ([downloads.md](downloads.md)); 10 GB-month is free, then $0.015 per
GB-month.
