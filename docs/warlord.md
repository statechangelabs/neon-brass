# The Warlord, and matches that begin at war

Matches between bots used to be a crowd of riflemen that waited until it was fourteen strong. The Warlord is a bot that puts
everything to work: tanks, siege guns, airships, towers and wrecks, early, in a mix, and at several
places at once. The bots that were there before are unchanged, and so are their recorded matches.

Try it: "Scripted · warlord" and "At war" in the match menu, or

```sh
scripts/play.sh --spectate --p0=scripted:warlord --p1=scripted:warlord --airships --war
scripts/play.sh --menu-page=bots       # the menu, with both already picked
scripts/play.sh --menu-page=bots-2v2   # four of them, two against two
```

## How it plays

`game/ai/scripted_bot_war.gd` builds on the Depth bot (`scripted_bot_v2.gd`): economy, building and senses are shared.
Under Rush (v1) it plays as the hard bot does.

- **Groups, not a crowd.** Whoever stands at the staging point leaves as soon as the group is worth about two tanks (340 brass). Up to three
  groups are out at a time, each with a goal at least 14 tiles from the others': walls, what feeds the enemy, or a mast. Those
  who come later follow the weakest group.
- **Heavy first.** The factory comes before anything but the first barracks, the laboratory beside it, then a second and a
  third factory. Half of the army's worth is tanks and siege guns.
- **Everybody has a job.** Siege guns take towers from afar. When nobody is left to stop them, tanks and tank hunters break the
  house while riflemen look around. A group falls back only when the enemy around it is worth 2.6 times as much, and
  leaves again with the next.
- **Airships** as soon as the laboratory stands, up to three: over the roofs where a group fights, or where nobody guards. One
  that burns falls on what it can still reach.
- **At home** an attack is met by whoever is near; the groups that are out stay out unless the headquarters is falling. A few
  riflemen always stay with the shops, because airships burn down a base that has none.
- **The Caravan's** towers and shops get up and walk behind the group that is furthest forward.

## At war

"At war" (`game/runner/war_start.gd`, `--war`) is a set of the per-match overrides every config may carry in `"rules"`: 4000
brass, 14 workers, room for 100, two workers at a node, and masts that pay four times. Without it the same bots meet about a
minute later and in smaller numbers. Breakers may have as many Crawlers as such an army needs (`Breakers.most`; still
four in a usual match). Whoever plays such a match is told these numbers: a model in its rules text, a person on the help card
and in the texts of the buildings (`observe().rules`, [spec-v2.md](spec-v2.md) §1).

## What there is to see, measured

One match each, on 24 December, between bots of the level named. A bang is a death, a crash, an airship catching fire or a
shell that hits. Two places: ten-second windows with fighting at least 14 tiles apart.

| Match | Deaths a minute, from the third on | Seconds with a bang | Two places | Airships down | Damage done by riflemen |
|---|---|---|---|---|---|
| before: Suits against Caravan | 1 to 22 | 32 % | 9 % | 0 | 23 % |
| before: Breakers against Hackers | 1 to 33 | 24 % | 14 % | 1 | 36 % |
| Warlords: Hackers against Suits, to the end after 9:54 | 18 to 41 | 76 % | 75 % | 24 | 10 % |
| Warlords: two against two, four sides, to the end after 6:48 | 59 to 74 | 95 % | 68 % | 18 | 10 % |
| Warlords: Breakers against Suits (an earlier state of the bot) | 15 to 49 | 64 % | 56 % | 6 | 4 % |
| Warlords: Lamplighters against Caravan (the same) | 29 to 47 | 74 % | 42 % | 6 | 7 % |

These are single matches: they show how different it is to watch, not which side is stronger. The first death comes at about
1:30; before that both sides build. The following camera has 80 % of the bangs in the picture, as many as the one before it over
the same minute, and does not leave an airship in the last seconds of its fall.

## Do the rules make riflemen the best answer? No

The same brass on both sides, unit against unit on open ground, two fights each. The number is what the Suits' unit in the row
keeps of its strength minus what the Hackers' unit in the column keeps, in percent: +100 is a victory without a scratch.

| Suits \ Hackers | riflemen | tank hunters | raiders | tank | siege gun |
|---|---|---|---|---|---|
| riflemen | +28 | +85 | +62 | **−75** | −8 |
| tank hunters | −80 | +27 | −71 | +21 | −82 |
| raiders | −61 | +73 | −26 | −86 | −76 |
| **tank** | **+86** | +21 | +91 | +17 | +78 |
| siege gun | +52 | +85 | +83 | −61 | −9 |

For its brass the tank beats riflemen by far, on both sides, and only tank hunters hold it off. So the crowd came from the
bots: factory at 3:00, laboratory at 4:00, first attack at 4:00 with fourteen units, first airship at 6:00.

What the rules do is make the heavy units late. A tank needs a barracks (25 seconds), then a factory (34), then itself (20 to
32), and a match begins with 500 brass and four workers. "At war" changes that for one match without touching a rule.
