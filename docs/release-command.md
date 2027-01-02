# The release command

`scripts/release.py` makes a player release from a Mac: the Mac, Windows and Linux versions from one commit of `main`. It
starts each of them, updates the version players have to it, and only then publishes. It is not in use yet;
[downloads.md](downloads.md) says how releases are made now, what a package holds and how the game updates itself.

```sh
scripts/release.py ready                   # what is missing now; changes nothing
scripts/release.py run --to=rehearsal      # a whole release to a place no game asks, deleted again at the end
scripts/release.py run --to=players        # a release, if one is due
scripts/release.py back                    # the version before is offered again at once
scripts/release.py status                  # the last runs, and what is waited for or failed
```

`--force` leaves out the hour of quiet and the need for a change. A rehearsal can leave out parts
(`--skip=sign,notary,mac,linux,windows`) or fail on purpose (`--fail-at=offer`); a release for players cannot.

It needs Godot 4.7.2 with its export templates, Xcode's command line tools, `aws`, `doctl` and `gh`, a Windows machine
with Python, and settings of the form of `scripts/release_settings.example.json` in `export/releases/settings.json` (or
`$NB_RELEASE_HOME`). How the Windows machine is reached is a command the settings name (`scripts/release_machines.py` says
what it is asked). Each run leaves its logs and pictures beside them, in `runs/`.

## A run, in order

It stops at the first step that fails, and players notice nothing until step 8.

1. **Is a release due?** A change for players since the last tag, and an hour of quiet on `main`
   (`scripts/release_check.py`).
2. **Is everything there?** Storage, certificate, Apple's check, the other machines, disk space. If not, the run waits, and
   the next one asks again; `release.py attention` says so after six hours and then once a day. No network is a wait too.
3. **Build** the commit in a folder of its own.
4. **Sign** the Mac version and have Apple check it. The staged app must satisfy the expected Developer ID requirement,
   bundle identifier and Team ID, and a full Mac release must pass Gatekeeper and the stapled-ticket check. Windows and
   Linux packages are not signed.
5. **Sign the offer**: use the configured release key to sign the version and all three platform rows, then verify the
   signature and expiry against `updates.public_keys`. A configured key failure stops the run; it never falls back to
   an unsigned offer.
6. **Start all three**: checksum, a match with the same result as in the editor, the menu, a picture of the menu that must
   not be empty. Then the published version updates itself to the new one, and refuses a damaged, a cut off and a foreign
   package (`scripts/desktop_start_test.py`). Linux runs on a machine rented for this and deleted afterwards.
7. **Upload** the packages under their version, read them back and compare.
8. **Publish**: write `latest.json`, only to a higher version and only if nobody else has changed it since step 2. Then
   the published version updates itself from the site, as a player's does. If that fails, the previous one goes back only
   after both current and rollback offers pass signature and expiry checks; with missing pins, the restore stops.
9. **Tag** the commit and publish the notes. If GitHub does not take the tag, the next run tries again.

A commit that fails is tried three times, then not again until `main` has moved or somebody uses `--force`. The issue
`release-failed` names the step; the reason is in the logs.

`release.py` refuses to publish while `release.yml` or `desktop.yml` is on: a tag pushed by a person starts `desktop.yml`,
which would build the same version again and put it over this one.

When settings include `updates.signing_key`, the command captures that password-manager provider's PEM output in memory
and signs the version and all three platform rows before the player checks. `updates.public_keys` holds the matching
release and recovery public PEMs. The key id is `release` or `recovery`; the default offer lifetime is one year. A
configured key that cannot be read or used stops the run before upload. Leaving the command out keeps this client
revision in `transition` mode while the current and rollback offers are prepared.

## The way back

`release.py back` checks the current and rollback offer signatures and expiry against `updates.public_keys` before it
changes the pointer. If either offer is missing, invalid or expired, it leaves `latest.json` unchanged. New downloads
get the previous version as soon as `latest.json` names it. A game that has already updated never goes down in number, so the older commit also goes out once
more under the next higher number. The commit that was taken back is not released again until something for players has
changed on `main`. A number players have once seen is never used for something else.

## A rehearsal

It takes every step of a run but the tag and the notes, and ends with the way back. Its objects stay under a folder
with no name a player asks for. The local rehearsal server maps the canonical `/download/files/<version>/<name>`
request to that folder's object, so a pre-232 updater accepts it when pointed at the rehearsal. The normal player
address is checked afterward and must still name the current release. Then everything is deleted.

`harness/tests/test_release.py` holds the rules, with stand-ins for everything outside.
