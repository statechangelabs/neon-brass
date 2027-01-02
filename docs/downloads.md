# Desktop downloads

The site offers the full game for macOS, Windows and Linux (#67) at fixed addresses:
`/download/mac`, `/download/windows` and `/download/linux`, plus `/download/latest.json`
with the version, sizes and SHA-256 checksums. A GitHub Actions workflow builds the three
packages from a commit, publishes them to the R2 bucket the browser build already uses, and
checks that each one downloads from the site and starts. Players read
[get-started.md](get-started.md); this page is for whoever releases a build.

## How a release happens

Downloads follow `main` without anyone running a command, and the game offers its players
the update. Nothing here calls a model or an agent: GitHub Actions run plain scripts, and
the game's update check is plain GDScript.

```
every hour ─► release.yml: decide ──► nothing to do: exit (about 20 s, silent)
                           └─ release ─► desktop.yml: build ─► publish to R2 (latest) ─► check ─► tag + GitHub Release
```

**The hourly check** (`.github/workflows/release.yml`, cron `23 * * * *`, also *Actions ›
Release check › Run workflow*) asks `scripts/release_check.py decide`, with facts it fetched from the GitHub
API, whether to release. The script is the whole decision, and
`harness/tests/test_release_check.py` runs it on fixed inputs. It releases only when both hold:

1. **The game changed since the last release.** A file under `game/` (which holds the export
   presets), `scripts/desktop_bundle.sh` or `scripts/desktop_deploy.sh` differs between the
   last `v*` tag and `main`. Docs, the site, the harness and the workflows do not count.
2. **Main has been quiet for an hour.** The newest commit on `main` is at least 60 minutes old (a merge
   commit is created when a pull request is merged, so its time is the push). A burst of merges
   becomes one release, an hour after the last of them.

**Cutting the release.** The next version is the highest `v<x.y.z>` tag with its patch plus one
(`v0.1.1` → `0.1.2`); tags are the source of truth, so versions only go up, and a manual tag
`v0.2.0` simply moves the count on. The same run then, in `desktop.yml`: builds the three
packages (stamping the version into `res://build_info.json`, which the menu shows, and into
the macOS and Windows version fields); plays a reference match and launches the Linux package;
publishes them and `latest.json` to R2's **latest** channel; downloads each package from the
site and launches it on Linux and Windows; and only then creates a draft GitHub Release `v<version>` with the
three packages and `manifest.json` attached, short notes built from the merged pull request
titles since the last release, and publishes it, which creates the tag on the built commit. A tag
made this way starts no other workflow, so nothing builds twice.

**Order and safety.**
- All runs that can move latest share one queue (`desktop-latest`): a run waits for the one
  before it, none is cancelled while running. GitHub keeps one waiting run per queue, so a third
  arrival replaces the waiting second; the newer build holds the older one's commits. The hourly check is
  one job at a time anyway.
- `desktop_deploy.sh --channel=latest` refuses to move the pointer backwards: when
  `desktop/latest.json` already names a higher `x.y.z`, it stops before uploading. Latest takes only
  `x.y.z` versions, so the game can compare them as numbers.
- If a check after the publish fails, or the GitHub Release cannot be completed, the `rollback`
  job puts the previous `latest.json` back (the run saved it as an artifact) and the release job deletes the draft
  Release and its tag. Latest does not move, and no half-made Release stays.

**When it fails.** Only a failure reaches a person: a failed build, upload, download-and-launch
check or decision script. `scripts/release_report.sh` (plain `gh` calls) opens one issue, "Release check failed",
labelled `release-failed`, with the run link and the failing job and step; while it is open,
later failures add a comment instead of a duplicate. The next run that succeeds, by releasing or by finding
nothing to release, closes it with a comment (a run that only waited for a quiet hour proves nothing and leaves
it open). Nothing else notifies anyone: no chat, no new secret, and an hourly run that finds nothing, or
waits for a quiet hour, ends without any message. Whatever watches the `release-failed` label is the only
subscriber.

Retries: a failed release leaves no tag, so the next hourly run tries again, a full build each
hour until it is fixed; look at the issue instead of waiting.

**Trying it without releasing.** *Run workflow* from any branch other than `main` (or with "dry
run" on `main`) skips both conditions, builds that branch and publishes it to the **preview**
channel under `x.y.z-preview.<sha>`, with no tag and no Release. "Simulate failure" makes the
decision step fail on purpose, to see the issue open; a later successful run closes it.

## Release by hand

```sh
git tag v0.2.0 && git push origin v0.2.0      # builds the tagged commit, publishes it as latest
```

A tag `v<x.y.z>` on a commit of `main` builds that commit, stamps `x.y.z` into the version
fields, and publishes to the **latest** channel, as before (no GitHub Release is made for a
hand-pushed tag). The workflow refuses to publish a commit that is not on `main` to latest, or a version
lower than the current latest. Pick a version above the newest `v*` tag.

To try a build first, run **Actions › Desktop build › Run workflow** on any branch: it
publishes to the **preview** channel (`/download/preview/mac`, `/download/preview.json`, and
so on), which nothing links to. The same form can publish a commit of `main` to latest, with
an `x.y.z` version of your choice.

Actions minutes (private repository: every job is billed per started minute, and a Windows minute counts double):

| Run | Jobs | Minutes |
|---|---|---|
| hourly check that finds nothing, or waits for a quiet hour | `decide` (about 10 s) | 1 |
| a release (measured on a preview run, 2026-12-18) | `decide` 1, `report` 1, build 3 (2 min), Linux check 1, Windows check 3 minutes counted double = 6, `release` 2 (estimated: it uploads about 280 MB; a preview run skips it) | about 14 |

That is 24 × 30 = 720 minutes a month for the hourly checks, plus about 14 per release: ten
releases a month are about 860 in all. A private repository on GitHub Free has 2,000 included
minutes a month (3,000 on Pro), and the website and match-server workflows use a few
more. The Windows update-flow step is most of the cost of a release; it runs the packaged game
three times and swaps its own folder.

From your own machine, with Godot 4.7.2, its export templates and the Cloudflare
credentials of [web.md](web.md):

```sh
scripts/desktop_bundle.sh                       # -> export/desktop/: three packages + manifest.json
scripts/desktop_deploy.sh                       # -> R2, preview channel
scripts/desktop_deploy.sh --channel=latest      # -> R2, what the site serves (never backwards)
python3 scripts/desktop_check.py --site=https://neon-brass.pages.dev --platform=mac --screenshot=/tmp/menu.png
```

## What is built

| Platform | Package | Inside |
|---|---|---|
| macOS 11+, universal (Apple Silicon and Intel) | `neon-brass-<v>-mac.zip`, 111 MB | `Neon Brass.app` (with `Contents/Resources/circuit.json` for State Change Circuit), ad-hoc signed, not notarized |
| Windows 10/11, x86_64 | `neon-brass-<v>-windows-x86_64.zip`, 89 MB | `Neon Brass/`: `Neon Brass.exe`, `Neon Brass.console.exe` (the same game with a console, for flags and logs), `Neon Brass.pck` (the game data), `README.txt` |
| Linux, x86_64 | `neon-brass-<v>-linux-x86_64.tar.gz`, 80 MB | `neon-brass/`: `neon-brass.x86_64`, `neon-brass.pck`, `neon-brass.png` (the icon, for a launcher entry), `README.txt` |

All three come from the export presets in `game/export_presets.cfg` (macOS, Windows, Linux)
and are exported on one Linux runner. Godot writes a macOS app from a Linux host only inside
a .zip and signs it ad-hoc itself, which Apple Silicon needs before it runs anything; a .dmg
would need a macOS runner, at ten times the Actions minutes. Adding `Contents/Resources/circuit.json` changes
the bundle, so `desktop_bundle.sh` re-signs the Mac app ad-hoc with `codesign` and verifies it; it refuses to
build the Mac package on a host without `codesign`. A local build's version defaults to the date and commit
(`2026.12.13-0752df8`); a release is `x.y.z`.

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

## The app icon

One design, drawn by `scripts/make_icon.py` (needs Pillow and, for the .icns, macOS `iconutil`; the outputs are
committed, so builds need neither): `game/icon.png` (1024 px master; `config/icon`, which gives the Linux and
the running game's window and taskbar icon), `game/icons/icon.icns` (macOS preset `application/icon`) and
`game/icons/icon.ico` (16 to 256 px; Windows preset `application/icon`). Godot 4.7 writes the .ico into
the .exe itself on any host, so the Linux runner needs neither rcedit nor wine.
`scripts/check_exe_icon.py` reads the exported .exe's resources and `desktop_bundle.sh` runs it, so
a build whose preset lost the icon fails instead of shipping the Godot icon. Change the design in
`make_icon.py`, run it, and commit the files it writes.

## How it fits together

| Piece | What |
|---|---|
| `scripts/desktop_bundle.sh` | imports, exports the three presets, packages them, writes `export/desktop/manifest.json` (version, previous version, commit, Godot version, each file's name, size and SHA-256) |
| `scripts/desktop_deploy.sh` | fills `previous` from the existing channel pointer (preserving its predecessor on a same-version redeploy), uploads each package to `desktop/<version>/<file>`, the manifest to `desktop/<version>/manifest.json`, then the channel pointer `desktop/<channel>.json` |
| `web/functions/download/[[path]].js` | the Pages Function behind `/download/*` (routes below); `web/site/_routes.json` sends `/download/*` to it |
| `scripts/desktop_check.py` | downloads a package from a site the way a player does, compares size and SHA-256 with the manifest, unpacks it, runs a headless match (its final hash must equal the Godot editor's on the same commit), runs the menu headless for 600 frames with no script errors, and with `--screenshot` saves the rendered menu |
| `.github/workflows/desktop.yml` | on a `v*` tag, by hand, or called by `release.yml`: export and package, a reference match in the editor, the Linux launch check, publish, download-and-launch checks of the Linux and Windows packages from the site, then (from `release.yml`) the GitHub Release; rolls latest back if a later step fails |
| `.github/workflows/release.yml` | the hourly release check and its failure issue (above) |
| `scripts/release_check.py` | the release decision, the next version, version order and release notes; plain Python, tested in `harness/tests/test_release_check.py` |
| `game/runner/updater.gd` | the game's update check, download, verification and install (below) |
| `scripts/desktop_update_test.py` | runs the real update flow against real packages and a local server |
| `harness/tests/test_desktop_folders.py` | that both tests delete the copies of the game they unpack, 0.3 to 1.9 GB, also when they fail or are stopped; `--workdir=<folder>` keeps them, to look into a failure |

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

## The game updates itself

Keep the game in a folder of its own.

The desktop game checks for a newer version and, if the player clicks Update, installs it
(`game/runner/updater.gd`, the notice in `game/ui/main_menu.gd`).

**The check.** Once per launch the main menu asks `https://neonbrass.statechange.ai/download/latest.json` over HTTPS.
Versions 0.1.2 to 0.1.20 ask `https://neonbrass.rakheja.xyz/download/latest.json` and follow no redirect, so the old
address has to keep offering a version that asks the new one, with its packages at that same address.
The request has the fixed headers `Accept` and `User-Agent: NeonBrass`: no version, no machine
id, no cookie. It times out after 8 s and says nothing when offline. It never runs in a headless
run, a command-line run (any `--` flag), the browser build, or a source checkout (it needs a
packaged export, `OS.has_feature("template")`), and **Settings › Check for a newer version
when the game starts** turns it off (`user://settings.cfg`, `updates/check`). The menu shows the running
version from `res://build_info.json` (bottom right) and, when `latest.json` names a higher `x.y.z`
with a package for this platform, an "Update available" box with **Update** and **Later**
(Later hides it until the next launch). A `x.y.z-preview.<sha>` build is older than its own `x.y.z`.

**The update, only after the click.**
1. Download this platform's package from the manifest's `url`, into the game's user data folder
   (`user://update/`), after a free-space check (3x the package). Only a path of the form
   `/download/files/<version>/<name>` on the host the manifest came from is accepted. That host may send the
   game on to the storage where the package lies: over https, up to three times in a row, and only to a host named in
   `Updater.PACKAGE_HOSTS`. The manifest itself is not taken from elsewhere.
2. Verify the size and the SHA-256 against the manifest while it streams. Check the saved size and SHA-256 again before extraction. A mismatch deletes the file.
3. Install, by platform. The running game unpacks the package
   with the system's own `unzip`/`ditto` (macOS), `tar` (Linux) or `tar.exe` (Windows), into a
   staging folder `.neon-brass-update` next to the install, after a listing check that every
   entry stays inside the package's one top-level folder.

   | Platform | Swap |
   |---|---|
   | macOS | stage the new `Neon Brass.app`, require `codesign --verify --deep --strict` to pass (so the bundle is one macOS will open), rename the old app aside, the new one into place, delete the old, and relaunch with `open -n`. Refused when the app runs from a read-only place (App Translocation, a disk image): the box says to move it to Applications. |
   | Linux | stage the whole `neon-brass/` folder, keep the executable bit (set explicitly), rename the folders, delete the old, start the new binary |
   | Windows | a running `.exe` and its `.pck` cannot be replaced, so the game stages the folder, then starts a PowerShell command built from the known paths (none from the download) that waits for the game to exit, swaps the folders, starts the new game and deletes the old folder; if the swap fails it puts the old folder back. Each folder is renamed whole or not at all, tried for twenty seconds while something in it is in use. What an earlier update left there is deleted first. Started through `Neon Brass.console.exe`, the game leaves that one file behind, because the console program waits for the PowerShell command too; the game deletes it when its menu opens the next time |
4. Any failure before the swap leaves the install as it was, and the box offers to open the
   download page instead (`https://neonbrass.statechange.ai/#download`). The package is always the full one; a
   `.pck`-only update was not worth a second code path for 80-110 MB.

**Testing without the site.** `NB_UPDATE_URL=<manifest url>` points the check at a local server
(https anywhere, plain http only to `127.0.0.1`); normal players never set it. With it, the check
also runs from a source checkout (it can then download and verify but not install),
`NB_UPDATE_AUTOPILOT=update` presses Update after 1.5 s, `--version` prints the build's version
as JSON, and `--update-now` runs the whole flow headless, also without `NB_UPDATE_URL` (exit 0 installed, 3 nothing newer, 1 a
step failed; `--launch` also starts the new game). `scripts/desktop_update_test.py` uses them:

```sh
python3 scripts/desktop_update_test.py --platform=mac --old=<old.zip> --new=<new.zip> --new-manifest=<manifest.json> [--gui --screenshot=/tmp/notice.png]
```

It unpacks the old package, serves a manifest and the new package from `127.0.0.1`, and checks:
a corrupted package (one byte changed: rejected by SHA-256, install byte-identical), a truncated one
(rejected by size), a manifest pointing at another host (rejected before any download), the
same version (nothing to do), and the real install (new version reported, headless match plays,
macOS signature valid, Linux executable bit kept, no leftovers, request headers only
`Host`, `Accept`, `User-Agent`). `--gui` drives the macOS menu: notice, Update, swap, relaunch.
The workflow's Linux and Windows check jobs run it too, with the freshly published package as
both old and new (the manifest announces a bumped version), proving the swap by a marker file in the old
folder that the new folder lacks (`--same-package`). `ai/tests/test_updater.gd` covers version order and manifest
validation; `harness/tests/test_windows_swap.py` runs the Windows swap command on made-up folders. On a Mac
it needs PowerShell and is skipped without it; what a file in use does shows only on Windows, where the test runs alone (its head says how).

## Signing

The workflow signs the macOS and Windows packages (#111) **when the secrets below exist** and
skips each step, with a notice in the run log, when they do not. Without them the builds are
exactly what they were: the Mac app is ad-hoc signed (Godot does that, which Apple Silicon
needs), the Windows executables are unsigned, and the first launch warns about an unknown
publisher ([get-started.md](get-started.md) gives the one-time steps). Nothing in the release path
needs a person: add the secrets once, in GitHub (*Settings › Secrets and variables › Actions ›
New repository secret*), and the next release is signed. To get one now, run *Actions › Release
check › Run workflow* on `main` with *force*; otherwise the next release after a game change is.

```
build (Linux): export, reference match, Linux launch check ─► desktop-built artifact
   ├─ sign-mac      (macOS runner, only with the Apple secrets)   sign ► notarize ► staple ► verify
   ├─ sign-windows  (Windows runner, only with the Azure secrets) sign ► signtool verify /pa
   └─ publish: signed packages replace the built ones, manifest.json gets their new SHA-256 and a
      "signed" flag per platform, then R2 ─► check ─► Release (as before)
```

If a signing step runs and fails (a rejected notarization, a failed `codesign`, `spctl` or
`stapler` check, a bad signature), the run fails **before anything is published**: latest does
not move. A signature is never silently dropped.

### Secrets

Names are exact. A signing step runs only if *all* the secrets of its platform are set.

**macOS** (`scripts/desktop_sign_mac.sh`, run by the `sign-mac` job; needs every row of the
first table, plus one of the two notarization options):

| Secret | Holds | How to get it |
|---|---|---|
| `MACOS_CERTIFICATE` | the **Developer ID Application** certificate and its private key, as a `.p12` file, base64-encoded | Join the [Apple Developer Program](https://developer.apple.com/programs/) (USD 99 a year; the Account Holder creates Developer ID certificates). In *Certificates, IDs & Profiles › Certificates* create a *Developer ID Application* certificate from a CSR made in Keychain Access (*Certificate Assistant › Request a Certificate from a Certificate Authority*), install it, then in Keychain Access export the certificate with its key as `.p12`. Encode it: `base64 -i DeveloperID.p12 \| pbcopy`. |
| `MACOS_CERTIFICATE_PASSWORD` | the password you set when exporting the `.p12` | You choose it at export. |
| `APPLE_TEAM_ID` | the 10-character team ID | *developer.apple.com › Account › Membership details*. |

Notarization, either:

| Secret | Holds | How to get it |
|---|---|---|
| `APPLE_API_KEY` | the text of the App Store Connect API key (`AuthKey_XXXX.p8`, including its `-----BEGIN PRIVATE KEY-----` lines) | *App Store Connect › Users and Access › Integrations › Team Keys*: generate a key with the *Developer* role and download the `.p8` once. |
| `APPLE_API_KEY_ID` | the key's ID | Shown next to the key. |
| `APPLE_API_ISSUER_ID` | the issuer ID | Shown at the top of the same page. |

or, instead of the API key:

| Secret | Holds | How to get it |
|---|---|---|
| `APPLE_ID` | the Apple ID (email) of a team member | The account that belongs to the developer team. |
| `APPLE_APP_SPECIFIC_PASSWORD` | an app-specific password for that Apple ID | *account.apple.com › Sign-In and Security › App-Specific Passwords*. |

The API key is the better choice: it is not tied to a person's password.

**Windows** (`sign-windows` job): the route is **Azure Artifact Signing** (formerly Trusted
Signing), through Microsoft's `Azure/artifact-signing-action`. It is the route because
code-signing certificates issued since 2023 must live on a hardware module, so a `.pfx` held in
a GitHub secret is not available for a new certificate; Artifact Signing keeps the key in Azure,
signs from CI with a service principal, costs about USD 10 a month, and its certificates earn
SmartScreen reputation faster than a plain OV certificate. It needs an Azure subscription and an
organization (or an individual) that Microsoft can validate, which takes a few days.

| Secret | Holds | How to get it |
|---|---|---|
| `AZURE_SIGNING_ACCOUNT` | the Artifact Signing account name | In the Azure portal create an *Artifact Signing account* and complete identity validation (*Identity validations*). |
| `AZURE_SIGNING_PROFILE` | the certificate profile name | Create a *Public Trust* certificate profile in that account. |
| `AZURE_SIGNING_ENDPOINT` | the account's regional endpoint, e.g. `https://eus.codesigning.azure.net` | It must match the region the account was created in (shown on the account page). |
| `AZURE_TENANT_ID`, `AZURE_CLIENT_ID`, `AZURE_CLIENT_SECRET` | a service principal that may sign | *Microsoft Entra ID › App registrations › New registration*, then *Certificates & secrets › New client secret*; give it the role *Artifact Signing Certificate Profile Signer* on the account. |

**What is signed and checked.** macOS: the app is signed inside out with the hardened runtime and
`scripts/macos.entitlements` (microphone input for voice orders, which is what Godot's own export
grants; no JIT or library-validation exemptions), submitted with `notarytool`, stapled, and then
checked with `codesign --verify --deep --strict`, `spctl -a -t exec -vv` and
`xcrun stapler validate`; any failure fails the job. Windows: `Neon Brass.exe` and
`Neon Brass.console.exe` are signed with an RFC 3161 timestamp and each checked with
`signtool verify /pa`. The `.pck` game data is not code and is not signed. `manifest.json` records
`"signed": {"mac": true, "windows": false, ...}` for the build (the game ignores it).

**The Mac install check.** A package the game downloads has no
quarantine flag, it unpacks the new `.app` with `ditto` (which keeps the signature, the stapled
ticket and the bundle layout), and its existing `codesign --verify --deep --strict` before the swap
now checks a Developer ID signature instead of an ad-hoc one. The swap renames the whole bundle,
so the signature stays valid. A signed release that then fails that check is refused by the
game, not installed. The updater also checks that the staged bundle identifier is Neon Brass and,
when the running app has a Developer ID Team ID, that the staged app has the same Team ID.

## Signed update offers

The manifest's `signed` object says which downloaded applications have a platform code signature.
The separate `signature` object authorizes the offer itself: its `key`, `expires_at` (Unix seconds)
and base64 `value` cover the version and the Mac, Windows and Linux package names, integer sizes,
SHA-256 hashes and relative download paths in that fixed order. `scripts/update_offer.py` signs the
canonical bytes with OpenSSL RSA-SHA256 on macOS/Linux through an anonymous key pipe, and with
pyca/cryptography in memory on Windows. It never writes the private PEM to disk; the desktop workflow
installs a pinned cryptography wheel for its Windows fixture. The game verifies offers with Godot
`Crypto` before showing an update.

The client starts in `transition` policy so a pre-pin build can read the unsigned feed during the
switch. With no pinned public keys, that transition path also reads a signed feed as legacy data; it
does not claim to verify that signature. As soon as any pin is present, both `transition` and `enforce`
require and verify a signature. `enforce` also fails closed when no pins are installed. Missing,
invalid or expired signatures show: “We couldn't verify this update. You can keep playing.” Set
enforce only after both production public keys are fingerprint-checked into the client and the
current and rollback offers have signatures. This change contains no production key; the running
feed remains independent of the code change.

When `updates.signing_key` is set in the release settings, `release.py` captures the provider
command's PEM output in memory and signs before upload. A provider failure stops the run; it never
falls back to an unsigned offer. With no key command, transition releases remain unsigned.

**Trying it without certificates.** `scripts/desktop_sign_mac.sh --zip=<package> --adhoc` runs the
same signing and repacking path with an ad-hoc identity and only the `codesign` check; the steps
that need Apple (certificate import, notarization, `spctl`, `stapler`) and Azure (the signing
call, `signtool`) run for the first time on a release with real secrets. Run *Release check* from a
branch (a dry run, preview channel) after adding them to see the whole path without touching latest.

## Costs and limits

- Each version adds about 280 MB to R2 (the three packages), within the free 10 GB-month
  until about thirty versions are kept alongside the browser build; old `desktop/<version>/`
  folders can be deleted once nothing points at them. Downloads are R2 reads and Worker requests (two per download:
  the redirect and the file), both far inside the free tiers, and R2 egress is free.
- `wrangler r2 object put` uploads at most 315 MB per object. `desktop_deploy.sh` stops
  before a package over 300 MiB; past that, upload with an S3 client such as rclone.
- Actions minutes: see the table above. macOS is checked by hand rather than on a macOS runner,
  which counts ten times.
