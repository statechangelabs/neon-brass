# Browser build

The game exports to the web (#8) and is served from Cloudflare: Pages for the page, R2 for
the two big files. A push to `main` updates production; every pull request that touches the
game gets its own preview URL in a comment. People can play against the scripted bots or
watch two bots fight in a browser. Model seats are not offered there: a browser tab cannot
start llama-server, a page on another site cannot reach Ollama on localhost without
`OLLAMA_ORIGINS`, and there are no environment variables to hold API keys.

## Quick start

```sh
scripts/web_bundle.sh --export          # Godot web export, then split it for Pages and R2
python3 -m http.server 8060 --directory export/web   # plain local test: http://127.0.0.1:8060/
```

To test the Cloudflare setup itself (the function that streams the big files from R2):

```sh
cd web
for k in $(cd r2 && find wasm pck -type f); do
  npx wrangler@4 r2 object put "neon-brass-builds/$k" --file "r2/$k" --local --persist-to .wrangler/state
done
npx wrangler@4 pages dev --port 8788 --persist-to .wrangler/state   # http://127.0.0.1:8788/
```

To deploy from your own machine instead of GitHub Actions (after the one-time setup below,
with `npx wrangler@4 login` or the two `CLOUDFLARE_*` variables set):

```sh
scripts/web_bundle.sh --export && scripts/web_deploy.sh      # current branch: a preview
scripts/web_deploy.sh --branch=main                          # production
```

The export needs Godot's web template: `web_nothreads_release.zip` from
`Godot_v4.7.2-stable_export_templates.tpz`, in
`~/Library/Application Support/Godot/export_templates/4.7.2.stable/` on macOS.

## How it fits together

| Piece | What |
|---|---|
| `game/export_presets.cfg`, preset "Web" | single-threaded and without GDExtension, so the page needs no cross-origin-isolation headers |
| `scripts/web_bundle.sh` | copies the export into `web/dist/` minus `index.wasm` and `index.pck`, writes those two to `web/r2/` under content-hash keys (the engine gzipped), and writes `web/generated/build.js` with the keys |
| `web/functions/[[path]].js` | Pages Function that streams `/index.wasm` and `/index.pck` from the R2 bucket, with the content hash as ETag so a repeat visit costs a 304 |
| `web/static/_routes.json` | sends only those two paths, and `/download/*` (the desktop downloads, [downloads.md](downloads.md)), to the functions; Pages serves the rest directly |
| `web/wrangler.toml` | the Pages project (`neon-brass`) and its R2 binding (`BUILDS` → `neon-brass-builds`) |
| `scripts/web_deploy.sh` | creates the bucket and project on first use, uploads the R2 objects, runs `wrangler pages deploy`, prints the URL |
| `.github/workflows/web.yml` | on a push to `main` or a pull request that touches `game/` or `web/`: export, bundle, deploy, and post the preview URL on the pull request |

Why R2: a Pages file may be at most 25 MiB, and `index.wasm` is 39.5 MB and `index.pck`
62.3 MB. Keys are content hashes, so the engine (identical for every build on the same Godot
version) is stored once, and each deployment, preview or production, serves exactly the
files it was built with.

In-game code checks `OS.has_feature("web")` (`MatchSetup.web_build()`): the window is not
resized (the page owns the canvas), the Quit button is hidden, "exit" returns to the menu,
and the setup screen lists Human and Scripted seats only and does not probe for model servers.
Traces and replays are written to the page's in-memory filesystem and are lost on reload.

## Size and speed

Measured on 2026-12-13 (M4, headless Chrome with ANGLE Metal): about 60 fps on the menu and during a
scripted match, which played to the end at 8x. A first visit downloads about 70 MB: the
engine is 10 MB gzipped and the game data 62 MB, of which roughly 29 MB is the seven music
tracks. Streaming the music separately or re-encoding it at a lower bitrate for the web would
cut that roughly in half. Safari and phones are untested.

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

All within free tiers at current use: Pages allows 500 deployments a month; the function
counts against the Workers free plan's 100,000 requests a day (two per visit, fewer when the
browser revalidates); R2 gives 10 GB-month of storage, 1 million writes and 10 million reads
a month, and egress is free. Each changed build adds about 62 MB to R2, so storage passes
10 GB after about 150 builds; beyond that it costs $0.015 per GB-month, and old `pck/`
objects can be deleted (only the ones the live deployments name are needed). GitHub Actions
on a private repository of a free organisation gets 2,000 minutes a month; one run takes
several minutes, longer the first time, when it downloads Godot and imports every asset.
