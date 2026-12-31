# Rendering: renderer, look match, perf tooling (#25)

This page describes the renderer and the first look. What players get since December 2026 is the new look, [new-look.md](new-look.md); the first look stays as a choice in the settings and as the fallback on OpenGL.

## Renderer

`project.godot` uses the **mobile** renderer (Metal on macOS, Vulkan elsewhere), with
`rendering_device/fallback_to_opengl3=true`: a machine without Metal/Vulkan starts on
gl_compatibility instead of failing, and gets exactly the old look (all look-match code
below is gated on `Mats.rd`). Force either for A/B with
`godot --rendering-method mobile|gl_compatibility --path game ...`.

Why: on an Apple M4 at 3200x1800 the #25 stress replay runs about 45 fps on
gl_compatibility (CPU/driver-bound, ~7 ms render CPU) and about 113 fps on mobile
(~0.8 ms render CPU), with full-resolution 3D.

## Look match (compat -> Metal/Vulkan)

The art was tuned on gl_compatibility. Measured against compat frames, compat:

1. writes its 3D output without the linear -> sRGB step (compat frame = mobile frame with an
   sRGB -> linear curve; per-pixel error 0.23 -> 0.03 once the curve is applied; same on
   native GL and ANGLE);
2. feeds StandardMaterial3D colours, `source_color` uniforms, 3D textures and the fog
   colour to lighting without sRGB -> linear conversion;
3. shades metals closer to diffuse.

On the RD renderers this is reproduced by:

| Where | What |
|---|---|
| `WorldView.compat_curve()` | 1D float colour-correction LUT (sRGB -> linear) on the Environment |
| `Mats.col(c)` | pre-encodes material colours (metal/matte/glow/emissive/additive/neon/rim, VFX, ghost, rain) |
| `Mats.tex(t)` | cached sRGB-re-encoded copy of a 3D/Sprite3D texture (brass nodes, VFX flipbooks) |
| `Mats.RD_METALLIC` | metallic x0.75 |
| `WorldView` env / apron | fog colour sRGB-encoded; off-map apron an unshaded navy (`APRON_RD`) |
| `Mats.adapt_model(root)` | all of the above for an instanced model scene's StandardMaterial3Ds |

**Rule for new 3D content:** build materials through `Mats`, wrap colours set in code in
`Mats.col()` and 3D textures in `Mats.tex()`, and call `Mats.adapt_model(node)` on an
instanced model (glTF) before showing it. 2D/UI is not affected (the LUT is 3D-only); pass
UI textures as they are. Custom shaders: vec3/vec4 uniforms *without* `source_color` and
values computed in the shader already match.

## Look-dev pass (#49)

An illustrated night look on the Metal/Vulkan renderers, learned from Hollowcore (MIT; credits in `ASSETS.md` "Third-party code"). gl_compatibility keeps the old look: every switch is false when `Mats.rd` is false. Palette and value rules: [art-direction.md](art-direction.md). Before/after frames: `docs/screens/lookdev/`.

Switches live in `render/look.gd` (`Look.on("<feature>")`). All are on by default. Turn features off with `-- --look-off=<a,b|all>`, or the whole pass with Settings > "Illustrated night look" (`render/lookdev`).

| Feature | What it does | Where |
|---|---|---|
| `value` | Neutral dark street, dimmer and less violet ambient / moon / sky, deep teal haze, glow threshold raised so only neon and emissive bloom, amber city windows, darker grounded walls | `WorldView._build_environment`, `ground.gdshader`, `kit_night.gdshaderinc`, `tower.gdshaderinc` (`look` uniform) |
| `lightmap` | `LightMap`: a 4-texel-per-tile half-float texture (pools are small with a defined rim; openness is baked at 2 texels per tile and upsampled; bake about 70 ms, a restamp 2 to 4 ms), RGB = coloured light at street level, A = openness. Baked once from neon signs, street lamps, vents and city blocks (contact darkening plus moon shadows); buildings (team pool, base darkening, shadow) and brass nodes are restamped when that set changes. Ground, city walls and mist sample it. With it on, the 26 static omni lights are hidden and the moon casts no real shadows | `render/lightmap.gd`, `WorldView._apply_look` / `_update_lightmap` |
| `ink`, `mist`, `inkfx` | Ink where the second difference of view depth is large (silhouettes) or small but non-zero (creases), and a low mist layer that only shows where the light map is lit. `LookInkEffect` is a CompositorEffect: one blended full-screen triangle drawn into the resolved colour buffer after the transparent pass, reading sample 0 of the MSAA depth buffer, so the scene pass is not split. `--look-off=inkfx` (or a failed pipeline) falls back to the older depth-reading quad on the camera | `render/look_ink_effect.gd`; fallback `shaders/post_ink.gdshader`, `LookPost.ink_pass` |
| `grade` | Lift / gain and luminance-dependent saturation (darks lose their colour cast, brights keep it) in a 32x32x32 colour-correction LUT that also contains the compat curve | `LookPost.grade_lut` |
| `vignette`, `grain` | Alpha-blended canvas layer between the 3D view and the HUD (no screen copy) | `shaders/post_film.gdshader`, `LookPost.film_overlay` |
| `discs` | Units stand on one quad with a contact shadow and a thin team ring instead of a glowing disc and torus; rims add a little flat team light; unit parts skip the shadow pass; thinner, dimmer building base trims | `shaders/unit_base.gdshader`, `Mats.unit_base`, `EntityVisual` |
| `detail` | Street macro variation and oil patches (from the asphalt roughness map at low frequency), painted wet asphalt and cobbled 6x6 sections (two tiling detail maps made from the concept art, `assets/terrain/neon_brass_concept/`; the road map is read in two orientations swapped by the macro noise so its repeat does not show), brass manholes, framed brass grates, puddles that mirror the light map | `ground.gdshader` (`look_detail`) |
| `signs` | Painted street signs (seven RGBA cutouts from the concept art, `assets/props/neon_brass_concept/`) on quads that face the camera side and lean back toward it, instead of plain neon boxes: flat on a south wall, as a blade sign with a bracket on east / west walls; a north-wall sign moves to the south wall. Each sign sets its own light-map pool colour. The Hackers HQ carries TELEGRAPH, the Suits HQ BRASS & SONS | `shaders/sign.gdshader`, `Mats.SIGNS` / `Mats.sign_mat`, `WorldView._build_city`, `EntityVisual._build_building_model` |
| `marks`, `debris` | Persistent scorch / voronoi-crack decals with cooling embers (160-mark ring buffer) and a 480-chunk debris pool where things die; one MultiMesh each | `render/battle_marks.gd`, `shaders/marks.gdshader` |

Rules for new content under the look:

- World shaders that should take the look register through `WorldView._register_fog` (or append to `_look_mats`); they then receive `light_tex`, `look` and `look_detail`.
- Light a place by adding a source to the light map (`lightmap.add_light` before the bake, or a stamp in `_update_lightmap`), not with a new OmniLight3D. Short-lived effect lights (muzzle, explosion) stay real lights.
- Transparent ground overlays that must sit under the ink / mist pass use `render_priority` below -100 (marks -120, unit bases -110).
- Keep emissive below about 1.15 (pre-LUT) unless it should bloom.

Cost (M4, mobile renderer, 3200x1800, MSAA 4x, stress replay, same session, two runs each): lead tip 107 / 106 fps (1335 draws), pass fully off 103, pass on 104 / 104 (806 draws). History: with ink as a depth-reading quad the pass ran at 94, because on the mobile renderer a depth read from a material ends the opaque render pass and resolves the 4x depth buffer; as a compositor effect it costs about 10 fps less. Hiding the static omni lights, baking the moon shadows and dropping unit shadow casters (about 530 fewer draws) pays for the rest. `fight_gl_compatibility.jpg` in `docs/screens/lookdev/` shows the unchanged fallback.

## 3D resolution and AA

`Settings` "3D resolution" Auto renders 3D at up to 3200 px wide on Metal/Vulkan (a 2x
Retina 1600x900 window is 1:1; larger windows are scaled) and 2144 px on compat. MSAA 4x
default. On mobile the stress replay is CPU-bound: 121 fps at 3D scale 0.67, 117 at 0.75,
112 at 1.0; MSAA off / 2x / 4x within noise.

## First-use hitches

`WorldView._prewarm()` spawns every effect and every unit/building look (both factions,
built / under construction / remembered) plus the faded-tower twins under the street on the
first frame after setup, then frees them 3 frames later, so shaders and pipelines compile
during load. `--no-prewarm` turns it off for A/B.

## Perf tooling

- Stress replay: see the header of `game/ui/dev/perf_run.gd`. Its JSON now reports
  `window`, `msaa`, `scale3d` and `hitch` (load frame, warm-up max, frames over 33/50/100 ms,
  eight worst frames with timestamps).
- Window size: `godot --resolution 3200x1800 --path game -- ... --perf=8` (physical pixels;
  `--perf` skips the HiDPI auto-fit).
- Cold shader cache: put `[rendering]\nshader_compiler/shader_cache/enabled=false` in a
  temporary `game/override.cfg` (do not commit it).
- Hitch run: `godot --resolution 3200x1800 --path game -- --spectate --speed=8 --perf=30`.
- First sights: the JSON's `first_sights` lists what the graphics card had to prepare in the middle of the match, because
  the warm-up (`WorldView._prewarm`) had not shown it. On a card that does not know it yet, each can stop the picture for
  up to a second. `--perf-exp=names` says what was new in the picture then. New effects belong into the warm-up.

## Models (#49)

The six faction buildings, the brass node, the two tanks and the four infantry / worker characters are bespoke low-poly models generated by Blender scripts, in place of the Kenney kit stand-ins. Frames: `docs/screens/models/` (before = `--look-off=models`).

| What | Where |
|---|---|
| Generator | `game/assets/tools/blender/nb_models.py` (one function per model) on the small kit in `nb_kit.py`. `blender -b --python game/assets/tools/blender/nb_models.py -- [--only=a,b] [--sheet=<dir>]` writes `game/assets/models/neon_brass/<name>.glb` and `nb_models.stats.json` (triangles, bounds, `fit`). Deterministic: a re-run gives byte-identical GLBs |
| Manifest | `python3 game/assets/tools/blender/nb_manifest.py` rewrites the `model.*` lines from the stats file and keeps the previous (Kenney) entry in `legacy` |
| Kill switch | `Look.on("models")`, a content switch: on with every renderer (gl_compatibility too) and when the look pass is off. `-- --look-off=models` (or `all`) makes `Models.entry()` return the `legacy` entry |
| Viewer | `godot --resolution 1600x900 --path game -s res://assets/tools/blender/nb_showcase.gd -- --out=<png> [--focus=8,8|24,25] [--dist=13] [--fight]`: both bases on the open test map through the real `WorldView` |

Authoring rules (what the game code relies on):

- Godot coordinates, 1 unit = 1 tile, base at y = 0, street side = +z (toward the camera), vehicles face +x. Models are authored about their footprint centre and the entries set `"center": false`, so the origin is kept; `fit` is still "largest footprint side / sim footprint" and comes from the stats file. Nothing may reach past the footprint (`reach` in the stats, at most 0.96 now).
- The top is the hero: the game camera looks down steeply, so roofs carry the silhouette, the neon and the colour; fronts get doors and windows only.
- Flat named materials, no textures, at most 6 per model. The names are the contract with `Models.paint`: `team` = team-colour neon (`team`), `glass` = dark glass lit in the team colour (`team_glow`), `glow` / `crystal` = fixed warm light (`emit`). All other names keep the colour set in the script's `PALETTE` (through `Mats.adapt_model`). Brass and copper are bright and only slightly metallic: at night a strongly metallic yellow reflects the dark sky and reads olive.
- Marker empties: `Vent*` on a building become steam vents (no `vents` list needed).
- `height` on a building entry overrides the bounds for the health bar and the baked shadow (the Hackers HQ mast would otherwise count).

Tanks (`tank_hackers.glb`, `tank_suits.glb`) are two rigid meshes in one scene, `Hull` and `Turret`, with the turret node's origin at its pivot. The entry says `"turret": {"node": "Turret"}`: `EntityVisual._build_unit_model` moves that node under the same `_turret` pivot the Kenney turret used, so the code-driven yaw, recoil and bob are unchanged. A `Muzzle` marker sets where shots leave (`muzzle_world`). `height` on a unit entry is the whole model's height from the stats file, so the scale is 1. Rattletrap (Hackers) is a boiler walker with two more nodes, `LegL` and `LegR`, whose origins are the hips: the entry's `"legs": {nodes, swing, stride, max_rate}` makes `EntityVisual._walk_legs` swing them in opposite phase while it moves (rate = speed / stride, capped at `max_rate` cycles a second, so at full speed the feet still slide a little). Brassback (Suits) is a tracked twin-gun tank. 810 / 5 and 524 / 4 triangles / materials. Both carry panels in the material `teampaint` (boiler band, dome crown, knee pads and toe caps; turret roof, glacis and fender tops): the entries list it under `team_glow` at 0.5, a dim team light on a dark base that reads as paint, next to the brighter `team` neon trim.

Budget (triangles / materials): Hackers HQ 1522 / 6, barracks 592 / 5, factory 1054 / 5; Suits HQ 1244 / 4, barracks 1000 / 5, factory 1048 / 4; brass node 484 / 3. Each building is one mesh, so one draw per material, where a Kenney building was a hangar plus two to three parts.

Characters (`worker_hackers`, `worker_suits`, `infantry_hackers`, `infantry_suits`) come from `game/assets/tools/blender/nb_characters.py` (same arguments; stats in `nb_characters.stats.json`; `--sheet` also renders one frame of every clip). Each is a 7-bone rig (`root`, `torso`, `head`, `arm.L`, `arm.R`, `leg.L`, `leg.R`) with two skinned meshes: `Body`, one material `paint` whose colours are vertex colours, and `Team`, material `team`. So a character is two draws plus the rim on the body, where a Kenney character with its blaster was more.

- Clips are Blender actions exported from NLA tracks: `idle`, `walk`, and `work` (workers) or `shoot` (infantry). The manifest `anims` maps the roles `idle` / `move` / `work` / `attack` to them, so `EntityVisual._animate` is unchanged. The infantry rest pose is the aiming pose and the rifle is part of the torso: no `hand` prop.
- Every vertex is weighted to exactly one bone. GL Compatibility therefore still splits the mesh into rigid parts (`Models.rigidify`, which now carries vertex colours).
- `"vertex_color": ["paint"]` in the entry makes `Models.paint` use a matte vertex-colour material. The vertex colours hold the palette's sRGB values unconverted, which matches how `Mats.col` shows material colours on Metal; on GL the material decodes them (`vertex_color_is_srgb`).
- A mesh whose surfaces are all team / emissive gets no rim overlay (it already glows), which saves a draw per character.
- Triangles: Tinker 408, Clerk-Unit 694, Cutout 346, Enforcer 396.
- `"rim": {intensity, power, base}` on a unit entry replaces the default team rim (0.4, 3.4, look base). The Hackers characters use a thin weak one with no flat team light (0.2, 5, 0), and a warm palette with no blue or near-black, so the hood, coat and pack keep their own colours under the blue night light; team colour stays on the `Team` mesh and the ground ring. The Suits characters keep the default rim.
- `stride` (tiles per walk cycle, from the stats file) makes the walk clip's speed follow the unit's real speed, so feet do not slide; `"shot_clip": true` makes the `shoot` clip a one-shot recoil that `on_fire` restarts for every shot instead of a loop.
- Motion test: `godot --resolution 960x540 --path game --write-movie <abs>.avi --fixed-fps 30 -s res://assets/tools/blender/nb_motion.gd -- --scene=duel|workers|cutouts|tanks [--player=0|1] [--follow=<i>] [--dist=5] [--seconds=8]`. Capture: `docs/screens/models/motion_characters_walker.mp4`, frame sheets `motion_sheet_*.jpg`.

## Ruleset v2 (#50)

Everything below only runs under ruleset v2 (`GameData.set_ruleset("v2")`, set by `GameScreen._begin` from `sim.ruleset`) or for types only v2 data has. v1 matches take the old code paths and draw the same; the v1 checks (`--ui-selftest --ui-e2e`, `render_test.gd`, `--hotseat-check`, `audio_audit.gd`, `model_get_check.gd`) pass unchanged.

### Entities

Placeholders with distinct silhouettes, built in `EntityVisual` (`_build_v2_unit`, `_build_v2_building`, `_build_mast`) from Kenney pieces already in the repo (`art_manifest.json` `model.unit.siege.*`, `model.part.*`) plus procedural parts. Every one has a procedural fallback. No new asset files.

| Type | Look |
|---|---|
| antiarmor (Spanner / Liquidator) | the faction rifleman a size up (x1.12), a brass launcher tube over the left shoulder with a hot orange charge in its mouth, a charge pack on the back |
| raider (Skimmer / Repo Rider) | the faction rifleman a size down (x0.92) on a hover board: dark deck, team-lit underside, a brass tail fin and jet collar |
| siege (Pipe Mortar / Auditor) | low cargo crawler with a stubby mortar at 50 degrees on a turntable that turns to the target |
| drone (Gyro Drone, Suits) | gyro hull with four rotors and a team band, flying at `FLY_ALT` (1.7 tiles) with a bob, plus a ground shadow; `flying` from the view |
| depot (Relay Shack / Branch Office) | silo with an amber hopper ring beside a faction shack / office; an amber dot on the minimap |
| turret (Spark Coil / Sentry Post) | 2x2 Hackers spark coil / Suits twin-gun sentry; aims and fires like the HQ gun |
| bastion (Slag Spitter / Rail Nest) | 2x2 armoured emplacement in faction plate: an octagonal base, a shield plate each side with an orange charge strip, a turntable with a long brass barrel and a glowing charge at its muzzle; aims like the turret |
| refinery (Slag Still / Brass Exchange) | 2x2 vat with an amber window at the brass line and a team trim: Hackers a copper-brass still with a chimney, an amber vent and a pipe to a side drum; Suits a polished steel pressure tank with a brass band, a short flue and a glass gauge box |
| lab (Back Room / R&D Floor) | violet glass dome with an orrery and a dish; a violet research bar on its label while it researches (own or spectating) |
| sensor (Wiretap, Hackers) | 1x1 listening post with a blinking orb and a lime ping ring, drawn see-through for its owner and spectators so they know it is hidden |
| Neon Mast | lattice pylon: pale violet-white neon (`MAST_NEUTRAL`) when neutral, the owner's colour when held; a capture ring that fills in the capturer's colour (`progress` 0..1, `capturer`), dashed while neutral; overlay bar + "CONTESTED"; a diamond on the minimap |

Masts have `hp` / `max_hp` 0. They never get an hp bar, can't be attacked, double-click / box selection skip them, and a click selects one to show the mast panel.

### Picking a moving target

A left press remembers the ID under the pointer in the current player's view. Releasing selects that ID even if the unit has walked away. Losing sight or losing the unit cancels the pick. Another unit crossing the same spot cannot take its place. A drag still selects a box, and double-clicking the same unit selects its kind on screen. Right-click orders are issued once, on press. A remembered building or a report is ground for these purposes. A decoy uses the appearance visible to that player.

`godot --headless --audio-driver Dummy --path game --fixed-fps 12 -s res://ui/dev/press_check.gd` checks moving workers, drags, double clicks, orders, fog and decoys. Repeat at 60, 30 and 8 FPS. The hit, miss and wrong-unit counts cover ten single clicks on walking workers per run.

### Events

| Event | Visual | Sound |
|---|---|---|
| `shot` from siege | a glowing shell lobbed in a high arc (`travel_ticks`) with a smoke trail, blast in team colour | `sfx.cannon_heavy` |
| `shot` from antiarmor | orange charge bolt | `sfx.bang` |
| `shot` from turret | as the HQ gun | as the HQ gun |
| `shot` from bastion | orange charge bolt, a heavier muzzle flash and a small camera shake | `sfx.bang` |
| `jam` | lightning arc tank -> building; the building's neon stutters with static sparks and a "JAMMED" tag until `until` (or while the view's `jammed` is set) | `sfx.emp` |
| `sweep` | radar disc at `x, y` with radius `radius` until `until`: rim, range rings, a wave front and a rotating beam | `sfx.alert` (enemy sweeps are silent for a player) |
| `mast_capture` | flash on the mast; alert + minimap ping | `sfx.steam_whistle`, heard map-wide |
| `mast_victory` | a flash (light beam) on each of the winner's masts, camera shake | `sfx.alarm`, map-wide, ducks like an HQ kill |
| `research_done` | violet pulse and sparks on the lab (own or spectating; the enemy's stays secret); toast "<tech> researched" | `ui.confirm` |

The director weights jam 2.5, sweep 1.5 and mast captures 4.

### HUD

- Pop shows `pop/cap (max 60)`. The goal strip adds a masts row (a diamond per mast in its owner's colour with capture %, both hold timers against the victory time, "hold N of M to win"), and a depot goal when the cap is reached.
- Command card from `GameData` + `observe()`. Worker: depot (E), turret (T), lab (L), bastion (G), refinery (Y), sensor (N, Hackers). Buildings: second unit (V) next to Q, third unit (C). Lab: research buttons, a doctrine locks the other one. Suits HQ: sweep (X, then click the map or the minimap). Hackers tank: jam (J, then click an enemy turret or HQ; locked until Overclock). Disabled entries say why (requires, limit, queue full, pop cap and which depot to build, brass, cooldown, doctrine taken, lab busy). Past 6 commands the card switches to 112x44 two-line buttons, so up to 12 fit.
- Whoever only watches sees the two panels beside the minimap once something is selected; until then one line says what the keys do.
- Turret placement shows the HQ / depot anchor rings (lime when the ghost is inside). A spot outside them says so.
- The queue shows research first. Cancel index 0 stops research (spec-v2 §8), so while a lab researches, its first training slot can't be cancelled from here.
- Every action goes through `GameScreen._submit` -> `Sim.submit`. Sim errors show their detail.

### Match setup and CLI

- Match setup: Rules = Depth (v2) (default, first in the list) or Rush (v1, the original rules). Rush lists only v1 maps (v2 maps are filtered out). v2 offers District Two / Canal Cross / Long Haul / Pool by seed and builds `{"ruleset": "v2", "map": <name>|"pool"}`.
- `godot --path game -- --play|--spectate --ruleset=v2 [--map=<name|path|pool>]`.
- Map sizes 64, 72 and 80 (and test_small 32) work: camera bounds, minimap, fog, city blocks, lightmap. Street lamps skip the 3x3 around each mast.

### Checks

```sh
godot --path game -s res://ui/dev/render_test_v2.gd -- --out=<dir> [--swap] [--map=district_two]      # view dicts, no sim
godot --path game -s res://ui/dev/render_test_v2_sim.gd -- --out=<dir> [--swap] [--map=canal_cross]   # real v2 sim
godot --path game --resolution 1600x900 -- --play --ruleset=v2 --v2-ui-check=<dir>                      # Hackers HUD
godot --path game --resolution 1600x900 -- --play --ruleset=v2 --f0=suits --f1=hackers --v2-ui-check=<dir>
godot --headless --path game -s res://ui/dev/audio_audit.gd                                            # covers the v2 ids
```

- `render_test_v2_sim.gd` debug-spawns every v2 type for both factions, researches the doctrines in a pre-roll, then runs a fight, a jam, a sweep, a research and a mast win (rules override `victory_ticks` 600). It fails unless every v2 event type and a shot from every armed type came out of the sim, every type built visible geometry, and `win_reason()` is `mast`.
- `--v2-ui-check` gives every command through clicks, hotkeys and card buttons (38 checks for Hackers, 40 for Suits).
