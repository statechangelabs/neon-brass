# ASSETS lane notes

## What's where

- `game/assets/` holds third-party files only (plus Ray Deck's three tracks in `audio/music/ray_deck/`, MIT, see [Music](#music)), plus Godot `.import` files and the validator `game/assets/tools/check_manifest.gd`. Every pack folder keeps its licence file (`License.txt`, `OFL.txt`) or a `SOURCE.txt` (single OpenGameArt downloads).
- `ASSETS.md` (repo root) is the licence log, one row per pack folder. The fenced block between `<!-- CREDITS-BEGIN -->` and `<!-- CREDITS-END -->` is the exact text for the credits screen. The UI lane can read it at runtime or copy it in. It **must** be shown, because four items are CC-BY (Zhelanov, Baxter-Webb, Valda, kuraiwolf).
- `game/ui/art_manifest.json` maps logical ids to `res://` paths. All 200 ids resolve, none are null.

## Music

Every music track in the repository is licensed for distribution (see [ASSETS.md](../ASSETS.md) and
[CREDITS.md](../CREDITS.md)):

- **Menu, setup and results:** the vocal version of "Neon Brass" by Ray Deck repeats. The instrumental stays in the source tree.
- **Match:** a dark generated piece (`neon_brass_generated/battle_brass.ogg`, 90 seconds) opens and "Clockwork Brass" by Ray Deck follows
  (`first_fixed` 2 in `art_manifest.json`). Then one of the three CC-BY battle tracks (Act of War, Airship Battle Theme, Heart of
  Machine), picked at random, repeats until the match ends.
- **Spectate:** the same battle playlist as Play.
- Ray Deck's three tracks are MIT-licensed: Ray granted it in the team Telegram group on 2026-12-20
  (02:38 UTC); `game/assets/audio/music/ray_deck/SOURCE.txt` records the grant. They were out of the
  repository from #99 to #109. Their `.import` files use `loop=false` on purpose (a finished track hands
  over to the next one); keep it that way. They add about 12 MB to `index.pck` (62 MB -> 75 MB) and to
  the web download.

A manifest entry that points at a missing file is skipped, and a playlist with nothing left plays
silence, with no warning.

**Your own tracks in a local build.** Put `.ogg` files in the gitignored folders
`game/assets/audio/music/local/menu/` and `game/assets/audio/music/local/battle/`, then run
`godot --headless --path game --import`. A build made from that checkout plays them **first**, in
file-name order, before Ray's tracks; then the manifest playlist follows (for a match: the dark piece, Clockwork Brass,
then the shuffled rest). Nothing in these folders is committed, so a checkout without them behaves as
above. Do not commit tracks you do not hold a licence for.

## Validate

```
godot --headless --path game --import        # (re)generate imports after pulling
godot --headless --path game -s res://assets/tools/check_manifest.gd
```

The validator prints one JSON line and exits 0 when every path loads and every `"loop": true` stream imports with looping enabled.

## Consuming the manifest (UI/render lanes)

- `px_per_tile` is 64. `scale` assumes that; multiply by `tile_px / 64` if you render at another size.
- `forward`:
  - Characters (top-down shooter) face **right** (+X), so `rotation = facing`.
  - Tank bodies, turrets, bullets and muzzle flashes face **up** (−Y), so `rotation = facing + PI/2`.
  - Buildings and props (`none`) do not rotate. They come from the Sci-fi RTS pack (3/4 view).
- Faction look:
  - Ids with `.hackers` / `.suits` suffixes are pre-coloured variants (green-ish vs grey/dark).
  - Generic ids with `tint_hint: "faction"` are light/neutral, so set `modulate` to `palette.hackers` / `palette.suits`.
  - `tint_hint: "additive"` means use a `CanvasItemMaterial` with `BLEND_MODE_ADD`.
  - `tint_hint: "dark"` (terrain) means modulate with `palette.night_modulate` for the night-city look, then add neon `vfx.glow` sprites or lights on top.
- Optional fields:
  - `frames` + `fps` are flipbooks (explosions, smoke, steam).
  - `variants` are random picks.
  - `stages` are resource-node depletion images.
  - `poses` are alternative unit poses.
  - `parts` are 3-slice bars.
  - `nine_patch_margins` apply to `StyleBoxTexture`/`NinePatchRect`.
  - `hotspot` is for `Input.set_custom_mouse_cursor`.
- Turrets: put the turret sprite's pivot (`pivot`, normalised) on the body centre and rotate it independently.
- Audio:
  - Every file is Ogg Vorbis.
  - Music, ambience and engine loops already have `loop=true` in their `.import`.
  - Pick `variants` at random and jitter `pitch_scale` 0.9–1.1 for gunfire, hits and steam.

## 3D models (#16)

- `game/assets/models/<pack>/` holds CC0 Kenney glTF packs (Space Kit, Mini Characters, City Kit Commercial + Industrial); only the files in use, plus each `License.txt`.
- Manifest ids: `model.unit.<type>.<faction>`, `model.building.<type>.<faction>`, `model.resource.brass_node`, and the city pools `model.city.mid|industrial|tower|low`. Field reference (height/fit, yaw, recolor, team, team_glow, emit, parts, anims, hand, turret, carry, vents, windows) is at the top of `game/render/models.gd`.
- `EntityVisual` uses the model when its id resolves and falls back to the procedural primitives otherwise (missing file, or `Models.enabled = false`). `WorldView` fills each city block with kit buildings per 2-3 tile lot using its own seeded RNG, so the shared `_rng` layout (signs, lights, skyline) is unchanged; no kit → the old box towers.
- Team colour: Space Kit `metalRed` surfaces become the owner's team colour; `recolor` gives Hackers copper and Suits steel. City Kit meshes use `render/kit/kit_night.gdshader` (fog aware, lit windows) and a see-through twin for the tower fade.
- Perf: Mini Characters are rigidly weighted, so on GL Compatibility (which re-skins every animated mesh each frame and dropped the `--perf` stress run to ~16 fps) `Models.rigidify` turns them into per-bone static parts on `BoneAttachment3D`s; Mobile/Forward+ keep GPU skinning. Small model parts cast no shadow.

## Gaps / caveats

- There are no dedicated neon-sign sprites (no suitable CC0/CC-BY set was found). Neon comes from `vfx.glow`, `vfx.ring` and `vfx.lightning` tinted in palette colours, plus lights.
- Unit sprites are small (~50 px source). Zooming in past about 1.5× will look soft.
- Buildings (3/4 view) and units (pure top-down) come from different Kenney packs. Both use the same flat vector style, but perspective differs slightly.
- The unit voice lines are generic military barks (Kenney Voiceover Pack). Faction-specific flavour voices are not available.
