# False reports: what you saw may be old, and it may be a lie

**A design, not built.** It is to be an option of Depth (v2), off by default, like [friction](friction.md) and overpressure: config
`"false_reports": true`. Without it every hash, observation, prompt and tool schema stays as it is. It is built after the record of
a match stands, because that record has to say what was true beside what a player was told. The part about the record was agreed with
its builder on 29 December 2026.

## What a player notices

- **Reports.** An enemy tank that drives out of sight does not vanish. It stays on the map as a grey drawing with its age
  beside it, "0:25", and fades. Today only buildings are remembered, and without an age.
- **Decoys.** A worker sets up a tank or a workshop of sheet metal, for little brass and in little time. The enemy sees a tank.
  Only somebody who goes close, or shoots at it, learns better.

So scouting pays twice: you find the enemy, and you find out whether it is one. And you can bluff: a guarded street that nobody
guards, a second factory that makes the enemy build tank hunters.

## Rules

Numbers are a first guess.

| | |
|---|---|
| Report | Made when an enemy unit goes out of sight: id, type, place, tick. It ends after 60 seconds, or when one's own side sees its place, whether the thing is there or not. Buildings are remembered without an end, as today, and now with their age. |
| Decoys | `decoy_tank` (25 brass, 4 s) and `decoy_factory` (45 brass, 8 s), built with the ordinary `build`. At most 6 at a time. They stand still, give no population, no sight and no light, hold no mast, and do not count when the game asks whether a side is beaten. |
| Found out | By an enemy **unit** within 3 tiles that sees it, or by the first hit, which also knocks it down. In the Lamplighters' light nothing hides, so there too. The Suits' sweep shows a place from above and does not find it out. |
| Afterwards | The side that found it out sees it as sheet metal from then on, and its allies do too. |
| Leaves | No wreck for the Breakers, no kill and no value destroyed for whoever shot it. |

A decoy tank does not drive. That is its tell for a careful player: a tank that has stood on the same spot for two minutes.

## What a decoy must not give away

The whole feature hangs on this, and a slip is easy, because the game names a thing in many places. Until it is found out, all of
these say what the decoy pretends to be:

- `observe()`: `visible_enemies` (type, hp and max_hp, kind), `known_enemy_buildings`, `reports`, the lines in `events`
  ("destroyed enemy ..."), `available.expansions[].taken`, `summary.threats`;
- the answer to a command: error code, `detail`, the `skipped` list. An order to attack a decoy is a valid order;
- `view()` for the screen, the selection panel, the minimap, the bar over a site being built, sounds;
- events: `build_start`, `build_done`, `death` name a `unit_type`; the league's `circuit_events.gd` passes them on;
- with overpressure, the gauge: a decoy shows a cold one, as an idle machine does.

What cannot be hidden is what a thing does not do: a decoy factory trains nothing, a decoy tank does not shoot back. That is fair.

**The test that guards it:** the same match played once with a real tank and once with a decoy in its place, neither of them given
an order. Until the moment it is found out, the watching seat must get the same observation, the same text and the same answers, word for word.
One test for each kind of decoy, for a person's view and for a model's.

## What AI players are told

- `observe().reports`: `[{id, type, x, y, last_seen_tick, owner}]`, only in such a match. `visible_enemies` stays what is seen now.
- The state text gets one line, "Reports, not in sight now: tank 41 at (30,22) 25 s ago; ...".
- The rules text gets three sentences: reports grow old; a tank or a factory may be sheet metal; how it is found out.
- `build` takes the two decoys, by an entry in `AiTools.EXTRAS`.
- Own decoys are listed under their true names.
- The scripted bots, first version: they believe every report for 20 seconds and count it for half after that; they set up a decoy tank beside a guarded mast; a group that marches on something not looked at closely sends one rifleman ahead.

## The truth, and the record of a match

Agreed with the builder of the training data:

- **The trace holds only what a seat was told.** The observation of a decision is stored as it was given, deceived or not. Nothing
  in it says that it was deceived. A field with the truth in the same file would sooner or later stand in a prompt.
- **What was true stands in a file of its own,** `<trace>.world.ndjson`, worked out after the match by playing the replay
  again. For each decision it says of each id the seat was told of: as told, moved, gone or decoy. No training export opens it.
- For that the simulation keeps to four things. A decoy is an entity of its own with an id, a field for what it is and a field for what it
  pretends to be. A report keeps the id of the thing it came from, also after that thing has died; ids are never used twice.
  Reports and decoys live inside `step()` and count in `state_hash`, so that a replay gives the same ones. `observe_full`, which
  no training record uses, shows the truth.
- **`found_out`** is an event of its own, with the id and the seat that found it, because that moment cannot be told from a
  death or a loss of sight.
- The record judges nothing. It says what was told and what was true; whoever asks "was this the deciding moment" has to ask what
  the seat believed then.

## Online

Online both machines run the whole simulation ([online.md](online.md)). So the truth is on both, as everything under the fog is today.

- The game as shipped shows a decoy as the real thing, in the same places as above. Nothing about a decoy is said on the wire that
  is not said of a real building; but the order `build decoy_tank` is sent as such, and the other machine has to know it to play on.
- **A changed copy of the game could therefore tell decoys apart,** as it can see through the fog. Nothing on the server can prevent
  that. Hiding it for real needs a server that runs the simulation, which was decided against for its cost.
- So: first without online matches. Then, if wanted, only for matches by code between people who trust each other, with that
  sentence beside the tick box, and never in quick matches.

A replay file holds the truth too. That is as it should be: after the match everybody may see how they were fooled.

## In which order it would be built

1. Reports alone: units remembered with their age, on the screen and in the observation. Of use by itself, and nothing can leak.
2. Decoys in the simulation, with the test above before anything is drawn.
3. The screen: sheet metal once found out, the grey drawings, the sound of a tin tank falling over.
4. Bots, then the texts for models.
5. The comparison in the record of a match.

## Decided here, and open

Decided: two decoys and no more; they do not drive; no friendly fire test on them, a side knows its own. A report is not shared with an
enemy in any way. Friction does not touch reports.

Open until it has been played: whether 60 seconds is right; whether decoys make masts too cheap to threaten; whether
people find it fair that a tick of carelessness costs a march. How it moves the balance of the five sides is not known.
