# Third-party assets

Every file under `game/assets/` listed in the asset log below comes from a third party; none of those was made by us or AI-generated. Generated assets are allowed (README asset policy) and are logged separately under "AI-generated". Third-party licences in use: CC0, CC-BY, CC-BY-SA, MIT, Apache-2.0, and OFL for fonts. Each pack keeps its original licence/readme file next to its files. Each licence was checked on the asset's own download page (date checked: 2026-12-06).

Logical ids → files: `game/ui/art_manifest.json`. Check it with:
`godot --headless --path game -s res://assets/tools/check_manifest.gd`

## Credits text (shown verbatim on the in-game credits screen)

<!-- CREDITS-BEGIN -->
```
NEON BRASS — THIRD-PARTY ASSETS

Graphics
  Kenney (www.kenney.nl) — Sci-fi RTS, Top-down Shooter, Top-down Tanks Remastered,
  Particle Pack, Smoke Particles, UI Pack (Sci-Fi), Cursor Pack, Game Icons — CC0 1.0
  Particle Pack filter templates: Indigo Ray, Craig Nisbet, Zoltan Erdokovy, Heliagon,
  ThreeDee, Killst4r and Tim2501
  ambientCG (ambientcg.com) — Asphalt 031, Concrete 034, Metal Plates 006
  surface textures — CC0 1.0
  Kenney (www.kenney.nl) — Space Kit, Mini Characters, City Kit (Commercial),
  City Kit (Industrial) 3D models — CC0 1.0

Fonts
  Orbitron — Matt McInerney & The Orbitron Project Authors — SIL Open Font License 1.1
  Audiowide — Brian J. Bonislawsky (Astigmatic) — SIL Open Font License 1.1
  Staatliches — Brian LaRossa, Erica Carras & The Staatliches Authors — SIL Open Font License 1.1
  Chakra Petch — Cadson Demak & The Chakra Petch Project Authors — SIL Open Font License 1.1
  JetBrains Mono — JetBrains & The JetBrains Mono Project Authors — SIL Open Font License 1.1
  Share Tech Mono — Carrois Type Design, Ralph du Carrois — SIL Open Font License 1.1
  Kenney Future — Kenney (www.kenney.nl) — CC0 1.0

Music
  "Neon Brass" and "Clockwork Brass" by Ray Deck
  "Act of War" and "Heart of Machine" by Alexandr Zhelanov
    (soundcloud.com/alexandr-zhelanov) — CC BY 3.0
  "Airship Battle Theme" by Joe Baxter-Webb — CC BY 4.0
  "Clockwork Jester" by Arold Valda — CC BY 4.0
  "Cyberpunk Moonlight Sonata" by Joth — CC0 1.0
  "Midnight Drive" by congusbongus — CC0 1.0
  One battle track — generated with OpenAI's sound model
  Music Jingles by Kenney (www.kenney.nl) — CC0 1.0

Sound effects
  "Light Machine Gun" by kuraiwolf (Nightshade Game Studios) — CC BY 4.0
  Kenney (www.kenney.nl) — Sci-fi Sounds, Impact Sounds, Interface Sounds, UI Audio,
  Digital Audio, Voiceover Pack — CC0 1.0
  rubberduck — 25 CC0 bang / firework SFX, 30 CC0 SFX loops — CC0 1.0
  thimras — Cannon fire, Cannon hit, Battle at sea — CC0 1.0
  Bart Kelsey — Steam release sounds, Steam whistle, Steam boiler loop — CC0 1.0
  Spring Spring — Steamboat Engine Sound — CC0 1.0
  Battle sounds — generated with OpenAI's sound model; the packs above are the earlier set

Ambience
  Soft rain — generated with OpenAI's sound model
  ylmir — Rain (loopable) — CC0 1.0
  tinyworlds — Scifi City Ambient Loop — CC0 1.0
  yd — Factory ambiance — CC0 1.0
  themightyglider — Electric Buzz — CC0 1.0

Licences: CC0 1.0 https://creativecommons.org/publicdomain/zero/1.0/
          CC BY 3.0 https://creativecommons.org/licenses/by/3.0/
          CC BY 4.0 https://creativecommons.org/licenses/by/4.0/
          SIL OFL 1.1 https://openfontlicense.org
Sources: kenney.nl, opengameart.org, ambientcg.com, github.com/google/fonts
Some audio was converted to Ogg Vorbis from MP3/FLAC/WAV sources; otherwise
unmodified.

Thank you to every artist who shares their work under open licences.
```
<!-- CREDITS-END -->

## Asset log

Paths are relative to `game/assets/`. One row per pack directory; every file in that directory comes from that pack and keeps its original file name.

| File path | Source URL | Author | Licence + licence URL | Attribution text | Notes |
|---|---|---|---|---|---|
| `units/kenney_scifi_rts/scifiUnit_*.png` (48) | https://kenney.nl/assets/sci-fi-rts | Kenney Vleugels (Kenney.nl) | CC0 1.0 — https://creativecommons.org/publicdomain/zero/1.0/ | "Sci-fi RTS by Kenney (kenney.nl), CC0" (optional) | 128 px Retina PNGs. Fixed 3/4 view, so they can't rotate. Kept as alternative units and icons. `License.txt` is included. |
| `buildings/kenney_scifi_rts/scifiStructure_*.png` (16) | https://kenney.nl/assets/sci-fi-rts | Kenney Vleugels | CC0 1.0 — https://creativecommons.org/publicdomain/zero/1.0/ | as above | HQ, barracks, factory, depot, turret, lamp, antenna. |
| `props/kenney_scifi_rts/scifiEnvironment_*.png` (20) | https://kenney.nl/assets/sci-fi-rts | Kenney Vleugels | CC0 1.0 — https://creativecommons.org/publicdomain/zero/1.0/ | as above | Orange ore rocks (05–07) are used as the brass nodes. |
| `units/kenney_topdown_shooter/*.png` (48) | https://kenney.nl/assets/top-down-shooter | Kenney Vleugels | CC0 1.0 — https://creativecommons.org/publicdomain/zero/1.0/ | "Top-down Shooter by Kenney (kenney.nl), CC0" (optional) | 8 characters × 6 poses. They face +X. Zombie dropped. |
| `terrain/kenney_topdown_shooter/tile_*.png` (127) | https://kenney.nl/assets/top-down-shooter | Kenney Vleugels | CC0 1.0 — https://creativecommons.org/publicdomain/zero/1.0/ | as above | Curated urban subset (asphalt, road markings, concrete, brick, grass, dirt, water, rooftops, debris) of 524 tiles. 64×64. |
| `units/kenney_topdown_tanks/*.png` | https://kenney.nl/assets/top-down-tanks-remastered | Kenney Vleugels | CC0 1.0 — https://creativecommons.org/publicdomain/zero/1.0/ | "Top-down Tanks Remastered by Kenney (kenney.nl), CC0" (optional) | Tank bodies and separate barrels (turrets), plus track decals. They face −Y. |
| `vfx/kenney_topdown_tanks/*.png` | https://kenney.nl/assets/top-down-tanks-remastered | Kenney Vleugels | CC0 1.0 — https://creativecommons.org/publicdomain/zero/1.0/ | as above | 5-frame explosion and smoke flipbooks, muzzle shots, bullets, oil spills. |
| `props/kenney_topdown_tanks/*.png` | https://kenney.nl/assets/top-down-tanks-remastered | Kenney Vleugels | CC0 1.0 — https://creativecommons.org/publicdomain/zero/1.0/ | as above | Crates, barrels, sandbags, barricades, fences, wires. |
| `vfx/kenney_particle_pack/*.png` (47) | https://kenney.nl/assets/particle-pack | Kenney Vleugels; filter templates by Indigo Ray, Craig Nisbet, Zoltan Erdokovy, Heliagon, ThreeDee, Killst4r, Tim2501 (per pack licence file) | CC0 1.0 — https://creativecommons.org/publicdomain/zero/1.0/ | optional | 512 px greyscale-on-alpha particles: sparks, glow, flare, rings, muzzle, smoke, scorch, tracer, fire. The transparent variants were kept. |
| `vfx/kenney_smoke_particles/*.png` (36) | https://kenney.nl/assets/smoke-particles | Kenney Vleugels | CC0 1.0 — https://creativecommons.org/publicdomain/zero/1.0/ | optional | 9 frames each of explosion, flash, white puff (steam) and black smoke. "Fart" set dropped. |
| `ui/kenney_ui_scifi/{grey,green,yellow,extra}/*.png` | https://kenney.nl/assets/ui-pack-sci-fi | Kenney Vleugels | CC0 1.0 — https://creativecommons.org/publicdomain/zero/1.0/ | optional | Panels, buttons, bars and crosshairs. Green = Hackers, yellow = Suits, grey = neutral. Blue and red dropped. |
| `ui/kenney_cursors/*.png` (32) | https://kenney.nl/assets/cursor-pack | Kenney Vleugels | CC0 1.0 — https://creativecommons.org/publicdomain/zero/1.0/ | optional | Outline 32 px cursors: pointer, target, hand, build, gather, edge-scroll, busy, forbidden. |
| `ui/kenney_game_icons/*.png` | https://kenney.nl/assets/game-icons | Kenney Vleugels | CC0 1.0 — https://creativecommons.org/publicdomain/zero/1.0/ | optional | White 1x icon set (menu, media, settings, warning). |
| `terrain/ambientcg/{Asphalt031,Concrete034,MetalPlates006}_1K-JPG_*.jpg` (7) | https://ambientcg.com/view?id=Asphalt031 , https://ambientcg.com/view?id=Concrete034 , https://ambientcg.com/view?id=MetalPlates006 | Lennart Demes (ambientCG) | CC0 1.0 — https://creativecommons.org/publicdomain/zero/1.0/ | not required | 1K JPG maps, unmodified: Color + NormalGL for all three, Roughness for the asphalt. Sampled in world space by `render/shaders/ground.gdshader` (road, sidewalk) and `tower.gdshaderinc` (walls, roofs, Suits HQ glass). Imported VRAM-compressed with mipmaps; normal maps flagged as normal maps. `SOURCE.txt` holds URLs and licence (checked 2026-12-07). |
| `models/kenney_space_kit/*.glb` (18) | https://kenney.nl/assets/space-kit | Kenney Vleugels (Kenney.nl) | CC0 1.0 — https://creativecommons.org/publicdomain/zero/1.0/ | "Space Kit by Kenney (kenney.nl), CC0" (optional) | Space Kit 2.0, GLB files unmodified. Faction buildings (hangars, glass dome, dishes, chimneys), hover-tank hulls + turrets, brass-node crystal rocks. Flat named materials (`metal`, `metalDark`, `dark`, `metalRed`); the game recolours them per faction and puts the team colour on `metalRed` at runtime (`render/models.gd`). `License.txt` is included. Checked 2026-12-07. |
| `models/kenney_mini_characters/*.glb` (5) + `Textures/colormap.png` | https://kenney.nl/assets/mini-characters | Kenney Vleugels | CC0 1.0 — https://creativecommons.org/publicdomain/zero/1.0/ | optional | Mini Characters 2.0. Skinned characters with idle/walk/interact/shoot clips: workers (`character-worker`, `character-robot`), infantry (`character-raider`, `character-male-e`) and the blaster (`weapon-shooter`). Unmodified. `License.txt` is included. Checked 2026-12-07. |
| `models/kenney_city_kit_commercial/*.glb` (35) + `Textures/colormap.png` | https://kenney.nl/assets/city-kit-commercial | Kenney Vleugels | CC0 1.0 — https://creativecommons.org/publicdomain/zero/1.0/ | optional | City Kit (Commercial) 2.1. City blocks (`building-a..n`), skyline (`building-skyscraper-a..e`, `low-detail-building-*`) and the Suits HQ tower. Drawn with our night shader (`render/kit/kit_night.gdshaderinc`), which samples the pack colormap. Unmodified. `License.txt` is included. Checked 2026-12-07. |
| `models/kenney_city_kit_industrial/*.glb` (20) + `Textures/colormap.png` | https://kenney.nl/assets/city-kit-industrial | Kenney Vleugels | CC0 1.0 — https://creativecommons.org/publicdomain/zero/1.0/ | optional | City Kit (Industrial) 2.0. Larger city-block lots (`building-a..t`). Unmodified. `License.txt` is included. Checked 2026-12-07. |
| `fonts/kenney_fonts/Kenney Future*.ttf` | https://kenney.nl/assets/ui-pack-sci-fi (bundled font) | Kenney Vleugels | CC0 1.0 — https://creativecommons.org/publicdomain/zero/1.0/ | optional | UI font that matches the panels. |
| `fonts/orbitron/Orbitron-wght.ttf` | https://github.com/google/fonts/tree/main/ofl/orbitron (upstream https://github.com/theleagueof/orbitron) | Matt McInerney / The Orbitron Project Authors | SIL OFL 1.1 — https://openfontlicense.org | "Orbitron, Copyright 2018 The Orbitron Project Authors, SIL OFL 1.1" | Display font (no longer the body font; see Chakra Petch). A variable font (wght 400–900). The file was renamed from `Orbitron[wght].ttf`; the font data is unmodified. `OFL.txt` is included. |
| `fonts/audiowide/Audiowide-Regular.ttf` | https://github.com/google/fonts/tree/main/ofl/audiowide | Brian J. Bonislawsky DBA Astigmatic (AOETI) | SIL OFL 1.1 — https://openfontlicense.org | "Audiowide, Copyright (c) 2012 Astigmatic, SIL OFL 1.1" | Alternative display font for titles and the logo. `OFL.txt` is included. |
| `fonts/staatliches/Staatliches-Regular.ttf` | https://github.com/google/fonts/tree/main/ofl/staatliches | The Staatliches Authors (Brian LaRossa, Erica Carras) | SIL OFL 1.1 — https://openfontlicense.org | "Copyright 2018 The Staatliches Authors (https://github.com/googlefonts/staatliches), SIL OFL 1.1" | Title, menu entries and end of a match in the new look. `OFL.txt` is included. |
| `fonts/sharetechmono/ShareTechMono-Regular.ttf` | https://github.com/google/fonts/tree/main/ofl/sharetechmono | Carrois Type Design, Ralph du Carrois | SIL OFL 1.1 — https://openfontlicense.org | "Share Tech Mono, Copyright (c) 2012 Carrois Type Design, SIL OFL 1.1" | Former mono font (now `font.mono_alt`; JetBrains Mono replaced it). `OFL.txt` is included. |
| `fonts/chakrapetch/ChakraPetch-{Medium,SemiBold}.ttf` | https://github.com/google/fonts/tree/main/ofl/chakrapetch (upstream https://github.com/m4rc1e/Chakra-Petch) | Cadson Demak / The Chakra Petch Project Authors | SIL OFL 1.1 — https://openfontlicense.org | "Chakra Petch, Copyright 2018 The Chakra Petch Project Authors, SIL OFL 1.1" | Body font for labels, buttons, HUD and tooltips (Medium 500; SemiBold 600 for emphasis). Unmodified files. `OFL.txt` is included. Checked 2026-12-07. |
| `fonts/jetbrainsmono/JetBrainsMono-wght.ttf` | https://github.com/google/fonts/tree/main/ofl/jetbrainsmono (upstream https://github.com/JetBrains/JetBrainsMono) | JetBrains / The JetBrains Mono Project Authors | SIL OFL 1.1 — https://openfontlicense.org | "JetBrains Mono, Copyright 2020 The JetBrains Mono Project Authors, SIL OFL 1.1" | Mono font for credits, thinking panel and logs. A variable font (wght 100–800). The file was renamed from `JetBrainsMono[wght].ttf`; the font data is unmodified. `OFL.txt` is included. Checked 2026-12-07. |
| `audio/sfx/kenney_scifi_sounds/*.ogg` | https://kenney.nl/assets/sci-fi-sounds | Kenney Vleugels | CC0 1.0 — https://creativecommons.org/publicdomain/zero/1.0/ | "Sci-fi Sounds by Kenney (kenney.nl), CC0" (optional) | Explosions, engines, metal impacts, thrusters (used as the steam placeholder), computer noise. A subset was kept. |
| `audio/sfx/kenney_impact_sounds/*.ogg` | https://kenney.nl/assets/impact-sounds | Kenney Vleugels | CC0 1.0 — https://creativecommons.org/publicdomain/zero/1.0/ | optional | Construction (mining/metal), hits, footsteps. A subset was kept. |
| `audio/sfx/kenney_interface_sounds/*.ogg` | https://kenney.nl/assets/interface-sounds | Kenney Vleugels | CC0 1.0 — https://creativecommons.org/publicdomain/zero/1.0/ | optional | UI confirm, error, select and glitch sounds. A subset was kept. |
| `audio/sfx/kenney_ui_audio/*.ogg` | https://kenney.nl/assets/ui-audio | Kenney Vleugels | CC0 1.0 — https://creativecommons.org/publicdomain/zero/1.0/ | optional | UI click, rollover and switch sounds. |
| `audio/sfx/kenney_digital_audio/*.ogg` | https://kenney.nl/assets/digital-audio | Kenney Vleugels | CC0 1.0 — https://creativecommons.org/publicdomain/zero/1.0/ | optional | Power-ups (build/train done) and zaps (EMP). |
| `audio/sfx/kenney_voiceover/{male,female}/*.ogg` | https://kenney.nl/assets/voiceover-pack | Kenney Vleugels | CC0 1.0 — https://creativecommons.org/publicdomain/zero/1.0/ | optional | Unit acknowledgements and the announcer. Female voice = Hackers, male = Suits. |
| `audio/music/kenney_music_jingles/*.ogg` | https://kenney.nl/assets/music-jingles | Kenney Vleugels | CC0 1.0 — https://creativecommons.org/publicdomain/zero/1.0/ | optional | Victory and defeat stingers. |

| `audio/sfx/oga_rubberduck_bangs/*.ogg` (12) | https://opengameart.org/content/25-cc0-bang-firework-sfx | rubberduck | CC0 1.0 — https://creativecommons.org/publicdomain/zero/1.0/ | not required | Author recorded them from fireworks. Includes `shot_*` (gunfire), `cannon_*` (tank gun) and `bang_*`. Original OGGs, a subset of 25. |
| `audio/sfx/oga_rubberduck_loops/*.ogg` (10) | https://opengameart.org/content/30-cc0-sfx-loops | rubberduck | CC0 1.0 — https://creativecommons.org/publicdomain/zero/1.0/ | not required | Machine, pump, alarm and boiling-water loops. Original OGGs, a subset of 30. |
| `audio/sfx/oga_thimras_cannon/*.ogg` (4) | https://opengameart.org/content/cannon-fire , https://opengameart.org/content/cannon-hit , https://opengameart.org/content/battle-at-sea | thimras | CC0 1.0 — https://creativecommons.org/publicdomain/zero/1.0/ | not required | Heavy cannon fire, hits and a miss. Original OGGs. |
| `audio/sfx/oga_kuraiwolf_lmg/lmg_fire01.ogg` | https://opengameart.org/content/light-machine-gun | kuraiwolf (Nightshade Game Studios) | CC-BY 4.0 — https://creativecommons.org/licenses/by/4.0/ | **Required:** "Light Machine Gun" by kuraiwolf, CC BY 4.0 | Converted from MP3 to mono Ogg Vorbis. |
| `audio/sfx/oga_bart_steam/*.ogg` (7) | https://opengameart.org/content/steam-release-sounds , https://opengameart.org/content/steam-whistle , https://opengameart.org/content/steam-boiler-sound-loop | Bart Kelsey (bart) | CC0 1.0 — https://creativecommons.org/publicdomain/zero/1.0/ | not required | WAV files converted to Ogg Vorbis. The hisses and whistle were downmixed to mono. `steam_boiler_loop.ogg` = `generator_loop.wav`. |
| `audio/sfx/oga_spring_steamboat/steamboat_engine.ogg` | https://opengameart.org/content/steamboat-engine-sound | Spring Spring | CC0 1.0 — https://creativecommons.org/publicdomain/zero/1.0/ | appreciated: "Spring Spring" | WAV converted to Ogg Vorbis. Steam engine loop for tanks. |
| `audio/ambience/oga_ylmir_rain/rain_{1..4}.ogg` | https://opengameart.org/content/rain-loopable | ylmir | CC0 1.0 — https://creativecommons.org/publicdomain/zero/1.0/ | not required | Original OGGs (`1.ogg`..`4.ogg`), renamed. Looped in the import settings. |
| `audio/ambience/oga_tinyworlds_city/busy_cyberworld.ogg` | https://opengameart.org/content/scifi-city-ambient-loop | tinyworlds | CC0 1.0 — https://creativecommons.org/publicdomain/zero/1.0/ | not required | City hum bed. |
| `audio/ambience/oga_yd_factory/factory_ambiance.ogg` | https://opengameart.org/content/factory-ambiance | yd | CC0 1.0 — https://creativecommons.org/publicdomain/zero/1.0/ | not required | Original file `Factory.ogg`. |
| `audio/ambience/oga_themightyglider_buzz/electric_buzz.ogg` | https://opengameart.org/content/electric-buzz | themightyglider | CC0 1.0 — https://creativecommons.org/publicdomain/zero/1.0/ | not required | Original file `buzz_0.ogg`. Used as the neon buzz. |
| `audio/music/oga_joth/cyberpunk_moonlight_sonata.ogg` | https://opengameart.org/content/cyberpunk-moonlight-sonata | Joth | CC0 1.0 — https://creativecommons.org/publicdomain/zero/1.0/ | appreciated: "Joth" | Menu music. Arrangement of Beethoven (public-domain composition). MP3 (v2) converted to Ogg Vorbis. |
| `audio/music/oga_alexandr_zhelanov/{act_of_war,heart_of_machine}.ogg` | https://opengameart.org/content/act-of-war , https://opengameart.org/content/heart-of-machine | Alexandr Zhelanov | CC-BY 3.0 — https://creativecommons.org/licenses/by/3.0/ | **Required:** "Music by Alexandr Zhelanov, https://soundcloud.com/alexandr-zhelanov" | Battle music. Original OGGs, renamed. |
| `audio/music/oga_joebaxterwebb/airship_battle_theme.ogg` | https://opengameart.org/content/airship-battle-theme | Joe Baxter-Webb (joebaxterwebb) | CC-BY 4.0 — https://creativecommons.org/licenses/by/4.0/ | **Required:** "Airship Battle Theme" by Joe Baxter-Webb, CC BY 4.0 | Steampunk battle track. MP3 converted to Ogg Vorbis. |
| `audio/music/oga_arold_valda/clockwork_jester.ogg` | https://opengameart.org/content/clockwork-jester | Arold Valda (aroldv) | CC-BY 4.0 — https://creativecommons.org/licenses/by/4.0/ | **Required:** Music: "Clockwork Jester" by Arold Valda. Licensed under CC BY 4.0. | Alternative menu track. FLAC converted to Ogg Vorbis. |
| `audio/music/oga_congusbongus/midnight_drive.ogg` | https://opengameart.org/content/midnight-drive | congusbongus | CC0 1.0 — https://creativecommons.org/publicdomain/zero/1.0/ | not required | Synthwave track for spectate mode. Original OGG. |

The OGA folders hold a `SOURCE.txt` with the URL, author and licence, because single-file downloads ship without a licence file. Conversions used ffmpeg (decode) and libsndfile (Ogg Vorbis encode). Nothing was trimmed. Loudness and content are unchanged, except that peaks were normalised only where they exceeded 0 dBFS. Music, ambience and engine loops have `loop=true` set in their `.import` files.

`game/assets/tools/check_manifest.gd` is our own code (a validator), not an asset.

## AI-generated

Assets generated or made by us. One row per file (or per folder of files from one prompt).

**Licence:** the files in this section and the models under "Self-made models (Blender scripts)" are the team's own AI-generated art. They are released under CC-BY 4.0 — https://creativecommons.org/licenses/by/4.0/ — attributed to The Neon Brass authors. Attribution text: "Neon Brass art by The Neon Brass authors, CC-BY 4.0". The generator scripts are code, under the MIT licence.

The `docs/concept/` set itself is art-direction reference only. Files made from it that ship in the game are listed one per row under "In-game files derived from the concept art".

| File path | Tool / provider and model | Date | Prompt (or prompt file) | Generated by |
|---|---|---|---|---|
| `audio/music/ray_deck/{neon_brass_a,neon_brass_b,clockwork_brass}.ogg` | Suno (model/version not recorded; made on Ray Deck's paid plan) — "Neon Brass" instrumental and "Neon Brass" with vocals (the vocal version plays outside matches) and "Clockwork Brass" instrumental (the in-match music); converted from .m4a (Opus) to Ogg Vorbis with +0.7 to +1.2 dB gain to about -14.2 LUFS, details in `SOURCE.txt`. **Licence: MIT, by Ray Deck** (not the CC-BY of this section): he granted it in the team Telegram group on 2026-12-20 (02:38 UTC), see `SOURCE.txt` and CREDITS.md | 2026-12-17 | not provided | Ray Deck (shared in the team Telegram group) |
| `audio/music/neon_brass_generated/battle_brass.ogg` | OpenAI's sound model, through the Sound plugin in Codex, on a ChatGPT plan; cut to loop and levelled to -14 LUFS. Generated, not performed by a person. It opens every match, and "Clockwork Brass" follows | 2026-12-24 | `audio/music/neon_brass_generated/PROMPT.md` | Claude for Ray Deck |
| `audio/ambience/neon_brass_generated/rain_soft.ogg` | OpenAI's sound model, through the Sound plugin (`audiogen` 1.0.24) in Codex, on a ChatGPT plan; cut to a loop without a seam, evened out and levelled by `game/assets/tools/sound/make_loop.py`. Generated, not recorded or performed by a person. Heard while it rains in a match, unless "Sound of rain" is off in the settings | 2026-12-23, cut 2026-12-24 | `game/assets/tools/sound/PROMPTS.md`, "Rain" | Claude (Opus 5.6) for Ray Deck |
| `audio/sfx/neon_brass_generated/{laser_*,gunfire_*,hit_metal_*,hit_heavy_*,cannon_*,emp_*,bang_*,explosion_*,explosion_big_*,train_done_*,build_done_*,gather_*,deposit_*,construction_*,sweep_*,mast_horn_*}.ogg` | OpenAI's sound model, through the Sound plugin (`audiogen` 1.0.24; it does not name the model's version) in Codex 0.180.0, on a ChatGPT plan. Cut into takes, filtered, levelled and converted to Ogg Vorbis by `game/assets/tools/sound/make_set.py`; `explosion`, `emp`, `laser`, `gunfire` and one `gather` are two recordings each, laid over each other. Generated, not recorded or performed by a person. The earlier sounds play instead when "New battle sounds" is off in the settings | 2026-12-23 and 2026-12-24 | `game/assets/tools/sound/PROMPTS.md` | Claude (Opus 5.6) for Ray Deck |
| `audio/sfx/neon_brass_generated/{bomb_hit_*,airship_ignite_*,airship_fall_*,airship_crash_*,torch_*,shears_*,crusher_*,slinger_*,grab_*,seat_out_*,airship_engine_suits,airship_fire_loop,crawler_loop,saw_loop}.ogg` | As the row above: OpenAI's sound model, Sound plugin (`audiogen` 1.0.24) in Codex 0.180.0; cut, levelled and, for the four loops, blended end into start by `game/assets/tools/sound/make_set.py`. Generated, not recorded or performed by a person | 2026-12-23 | `game/assets/tools/sound/PROMPTS.md` (Airships, The Breakers) | Claude (Opus 5.6) for Ray Deck |
| `docs/concept/paintover_fight.jpg`, `docs/concept/paintover_base.jpg` | ElevenLabs Creative, `gemini-3-pro-image` (Nano Banana Pro), image-to-image from the game screenshots `docs/concept/before_fight.jpg` / `before_base.jpg` | 2026-12-08 | `docs/concept/PROMPTS.md` | Claude (Opus 5.5) for Akshay Rakheja |
| `docs/concept/keyart_battle.jpg`, `hackers_units.jpg`, `suits_units.jpg`, `hackers_buildings.jpg`, `suits_buildings.jpg`, `props.jpg`, `neon_signs.jpg`, `ground_cobble.jpg`, `ground_road.jpg`, `portrait_hackers.jpg`, `portrait_suits.jpg` | Treg → reAPI, `gemini-3-pro-image-preview` (Nano Banana Pro), text-to-image | 2026-12-08 | `docs/concept/PROMPTS.md` (with task ids) | Claude (Opus 5.5) for Akshay Rakheja |
| `docs/concept/fight_motion.mp4` | Treg → MiniMax, `MiniMax-Hailuo-2.3`, image-to-video from `paintover_fight.jpg` | 2026-12-08 | `docs/concept/PROMPTS.md` | Claude (Opus 5.5) for Akshay Rakheja |
| `docs/concept/seats/{breakers,lamplighters,caravan}.jpg` | OpenAI image generation through Codex CLI 0.177.4 (the tool does not name the image model), text-to-image, 1672 x 941, scaled to 1100 pixels wide and saved as JPEG | 2026-12-23 | `docs/concept/PROMPTS.md`, "Three ideas for a third faction" | Claude (Opus 5.6) for Ray Deck |
| `docs/concept/seats/map_{roundhouse,tripod,turbine,both_banks}.png` | drawn by a script from the map files in `game/data/maps/` | 2026-12-23 | none: not generated by a model | Claude (Opus 5.6) for Ray Deck |
| `docs/concept/look2/dividend_alight.jpg` | OpenAI's GPT image model through Codex CLI 0.177.4, from two pictures of our own: a frame of the game in its new look and `art/sources/airship_suits.webp` | 2026-12-23 | `docs/concept/look2/prompts/dividend_alight.txt` | Claude (Opus 5.6) for Ray Deck |

### The new look (`docs/concept/look2/`, `art/sources/`)

Prompts are files in the repository. Neither tool says which version of its image model it used, so the tool and its date are recorded instead.

| File path | Tool / provider and model | Date | Prompt (or prompt file) | Generated by |
|---|---|---|---|---|
| `docs/concept/look2/{a_foundry,b_enamel,c_oilstorm}_gpt.jpg` | OpenAI's GPT image model through Codex CLI 0.177.4, edited from `today_fight.jpg`, a capture of our own game | 2026-12-23 | `docs/concept/look2/prompts/_common.txt` followed by the file of the same name | Claude (Opus 5.6) for Ray Deck |
| `docs/concept/look2/{a_foundry,b_enamel,c_oilstorm}_gemini.jpg` | Google's Gemini image model (Nano Banana) through Antigravity CLI, edited from the same capture | 2026-12-23 | the same prompts | Claude (Opus 5.6) for Ray Deck |
| `docs/concept/look2/dividend_alight.jpg` | OpenAI's GPT image model through Codex CLI 0.177.4, from two pictures of our own: a frame of the game in its new look and `art/sources/airship_suits.webp` | 2026-12-23 | `docs/concept/look2/prompts/dividend_alight.txt` | Claude (Opus 5.6) for Ray Deck |
| `docs/concept/look3/{dividend,moonshiner,hackers,suits}_gpt.jpg` | OpenAI's GPT image model through Codex CLI 0.177.4 (`art/concept.sh`); `hackers` and `suits` with `docs/concept/seats/breakers.jpg` as reference | 2026-12-23 | `docs/concept/look3/prompts/` (the file with the same name) | Claude (Opus 5.6) for Ray Deck |
| `docs/concept/look3/{hackers,suits}_gemini.jpg` | Google's Gemini image model (Nano Banana) through Antigravity CLI, same reference | 2026-12-23 | the same prompts | Claude (Opus 5.6) for Ray Deck |
| `docs/concept/look4/*.webp` | Google's Gemini image model (Nano Banana) through Antigravity CLI (`art/sheets.py`); the reference pictures are pasted together from `art/sources`, `docs/concept/seats` and captures of our own game | 2026-12-24 | `docs/concept/look4/prompts.json` (the entry with the file's name without its last letter, followed by the common part of its kind) | Claude (Opus 5.6) for Ray Deck |
| `docs/concept/seats/{breakers,lamplighters,caravan}.jpg` | the pictures of the three new sides from the branch `rhdeck/breakers`, unchanged, used as references | 2026-12-23 | in the row of that branch | Claude (Opus 5.6) for Ray Deck |
| `art/sources/*.webp` | OpenAI's GPT image model through Codex CLI 0.177.4 (`art/picture.sh`) | 2026-12-23, 2026-12-24 | `art/set.json` (the entry with the file's name; "like" names the picture given as reference) followed by `art/style.md` | Claude (Opus 5.6) for Ray Deck |
| `game/assets/models/foundry/<building>.glb` with `_color`, `_mask`, `_relief.webp` (`city_a` to `city_e`) | Our own forms, built by `art/building.py`; their surface is the two source pictures `<building>_roof` and `<building>_front` | 2026-12-23 | `art/set.json` (`forms`) | Claude (Opus 5.6) for Ray Deck |
| `game/assets/models/foundry/landmark_{clock,crane,gasholder,station}.glb` and shared `landmark_{color,mask,relief}.webp` | Original geometry, clock faces, steel and glass drawn in code with surface details from the existing `art/sources/city_*` and `brass_plate.webp` drawings. No new image generation. | 2026-12-29 | `art/landmark.py` | Neon Brass project (MIT) |
| `game/assets/models/foundry/<building>.glb` with `_color`, `_mask`, `_relief.webp` (`hq_*`, `barracks_hackers`, and `barracks_*`, `factory_*`, `lab_*`, `depot_*` of the Lamplighters and the Caravan) | Our own forms, built by `art/stage.py`; their surface is the source picture of the same name | 2026-12-23, 2026-12-24 | `art/set.json` (`stage`, `forms`) | Claude (Opus 5.6) for Ray Deck |
| `game/assets/models/foundry/rifle_*.glb` with `_color`, `_mask.webp` | Our own form, built by `art/gun.py` from the source picture of the same name | 2026-12-23 | `art/set.json` | Claude (Opus 5.6) for Ray Deck |
| `game/assets/models/foundry/<thing>.glb` with `_color`, `_mask.webp` (soldiers, workers, vehicles, props) | Form from the source picture with Microsoft's TRELLIS image-large (MIT, https://github.com/microsoft/TRELLIS), which sees through Meta's DINOv2 (Apache 2.0), run on a Mac; then thinned, painted with the source pictures and, for people, given a skeleton and moves by `art/model.py` and `art/person.py` | 2026-12-23, 2026-12-24 | `art/sources/<thing>.webp` and `<thing>_back.webp` | Claude (Opus 5.6) for Ray Deck |
| `game/assets/models/foundry/airship_suits.glb`, `airship_hackers.glb`, `airship_caravan.glb` with `_color`, `_mask.webp` | Our own form, built by `art/airship.py`; its surface is the source pictures `<ship>_top` and `<ship>_flank` | 2026-12-23, 2026-12-24 | `art/set.json` | Claude (Opus 5.6) for Ray Deck |
| Revised `game/assets/models/foundry/{airship_suits,airship_hackers,airship_caravan}.glb` with existing `_color` and `_mask.webp` | `art/airship.py`: fuller armored envelopes for Suits and Hackers, flank plates, an armored sponson platform and four added twin-barrel side turrets per ship; source drawings and faction masks remain the existing top/flank images. 7,210 / 6,374 / 6,942 triangles, respectively; no new image or third-party asset | 2027-01-01 | `art/set.json` and existing `art/sources/airship_*_{top,flank}.webp` | Codex (GPT-6 Luna) for Ray Deck |
| `game/assets/models/foundry/mast.glb` with `_color`, `_mask.webp` | Our own form, built by `art/mast.py`; its surface is the source picture `mast`, a sheet of its parts | 2026-12-24 | `art/set.json` | Claude (Opus 5.6) for Ray Deck |
| `game/assets/models/foundry/brass_node.glb` with `_color`, `_mask.webp` | Our own form, built by `art/ore.py`; its surface is cut from the source picture `brass_node` | 2026-12-23 | `art/set.json` | Claude (Opus 5.6) for Ray Deck |
| `game/assets/ui/foundry/{title_street,end_street,title_airship,brass_plate,ui_frame,ui_plate}.webp`, `*_sky.webp` | The source pictures of the same names (OpenAI's GPT image model, see `art/sources/*.webp`), cut by `art/page.py`; `_sky` is a mask worked out from the picture. No picture carries words: they are set as text | 2026-12-24 | `art/set.json` | Claude (Opus 5.6) for Ray Deck |
| `game/assets/ui/foundry/portrait_{suits,hackers,breakers,lamplighters,caravan}.webp` | `docs/concept/look4/portrait_*_a.webp` (Google's Gemini image model, see that row), made smaller by `art/page.py` | 2026-12-24 | `docs/concept/look4/prompts.json` | Claude (Opus 5.6) for Ray Deck |
| `game/assets/ui/foundry/icon/<type>_<side>.webp` | Cut by `art/icons.py` from the source pictures of the same names (OpenAI's GPT image model, see `art/sources/*.webp`) | 2026-12-24 | `art/set.json` | Claude (Opus 5.6) for Ray Deck |
| `game/assets/ui/foundry/icon/sign_*.webp` | Cut by `art/icons.py` from `docs/concept/look4/icons_commands_a.webp` and `icons_signs_a.webp` (Google's Gemini image model, see that row) | 2026-12-24 | `docs/concept/look4/prompts.json` | Claude (Opus 5.6) for Ray Deck |
| `game/assets/ui/foundry/icon/sign_valve.webp` | A pressure gauge for the valve button, drawn as shapes in `art/valve.svg` (`rsvg-convert -w 168 -h 168 art/valve.svg`, then to webp); no image model and no picture of anybody else | 2026-12-29 | the drawing itself | Claude (Opus 5.6) for Ray Deck |
| `game/assets/ui/foundry/cursor/*.png` | Mouse cursors, drawn by the script `art/cursors.py` from shapes written in it; no image model and no picture of anybody else | 2026-12-26 | the script itself | Claude (Opus 5.6) for Ray Deck |
| `game/assets/terrain/foundry/{street,pavement,far_city}.webp`, `{street,pavement}_relief.webp` | `art/surface.py` from the source pictures of the same names: made to repeat, evened out, relief worked out from brightness | 2026-12-23 | `art/set.json` | Claude (Opus 5.6) for Ray Deck |

### In-game files derived from the concept art

Each file below ships in the game. All were made from a `docs/concept/` image by local processing only (Pillow, NumPy, SciPy; scripts in `game/assets/tools/concept/`), with no further generation. The source images came from Treg → reAPI, `gemini-3-pro-image-preview` (Nano Banana Pro), text-to-image, 2026-12-08, prompts in `docs/concept/PROMPTS.md`, generated by Claude (Opus 5.5) for Akshay Rakheja.

| File path | Source concept file | Processing | Original provider / model | Date (source / processed) | Generated by / processed by |
|---|---|---|---|---|---|
| `game/assets/terrain/neon_brass_concept/ground_cobble.jpg` | `docs/concept/ground_cobble.jpg` | `ground_tiles.py`: brass grate replaced with setts copied from two rows below; cropped to 7 sett periods and cross-faded to loop; low-frequency lighting flattened; softened (1.6 px blur), contrast eased, highlights cut to a quarter and grout to two thirds of their depth so it reads as worn cobble; stored as a mid-grey detail map; 2048 → 1024 px | Treg → reAPI, `gemini-3-pro-image-preview` | 2026-12-08 / 2026-12-08 | Claude (Opus 5.5) / Claude (Fable 5.2), for Akshay Rakheja |
| `game/assets/terrain/neon_brass_concept/ground_road.jpg` | `docs/concept/ground_road.jpg` | `ground_tiles.py`: lane marks, tram rails and manhole cover painted out with shifted copies of the neighbouring asphalt; edges cropped and cross-faded to loop; lighting flattened; stored as a mid-grey detail map; 2048 → 1024 px | Treg → reAPI, `gemini-3-pro-image-preview` | 2026-12-08 / 2026-12-08 | Claude (Opus 5.5) / Claude (Fable 5.2), for Akshay Rakheja |
| `game/assets/props/neon_brass_concept/sign_gearworks.png` | `docs/concept/neon_signs.jpg` (GEARWORKS) | `cut_signs.py`: panel cropped from the sheet; alpha from a background key (largest blob after a morphological opening, holes filled) plus the soft glow next to the tubes; bracket, chains and cables removed; native sheet resolution, no resampling | | Treg → reAPI, `gemini-3-pro-image-preview` | 2026-12-08 / 2026-12-08 | Claude (Opus 5.5) / Claude (Fable 5.2), for Akshay Rakheja |
| `game/assets/props/neon_brass_concept/sign_steam_baths.png` | `docs/concept/neon_signs.jpg` (STEAM BATHS) | `cut_signs.py`: panel cropped from the sheet; alpha from a background key (largest blob after a morphological opening, holes filled) plus the soft glow next to the tubes; bracket, chains and cables removed; native sheet resolution, no resampling | | Treg → reAPI, `gemini-3-pro-image-preview` | 2026-12-08 / 2026-12-08 | Claude (Opus 5.5) / Claude (Fable 5.2), for Akshay Rakheja |
| `game/assets/props/neon_brass_concept/sign_brass_and_sons.png` | `docs/concept/neon_signs.jpg` (BRASS & SONS) | `cut_signs.py`: panel cropped from the sheet; real alpha cutout from a low background key with gaps closed; bracket, chain and cable stubs removed by opening; native sheet resolution, no resampling | | Treg → reAPI, `gemini-3-pro-image-preview` | 2026-12-08 / 2026-12-08 | Claude (Opus 5.5) / Claude (Fable 5.2), for Akshay Rakheja |
| `game/assets/props/neon_brass_concept/sign_noodles.png` | `docs/concept/neon_signs.jpg` (NOODLES) | `cut_signs.py`: panel cropped from the sheet; alpha from a background key (largest blob after a morphological opening, holes filled) plus the soft glow next to the tubes; bracket, chains and cables removed; native sheet resolution, no resampling | | Treg → reAPI, `gemini-3-pro-image-preview` | 2026-12-08 / 2026-12-08 | Claude (Opus 5.5) / Claude (Fable 5.2), for Akshay Rakheja |
| `game/assets/props/neon_brass_concept/sign_telegraph.png` | `docs/concept/neon_signs.jpg` (TELEGRAPH) | `cut_signs.py`: panel cropped from the sheet; alpha from a background key (largest blob after a morphological opening, holes filled) plus the soft glow next to the tubes; bracket, chains and cables removed; native sheet resolution, no resampling | | Treg → reAPI, `gemini-3-pro-image-preview` | 2026-12-08 / 2026-12-08 | Claude (Opus 5.5) / Claude (Fable 5.2), for Akshay Rakheja |
| `game/assets/props/neon_brass_concept/sign_boilers.png` | `docs/concept/neon_signs.jpg` (BOILERS) | `cut_signs.py`: panel cropped from the sheet; real alpha cutout from a low background key with gaps closed; bracket, chain and cable stubs removed by opening; native sheet resolution, no resampling | | Treg → reAPI, `gemini-3-pro-image-preview` | 2026-12-08 / 2026-12-08 | Claude (Opus 5.5) / Claude (Fable 5.2), for Akshay Rakheja |
| `game/assets/props/neon_brass_concept/sign_oil_24h.png` | `docs/concept/neon_signs.jpg` (OIL 24H) | `cut_signs.py`: panel cropped from the sheet; alpha from a background key (largest blob after a morphological opening, holes filled) plus the soft glow next to the tubes; bracket, chains and cables removed; native sheet resolution, no resampling | | Treg → reAPI, `gemini-3-pro-image-preview` | 2026-12-08 / 2026-12-08 | Claude (Opus 5.5) / Claude (Fable 5.2), for Akshay Rakheja |
| `game/assets/ui/neon_brass_concept/portrait_hackers.png` | `docs/concept/portrait_hackers.jpg` | `portraits.py`: square head-and-shoulders crop (130,70)-(930,870), Lanczos to 512 px. Not wired into the UI yet | | Treg → reAPI, `gemini-3-pro-image-preview` | 2026-12-08 / 2026-12-08 | Claude (Opus 5.5) / Claude (Fable 5.2), for Akshay Rakheja |
| `game/assets/ui/neon_brass_concept/portrait_suits.png` | `docs/concept/portrait_suits.jpg` | `portraits.py`: square crop inside the gear frame (102,90)-(922,910), Lanczos to 512 px. Not wired into the UI yet | | Treg → reAPI, `gemini-3-pro-image-preview` | 2026-12-08 / 2026-12-08 | Claude (Opus 5.5) / Claude (Fable 5.2), for Akshay Rakheja |

## Third-party code

Shader code adapted from, or written after the approach of, other MIT-licensed projects. No art, textures or models were taken from them.

| Where | From | Author / copyright | Licence |
|---|---|---|---|
| `game/render/shaders/post_ink.gdshader` (depth-jump ink outlines, height mist lit by a world light map), `game/render/shaders/post_film.gdshader` (vignette shape, grain), `game/render/look_post.gd` (lift / gain / saturation grade), `game/render/lightmap.gd` (idea of a CPU-baked world light + occlusion texture; no code copied), `game/render/battle_marks.gd` + `shaders/marks.gdshader` (idea of voronoi cracks under scorch marks, capped debris) | Hollowcore, https://github.com/kevintngo/hollowcore — `src/render/shaders.ts` (`POST_FRAG`), `src/world/lightmap.ts`, `src/render/scars.ts`, `src/render/debris.ts` | Copyright (c) 2026 Kevin Ngo | MIT |
| `voronoi()` in `game/render/shaders/marks.gdshader` | "Voronoi - distances", https://www.shadertoy.com/view/ldl3W8 | Copyright (c) 2013 Inigo Quilez | MIT |
| `hash12()` in `game/render/shaders/post_film.gdshader` | "Hash without Sine", https://www.shadertoy.com/view/4djSRW | Copyright (c) 2014 David Hoskins | MIT |

Hollowcore's own notices also credit MJP (bicubic sampling) and Krzysztof Narkowicz (ACES fit); neither is used here (tonemapping is Godot's filmic curve, sampling is bilinear).

MIT License, as it applies to the works above:

```
Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
```

## Rejected sources

| Source | Reason |
|---|---|
| https://opengameart.org/content/gunshots (kurt) | The page says CC0, but a comment on the page questions where the files came from ("If you found them on your computer and they are not your guns how do you know the license?"). Provenance is unclear. |
| https://opengameart.org/content/gunshot-sounds (tabasco) | The page says CC0, but `creativecommons.txt` inside the zip says CC-BY 3.0 © 2009 Vincent Sevedge. Both are allowed, but the mismatch plus long unedited recordings made it not worth it. Not used. |
| https://opengameart.org/content/t-t-free-cyberpunk-pack and `-pack-2` (tricksntraps / Alexander Ehlers) | The page licence is CC0, but the copyright notice says "Royalty free" / "Royalty Free Music". Royalty-free wording is excluded by project policy, so these were skipped to avoid ambiguity. |
| https://opengameart.org/content/futuristic-smg , /2-big-gun-shots (CC-BY-SA 3.0; the latter is also GPL) | Allowed, but not needed. We avoid share-alike when a CC0/CC-BY option exists. |
| https://opengameart.org/content/lines-of-code (CC-BY-SA 3.0) | Allowed, but not needed. We prefer CC0/CC-BY. |
| https://opengameart.org/content/7-mechanical-clicks-and-buzzes (CC0) | Ships as `.7z` and no extractor is available here. The Electric Buzz (CC0) was used instead. |
| https://opengameart.org/content/force-field-electric-hum | Fine (multi-licence CC-BY/SA), but redundant with Electric Buzz (CC0). |
| Kenney Roguelike Modern City / RPG Urban Pack (CC0) | Downloaded and inspected. They are 16 px pixel art, a style mismatch with the vector Kenney packs, so not used. |
| Kenney Top-down Tanks (original, CC0) | Superseded by Top-down Tanks Remastered. |
| Kenney Tower Defense (top-down) (CC0) | Inspected. The grass/sand tiles don't fit the urban look; not needed. |
| Quaternius Cyberpunk Game Kit / Sci-Fi Essentials Kit (CC0, https://quaternius.com) | Licence fine, but the downloads are Google Drive folders that refused automated download ("too many users have viewed or downloaded this file recently"). The Kenney kits above cover the same needs with a consistent style. |
| Kenney Blocky Characters, Car Kit, Tower Defense Kit, Blaster Kit (CC0) | Downloaded and inspected for units/props; not needed once Mini Characters and Space Kit were chosen. |
| Freesound.org | Not used. Full-quality downloads need an account/API key. Every gap was covered by CC0/CC-BY packs on OGA/Kenney instead. |
| Kevin MacLeod / incompetech | Not needed (OGA CC0/CC-BY tracks cover menu and battle). Its pages also use "royalty-free" wording, which we avoid per policy even though the licence is CC-BY 4.0. |

## Self-made models (Blender scripts)

**Licence:** CC-BY 4.0 — https://creativecommons.org/licenses/by/4.0/ — for the `.glb` models, attributed to The Neon Brass authors ("Neon Brass art by The Neon Brass authors, CC-BY 4.0"). The scripts are code, under the MIT licence. The motion-capture videos listed here are in-engine captures and are not covered by this line.

Made for this project by generator scripts: geometry is built from primitives in code, with flat named materials and no image textures. No third-party meshes and no generation calls. The concept sheets in `docs/concept/` (logged under "AI-generated") were looked at for silhouettes only; nothing is traced or projected from them. Re-running a script reproduces the same file. The Kenney kit models they replace stay on disk and in the manifest (`legacy`, `-- --look-off=models`).

| Path | Tool | Date | Notes | Made by |
|---|---|---|---|---|
| `game/assets/models/neon_brass/hq_hackers.glb` | Blender 5.3 bpy script, `game/assets/tools/blender/nb_models.py` (kit: `nb_kit.py`) | 2026-12-08 | Hackers HQ "Signal Den": brick exchange, lattice mast, four dishes, gear sign. Shape after `docs/concept/hackers_buildings.jpg`. 1522 triangles, 6 flat materials, no textures | Claude (Fable 5.2) for Akshay Rakheja |
| `game/assets/models/neon_brass/barracks_hackers.glb` | Blender 5.3 bpy script, `game/assets/tools/blender/nb_models.py` (kit: `nb_kit.py`) | 2026-12-08 | Hackers barracks "Rig Shop": corrugated shed, patched gable roof, neon eaves. After `hackers_buildings.jpg`. 592 triangles, 5 flat materials, no textures | Claude (Fable 5.2) for Akshay Rakheja |
| `game/assets/models/neon_brass/factory_hackers.glb` | Blender 5.3 bpy script, `game/assets/tools/blender/nb_models.py` (kit: `nb_kit.py`) | 2026-12-08 | Hackers factory "Boiler Garage": garage under a riveted boiler with three stacks. After `hackers_buildings.jpg`. 1054 triangles, 5 flat materials, no textures | Claude (Fable 5.2) for Akshay Rakheja |
| `game/assets/models/neon_brass/hq_suits.glb` | Blender 5.3 bpy script, `game/assets/tools/blender/nb_models.py` (kit: `nb_kit.py`) | 2026-12-08 | Suits HQ "Corporate Tower": stepped dark stone, brass inlay, gear seal, neon crown. After `docs/concept/suits_buildings.jpg`. 1244 triangles, 4 flat materials, no textures | Claude (Fable 5.2) for Akshay Rakheja |
| `game/assets/models/neon_brass/barracks_suits.glb` | Blender 5.3 bpy script, `game/assets/tools/blender/nb_models.py` (kit: `nb_kit.py`) | 2026-12-08 | Suits barracks "Security Lobby": bank block, revolving doors, searchlights, skylight. After `suits_buildings.jpg`. 1000 triangles, 5 flat materials, no textures | Claude (Fable 5.2) for Akshay Rakheja |
| `game/assets/models/neon_brass/factory_suits.glb` | Blender 5.3 bpy script, `game/assets/tools/blender/nb_models.py` (kit: `nb_kit.py`) | 2026-12-08 | Suits factory "Armour Works": brass press, gantry crane, three stacks. After `suits_buildings.jpg`. 1048 triangles, 4 flat materials, no textures | Claude (Fable 5.2) for Akshay Rakheja |
| `game/assets/models/neon_brass/brass_node.glb` | Blender 5.3 bpy script, `game/assets/tools/blender/nb_models.py` (kit: `nb_kit.py`) | 2026-12-08 | Brass ore node: boulders, brass seams, glowing crystals. After `docs/concept/props.jpg`. 484 triangles, 3 flat materials, no textures | Claude (Fable 5.2) for Akshay Rakheja |
| `game/assets/models/neon_brass/tank_hackers.glb` | Blender 5.3 bpy script, `game/assets/tools/blender/nb_models.py` (kit: `nb_kit.py`) | 2026-12-08 | Hackers tank "Rattletrap": boiler walker with a dish emitter; `Hull` and `Turret` nodes, `Muzzle` marker. After `docs/concept/hackers_units.jpg`. 714 triangles, 4 flat materials, no textures | Claude (Fable 5.2) for Akshay Rakheja |
| `game/assets/models/neon_brass/tank_suits.glb` | Blender 5.3 bpy script, `game/assets/tools/blender/nb_models.py` (kit: `nb_kit.py`) | 2026-12-08 | Suits tank "Brassback": brass tracked tank with twin guns; `Hull` and `Turret` nodes, `Muzzle` marker. After `docs/concept/suits_units.jpg`. 468 triangles, 3 flat materials, no textures | Claude (Fable 5.2) for Akshay Rakheja |
| `game/assets/tools/blender/nb_kit.py`, `nb_models.py` | Written for this project (Blender 5.3 bpy) | 2026-12-08 | Modelling kit and the model generator; `nb_models.stats.json` is its output (triangles, bounds, manifest `fit`) | Claude (Fable 5.2) for Akshay Rakheja |
| `game/assets/tools/blender/nb_manifest.py`, `nb_showcase.gd` | Written for this project (Python 3; Godot 4.7 script) | 2026-12-08 | Manifest sync from the stats file; dev viewer used for the close-up screenshots | Claude (Fable 5.2) for Akshay Rakheja |
| `game/assets/models/neon_brass/worker_hackers.glb` | Blender 5.3 bpy script, `game/assets/tools/blender/nb_characters.py` (kit: `nb_kit.py`) | 2026-12-08 | Hackers worker "Tinker": overalls, goggles, brass pack with a team lamp, wrench. After `docs/concept/hackers_units.jpg`. Clips idle, walk, work. 396 triangles, 7 bones, 2 materials (vertex colours + `team`), no textures | Claude (Fable 5.2) for Akshay Rakheja |
| `game/assets/models/neon_brass/worker_suits.glb` | Blender 5.3 bpy script, `game/assets/tools/blender/nb_characters.py` (kit: `nb_kit.py`) | 2026-12-08 | Suits worker "Clerk-Unit": black office robot, brass mask and gears, toolbox. After `docs/concept/suits_units.jpg`. Clips idle, walk, work. 694 triangles, 7 bones, 2 materials (vertex colours + `team`), no textures | Claude (Fable 5.2) for Akshay Rakheja |
| `game/assets/models/neon_brass/infantry_hackers.glb` | Blender 5.3 bpy script, `game/assets/tools/blender/nb_characters.py` (kit: `nb_kit.py`) | 2026-12-08 | Hackers infantry "Cutout": hooded scavenger with a long brass rifle. After `hackers_units.jpg`. Clips idle, walk, shoot. 346 triangles, 7 bones, 2 materials (vertex colours + `team`), no textures | Claude (Fable 5.2) for Akshay Rakheja |
| `game/assets/models/neon_brass/infantry_suits.glb` | Blender 5.3 bpy script, `game/assets/tools/blender/nb_characters.py` (kit: `nb_kit.py`) | 2026-12-08 | Suits infantry "Enforcer": long coat, brass helmet and pauldrons, heavy rifle. After `suits_units.jpg`. Clips idle, walk, shoot. 396 triangles, 7 bones, 2 materials (vertex colours + `team`), no textures | Claude (Fable 5.2) for Akshay Rakheja |
| `game/assets/tools/blender/nb_characters.py` | Written for this project (Blender 5.3 bpy) | 2026-12-08 | Character generator (rig, rigid skinning, clips); `nb_characters.stats.json` is its output | Claude (Fable 5.2) for Akshay Rakheja |
| `game/assets/models/neon_brass/tank_hackers.glb` (revised) | Blender 5.3 bpy script, `game/assets/tools/blender/nb_models.py` | 2026-12-08 | Follow-up: team-painted boiler band, dome crown, knee pads and toe caps (material `teampaint`). 810 triangles, 5 flat materials | Claude (Fable 5.2) for Akshay Rakheja |
| `game/assets/models/neon_brass/tank_suits.glb` (revised) | Blender 5.3 bpy script, `game/assets/tools/blender/nb_models.py` | 2026-12-08 | Follow-up: team-painted turret roof, glacis and fender tops (material `teampaint`). 524 triangles, 4 flat materials | Claude (Fable 5.2) for Akshay Rakheja |
| `game/assets/models/neon_brass/worker_hackers.glb`, `infantry_hackers.glb` (revised) | Blender 5.3 bpy script, `game/assets/tools/blender/nb_characters.py` | 2026-12-08 | Follow-up: warm vertex-colour palette (canvas, leather, khaki hood) in place of denim and near-black, so they do not read blue at night. Same geometry and clips | Claude (Fable 5.2) for Akshay Rakheja |
| `game/assets/models/neon_brass/worker_hackers.glb`, `worker_suits.glb`, `infantry_hackers.glb`, `infantry_suits.glb` (revised) | Blender 5.3 bpy script, `game/assets/tools/blender/nb_characters.py` | 2026-12-08 | Motion pass: clips keyed from frame 0 (no held frame at the loop), longer walk stride with a small bob, one-shot recoil clip; Tinker gets a yellow hard hat (408 triangles) | Claude (Fable 5.2) for Akshay Rakheja |
| `game/assets/models/neon_brass/tank_hackers.glb` (revised) | Blender 5.3 bpy script, `game/assets/tools/blender/nb_models.py` | 2026-12-08 | Legs split into `LegL` / `LegR` nodes pivoting at the hips, for the code-driven walk; smaller painted crown and toe caps. 810 triangles, 5 flat materials | Claude (Fable 5.2) for Akshay Rakheja |
| `game/assets/tools/blender/nb_motion.gd` | Written for this project (Godot 4.7 script) | 2026-12-08 | Dev motion test (duel, workers, tanks scenes) recorded with `--write-movie` | Claude (Fable 5.2) for Akshay Rakheja |
| `docs/screens/seats/{two_against_two,four_alone}.jpg` | the game itself, `scripts/play.sh --replay` of two bot matches, saved with `--screenshot` | 2026-12-24 | In-engine pictures of a match of two against two and one of four alone | own work |
| `docs/screens/airships/fall_and_crash.jpg` | the game itself, a staged scene (a Moonshiner shot down over the street), four frames put on one sheet with ffmpeg | 2026-12-24 | In-engine pictures: an airship on fire, over its ring, crashing, and its wreck | own work |
| `docs/screens/lamplighters/chain.jpg` | the game itself, a staged scene (three lamps from a Gasholder, then the middle one destroyed), two frames put on one sheet with ffmpeg | 2026-12-24 | In-engine pictures: the Lamplighters' chain of light, whole and cut | own work |
| `docs/screens/models/motion_characters_walker.mp4` | Godot `--write-movie` of `nb_motion.gd`, cut together with ffmpeg | 2026-12-08 | In-engine capture of the character clips and the walker legs; no generated footage | Claude (Fable 5.2) for Akshay Rakheja |
| `game/assets/models/neon_brass/worker_suits.glb` (revised) | Blender 5.3 bpy script, `game/assets/tools/blender/nb_characters.py` | 2026-12-08 | `work` clip redone: toolbox held low, free hand tapping at waist height. Same geometry, name and loop | Claude (Fable 5.2) for Akshay Rakheja |
| `game/assets/models/neon_brass/infantry_hackers.glb` (revised) | Blender 5.3 bpy script, `game/assets/tools/blender/nb_characters.py` | 2026-12-08 | Hood and cape vertex colours shifted from olive to sand / khaki (`#ecb66a`, `#b5874e`). Same geometry and clips | Claude (Fable 5.2) for Akshay Rakheja |
| `docs/screens/models/motion_clerk_work_cutout_hood.mp4` | Godot `--write-movie` of `nb_motion.gd`, cut with ffmpeg | 2026-12-08 | In-engine capture: Clerk-Unit gathering; Cutouts walking from a lit street into shadow | Claude (Fable 5.2) for Akshay Rakheja |

## Start screen gallery

| Path | Source | Date | Notes | Made by |
|---|---|---|---|---|
| `game/assets/ui/gallery/*.{ogv,webp}` | Neon Brass 0.1.19, game and replay captures, ffmpeg, Xiph Theora and cwebp | 2026-12-29 | Six silent shots and stills from the game. The card quotes the recorded local model plan and shows its attack order. See [the gallery](docs/new-look.md#the-start-screen-gallery). Underlying game art credits apply. | Neon Brass team |

## Website (`web/statechange/`)

The page at neonbrass.statechange.ai (#141) uses the game's own pictures, films and fonts. Only the cover for sharing (`og.jpg`, `img/cover-square.jpg`) was painted by an image model, from a frame of the game; its row says how. [docs/web.md](docs/web.md) says how the captures were made.

| Path | Tool | Date | Notes | Made by |
|---|---|---|---|---|
| `web/statechange/img/trailer-{1280,800}.webp` | The cover of the [second trailer](https://youtu.be/iW3ofNpNU1U) from State Change Labs, resized with cwebp | 2026-12-29 | The burning gunship at 8.6 seconds in the game's `fall` capture from `web/flight/trailer.json`, cropped and lettered with the game title | State Change Labs |
| `web/statechange/img/online-poster-{1600,960}.webp` | `scripts/web_clips_menu.gd` on `main` at d1c7e1d: the game's Play Online page after Create match, in the new look, with a code from a match server on the same machine; cwebp | 2026-12-24 | In-engine picture of the game's own menu; nothing retouched; the backdrop is the menu's own (`game/assets/ui/foundry/`, see its rows) | Claude (Opus 5.6) for Ray Deck |
| `web/statechange/flight/*`, `web/statechange/img/flight-first-{wide,tall}.webp` | `scripts/web_flight.sh`: six prepared battles (`web/flight/war.json`) on the map district_two, played by the simulation, drawn and filmed by the game itself in its new look with a long lens, each with the height of every point above the street, and the same places empty (`scripts/web_war.gd`); packed with ffmpeg (SVT-AV1, x264) and avifenc (`web/flight/films.mjs`); the first view photographed in Chrome | 2026-12-24 | In-engine capture; no generated pixels beyond the game's own art | Claude (Opus 5.6) for Ray Deck |
| `web/statechange/img/screen-{build,fight}-{large,small,phone,detail}.webp` | `scripts/web_flight.sh`: the game's screen in a scripted match (seed 7, hard Suits against hard Hackers, Depth rules) (`scripts/web_shots.gd`, `web/flight/cards.json`) | 2026-12-24 | In-engine capture | Claude (Opus 5.6) for Ray Deck |
| `web/statechange/img/screen-{think,order,replay}-{large,small,phone,detail}.webp`, `web/flight/coached.{replay.json,thinking.jsonl}` | `scripts/web_flight.sh`: the game's screen in one recorded match of a coached local model (qwen3.5:4b through Ollama) against the normal scripted bot; a scripted bot played the first 4:40 for its side. The pictures replay that match, with the coach's order card as it was in it. `screen-replay-*` was taken again on 2026-12-25 from release 0.1.11, for its masts of glass | 2026-12-24 | In-engine capture; the plans and commands are the model's own | Claude (Opus 5.6) for Ray Deck |
| `web/statechange/og.jpg`, `web/statechange/img/cover-square.jpg` | Google's image model through Antigravity (`agy`; it does not say which version answered), from the text in `web/flight/cover.txt` and one frame of the game's own clip `docs/screens/new-look/fight.mp4` as reference; name and line set with ImageMagick in Audiowide and Chakra Petch | 2026-12-24 | AI-generated key art, not a picture of the game: the preview when the page is shared. CC-BY 4.0 like the other art of ours | Claude (Opus 5.6) for Ray Deck |
| `web/statechange/fonts/Audiowide-Regular.ttf` | Copy of `game/assets/fonts/audiowide/Audiowide-Regular.ttf` | 2026-12-13 | SIL OFL 1.1 (see the Audiowide row in the asset log). Byte-for-byte the original, not converted or subset, because "Audiowide" is a Reserved Font Name and a modified version may not carry it. Licence: `web/statechange/fonts/OFL-audiowide.txt` | Claude (Opus 5.5) for Akshay Rakheja |
| `web/statechange/fonts/chakrapetch-{medium,semibold}.woff2`, `web/statechange/fonts/jetbrainsmono.woff2` | fontTools (pyftsubset, WOFF2), from `game/assets/fonts/chakrapetch/` and `jetbrainsmono/` | 2026-12-13 | SIL OFL 1.1, no Reserved Font Names; subset to Basic Latin, Latin-1, punctuation and a few arrows and symbols, for size. Licences: `web/statechange/fonts/OFL-chakrapetch.txt`, `OFL-jetbrainsmono.txt` | Claude (Opus 5.5) for Akshay Rakheja |
| `web/statechange/favicon.svg` | Hand-written SVG | 2026-12-13 | A brass diamond in the game's palette | Claude (Opus 5.5) for Akshay Rakheja |

## The older website (`web/site/`)

The landing page at neonbrass.rakheja.xyz (#66, #82, #84) uses only the game's own art: in-engine captures and the game's fonts. Nothing on it is AI-generated or taken from elsewhere. [docs/web.md](https://github.com/statechangelabs/neon-brass/blob/4f679c65/docs/web.md#clips-and-posters) as it was in December 2026 says how the captures were made.

| Path | Tool | Date | Notes | Made by |
|---|---|---|---|---|
| `web/site/video/{hero,city,hackers,suits,mine,build,army,fight}-{1280x720,720x720}.mp4`, `web/site/img/{hero,city,hackers,suits,mine,build,army,fight}-poster-{1600,960,720}.webp` | `scripts/web_clips.sh`: `scripts/make_video.sh` (Godot Movie Maker, fixed camera, `--hud=none`) replaying a scripted match (seed 7, `district_one`, ruleset v1); loops closed with a 1 s cross-fade and encoded with ffmpeg (H.264, no audio), posters with cwebp | 2026-12-14 | In-engine captures (#82); no generated or retouched pixels. The phone files are square cuts of the same frames | Claude (Opus 5.5) for Akshay Rakheja |
| `web/site/video/think-{1280x720,720x720}.mp4`, `web/site/img/think-poster-{1600,960,720}.webp` | `scripts/web_clips.sh` with `--hud=cinematic`, replaying the recorded match Claude Sonnet 5.5 vs DeepSeek V4 Pro (batch `openrouter_vs_deepseek`, seed 6, 2026-12-08); ffmpeg, cwebp | 2026-12-14 | In-engine capture with the thinking panels (#82); the panel text is the models' own output | Claude (Opus 5.5) for Akshay Rakheja |
| `web/site/video/online-{1280x720,720x720}.mp4`, `web/site/img/online-poster-{1600,960,720}.webp` | `scripts/web_clips.sh` with `scripts/web_clips_menu.gd`: Godot Movie Maker on the game's Play Online page after Create match (code 45MK2E from a local match server), over the menu's city backdrop; ffmpeg, cwebp | 2026-12-14 | In-engine capture of the game's own menu (#84). The page is drawn 260 px right of centre and the backdrop's drift held still for the capture; no generated or retouched pixels | Claude (Opus 5.5) for Akshay Rakheja |
| `web/site/og.jpg` | `scripts/make_video.sh` (Godot Movie Maker, `--hud=none`) replaying the same scripted match (seed 7) | 2026-12-13 | In-engine capture, kept from #66 (the link preview image); no generated or retouched pixels | Claude (Opus 5.5) for Akshay Rakheja |
| `web/site/fonts/Audiowide-Regular.ttf` | Copy of `game/assets/fonts/audiowide/Audiowide-Regular.ttf` | 2026-12-13 | SIL OFL 1.1 (see the Audiowide row in the asset log). Byte-for-byte the original, not converted or subset, because "Audiowide" is a Reserved Font Name and a modified version may not carry it. Licence: `web/site/fonts/OFL-audiowide.txt` | Claude (Opus 5.5) for Akshay Rakheja |
| `web/site/fonts/chakrapetch-{medium,semibold}.woff2`, `web/site/fonts/jetbrainsmono.woff2` | fontTools (pyftsubset, WOFF2), from `game/assets/fonts/chakrapetch/` and `jetbrainsmono/` | 2026-12-13 | SIL OFL 1.1, no Reserved Font Names; subset to Basic Latin, Latin-1, punctuation and a few arrows and symbols, for size. Licences: `web/site/fonts/OFL-chakrapetch.txt`, `OFL-jetbrainsmono.txt` | Claude (Opus 5.5) for Akshay Rakheja |
| `web/site/favicon.svg` | Hand-written SVG | 2026-12-13 | A brass diamond in the game's palette | Claude (Opus 5.5) for Akshay Rakheja |

## App icon (`game/icon.png`, `game/icons/`)

The app icon uses a full-bleed, tight crop of the Suits executive portrait artwork at `game/assets/ui/neon_brass_concept/portrait_suits.png`, with the authentic State Change Circuit badge flush to the bottom-right canvas edges. `scripts/make_icon.py` applies a slight contrast, color and sharpness adjustment to help the face read at small sizes, crops only the Circuit source's transparent outer padding, and reuses that composite for iOS, macOS, Windows and the project/window icon. The Circuit icon source is kept byte-for-byte at `art/branding/circuit-icon-1024.png`; it was supplied by State Change Labs for this app-icon use on 2027-01-02. The white mark is verified clear of both rounded masks at 1024, 180, 60 and 32 px. The portrait artwork is already logged under “Made for Neon Brass, with AI tools” above.

| Path | Tool | Date | Notes | Made by |
|---|---|---|---|---|
| `art/branding/circuit-icon-1024.png` | Copy of the State Change Circuit brand PNG icon supplied for this use | 2027-01-02 | Byte-for-byte app-icon badge source; the generator embeds it without altering the mark | State Change Labs |
| `game/icon.png`, `game/icons/ios/icon-{1024,180,120}.png` | `scripts/make_icon.py` (Pillow) | 2027-01-02 | Opaque RGB; 1024x1024 project/window icon and App Store/base iOS icon, plus exact 180x180 and 120x120 iPhone icons | Codex for State Change Labs |
| `game/icons/icon.icns` | the same script, then macOS `iconutil` | 2027-01-02 | 16, 32, 64, 128, 256, 512 and 1024 px including Retina sizes; the macOS preset's `application/icon` | same |
| `game/icons/icon.ico` | the same script | 2027-01-02 | 16, 24, 32, 48, 64, 128 and 256 px; the Windows preset's `application/icon` | same |
| `docs/screens/icon-sizes-{dark,light}.png`, `icon-mac-app.png`, `icon-contact-sheet.png` | the same script | 2027-01-02 | Dark/light size checks at 16, 32, 128 and 1024 px; rounded macOS icon sample; optional contact sheet for small-size review | same |

## WebMCP in the browser build (`web/game/static/webmcp/`)

Third-party scripts the browser build serves next to the game, loaded only when the player presses "Connect a local agent" or opens the page with `?webmcp=bridge` ([docs/webmcp.md](docs/webmcp.md)). Unchanged copies of the npm packages' `dist` files.

| Path | Source | Author | Licence | Date added |
|---|---|---|---|---|
| `web/game/static/webmcp/polyfill.js` | npm `@w3c/webmcp-polyfill` 0.2.2, `dist/polyfill.js` | World Wide Web Consortium | Apache-2.0 (`LICENSE.webmcp-polyfill.txt`) | 2026-12-16 |
| `web/game/static/webmcp/embed.js`, `widget.html` | npm `@mcp-b/webmcp-local-relay` 7.1.2, `dist/browser/` | mcp-b contributors | MIT (`LICENSE.webmcp-local-relay.txt`) | 2026-12-16 |
