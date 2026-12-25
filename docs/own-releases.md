# Player releases from our own machines

Ray, December 24, 2026: "Yes player releases should not be on github. We can build them better in other
environments."

One command on Ray's Mac takes a commit of `main`, makes the Mac, Windows and Linux versions, starts each one, updates
the version players have to it, and only then publishes. It runs every hour by itself and says when it fails.

**Status: built, not in use.** Releases go on at GitHub as [downloads.md](downloads.md) describes until the
[changeover](#changeover). After it `downloads.md` takes over what stays true.

## Using it

```sh
scripts/release.py ready                   # what is missing right now; changes nothing
scripts/release.py run --to=rehearsal      # a whole release to a place nobody reads, deleted again at the end
scripts/release.py run --to=players        # a release, if one is due
scripts/release.py back                    # the version before is offered again at once
scripts/release.py status                  # the last runs, and what is waited for or failed
scripts/release_schedule.py on|off|show    # the hourly run, and who is woken when it needs somebody
```

`--force` leaves out the hour of quiet and the need for a change. A rehearsal can leave out parts
(`--skip=sign,notary,mac,linux,windows`) or fail on purpose (`--fail-at=check`); a release for players cannot.

What is private to us lies in `export/releases/settings.json`, which git ignores:
`scripts/release_settings.example.json` shows its form. Every run leaves a folder with its logs and pictures in
`export/releases/runs/`, the newest three stay. A machine that runs it needs Godot 4.7.2 with its export templates, Xcode's
command line tools, `aws`, `doctl` and `gh`.

| File | What |
|---|---|
| `scripts/release.py` | the run: is one due, what is missing, the steps, the way back, who is told |
| `scripts/release_store.py` | the storage, through `aws`; the pointer is replaced only if nobody else has changed it |
| `scripts/release_machines.py` | the rented Linux machine and the Windows PC |
| `scripts/desktop_start_test.py` | what each of the three systems runs; uses `desktop_check.py` and `desktop_update_test.py` |
| `scripts/release_schedule.py` | puts the hourly run in and takes it out; `--dry-run` shows what it would do |
| `scripts/release_watch.md` | what an agent reads that is woken because a run needs somebody |
| `harness/tests/test_release.py` | the rules, with stand-ins for everything outside |

## Can we publish from here?

**Not yet; one small key changes that.** The downloads lie in the storage bucket `neon-brass-builds` in the
Cloudflare account behind `rakheja.xyz`, which by every sign is Akshay's (the domain is Akshay's, and the two secrets
were set up with Akshay's pull request #63; we cannot see into the account). The only key to it is a secret of this
repository, which GitHub uses and nobody can read back.

**What a player's game asks.** Every version from 0.1.2 on has one address built in,
`https://neonbrass.rakheja.xyz/download/latest.json`, and takes a package only from that same address. It follows no
redirect. So that address has to answer for as long as such a game exists, whatever else we do. (0.1.0 and 0.1.1 cannot
update themselves; their players have to download once.)

Three ways leave no installed game behind:

| | Way | What Akshay does | What changes for players |
|---|---|---|---|
| **1, asked for** | A key of our own for this one bucket. We write the same files to the same place as GitHub does now. | Makes the key, about five minutes, once. Can take it back at any time. | Nothing |
| 2, in reserve | The files lie in our own storage, and `/download/` at the old address passes them on. It is a change to `web/functions/download/` in this repository, which `web.yml` puts online after a merge. | Agrees; it is their address and their account that pass the files on. | Nothing |
| 3, later if wanted | A future version asks an address of ours. | Keeps the old address answering for older games, so this needs 1 or 2 first. | Nothing they see |

Way 2 was tried on December 24, on one Mac, with nothing published: a stand-in for `/download/` in Cloudflare's own
runtime (`wrangler pages dev`) fetched every file from another host. The released 0.1.7 for the Mac,
unpacked as a player has it, found 0.1.8 through it, installed it and still had a valid signature. Parts of a file, for
a download that resumes, work too. Not tried: 0.1.7 on Windows and Linux, and the change on the real site.

Way 2 is ready on the branch `rhdeck/downloads-passed-on`, not merged. `release.py` publishes either way: only the
storage in its settings differs.

Two things follow for way 1:

- **The key is strong.** Whoever can write `latest.json` decides what every installed game installs. So it is limited to
  this bucket ("Object Read & Write"), lies in the Mac's keychain and in no file or log, and Akshay can revoke it. It is put there once with
  `security add-generic-password -s <name> -a <access key ID> -w`, which asks for the secret.
- **A key like this does not work with `wrangler`,** which `desktop_deploy.sh` uses: Cloudflare accepts it only through
  the storage's S3 interface. The `aws` command (Apache 2.0) is already on the Mac and speaks it. It also has no limit of
  315 MB per file, which the packages are growing towards (about 187 MB for the Mac with the new look, #143).

## What happens today, and what replaces it

Read from the two workflows and from the runs of December 24 (0.1.7 and 0.1.8). "None set" means that the secret is
named in the workflow and does not exist.

| Step today | What it really does | Secret, and whose | From here |
|---|---|---|---|
| `decide` | Asks GitHub for the tags, the files changed since the last one and the time of the last commit; `release_check.py` answers. Meant to run every hour; GitHub really started it every 3 to 8 hours this week. | The run's own GitHub token | The same `release_check.py`, really every hour |
| `build` | Exports all three on one Linux machine, plays a reference match, starts the Linux package without a window | none | `desktop_bundle.sh` on the Mac: tried, all three in 36 seconds (below) |
| `sign-mac` | **Has never run.** Its secrets are not set, so no Mac version so far carries a publisher | `MACOS_CERTIFICATE`, `MACOS_CERTIFICATE_PASSWORD`, `APPLE_TEAM_ID`, `APPLE_API_KEY`, `APPLE_API_KEY_ID`, `APPLE_API_ISSUER_ID`, `APPLE_ID`, `APPLE_APP_SPECIFIC_PASSWORD`: none set | `desktop_sign_mac.sh` with the Developer ID certificate and the Apple login that Ray's other apps use, from this Mac's keychain. Signing is tried; Apple's check is not yet, since its login cannot be read while the Mac is locked |
| `sign-windows` | **Has never run** either, for the same reason. The Azure tenant in the file is a place to fill in, not an account | `AZURE_TENANT_ID`, `AZURE_CLIENT_ID`, `AZURE_CLIENT_SECRET`, `AZURE_SIGNING_ENDPOINT`, `AZURE_SIGNING_ACCOUNT`, `AZURE_SIGNING_PROFILE`: none set | Stays unsigned, as it is. Signing can come later without changing anything else |
| `publish` | Uploads the packages, then `desktop/latest.json`. **From here on players get the new version** | `CLOUDFLARE_API_TOKEN`, `CLOUDFLARE_ACCOUNT_ID`: Akshay's | The same places in the same order, as the last step and not the third, with our own key |
| `check` | Downloads the Linux and Windows packages from the site, starts them without a window, and lets the new package update itself to itself under a pretended number. The Mac package is started nowhere. | none | Before publishing, on all three: start, menu, match, a picture of the menu, and a real update from the version players have. After publishing: download once more and compare |
| `release` | Makes the tag and a GitHub Release with the three packages | The run's own GitHub token | The tag stays, since the version numbers count on it, with the notes. The packages no longer go to GitHub; a second copy goes to our own storage, the newest ten |
| `rollback` | If something after the upload fails, puts the previous `latest.json` back | Akshay's, as above | The same, and also by hand at any time |
| `report` | Opens an issue `release-failed`, closes it after the next good run | The run's own GitHub token | The same issue |

**The export from this Mac** was tried with the commit of 0.1.8 and compared with the released Linux package: the same
engine to the byte and the same 2,878 files. 101 of them differ in their bytes (models and a few textures saved anew,
and the version stamp). A rehearsal then showed one more difference, which the comparison had missed: the Mac's `tar` packs
the Mac's file attributes too, and the game refuses an update with those. The start test on Linux caught it, and
`desktop_bundle.sh` now packs without them.

Three things get better on the way: no player gets a version that was not started first (today Windows is started
about three minutes after it is out, and the Mac not at all), the update is proved from the version players really have,
and a downloaded Mac version opens without the warning about an unknown developer.

## A run, in order

It stops at the first step that fails, and players notice nothing until step 7.

1. **Is a release due?** A change for players since the last tag, and an hour of quiet on `main`. If not, it ends here.
2. **Is everything there?** The key, the certificate, Apple's login, the Windows PC, disk space. Before building, so a
   missing thing costs seconds. No network counts as a wait too, not as a failure.
3. **Build** the commit in a folder of its own, never in somebody's checkout.
4. **Sign** the Mac version and have Apple check it.
5. **Start all three** and update the published version to the new one on each.
   - Mac: here, without a window in front of anybody and without sound.
   - Linux: on a rented DigitalOcean machine for a few cents, with a graphics driver in software (tried with 0.1.8). That machine carries a
     mark, is deleted at the end of the run also when it fails, and every hourly run deletes any that was left behind. It
     gets the packages and three scripts, and no login of ours.
   - Windows: on our Windows PC.
6. **Upload** the packages under their version, read them back and compare.
7. **Publish**: write `latest.json`, only if nobody else has changed it since step 1 and only to a higher version. Then
   download as a player would. If that fails, the previous one goes back.
8. **Tag** the commit and write the notes.

**When the Windows PC is off, or the Mac's keychain is locked, the release waits** and tries again every hour. After six
hours it says so, then once a day. Players keep the version they have. The reason: without
that check, players would be the first to start it on Windows, and Windows cannot simply stay behind, because one
`latest.json` names one version for all three systems.

**The way back** has two halves. New downloads get the previous version again as soon as `latest.json` is put back.
A game that has already updated never goes down in number, so for those the older commit goes out once more under the
next higher number. `release.py back` does both. The commit that was taken back is then not released again until
something for players has changed on `main`. A number players have once seen is never used for something else.

**A commit that fails** is tried three times, an hour apart, then not again until `main` has moved or somebody uses
`--force`.

## Schedule and messages

A launchd job on the Mac starts the command every hour, also after sleep. It needs no model and no open app. It runs from
a checkout of `main` kept for this alone, which it brings up to date first. Each run leaves one line: released, nothing to
do, waiting for what, or failed where.

- A failure opens or updates the issue `release-failed`, as today.
- An Orca automation runs `release.py attention` as its check and wakes somebody only if a run failed, if one has waited
  six hours, or if no run was heard of for three hours. A job that has died would otherwise look like a quiet week.

## Releases while the Mac is locked

Signing works while the screen is locked, Apple's check does not: `notarytool` keeps its login by default in a keychain
that closes with the screen. The login keychain stays open. So a login stored there should let releases go out at night
(not tried yet; `release.py ready` with the screen locked is the test).

1. In App Store Connect open *Users and Access › Integrations › App Store Connect API › Team Keys* and press *Generate API
   Key* or *+*. This needs an Admin account. An individual key does not work for this.
2. Name it, for example "Notarizing on the Mac", choose *Developer* under *Access*, and generate it. (Apple does not say
   which role is needed; developers report that this one is enough.)
3. Download the key. That is possible only once. Note the *Key ID* beside it and the *Issuer ID* above the list.
4. Store it in the login keychain, in a terminal on this Mac, and then delete the downloaded file:

   ```sh
   xcrun notarytool store-credentials <name> --key ~/Downloads/AuthKey_<Key ID>.p8 --key-id <Key ID> --issuer <Issuer ID> \
     --keychain ~/Library/Keychains/login.keychain-db
   ```
5. Put the name as `notary_profile` and `"notary_keychain": "~/Library/Keychains/login.keychain-db"` into the settings.

An Apple ID with an app-specific password can be stored the same way (`--apple-id`, `--team-id`, it asks for the password).
That is quicker, but it ends when the Apple ID's password is changed. Any other release script on this Mac gets the same
by adding `--keychain` with that path to its `notarytool` commands.

## Changeover

1. Build it, with `release.yml` and `desktop.yml` untouched. Done.
2. **Rehearse twice**, whole, to a folder of our own storage that nothing links to. No file there has a name a game asks
   for, and each rehearsal proves that a game pointed at it on purpose refuses it. It ends with the way back, and then
   everything is deleted. No tag, no notes, nothing at the real address. (On December 24 it passed in 28 minutes, still
   without Apple's check and Windows.)
3. On the word for it, in one step:

   ```sh
   scripts/release_schedule.py checkout --checkout=<folder>    # a checkout of main for releases alone
   gh run list --workflow release.yml --limit 3                # none may be running
   gh workflow disable release.yml && gh workflow disable desktop.yml
   <folder>/scripts/release.py ready && <folder>/scripts/release.py run --to=players
   <folder>/scripts/release_schedule.py on --checkout=<folder> # after the release was seen to be good
   ```
4. If that release fails, `latest.json` goes back by itself. `gh workflow enable` for both puts everything as it was;
   `release_schedule.py off` takes the hourly run out. None of it needs a merge.
5. After it has held, a pull request removes the two files and brings `downloads.md` up to date.

**Why both have to be off before the first tag from here:** a tag made by GitHub's own run starts nothing, but a tag
pushed by a person starts `desktop.yml` (it did for 0.1.0 and 0.1.1). It would build the same version again, unsigned,
and put it over ours, since an equal number is allowed. `release.py` refuses to publish while either is on.

`web.yml` and `online.yml` stay as they are.

## Decided on December 24, 2026

- **The key** is asked for (way 1); way 2 stays ready in case it is not given.
- **Windows stays unsigned** for now. It would cost about 10 dollars a month and a check of identity, and change nothing
  against today. The place for it is marked in `release.py`.
- **GitHub keeps the tag and the notes**, with a link to the download page, and no packages.
- **A second copy** of the newest ten releases lies in our own storage. With the packages of the new look (0.48 GB a
  release) that is about 10 cents a month.
