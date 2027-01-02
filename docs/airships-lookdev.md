# Airship lookdev

Item 184 asked for airships that look like weapons of war: heavier armor, more guns, and faction shapes that read as dangerous at the size people play. This pass builds from the existing faction top and flank art with the foundry mesh generator in `art/airship.py`; it keeps the current team paint, glow masks, scale, and destruction split.

## What changed

- **Suits Dividend:** a fuller armored envelope, a continuous pair of flank plates, and four side turrets added around its three centerline twin-cannon turrets.
- **Hackers Moonshiner:** a fuller envelope, rough side armor, and four improvised side turrets around the two existing main turrets. The spikes, cyan paint, and scavenged shape remain its signature.
- **Caravan Skiff:** reinforced hull flanks and four side turrets around its existing forward gun. The cargo envelope stays visible, but the gondola now reads as an armed escort craft.

The additions use the same generated faction source images and shader masks as the existing models. No image or 3D service was called, and no provider cost was incurred. The mesh remains split into fore and aft sections so the established burn and destruction treatment still applies.

## Engine comparison

The fixed `district_two` night scene below was drawn by Godot at 1600 × 900. The gameplay row uses camera distance 22 with all three ships in the frame; each close-up uses distance 11 with one ship visible. Both sides of the comparison use the same script, positions, light and team colors.

![Before and after at gameplay height and close-up](screens/airships-lookdev/comparison.jpg)

Raw engine captures: [before](screens/airships-lookdev/before/) · [after](screens/airships-lookdev/after/).

## Scale and rules

The three `Airship.LONG` values remain 6.4, 4.6, and 3.4 tiles, and their simulation radii remain 0.9 tiles. The `airships.json` roster contains only the Suits, Hackers and Caravan airships. The only other unit marked `flying` in the current v2 units table is the Suits' Gyro Drone; the Lamplighters' Moth is a ground raider that carries its light, and the Caravan base walks. Only `art/set.json` and the generated art assets change; airship stats, collision, movement, targeting, damage, replay state and team rules do not.

The full generated-mesh AABB for each ship matches its base GLB exactly, including the turret extensions. With the unchanged `Airship.LONG` values, the world-space bounds also stay exactly the same; the simulation radius remains 0.9 tiles.

| Model | Triangles before → after | Change | Turret meshes before → after |
|---|---:|---:|---:|
| Dividend | 6,754 → 7,210 | +6.8% | 3 → 7 |
| Moonshiner | 5,918 → 6,374 | +7.7% | 2 → 6 |
| Skiff | 6,486 → 6,942 | +7.0% | 2 → 6 |

Each model adds four turret mesh instances with paired barrels, plus an armored sponson platform, and no material slots. At the fixed three-ship review scene this adds 12 mesh instances total; the close captures render one ship at a time.

## Remaining faction pass

`docs/screens/new-look/five_sides.jpg` is the current in-engine gameplay-size sheet for the five factions' headquarters, tanks and infantry. Those ground models use the detailed, weathered foundry treatment together; that sheet shows no clear cartoon-style holdout at match zoom. The older flat-color `neon_brass/` family described in [the new-look notes](new-look.md) remains a fallback, so it is below live models in priority.

| Faction | Airship and other flight | Next visual priority |
|---|---|---|
| Suits | Dividend revised; Drone Wing has a separate `drone_suits.glb` flyer. | First: check the drone beside the new airships so its lighter scout role reads clearly. |
| Hackers | Moonshiner revised; no second flyer in the current faction roster. | Ground infantry and tank are already distinctive in the five-side sheet; review at gameplay zoom before reworking them. |
| Caravan | Skiff revised; its base walks and does not fly. | Review the moving Flagship and its large walking buildings for silhouette and green-team readability. |
| Breakers | No airship by design; the Crawler is ground based. | Keep the roster intact; no aircraft should be added for visual symmetry. |
| Lamplighters | No airship or other flying unit by design; the Moth is a ground raider that carries its light. | No airship change; the current ground lineup remains on the shared foundry review. |

The airships are the first mismatch because their current outlines collapse into envelope shapes at match distance. After the Suits' existing scout drone, the Caravan's walking base is the next large silhouette worth reviewing; the ground lineup can stay on the shared foundry art until a gameplay-size check finds a specific outlier.
