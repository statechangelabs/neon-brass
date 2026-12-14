# Desktop downloads

The site offers the full game for macOS, Windows and Linux (#67) at fixed addresses:
`/download/mac`, `/download/windows` and `/download/linux`, plus `/download/latest.json`
with the version, sizes and SHA-256 checksums. A GitHub Actions workflow builds the three
packages from a commit, publishes them to the R2 bucket the browser build already uses, and
checks that each one downloads from the site and starts. Players read
[get-started.md](get-started.md); this page is for whoever releases a build.

## Release a version

```sh
git tag v0.2.0 && git push origin v0.2.0      # builds the tagged commit, publishes it as latest
```

A tag `v<x.y.z>` on a commit of `main` builds that commit, stamps `x.y.z` into the macOS
and Windows version fields, and publishes to the **latest** channel, the one the site's
download buttons serve. The workflow refuses to publish a commit that is not on `main` to
latest.

To try a build first, run **Actions › Desktop build › Run workflow** on any branch: it
publishes to the **preview** channel (`/download/preview/mac`, `/download/preview.json`, and
so on), which nothing links to. The same form can publish a commit of `main` to latest, with
a version label of your choice.

A run takes about three minutes: two to build and publish on Linux, then half a minute each
for the Linux and Windows checks (measured 2026-12-14, including a first run that downloaded
Godot and its 1.3 GB of templates). The workflow runs on nothing else, so it costs no
minutes otherwise.

From your own machine, with Godot 4.7.2, its export templates and the Cloudflare
credentials of [web.md](web.md):

```sh
scripts/desktop_bundle.sh                       # -> export/desktop/: three packages + manifest.json
scripts/desktop_deploy.sh                       # -> R2, preview channel
scripts/desktop_deploy.sh --channel=latest      # -> R2, what the site serves
python3 scripts/desktop_check.py --site=https://neon-brass.pages.dev --platform=mac --screenshot=/tmp/menu.png
```

## What is built

| Platform | Package | Inside |
|---|---|---|
| macOS 11+, universal (Apple Silicon and Intel) | `neon-brass-<v>-mac.zip`, 111 MB | `Neon Brass.app`, ad-hoc signed, not notarized |
| Windows 10/11, x86_64 | `neon-brass-<v>-windows-x86_64.zip`, 89 MB | `Neon Brass/`: `Neon Brass.exe`, `Neon Brass.console.exe` (the same game with a console, for flags and logs), `Neon Brass.pck` (the game data), `README.txt` |
| Linux, x86_64 | `neon-brass-<v>-linux-x86_64.tar.gz`, 80 MB | `neon-brass/`: `neon-brass.x86_64`, `neon-brass.pck`, `README.txt` |

All three come from the export presets in `game/export_presets.cfg` (macOS, Windows, Linux)
and are exported on one Linux runner. Godot writes a macOS app from a Linux host only inside
a .zip and signs it ad-hoc itself, which Apple Silicon needs before it runs anything; a .dmg
would need a macOS runner, at ten times the Actions minutes. The version defaults to the date
and commit (`2026.12.13-0752df8`); a tag gives `0.2.0`.

The desktop builds are the same game as `scripts/play.sh` runs from a checkout. The
`OS.has_feature("web")` guards of the browser build (#8) do not apply, so model seats, the
model picker and downloader, bot profiles, voice orders and traces are all there, and the
command-line flags of `game/main.gd` and `runner/cli.gd` work on the packaged binary,
including headless matches that print the JSON summary line. Two things differ from a
checkout, both in `game/runner/rutil.gd`: relative output paths (`traces/`, `recordings/`)
are taken from the game's user data folder instead of the repo root, since the working
directory of an app opened from the Finder is `/` (`NB_OUT_ROOT` still overrides it); and the
commit a trace records comes from `res://build_info.json`, which `desktop_bundle.sh` writes
for the export, instead of running `git`, which on a Mac without the developer tools opens
an install dialog.

## How it fits together

| Piece | What |
|---|---|
| `scripts/desktop_bundle.sh` | imports, exports the three presets, packages them, writes `export/desktop/manifest.json` (version, commit, Godot version, each file's name, size and SHA-256) |
| `scripts/desktop_deploy.sh` | uploads each package to `desktop/<version>/<file>`, the manifest to `desktop/<version>/manifest.json`, then the channel pointer `desktop/<channel>.json` |
| `web/functions/download/[[path]].js` | the Pages Function behind `/download/*` (routes below); `web/static/_routes.json` sends `/download/*` to it |
| `scripts/desktop_check.py` | downloads a package from a site the way a player does, compares size and SHA-256 with the manifest, unpacks it, runs a headless match (its final hash must equal the Godot editor's on the same commit), runs the menu headless for 600 frames with no script errors, and with `--screenshot` saves the rendered menu |
| `.github/workflows/desktop.yml` | on a `v*` tag or by hand: export and package, a reference match in the editor, the Linux launch check, publish, then download-and-launch checks of the Linux and Windows packages from the site |

R2 layout in the bucket `neon-brass-builds` (shared with the browser build's `wasm/` and `pck/`):

```
desktop/<version>/neon-brass-<version>-mac.zip           versioned packages, never moved
desktop/<version>/neon-brass-<version>-windows-x86_64.zip
desktop/<version>/neon-brass-<version>-linux-x86_64.tar.gz
desktop/<version>/manifest.json                          that version's manifest
desktop/latest.json                                      the stable latest key: which version is current
desktop/preview.json                                     the same for the preview channel
```

The stable latest key is a pointer rather than a second copy of each package: it is written
last, so all three platforms move to a new version in one write, and a release adds its
packages to R2 once.

Routes:

| URL | Answer |
|---|---|
| `/download/mac`, `/download/windows`, `/download/linux` | 302 to the latest version's file (404 page until a version is published) |
| `/download/latest.json` | the latest manifest, with each file's `url` and `download` added |
| `/download/preview/<platform>`, `/download/preview.json` | the same for the preview channel |
| `/download/files/<version>/<file>` | the package, streamed from R2 as an attachment, with `Range` support so a broken download resumes |

The platform URLs redirect instead of streaming so a resumed download keeps reading the file
it started with, even if a release goes out meanwhile. Preview deployments of the site read
the same bucket, so a pull request's preview URL serves the same downloads as production.

## Signing

The packages are not signed, so the first launch on each machine warns about an unknown
publisher; [get-started.md](get-started.md) gives the one-time steps (macOS: Control-click ›
Open, or System Settings › Privacy & Security › Open Anyway on macOS 15 and later; Windows:
SmartScreen › More info › Run anyway). Removing the warnings needs:

- macOS: an Apple Developer Program membership (USD 99 a year), a Developer ID Application
  certificate, and an App Store Connect API key for notarization. Godot can sign and notarize
  from Linux with `rcodesign` (the macOS preset's codesign and notarization options), with the
  certificate and the key as repository secrets.
- Windows: a code-signing certificate (an OV certificate still shows SmartScreen warnings
  until the publisher has a reputation; an EV certificate or Azure Trusted Signing avoids
  that).

Both are the project owner's decision.

## Costs and limits

- Each version adds about 280 MB to R2 (the three packages), within the free 10 GB-month
  until about thirty versions are kept alongside the browser build; old `desktop/<version>/`
  folders can be deleted once nothing points at them. Downloads are R2 reads and Worker requests (two per download:
  the redirect and the file), both far inside the free tiers, and R2 egress is free.
- `wrangler r2 object put` uploads at most 315 MB per object. `desktop_deploy.sh` stops
  before a package over 300 MiB; past that, upload with an S3 client such as rclone.
- Actions minutes: about five per run, Windows minutes counting double on a private
  repository. macOS is checked by hand rather than on a macOS runner, which counts ten times.
