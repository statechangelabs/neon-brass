# The new look

Ray Deck asked for it on December 23, 2026: slick, beautiful, like a big studio's game, and no longer cartoony. This page says where the look stands, what was chosen and why, and how the art is made. [art-direction.md](art-direction.md) and [rendering.md](rendering.md) describe the look before it.

## How things are drawn today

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

## How the art is made

**A generated sprite is never the same thing twice.** Ask for the same tank from eight sides and the rivets, hatches and lamps move. So pictures are not used as sprites. Each thing becomes a real 3D model that wears its picture, and the engine turns, lights and moves it. Then it is the same thing from every side by nature.

[`art/set.json`](../art/set.json) says in words what each thing is, [`art/style.md`](../art/style.md) what they share. `art/picture.sh <id>` has the GPT image model draw it.

| | Buildings | People, vehicles, single pieces |
|---|---|---|
| Pictures | `art/picture.sh --plan <id>`: the roof straight from above, the front wall straight on | `art/picture.sh --back <id>`: the same thing from behind |
| Form | `art/building.py`: walls, gables, vaults, chimneys and fans at true edges, described in `set.json` | TRELLIS, a free program that turns pictures into 3D forms, 3 to 5 minutes each on the graphics processor of a Mac |
| Surface | the two pictures, laid on without distortion | `art/model.py` finds the camera the picture was drawn from and lays its own pixels on |
| Movement | fans spin, dishes turn, chimneys smoke, walls rise from the ground, soot and embers show damage | `art/person.py` gives people a skeleton and walks, aims, fires and digs; turrets are cut free and aim |
| Size | 70 to 350 triangles | 4,500 for a person, 7,000 for a tank |

**Why two ways:** the converter is good at coats, boilers and tracks, and melts straight walls. Tried on the workshop and the headquarters, it gave wobbly eaves and holes in the skylight. Because the camera never turns, a plan and a front wall show nearly all a player ever sees of a building, at full sharpness.

The lamps and enamel panels in every picture are one pure cyan. The tools turn them into a mask, and the game paints them in the color of whoever owns the thing. So shape and material tell the faction, and color tells the player.

Look at the new look with `scripts/play.sh --spectate --look=foundry`. Without the switch the game is unchanged.
