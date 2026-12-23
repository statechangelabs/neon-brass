# Neon Brass concept art: prompts and provenance

Generated 2026-12-08 by Claude (Opus 5.5) at Akshay Rakheja's request, as art-direction reference.
This is concept art, not in-game assets. `before_fight.jpg` and `before_base.jpg` are the game screenshots the paintovers were made from (not generated). Budget approved: about $5. Total spent on this set: about $1.89.

## Paintovers of real game screenshots

Input: crops of the 3D view (UI panels removed) of `lead` @ bcc683d, from
`godot --resolution 1600x900 --path game -- --spectate --speed=6 --screenshot=<png> --shot-after=<s>`
(48 s for the fight, 30 s for the base).

Provider: ElevenLabs (Creative flows), model `gemini-3-pro-image` (Nano Banana Pro), 1K, 16:9. $0.67 each.

### paintover_fight.jpg (input: fight crop, shot-after 48)
```
Edit the provided image. It is a screenshot from our real-time strategy game, Neon Brass, seen from a high three-quarter top-down camera: a steampunk city at night lit by neon, where cyan Hackers fight magenta corporate Suits. Repaint it as the finished, high-end in-game frame this exact view should become after a full art pass.

Keep exactly: the camera angle, perspective and framing; the street grid and road layout; every building's position and footprint; the number and positions of the units; the fight in the upper middle; the team colours (cyan units are Hackers, magenta units are Suits). Do not change the input aspect ratio. Remove any text, health bars and UI.

Change:
- Ground: dark, rain-wet cobblestone and asphalt streets, near-black in shadow, with brass drain grates, manhole covers, tram rails and puddles that reflect the neon. Replace the flat purple-blue ground completely.
- Buildings: Victorian-industrial soot-stained brick and riveted dark iron, brass trim, copper pipes, gears, chimneys venting steam, warm amber lit windows, neon signs on rooftops and facades. Each building reads clearly from above with a crisp silhouette.
- Units: small but readable steampunk infantry and squat walking tanks with brass and dark-iron bodies and team-coloured neon accents (cyan for Hackers, magenta for Suits), instead of the big glowing discs under them.
- Light: strong value structure. Most of the frame sits in deep blue-black shadow; light comes only from sources — neon signs, windows, street lamps, muzzle flashes and the explosion in the fight — casting coloured pools on the wet ground. Thin steam and low mist drift through the light.
- Rendering style: clean stylized 3D game art with thin dark ink outlines around objects, hand-painted textures with grime and wear, bloom only on neon and fire, filmic colour grade, a touch of film grain.

It must look like a real game frame from the same camera, not a painting with a new composition.
```

### paintover_base.jpg (input: base crop, shot-after 30)
```
Edit the provided image. It is a screenshot from our real-time strategy game, Neon Brass, seen from a high three-quarter top-down camera: a steampunk city at night lit by neon. This view shows the cyan Hackers' base: their headquarters (the large glowing hexagonal building top-left), two production buildings, small worker units, gold-flecked brass ore nodes (the round rocks) that workers mine, and a long column of cyan army units. Repaint it as the finished, high-end in-game frame this exact view should become after a full art pass.

Keep exactly: the camera angle, perspective and framing; the street grid and road layout; every building's position and footprint; the brass ore nodes' positions; the number and positions of the units, including the long column; the team colour (cyan). Do not change the input aspect ratio. Remove any text, health bars and UI.

Change:
- Headquarters: a converted brick telegraph exchange with a brass dome, an improvised radio mast, cables and cyan neon trim, instead of the glowing hexagon and the big glowing ring around it.
- Production buildings: corrugated-iron and brick workshops with roll-up doors, chimneys venting steam, warm amber windows.
- Brass ore nodes: cracked dark rock outcrops with glowing amber veins and raw brass crystals, with small mining derricks.
- Ground: dark, rain-wet cobblestone and asphalt, near-black in shadow, with brass drain grates, manhole covers and puddles reflecting the neon. Replace the flat purple-blue ground completely.
- Units: small but readable steampunk soldiers and workers with brass and dark-iron bodies and cyan neon accents, without the glowing discs under them.
- Light: strong value structure. Most of the frame sits in deep blue-black shadow; light comes only from sources — neon, windows, street lamps and the glowing ore — casting coloured pools on the wet ground. Thin steam and low mist.
- Rendering style: clean stylized 3D game art with thin dark ink outlines around objects, hand-painted textures with grime and wear, bloom only on neon, filmic colour grade, a touch of film grain.

It must look like a real game frame from the same camera, not a painting with a new composition.
```

## Text-to-image concept sheets

Provider: Treg → reAPI, model `gemini-3-pro-image-preview` (Nano Banana Pro), 2K (portraits 1K). $0.025 each.

Shared style block (STYLE), prepended to the faction, unit, building and key-art prompts:
```
Art direction for Neon Brass, an original real-time strategy game: an industrial steampunk city at night under neon signs. Materials: aged and polished brass, dark riveted iron, copper pipes, soot-stained brick, gears, steam. Two factions: the Hackers (scrappy, improvised, salvaged gear, cyan neon accents) and the Corporate Suits (expensive, armoured, polished brass and black lacquer, magenta neon accents). Rendering: clean stylized 3D game art with thin dark ink outlines, hand-painted textures with grime and wear, crisp silhouettes that read at small size, deep blue-black shadows with light only from sources (neon, amber windows and street lamps), filmic colour grade.
```
(The units sheets omit "deep blue-black shadows ... street lamps)"; the props sheet omits the factions sentence.)

| File | Task id | Prompt after STYLE |
|---|---|---|
| keyart_battle.jpg (16:9) | task_01a2570b510e7c55aa67608919018d70 | Generate an establishing concept painting of a Neon Brass battle as seen from the in-game camera: a high three-quarter top-down view, about 60 degrees down, over a few city blocks at night after rain. A cyan Hackers squad with a two-legged walker tank clashes with a magenta Suits squad and a heavy brass tank at a crossroads; muzzle flashes and one explosion light the wet cobblestones. Around them: brick-and-iron factories with brass trim, rooftop neon signs, steam venting from pipes, tram rails, puddles reflecting neon, and a glowing brass ore deposit being mined by small workers at one corner. Most of the frame is in deep shadow; coloured light pools mark where the action is. No text, no UI. |
| hackers_units.jpg (16:9) | task_01a2570b62c277f194feb1ad357cc84c | Generate a game unit concept sheet for the Hackers faction on a plain dark slate-grey background. Three units in a row, each shown twice: once from the high three-quarter top-down game camera and once from the front. Left: the Tinker, a worker in patched overalls with a brass tool backpack, welding goggles and a small cyan lamp. Middle: the Cutout, a fast, lightly armoured infantry runner with a hood, scarf, a jury-rigged brass-and-copper rifle and cyan neon strips. Right: the Rattletrap, a fast, fragile two-legged walker tank built from salvaged boiler plates and exposed pipes, with a dish-shaped EMP cannon glowing cyan and steam leaking from its joints. Clear silhouettes readable at small size, consistent scale between the three. No text. |
| suits_units.jpg (16:9) | task_01a2570b73a77488a8ea950043bef256 | Generate a game unit concept sheet for the Corporate Suits faction on a plain dark slate-grey background. Three units in a row, each shown twice: once from the high three-quarter top-down game camera and once from the front. Left: the Clerk-Unit, a tidy worker automaton in a black lacquered shell with a brass face plate and magenta indicator lights, carrying a toolbox. Middle: the Enforcer, a sturdy security trooper in a black armoured overcoat and brass helmet with a visor, holding a heavy rifle with magenta neon strips. Right: the Brassback, a slow, heavily armoured tracked tank with thick polished brass plating, rivets, twin cannons and a smokestack, magenta lights along the hull. Clear silhouettes readable at small size, consistent scale between the three. No text. |
| hackers_buildings.jpg (16:9) | task_01a2570b85157c7ba8d8ce852565d53a | Generate a building concept sheet for the Hackers faction on a plain dark slate-grey background, three buildings in a row, each seen from the high three-quarter top-down game camera with a clear rectangular footprint. Left: the Signal Den, the Hackers headquarters: a converted brick telegraph exchange with a tall improvised radio mast, tangled cables, dishes made from salvaged pans, and cyan neon. Middle: the Rig Shop, an infantry barracks in a corrugated-iron workshop with roll-up doors, workbenches and hanging gear. Right: the Boiler Garage, a vehicle factory built around a huge riveted boiler with chimneys venting steam and a wide garage door. Salvaged, patched, improvised look. No text. |
| suits_buildings.jpg (16:9) | task_01a2570b967d7e28a78a167da6e6544c | Generate a building concept sheet for the Corporate Suits faction on a plain dark slate-grey background, three buildings in a row, each seen from the high three-quarter top-down game camera with a clear rectangular footprint. Left: the Corporate Tower, the Suits headquarters: a stepped Art Deco tower in black stone and polished brass with a glowing magenta crown and a gear-shaped emblem. Middle: the Security Lobby, an infantry barracks styled like a fortified bank lobby with brass revolving doors and searchlights. Right: the Armour Works, a vehicle factory with a heavy brass press, a gantry crane, clean smokestacks and a vault-like loading door. Expensive, orderly, imposing look. No text. |
| props.jpg (16:9) | task_01a2570ba4bc784db4e4a5f4af1e768d | Generate a props concept sheet on a plain dark slate-grey background, each prop separate and seen from the high three-quarter top-down game camera: a brass ore node (a cracked rock outcrop with glowing amber veins and raw brass crystals, with a small mining derrick beside it), a cast-iron street lamp with an amber glow, a brass steam vent in the pavement releasing steam, a cluster of copper pipes with valves and pressure gauges, stacked wooden crates with brass corners, a neon-lit noodle cart, a manhole cover with a gear pattern, a short tram rail segment, and the burnt-out wreck of a small brass tank. No text. |

Prompts without STYLE:

- **ground_cobble.jpg** (1:1, task_01a2570baee4733f92971d5c869647ec): `Generate a seamless tileable top-down texture for a game, viewed straight down with flat, even, shadowless lighting and no perspective: rain-wet dark cobblestone street for a steampunk city at night. Rounded dark basalt cobbles with grime in the joints, one brass drain grate, a few small puddles, a faint oil sheen and soot. Dark values overall, no light sources, no objects, no text. Hand-painted game texture style with crisp detail; the left edge must continue into the right edge and the top into the bottom.`
- **ground_road.jpg** (1:1, task_01a2570bb9b77dc2937575cb97af225a): `Generate a seamless tileable top-down texture for a game, viewed straight down with flat, even, shadowless lighting and no perspective: a dark, rain-wet asphalt road in a steampunk city at night with two embedded steel tram rails running straight from top to bottom, worn painted lane marks, patched cracks, and a cast-iron manhole cover with a gear pattern. Dark values overall, no light sources, no objects, no text. Hand-painted game texture style with crisp detail; the top edge must continue into the bottom edge and the left into the right.`
- **neon_signs.jpg** (16:9, task_01a2570bc8f17c8a80c9dad4fb3a5e54): `Generate a sheet of original neon and painted shop signs for a steampunk city at night, for use in a game. Each sign is separate, seen from the front on a near-black background, with space between signs, readable at small size. Render these words exactly, one per sign: "GEARWORKS" in cyan neon tubes inside a brass frame; "STEAM BATHS" in magenta neon script; "BRASS & SONS" in raised brass letters on a dark green enamel plate; "NOODLES" in warm orange neon with a small bowl icon; "TELEGRAPH" in cyan neon with a lightning bolt; "BOILERS" painted in cream on a riveted iron plate; "OIL 24H" in amber neon. Include brass brackets, exposed wiring, rust and grime. Neon glow strong but contained close to the tubes. Clean stylized game-art rendering.` (sent as a bulleted list)
- **portrait_hackers.jpg** (1:1, 1K, task_01a2570bd56b79c3920409c24ade06d8): `Generate a stylized character portrait for the command panel of a steampunk real-time strategy game: the Hackers commander, a wiry young engineer with soot smudges, cropped hair, brass-rimmed goggles pushed up on the forehead, a patched leather jacket threaded with copper wiring, and a cyan glowing earpiece, looking slightly off-camera with a confident half-smile. Lit by cyan neon from one side and warm amber from the other against a dark background. Clean illustrated look with thin ink outlines and painted shading, head and shoulders, no text.`
- **portrait_suits.jpg** (1:1, 1K, task_01a2570bdbdb79c990547ed7adc02876): `Generate a stylized character portrait for the command panel of a steampunk real-time strategy game: the Corporate Suits commander, a composed middle-aged executive in a black tailored suit with polished brass collar armour, slicked silver hair, and a monocle-like lens glowing magenta over one eye, with a cool, appraising expression. Lit by magenta neon from one side and warm amber from the other against a dark background. Clean illustrated look with thin ink outlines and painted shading, head and shoulders, no text.`

## Motion test

- **fight_motion.mp4**: Treg → MiniMax `MiniMax-Hailuo-2.3`, image-to-video, 768P, 6 s, first frame = paintover_fight.jpg. $0.28. Prompt: `Gameplay footage from a top-down real-time strategy game at night. The camera is completely locked: no pan, no zoom, no rotation. The buildings and streets stay perfectly still. In the fight at the upper middle, the small cyan and magenta units fire at each other: rapid bright muzzle flashes, glowing tracer rounds streaking between the groups, a fiery orange explosion blooming and fading into smoke with sparks and debris scattering across the wet cobblestones. Steam rises and drifts from the chimneys and street vents, neon signs flicker gently, light rain falls and puddles ripple and reflect the flashes. Crisp, readable game VFX.`

## Three ideas for a third faction (docs/third-faction.md)

Generated 2026-12-23 by Claude (Opus 5.6) at Ray Deck's request, through Codex CLI (`codex exec`, its built-in image tool, no reference picture).
No charge beyond the existing subscription.

### seats/breakers.jpg
```
A frame of a real-time strategy game seen from a fixed high camera, about 60 degrees down, over a steampunk city at night: setts, tram rails, brick workshops, pipes, chimneys, steam, wet stone that mirrors the lamps. Made to the standard of a big studio: aged brass, oiled black iron, soot, cast rivets, true reflections, deep shadows that still show detail. Units are small, about a fifteenth of the picture height, as a player sees them. There are no words, no interface, no health bars and no frame in the picture. Format 16:9. Original design; nothing in it repeats a known game, brand or artist.

The subject is a third side of the war, the Breakers: the crews of the ship-breaking yards, who take dead machines apart. A battle between two other armies has just ended on this street. Three wrecked brass tanks and a dozen broken walkers lie smoking across the crossing. In the middle of the wrecks stands the Breakers' rolling smelter: a huge crawling furnace on six iron tracks, as wide as three carts, with a round glowing furnace mouth in front, a crane with a hook on its back and a short thick chimney. Small workers in heavy leather aprons and round welding masks cut the wrecks with bright torches and carry glowing scrap to the furnace mouth. Around them stand squat guards with short heavy cutting tools and shoulder plates made from ship steel. Lamps, stripes and painted panels on everything the Breakers own glow lime green. At the edge of the picture a few surviving enemy soldiers with magenta lamps fall back into the dark.
```

### seats/lamplighters.jpg
```
A frame of a real-time strategy game seen from a fixed high camera, about 60 degrees down, over a steampunk city at night: setts, tram rails, brick workshops, pipes, chimneys, steam, wet stone that mirrors the lamps. Made to the standard of a big studio: aged brass, oiled black iron, soot, cast rivets, true reflections, deep shadows that still show detail. Units are small, about a fifteenth of the picture height, as a player sees them. There are no words, no interface, no health bars and no frame in the picture. Format 16:9. Original design; nothing in it repeats a known game, brand or artist.

The subject is a third side of the war, the Lamplighters: the old guild that lit the city before neon came. Their power is the ground they have lit. A chain of tall ornate iron street lamps runs across the picture from a domed gasworks in the lower left to the front line in the upper right, each lamp throwing a wide round pool of warm steady light, joined by glowing pipes in the street. Inside the light stand their people: lamplighters in long coats with tall poles, carrying a spare lamp to the next corner, guards with glass shields that shine, a tall walking lantern on three legs. Outside the light everything is dark blue shadow, and there enemy soldiers with magenta lamps gather to break the lamp that holds the chain together. Small panels and flags of the Lamplighters glow lime green.
```

### seats/caravan.jpg
```
A frame of a real-time strategy game seen from a fixed high camera, about 60 degrees down, over a steampunk city at night: setts, tram rails, brick workshops, pipes, chimneys, steam, wet stone that mirrors the lamps. Made to the standard of a big studio: aged brass, oiled black iron, soot, cast rivets, true reflections, deep shadows that still show detail. Units are small, about a fifteenth of the picture height, as a player sees them. There are no words, no interface, no health bars and no frame in the picture. Format 16:9. Original design; nothing in it repeats a known game, brand or artist.

The subject is a third side of the war, the Caravan: people without a home base, whose whole town drives. The picture shows it on the move through a wide street: a headquarters like a small castle of brass and iron on eight great wheels in front, behind it workshops, a barracks and a watchtower, each a tall wagon of its own on heavy wheels, with folded cranes, awnings and lit windows, steam from every chimney, tracks and dust behind them. Small riders on light three-wheelers scout ahead, workers with packs of glowing ore run beside the wagons. Behind them the ore field they have just emptied lies dark. Enemy soldiers with magenta lamps chase the last wagon. Lamps, stripes and flags of the Caravan glow lime green.
```
