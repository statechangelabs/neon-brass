# The new look

Ray Deck asked for it on December 23, 2026: slick, beautiful, like a big studio's game, and no longer cartoony. This page says where the look stands, what was chosen and why, and how the art is made. [art-direction.md](art-direction.md) and [rendering.md](rendering.md) describe the look before it.

## How things were drawn before, and still are in the first look

**Almost nothing on the field is a sprite.** The game is a real 3D scene, seen by a camera that looks down at 62 degrees and never turns.

| Thing | Drawn as | From |
|---|---|---|
| Workers, soldiers, tanks, headquarters, barracks, factories, ore | 3D models of 350 to 1,500 triangles | our own Blender scripts |
| Depth's later units and buildings (mortar, drone, skimmer, lab, turret and so on) | 3D pieces put together in code | Kenney's Space Kit and simple shapes |
| City houses and the skyline | 3D models | Kenney's City Kits |
| Street | one shader that paints asphalt, setts and puddles | ambientCG, two generated textures |
| Shop signs, smoke, sparks, explosions | flat pictures | generated signs, Kenney's particles |
| Interface icons and cursors | flat pictures | Kenney |

Kenney's 2D soldiers and tanks are still in the repository, but only as a fallback nobody sees.

**What holds the look back, worst first:**

1. **The surfaces are single flat colors.** No model has a texture. A brass boiler is one yellow, a brick wall one red. That is what reads as cartoony.
2. **Nothing reflects.** Metals are toned down, because a color curve from an older renderer still lies over everything. Brass looks like tan plastic, and a wet street like dry stone.
3. **The shapes are too simple**, a few hundred triangles with black ink around them.
4. **Buildings stand still.** Steam and one spinning part are all that moves. A building site is the finished house squeezed flat.
5. **Small things are small.** A soldier is about 50 pixels tall in a window of 1600 by 900. New art has to work by outline, value and lamps first, and by detail second.

## Three directions

Each frame repaints the same moment of today's game ([today](concept/look2/today_fight.jpg)). The prompts are in [concept/look2/prompts](concept/look2/prompts).

| Direction | GPT image model | Gemini image model |
|---|---|---|
| **A. Midnight Foundry.** Real materials, rain just over, light from lamps and furnaces | ![](concept/look2/a_foundry_gpt.jpg) | ![](concept/look2/a_foundry_gemini.jpg) |
| **B. Enamel and Clockwork.** Precious machines, lacquer, thin bright brass lines, blue moonlight | ![](concept/look2/b_enamel_gpt.jpg) | ![](concept/look2/b_enamel_gemini.jpg) |
| **C. Painted Storm.** Oil paint, thunder, warm center and cool edges | ![](concept/look2/c_oilstorm_gpt.jpg) | ![](concept/look2/c_oilstorm_gemini.jpg) |

**The builder's pick, before Ray has seen it: A, with the bright brass edges and the blue shadows of B.** A is the most believable and the furthest from a cartoon. Its weakness is that it is dark, and roofs sink into the street. B solves exactly that: thin lines of light on every edge, and shadows one can see into. C is moody, but brushwork swims when units walk, and it hides small soldiers.

GPT's frames change the materials of everything. Gemini kept today's boxes and only lit them better, so the source pictures come from GPT.

## One war, five sides

Ray saw the first scene and a burning airship on December 23: the direction is right, but the airship looked like a dirigible and not like a threat, and the two older sides looked cartoony beside the pictures of the three new ones. So everything was drawn again from one brief, [`art/style.md`](../art/style.md): built to kill, has already fought, true proportions, dense detail held together by a few large shapes.

GPT's and Google's image models each drew the Hackers and the Suits ([concept/look3](concept/look3), prompts beside them). The designs follow GPT's pictures, which are more dangerous and inventive; the light and the city follow Gemini's, which are damp, sooty and restrained.

**The test for everything new** is the picture of all five sides next to each other at the size of the game (`game/ui/dev/five.gd`): the same density of detail, wear and light on each, and each known by its outline.

## Hours and weather

The home of this look is the night, in rain, under clouds, with neon and lamps on wet ground. A match begins there and spends about three quarters of its time there. Dusk (about a tenth) and a grey storm (a tenth) are the variety. The sun is rare: it breaks through for some seconds after the storm, once in eight minutes, and it rises over whoever has won. Rain falls in about two thirds of the time.

`game/render/foundry/hours.gd` works the light out from the tick and the match's seed, so a replay looks the same and the simulation knows nothing of it. The numbers of each light and their order are in `game/data/light.json`, which the website reads too. The setting `render` / `hours`, or `--hours=night` on the command line, holds one light still.

`weather.gd` draws what falls and drifts. A drop of rain is nearly black until it passes a lamp, a sign or a fire, and then takes its color. Drops burst on the stones and draw rings in the puddles. Mist lies along the ground and over water, banks of cloud pass below the camera, and in heavy rain lightning lights the street from the west every quarter of a minute; every second flash goes into a roof. The setting for rain switches all falling water off.

**When you change the light,** put a picture of the first look beside yours (`fight_show.gd` with `--look=first` shows the same fight). Every version of this look drifted toward brown and daylight until it was held against the dark blue street it came from.

## Canals and basins

Maps made from a seed have water ("="), where nobody can walk, and it has to look like it at a glance, by night, in rain and from
far away. The street's own shader draws it (`street.gdshader`), so it costs no mesh and a map without water pays nothing: a kerb of
granite at the rim, the quay wall on the far side, and 0.46 tiles below the street black water with small waves, in which lamps
stand as they do in the wet stones. The line of sight is followed down from the street until it meets the wall or the water. The
map is read softly, one texel per tile, so stairs of tiles become a bank with round corners.

What throws light on the street asks `Foundry.wet` where the water is and lies on it as ripples and not as stones; the crowd is
never pushed into it; tram rails end before it. A screen full of water costs an M3 Max as much as plain street up to 3840 by 2160,
and at 7680 by 4320 a few milliseconds more. `game/ui/dev/water_show.gd` photographs the water of any map in any light.

## The light of the Lamplighters and the walk of the Caravan

For the rules a place is lit or it is not, however many lamps reach it, and a team shares its light. So `LitGround` draws the lit
ground of a team as one sheet: strong at each lamp, thin far out, and with one edge round all lights together, which is the line
that counts. A shell of the Flare Mortar is white fire in it that spits and burns out. A lamp whose chain is cut is dark, on its
model and on the stones. At 3,000 places in a staged fight the picture and the sim's own answer were the same everywhere.

The Caravan's houses walk on legs cut out of the drawing of its flagship (`_build_drawn_legs`), and take their light along: the
light map is laid anew every second tile of the way.

## Fire and ruin

`game/render/foundry/havoc.gd` draws the violence. It only follows what the simulation's events report and what the health of things says; nothing here is read by the simulation, a replay or a model.

| What happens | What is seen |
|---|---|
| A rifle fires | a flash per shot, tracers in the owner's color; more than a third miss and spark on the stones behind |
| A big gun fires | a flame out of the barrel and to both sides, smoke, dust under it, a bright shell, a blast that throws up stones; now and then a shell glances off |
| Armor is hit | sparks, and sometimes a piece of it; below half its health a vehicle smokes, below a quarter it burns |
| A soldier falls | he is thrown over and lies there for about 15 seconds |
| A vehicle or a gun tower dies | its turret flies off and burns where it lands, the ammunition goes up after it, the black hull burns and stays for 40 seconds or more; whoever drives over it presses it down |
| A building loses health | it breaks in three stages from the side that was hit: the roof opens along a glowing line, bricks fall into the street, a fire burns in the gap; repair closes it again |
| A building falls | blasts run through it, the walls go down, and a heap of beams and bricks burns on for a minute or more; a headquarters takes nearly three seconds and shakes the picture |
| Shells burst at a wall of the city | the house breaks too, sign and all, up to about half its height. It is only a picture: the house blocks the way as before |

Stones, sparks, tracers, flashes and fires are one `MultiMesh` each: a throw writes one instance, and the flight, the bounce and the flicker are worked out in the shader. That is what makes hundreds of them affordable. `art/roofs.py` measures how high each building stands at every place, so that the heap inside stays under what still stands; run it after adding a building.

Dev pictures: `fight_show.gd` (a battle under a gunship), `ruin_show.gd` (houses that break and fall), `fight_cost.gd` (what a battle of a hundred costs to draw).

## The mast

A Neon Mast is a glass tube between four iron ribs (`art/mast.py`, `game/render/foundry/tube.gdshader`). It is the one thing on
the map that belongs to nobody and decides the match, so it says by itself how things stand: a spark at the foot when nobody
holds it, the whole tube in the owner's color when somebody does, and while it is being taken the taker's light rises from the
foot as far as they have come. The ring on the street says the same for those who look at the ground.

## Pages

The start page, the match setup and the last page of a match are painted in the new look (`game/ui/foundry/`). Two rules hold
for all of them: **a picture never carries words** (the drawings are ordered without any, and every word is set as text, so it
can be changed and translated), and **a page never stands still**.

| What | Where |
|---|---|
| Start page: the city by night, in which a burning warship sinks behind the roofs every 80 seconds | `title_art.gd` with `page.gdshader` (clouds, lamps, wet street, lightning), `ship.gdshader`, `downpour.gdshader` |
| Words in cast brass with neon tubes: the title, VICTORY, DEFEAT, the names of the sides | `brass_title.gd` with `brass.gdshader`, `tubes.gdshader`; the font is Staatliches |
| Entries of the start page | `brass_entry.gd` |
| The leader of the side one picks, in the match setup | `faction_banner.gd` |
| The last page: comes in `END_WAIT` seconds after the last headquarters falls, so that one sees it fall | `Hud.show_end` |

The town is drawn a second time in front of the ship, cut out by a mask of the sky (`*_sky.webp`), so the ship goes behind the
roofs. `art/page.py` cuts pictures and masks from `art/sources`. The desktop first look puts its original controls over the still city painting.
The browser omits the paintings and keeps the drifting city.

The painted start page asks less of a graphics card than the original 3D city behind the menu
(`game/ui/dev/page_cost.gd`: at 7680 by 4320 pixels 8 to 11 ms against 20 to 25 on an M3 Max).

### The start screen gallery

The first thing drawn is the usual city. The menu takes input immediately. After 2.6 seconds the gallery
dissolves into an airship going down. A Breakers base rises, the Lamplighters fight the Caravan, a language
model gives orders, the Caravan walks its headquarters down the street and the Breakers swarm a wreck.
The city returns after about half a minute. The next round opens on the model. Captions are live text. The pictures ignore clicks.

The source is game footage from 0.1.19. The construction shot replays a Breakers–Suits Warlord match on
district_two, seed 3, ticks 455–937 at 4× speed with the camera at 12,11,14. The model shot is a
Qwen3.5:4B mirror match after a scripted opening. At tick 7178 the Suits issued an attack move toward
the Hackers’ headquarters at (10, 10) with units 97, 114 and 120. The shot follows the fight from
tick 7194 at 2×. Unit 97 opens fire at tick 7226 and 120 joins in at 7342. The card quotes the
plan at tick 6620 with omissions marked and shows the actual model name and attack-move target.
The other shots use the same battles as the trailer. No game is running behind the menu.

Settings → Reduce motion on the start screen substitutes stills from those shots. The browser, a machine
already flagged by SlowCard and a menu sustaining less than 22 fps over a two-second sample use stills too.
The live frame-rate choice lasts for that visit. Headless runs skip the gallery. Opening a subpage or starting
a game frees its images and players along with the entries.

The clips are silent Ogg Theora, played by Godot. Each has a WebP still by the same name. Use a shot
about 5.6 seconds long to leave enough overlap for the 0.85-second dissolve. Keep the subject near the
centre of a 1.41:1 crop. The shader puts that centre to the right of the entries and shades the type.

**Why clips.** A live world can draw at the full window resolution and would cost less to download.
A filmed shot can start at the instant an airship is hit, without loading a second world, seeking a
replay or competing with the next match for the renderer. The six clips are 880 × 624 at 18 fps.
The model card stays sharp at the window resolution. Convert full-range source pictures to the
video range expected by Theora. Sending the original values straight through crushed the shadows.

In one comparison at 1600 × 900 on a busy M3 Max, the menu opened with zero video players.
Starting the first film took 8 ms. Setting up the hundred-unit scene from `fight_cost.gd` took 2.1 s.
Alternating the city, clip and live scene in the same run with forced draws gave median frame times
of 11.1, 16.3 and 26.8 ms respectively (50 samples each). These are comparisons on one machine.
Only the incoming and outgoing shots overlap. Leaving for Settings released the player and the
movie resource was no longer cached.

Run `scripts/godot_offscreen.py --audio-driver Dummy --path game -s res://ui/dev/gallery_test.gd`
with `-- --look=foundry` and again with `-- --look=first` to check the players, stills and cleanup.

## Panels

The panels of a running match (`game/ui/foundry/match_panels.gd`) are iron and brass, no larger than what they hold, so that the
rest of the screen shows the street. Every unit, building and command has its drawing: `art/icons.py` cuts it from the very
picture its model was made from, so an icon shows exactly what stands on the ground. Cyan in the drawings becomes the owner's
color (`icon.gdshader`), and what cannot be had now is grey, with the reason in red under its name.

`Hud` asks `MatchPanels.there()` at each place where the first look builds a plain box. The commands, their keys, their tooltips
and what a click does are the same in both looks. Names are fitted by their measured width: on two lines where there is room,
else in smaller letters.

The mouse cursors are iron and brass with one lit part (`art/cursors.py`, `UiTheme.set_cursor`): pale in the pointer, so that the
eye finds it on a dark street, in the hammer, the pickaxe and the chevrons too, because brass alone is lost on lit stones; red to
attack, cyan for an ability. The first look keeps its own.

![cursors](screens/new-look/cursors.webp)

The minimap shows the city engraved in iron, four dots to a tile (`Minimap._engraved`). The card of a scripted bot starts folded,
because it does not think aloud; the cards of models are open as before.

## How the art is made

**A generated sprite is never the same thing twice.** Ask for the same tank from eight sides and the rivets, hatches and lamps move. So pictures are not used as sprites. Each thing becomes a real 3D model that wears its picture, and the engine turns, lights and moves it. Then it is the same thing from every side by nature.

[`art/set.json`](../art/set.json) says in words what each thing is, and which picture of its side it follows (`like`); `art/style.md` says what all share. `art/picture.sh <id>` has the GPT image model draw it.

| | Pictures | Form | Movement |
|---|---|---|---|
| **Buildings** of the five sides | one, from the front and sixty degrees above, as the game sees them | `art/stage.py`: simple blocks, drums, domes and cut-outs, measured in the picture, which is then laid over them from the place it was drawn from | chimneys smoke, walls rise from the ground, soot and embers show damage |
| **Gunships** | `--views`: straight from above and straight from the side | `art/airship.py`: a hull with ribs and gas inside that can burn, and iron parts measured in the two pictures | turrets search, a searchlight sweeps, fire eats the cloth and leaves the iron |
| **People and vehicles** | `--high`: also from above, front and back | TRELLIS, a free program that turns a picture into a 3D form in about 5 minutes; `art/model.py` finds the cameras of the pictures and lays their own pixels on | `art/person.py` gives people a skeleton and walks, aims, fires and digs; turrets are cut free and aim |
| **Weapons** in their hands | one, from the side | `art/gun.py`: the outline, given thickness | go with the hands |
| **City houses** | `--plan`: the roof straight from above, the front wall straight on | `art/building.py`: walls, gables and chimneys at true edges | |

**Why so many ways:** the converter is good at coats, boilers and tracks, and melts straight walls. For buildings the camera that never turns is a gift: one picture, drawn from where the camera stands, shows nearly all a player ever sees, and no pixel of it is bent.

Paint and lamps of the owner are one pure cyan in every picture. The tools turn them into a mask, and the game paints them in the color of whoever owns the thing. So shape and material tell the faction, and color tells the player.

**Stored small.** `art/imports.py` says how Godot stores each picture and form, and is run again whenever new ones appear; `--check` names what is not right. Three things take 12 MB less than Godot's own choices without anybody seeing it, compared in the same six views near and far: forms without tangents and shadow copies, which no shader here reads; paint masks with half the points; icons as WebP. Smaller pictures on houses were picked out at the closest zoom in a blind comparison, so they keep their size.

## Where things are

| What | Where |
|---|---|
| The switch, models, materials, street, sky, houses, fire and smoke | `game/render/foundry/` (`foundry.gd` first) |
| Airships: flight, fire, fall and crash | `game/render/foundry/airship.gd` |
| Light and weather | `hours.gd`, `weather.gd`, `game/data/light.json` |
| Shots, blasts, wrecks and falling houses | `havoc.gd` |
| The street's lamps as streaks on wet stone | `LightMap.compose_glints` |
| Figures, vehicles, buildings and airships in a match | `EntityVisual`, "the new look" |
| Models and what the game must know of them | `game/assets/models/foundry/`, `models.json` |
| Tools that make them | `art/*.py`, `art/picture.sh`; Python packages in `art/requirements.txt` |

**To see it:** `scripts/play.sh --spectate`. It is what players get. *Settings › New graphics* leads back to the first look, from the next match on, and `--look=first` or `--look=foundry` decides for one run. The default is one word, `NEW_BY_DEFAULT` in `game/render/look.gd`.

**A weak graphics card is noticed** (`game/render/foundry/slow_card.gd`). If the first half minute of a match stays under 30 frames a second, the game draws at half the resolution for a moment, three times. A graphics card at its limit is then much faster, a busy processor is not. If it was the card, the first look comes back from the next match on, and one line says so. A choice made in the settings is never overruled.

 A computer whose graphics card has neither Vulkan, Metal nor Direct3D 12 falls back to OpenGL and with it to the first look by itself, and so does the browser build: the new look is not offered there. For pictures and clips without a window, use `scripts/godot_offscreen.py` with the scripts in `game/ui/dev/`: `foundry_shots.gd` (stills of a base and a fight), `fight_show.gd` (a fight as a clip), `airship_show.gd` (an airship's end), `gunships.gd` (both gunships up close), `lineup.gd` (four seats side by side without rings), `five.gd` (all five sides). `new_look_check.gd` names every unit and building that still wears an old model in a match.

**To add a building:** describe it in `art/set.json`, draw it with `art/picture.sh <id>`, read the places of its walls (`stage`) and of what stands on its roof (`forms`) off the picture in hundredths, run `art/stage.py <id> --check=<folder>` and look at the sheet.

**To add a figure or a vehicle:** describe it, draw it, then `--high`. Make its form with TRELLIS from the first picture, as a `.glb` with colors at its corners, and run `art/model.py <id> --raw=<folder of forms> --check=<folder>`.

## What we learned

- **A player sees figures from above.** Helmets, shoulders and packs carry the outline and the color of the owner. A picture from the game's own height, front and back, improved the figures more than anything else.
- **The camera never turns, so a building can wear its own painting.** Drawn from where the camera stands and laid over simple blocks from there, no pixel is bent. What the picture cannot show, a roof behind a dome for example, takes a bare piece of the same picture.
- **The form maker's raw colors are wrong**: cyan comes out orange. A fixed mix of its channels, measured against a picture, puts them right (`true_colors` in `art/model.py`). Since then the tool finds by itself which way a form faces.
- **Each side needs its own material, not only its own shapes.** Drawn from one brief, all five came out rusty brown. A cast per side (`GRADE` in `foundry.gd`) made the Suits black, the Breakers rust and the Caravan dusty.
- **Words leak, and gentle words work.** "Big studio" in a prompt put film cameras on shop signs. The image tool also refuses some pictures of single guns; the lamplighters carry their lighting pole instead.
- **A dark line round a figure parts a crowd, and at 0.03 tiles it is a comic.** At 0.013 (`outline.gdshader`) nobody sees a line, only that the figures stand apart. Light shoulders and dark feet do as much, because the camera looks down.
- **One soldier made both ways** (December 24, the Enforcer): Pixal3D, which sees through DINOv3, gives a much better form than TRELLIS: a whole coat instead of strips, hoses, crisp plates. It took 13.6 minutes instead of 2 to 5, its own colors are dull, and at sixty pixels the two can hardly be told apart. So the figures of the game stay with TRELLIS; for the title screen, portraits and anything seen up close, Pixal3D is the better tool. Nothing in the game is made with it yet; what is will be named in `ASSETS.md`, and the model itself stays out of the repository.
- **A crowd needs room, and only the picture may give it.** The sim lets soldiers stand 0.6 tiles apart, a drawn one is a tile wide. `Crowd` draws each at a place of its own near its real one, at most 2.4 tiles away, with more room in depth than in width because the camera looks down at a slant. Clicks, rings, muzzles and deaths follow the drawn place (`EntityVisual.drift`); the sim, replays and what a model reads do not know of it. `crowd_check.gd` measures it: in a crowd of twenty four soldiers and four machines the nearest neighbor of a soldier is 0.65 tiles away as the sim has them and 0.95 as they are drawn (median). It costs about 3 ms a tick on a busy Mac with 56 units in two crowds.
- **Whoever rides must sit up.** The first rider of the Caravan lay over the handlebar under a scarf, and from above looked like an animal. Upright, with a helmet, two round shoulder plates and a rifle beyond the front wheel, it is a person at once.
- **The sun may color the street, not the sides.** At dusk `Hours` takes about half of the sun's color back from people and buildings (`own`), so that each side keeps its own.
- **A clip can lie.** The scripts for clips asked the simulation for its events one tick too late, so no fight showed a single shot until December 24. The engine's own words now go to a file beside every clip, and a number (71 shots or 0) settled what looking at frames had missed.
- **Who carries light must be seen by it.** The Lamplighters are the darkest metal of all five sides and were lost on the wet street. Now each throws a small pool of gaslight on the stones (`POOLS` in `foundry.gd`), a tower's goes where its head looks, and a crowd of them does not add up to daylight.
- **Turn it before you believe it.** All eight gun towers looked right for a day, because every check sheet showed them pointing forward. Turned, the head swung round a point beside it and left pieces hanging in the air. The axis is the middle of the neck, measured from the side (`axis` and `low` in `art/set.json`), and not the place where a picture point meets the head.
- **A tool that invents an answer hides the question.** The skeleton looked for elbow and wrist at the same place of every drawing. Where that lay beside the arm, a stopgap put the joint somewhere in the middle, and sleeves tore into webs. Now it stops and says which joint lies beside the figure (`joints` in `art/set.json`).
- **Four seats:** cyan, magenta, sulfur yellow and violet stay furthest apart from each other, from brass and from lamp light, also for color-blind eyes. Lime and amber do not.

## What is there

| Side | Soldiers and machines | Buildings |
|---|---|---|
| Hackers | all of Depth (v2) | all, gun towers and the Wiretap included |
| Suits | all | all |
| Breakers | all, the Crawler and a heap of wreckage included | all; the Magnet Post was drawn on tracks although it is a building |
| Lamplighters | all | all, the Searchlight, the Arc Tower and the street lamp included: headquarters, Guildhall, Retort House, Observatory, Gasholder |
| Caravan | all, the Skiff (their airship) included | all, the Deck Gun included: headquarters, Bunk Car, Wheelwright, Chart Room, Hold |

## Times, for sound

In seconds, after the event of the simulation that starts them. A bomb falls for 0.6. A shot-down airship falls for as long as `fall_ticks` says (3.5): its back breaks at about half of it, and after the bow has hit the street the middle follows at 0.5 and the stern at 0.86; the wreck burns for 11 and is gone at 20. The Crusher's jaws are shut from 0.10 to 0.22 and open again at 0.75. The Cutter's saw idles, runs up within 0.3 of a strike, stays at full speed for 1.0 after the last one and runs down in about 1.4. Gun towers flare up when they fire and fade over 0.6.

## Still open

- A new light map costs 6 to 11 milliseconds on a busy Mac (`--look-timing`): a small stutter each time a house of the Caravan has walked two tiles.
- The throwing arm of the Breakers' Slinger. Their jaws, saws and magnet move (`_tools` in `EntityVisual`).
- Districts, landmarks and walls of generated maps. Their water is there.
- The frame rate on a computer that does nothing else. On a busy Mac, 1600 by 900, four sides, about 143 units and full game speed, in turn: the new look 77, 69, 47 and 75 frames a second, the first look 60, 42 and 66. Side by side in the same match, under a far heavier load, three times, both took the same processor time for a frame (new 80, 73 and 66 ms, first 85, 70 and 75). What the graphics card needs by itself has not been measured.
