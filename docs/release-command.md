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
(`--skip=sign,notary,mac,linux,windows`) or fail on purpose (`--fail-at=check`); a release for players cannot.

It needs Godot 4.7.2 with its export templates, Xcode's command line tools, `aws`, `doctl` and `gh`, a Windows machine
with Python, and settings of the form of `scripts/release_settings.example.json` in `export/releases/settings.json` (or
`$NB_RELEASE_HOME`). How the Windows machine is reached is a command the settings name (`scripts/release_machines.py` says
what it is asked). Each run leaves its logs and pictures beside them, in `runs/`.

## A run, in order

It stops at the first step that fails, and players notice nothing until step 7.

1. **Is a release due?** A change for players since the last tag, and an hour of quiet on `main`
   (`scripts/release_check.py`).
2. **Is everything there?** Storage, certificate, Apple's check, the other machines, disk space. If not, the run waits, and
   the next one asks again; `release.py attention` says so after six hours and then once a day. No network is a wait too.
3. **Build** the commit in a folder of its own.
4. **Sign** the Mac version and have Apple check it. Windows and Linux packages are not signed.
5. **Start all three**: checksum, a match with the same result as in the editor, the menu, a picture of the menu that must
   not be empty. Then the published version updates itself to the new one, and refuses a damaged, a cut off and a foreign
   package (`scripts/desktop_start_test.py`). Linux runs on a machine rented for this and deleted afterwards.
6. **Upload** the packages under their version, read them back and compare.
7. **Publish**: write `latest.json`, only to a higher version, only if nobody else has changed it since step 2, and only
   if GitHub has not made the same number meanwhile. Then the version players had is started and told nothing: it asks
   the site it was built with and updates itself, as on a player's computer. The site's download buttons follow last. If
   any of it fails, the previous version goes back.
8. **Tag** the commit and publish the notes. The notes stay local until the checks pass. The command reads back the
   commit and published release. It leaves existing releases and drafts alone. If registration fails, the next run tries again.

A commit that fails is tried three times, then not again until `main` has moved or somebody uses `--force`. The issue
`release-failed` names the step; the reason is in the logs.

## Where it goes

| Address at `https://neonbrass.statechange.ai` | Leads to, in the storage |
|---|---|
| `/download/latest.json`, passed on and not redirected | `desktop/latest.json` |
| `/download/files/<version>/<name>` | `desktop/<version>/<name>` |
| `/download/mac`, `/download/windows`, `/download/linux` | `newest/…`, a copy of the newest package under a name that stays |

Package downloads go directly to storage, which keeps the newest ten versions. Every updatable game built
before the address change still asks `https://neonbrass.rakheja.xyz`. Keep its manifest and matching packages
available directly at that host. This command writes only to the new store.

**`release.yml` and `desktop.yml` can be on meanwhile.** Their check goes by the tags too: what is tagged here is released
for them as well. They publish to the older site alone. A tag made from here still starts `desktop.yml`, which builds that
version once more for the older site. While one of them runs, a release here waits.

## The way back

`release.py back` works at once, also while a run is going. New downloads get the previous version as soon as
`latest.json` names it. A game that has already updated never goes down in number, so the older commit also goes out once
more under the next higher number. The commit that was taken back is not released again until something for players has
changed on `main`. A number players have once seen is never used for something else.

## A rehearsal

It takes every step of a run but the tag and the notes, and ends with the way back. Its files lie in a folder of their
own, under no name a game asks for, and it proves that a game pointed at it on purpose refuses it. The version players have
is also started with its built-in address, as in step 7. It has to report a successful check and no newer version.
The two starts have separate logs, `rehearsal-address.log` and `player.log`. A version line alone cannot pass the check.
The rehearsal files in storage are then deleted.

`harness/tests/test_release.py` holds the rules, with stand-ins for everything outside.
