# Battle sounds

The game has two sets of world sounds. **The new set**, made with OpenAI's sound model, is what plays. **The old set** (Kenney's packs and
others, `game/ui/art_manifest.json`) is still there, and there are three ways back to it:

- in the game: Settings, take the tick off "New battle sounds"; it changes at once, also in a match;
- for one run: `scripts/play.sh --spectate --sounds=old` (or `--sounds=new`);
- for everybody: `NEW_SOUNDS_DEFAULT := false` in `game/ui/audio_manager.gd`. Whoever has set the tick themselves keeps their choice.

Music, voices and the sounds of the interface are the same in both.

## Music

“Neon Brass” with vocals plays from the first page through setup. After a match or a drill it starts again,
under the result announcement, and continues when you return to the menu. Play and Spectate use the same
[battle playlist](assets.md#music). Music on the start page and the Music slider in Settings control the same
volume. Switching it back on restores the last level, or 60% for an older save with no remembered level.
If Master is at zero the button offers to unmute all sound first. The command-line flag `--no-music` lasts
one run and leaves the saved volume alone.

Main installs the mixer on itself before adding the first screen. The menu starts at the saved level
before it builds the city. The battle opener still rises from −30 dB over 1.5 seconds, and music still
moves by 30 dB per second under announcements. These ramps and rain use elapsed time, since a busy
frame can be longer than the delta Godot gives the scene. Movie Maker uses its fixed audio timeline.

## Where things are

| Path | What |
|---|---|
| `game/ui/sound_set.json` | the new set: which files play for which sound id, and the whole mix as numbers |
| `game/ui/battle_sound.gd` | plays it: place on the screen, limits, variants |
| `game/ui/audio_manager.gd` | the switch; which game event asks for which sound (`event_sfx`), the same for both sets |
| `game/assets/audio/sfx/neon_brass_generated/` | the files, Ogg Vorbis, one loudness |
| `game/assets/tools/sound/` | `PROMPTS.md` (what the model was asked), `recipe.json` and `make_set.py` (cutting and levelling), `measure.py` |

A sound id that is not in `sound_set.json`, or whose files are missing, keeps its old sound.

## How the mix works

- **One loudness.** Every file is brought to -16 in its loudest 0.2 seconds (K-weighted, peaks under -1.5 dB). So `gain` in the
  table is all there is to turn, and `level` for all of them together: 5.5 dB, which brings a fight close to the old set's loudness
  (measured over the same twelve seconds) without its constant pressing against the limiter.
- **Never the same twice running.** All takes of a sound play once in random order before any returns, each a little different in
  pitch and level.
- **A tick is spread.** The game steps 20 times a second and all shots of a step arrive together. They start at random moments
  within that step, as a volley does, not as one.
- **Limits.** Each sound (`max`) and each kind (`groups`) has a number of voices. At the limit a nearer sound takes the place of the
  one that matters least by then; a farther one is dropped. Twice as many shots at once get louder by about 1 dB, not 3.
- **Place.** Left and right follow the screen. The edge of the screen is 3 dB quieter than its middle; beyond it a sound falls off
  fast and is muffled; `reach` says how far it carries. Zooming out makes everything a little quieter.
- **Each unit has a voice of its own** (`spread`). Units of a troop stand so close on the screen that all their rifles would come from one
  spot. So each keeps a pitch, a place a little left or right of the true one, and some stand farther back in the street, duller and with
  a little echo.
- **Room for what would drown** (`front`). The Hackers' arc gun runs on a bus of its own; the rest of the battle steps back by up to
  4.5 dB while it fires.
- **Voices and warnings come first.** They run on a bus of their own (`Signals`), and the battle steps back under them.
- **Loops.** `loops` in the table are engines, fires and saws that run as long as a unit of that kind is on the picture, only the
  nearest one or two of a kind. They fall silent when the match is paused or over.
- Everything still runs through the SFX volume slider.

What flies has these sounds whoever owns it: an engine, the fire, the fall, the crash. The Caravan's buildings are heard when they get up,
walk and sit down. The
Lamplighters' flare has one. Their other weapons are rifles, charges, cannons and mortars, and sound like everybody's.

Airships and the Breakers have sounds only in the new set (`OWN` in `battle_sound.gd`): bombs, a ship catching fire, its fall and
crash, torch, shears, jaws, scrap thrower, the Magpie's grab, and a side that is out. With the switch off those keep what the old set
gives them, or nothing.

## Rain

While it rains in the picture of a match, soft rain is heard (`AudioManager.rain`, called by the match screen with how hard it rains now). It comes and goes within
two seconds with the weather, a drizzle is quieter than a downpour, and without a match there is none.

- **Off:** Settings, "Sound of rain"; it works at once. With "Rain" off nothing falls, so nothing is heard either. `--rain-sound=off` (or `on`) for one run.
- **Why it is back.** The first beds of rain and neon buzz were taken out on 2026-12-07 (#33): too loud, they covered the sounds one plays by. This one is another
  recording and far quieter: about -36 LUFS with the usual volume of Ambience, some 18 dB under the music and as much under a fight. The volume of Ambience moves it too.
- **How it was chosen.** Small test on 2026-12-24: a model that hears got the same seconds with and without rain, in a fight and in quiet work, two beds at three
  levels. Of 24 comparisons 7 were answered; 6 preferred the rain, in the seventh none was heard. No bed was compared with another, and there was no music. The
  quietest level of the new bed was the only one preferred in both scenes. Then a second test with that bed as it is here, recorded from the running game under the
  dark battle piece: two scenes of work and two of a fight, each heard first and second. The rain was heard and preferred 8 of 8, hid nothing and did not muddle
  the music. The question said that it rains on the screen, which speaks for rain. It is one listener asked many times, and no person had listened when it went in.
- **It does not come round.** The file is 8.8 seconds. Two layers of it play a little apart in pitch, so together they do not repeat for about two minutes.
- The earlier beds (`audio/ambience/oga_ylmir_rain/`, CC0) are still in the repository.

## Making or changing a sound

1. Write what is wanted into `PROMPTS.md`, several takes to a file with silence between them, and generate it with the Sound plugin of
   Codex. The raw WAVs stay out of the repository.
2. Add it to `recipe.json`, run `make_set.py <raw folder>`, and look at `measure.py` for clicks, loudness, and takes that are too alike
   (over about 0.8 is the same recording twice).
3. Put the files into `sound_set.json`, a row into `ASSETS.md`, and import.
4. Compare it in a fight, not only alone: record or film the same seconds with both versions. A purer electric arc and more rifle takes
   won alone and lost there.
5. Check, and then **listen**: numbers find clicks and wrong levels, not a sound that is dull or wrong.

```sh
godot --headless --path game -s res://ui/dev/sound_test.gd      # switch, files, limits, placing
godot --headless --path game -s res://ui/dev/audio_audit.gd     # the old set and the music, unchanged
```

`--sfx-log` prints every world sound that starts. `--no-music` mutes the music for
one run. With `--movie` they make films that compare the two sets ([video.md](video.md)).
