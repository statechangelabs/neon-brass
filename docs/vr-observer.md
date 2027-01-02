# VR tabletop observer (PC OpenXR / SteamVR)

A bounded observer slice for Neon Brass: a person stands on a level deck and looks at a live match (or replay) as a tabletop battlefield, with a summonable waist-level minimap + console and two summonable boards below the eyes. It is opt-in behind `--vr-observer`, uses the existing `mobile` renderer and WorldView/`.glb` models unchanged, and is safe to leave off: normal desktop play, replays and headless simulation never construct it.

**Status:** built and covered by headless tests with a made-up headset; **not yet tried on a real SteamVR / Pollux headset** (see [What a live headset must test](#what-a-live-headset-must-test)). SteamVR needs to be running on the PC; if OpenXR is absent the game says so and keeps the normal desktop window.

## Start

From the repo root on a PC with Godot 4.7.2, SteamVR and an OpenXR headset:

```sh
scripts/play_vr.sh                                  # spectate a scripted match in the headset
scripts/play_vr.sh --replay=recordings/x.replay.json
scripts/play_vr.sh --spectate --p0=scripted --p1=scripted --seed=7
```

The script runs a headless project import first, then runs:

```sh
godot --path game --xr-mode on -- --vr-observer [options]
```

On Windows (Pollux), run the same command with `godot.exe`. `--vr-observer` alone spectates a bot-vs-bot match; `--replay=`, `--match=`, `--play`, `--ruleset=v1|v2`, `--seed=` etc. work as they do on the desktop. The observer hides the desktop HUD and takes the camera; the match keeps stepping, writing its trace and replay as usual.

Without a headset (or on a Mac/CI) you can drive the same observer with a made-up headset:

```sh
godot --headless --path game -s res://xr/tests/run_all.gd
godot --path game -- --vr-observer --as-headset --spectate --speed=4
```

`--as-headset` publishes a synthetic `head`, `left_hand` and `right_hand` to `XRServer` (no OpenXR runtime needed), so the normal window shows the XR observer camera. `--vr-open=console|boards|both` starts with the waist console and/or the below-eye boards already summoned (handy for screenshots and a first look).

If `--vr-observer` is given with no OpenXR runtime and no `--as-headset`, `XrObserverHost.probe_openxr()` fails, the host prints

```
[vr-observer] no OpenXR runtime responded (start SteamVR first) - continuing on the desktop.
```

and returns before touching the HUD, camera, input or viewport. The desktop spectate/replay continues unchanged.

## Controls

The layout follows Degrees of Freedom's tabletop controls (`game/headset/controls.gd`):

| Hand | Control | What it does |
|---|---|---|
| left | stick | fly the way the left hand points (soft ramp, veil closes in) |
| left | stick press | summon the two below-eye boards to where you stand (86 cm from the eyes, world-locked) |
| right | stick | turn smoothly on both axes (sideways about the deck up, up/down about the line through the ears; soft start/stop) |
| right | stick press | summon / put away the floating waist-level minimap + console |
| right | B | toggle the whole field (table) and the previous close-up view, with a blink |
| either | grip, squeezed | hold the field and move it; both grips: pull apart / together to scale it, turn about the room up |
| either | trigger, twice | jump to the unit, building or ground point the hand points at (blink) |
| either | trigger, on the console | tap the minimap to jump there, `− Scale` / `+ Scale` / `Table`, or a note chip to send a coach note |
| either | trigger, on bare ground | single pull is a no-op (the double-pull jump window opens for 0.32 s) |

Notes on comfort and gating, all copied from Degrees of Freedom:

- **Resting fingers never grab.** A Valve Index reports resting fingers as grip ≈ 1, so the grip gate reads `grip_force` on an Index profile (squeeze threshold 0.7 / 1.8, release 0.45) and `grip` on other controllers (0.7 / 0.45) with hysteresis. `game/xr/xr_grip.gd`.
- **Jumps are blinks.** The view changes only inside 0.10 s of full dark; it fades back over 0.22 s. `XrTabletopMath.blink_dark`.
- **The veil closes only while flying or turning**, and never at rest or while holding still. `game/xr/xr_veil.gd`, `XrTabletopMath.veil_edge`.
- **The whole field is always upright.** B returns to the level table (DoF `_upright()`), and the field is laid out upright with the eyes 1.6 m above the deck.
- **Nothing is head-locked.** The deck, below-eye boards and waist console live under `desk` (room metres) under `room`; only the camera follows the head. Summoning re-settles the desk to the person's current floor and heading.
- **The field is 1000 units per metre at most.** `world_scale` is clamped to `[2.5, 1000]` before setting `XROrigin3D.world_scale` (Godot's own cap is 1000); a larger field is laid out by standing farther back, not by exceeding it.
- **In the dark first.** The first 8 pictures after a valid head pose warm the world in the dark (`XrRehearsal`: one of every mesh/multimesh, large AABB/LOD bias, restored exactly afterwards) and draw the boards once so the first jump does not hitch. The deck is set up only once the head is calm and upright (0.35 s, 3 s at most), so a headset lying on a desk does not define the room.

## The waist-level minimap + console

Summoned with a click of the right stick; it appears 0.42 m below the eyes and 0.52 m in front, tilted 34° up toward them, 0.84 m × 0.42 m (1024 × 512 logical pixels drawn at 2048 × 1024). It is a `SubViewport` on a quad (`game/xr/xr_board.gd`), the same pattern as Degrees of Freedom `game/headset/board.gd`, painted by `game/xr/xr_panels.gd`.

```
+--------------------------------+--------------------------------------------+
|        minimap (tap to jump)   |  − Scale   + Scale   Table                 |
|        terrain, entities,      |                                            |
|        observer ring, pings    |  COACH NOTES · READ                        |
|                                |  t=... sent note / match: recent event     |
|                                |                                            |
|                                |  [Send: Scout]  [Send: Hold centre]        |
|                                |  [Send: Push now] [Send: Regroup]          |
+--------------------------------+--------------------------------------------+
```

- **Tap the minimap** with either hand's ray and trigger. The hit pixel is mapped through the fitted map rectangle to a field point (map tile coordinates), a ping is left, and the observer jumps there at detail scale (6 units/m) with a blink. The same pure mapping (`minimap_rect`, `minimap_px_to_field`, `field_to_minimap_px`, `ray_to_board`, `board_target_room`) is in `game/xr/xr_math.gd` and tested for square and non-square maps.
- **`− Scale` / `+ Scale`** multiply `world_scale` by 0.8 / 1.25, clamped to `[2.5, 1000]`, about the anchor point in front of the observer, so whatever is in front stays in place while zooming. `Table` returns to the upright whole-field view (with a blink).
- **Coach notes:** the four chips send short notes (`Push now`, `Scout the flanks`, `Hold the centre`, `Regroup`) through `XrCoachNotes`. The host wires `send_note` to `MatchDriver.submit_order` for the first coached seat in the match (the same live-order path as the desktop order box); with no coached seat the note is kept in the local log with the reason (`kept (no_coached_seat)`). The read area shows the newest sent notes and the newest sim notes for the observed seat (sim `players[seat].notes`). `game/xr/xr_coach_notes.gd`.
- The below-eye boards (left stick press) show a **Field Report** (clock, tick, seat brass, recent event) and the **Coach Notes** log/status. Both sit 0.86 m from the eyes at 20.5° below level (DoF `BOARDS_AT` / `BOARDS_UNDER`), never head-locked.

## Files

| Path | What |
|---|---|
| `game/xr/xr_math.gd` | pure `world_scale` clamping, `place(size, room_point, field_point)`, two-hand scale/rotation, minimap layout, board ray/tap mapping, veil/comfort/blink math, controls table |
| `game/xr/xr_grip.gd` | per-hand Index squeeze gate with hysteresis |
| `game/xr/xr_double_trigger.gd` | two-pull jump window, aim tolerance, board-click separation |
| `game/xr/xr_coach_notes.gd` | coach-note log, send/read callbacks, trimming |
| `game/xr/xr_rehearsal.gd` | `Stage.rehearse`-style mesh/multimesh snapshot, draw, restore |
| `game/xr/xr_observer_rig.gd` | the `XROrigin3D` rig: room/desk/camera/veil/boards/console, place/turn/fly/grip/jump/blink, aims and console clicks |
| `game/xr/xr_observer_host.gd` | `--vr-observer` opt-in bridge to a `GameScreen`, OpenXR probe, safe fallback, coach-note/status callbacks |
| `game/xr/xr_fake_headset.gd` | made-up headset and hands for tests and `--as-headset` |
| `game/xr/xr_board.gd`, `xr_panels.gd`, `xr_veil.gd`, `xr_look.gd`, `shaders/` | SubViewport board quad, board painters, vignette/veil, materials, deck/rail/ray |
| `game/xr/tests/run_all.gd` + `test_*.gd` | headless checks (no headset or runtime needed) |
| `game/openxr_action_map.tres` | action map for `trigger`, `grip`, `grip_force`, `primary`, `primary_click`, `by_button`, `ax_button` (from Degrees of Freedom, generated by Godot) |
| `game/project.godot` `[xr]` | OpenXR off for the desktop; `--xr-mode on` or `scripts/play_vr.sh` turns it on; OpenXR target API 1.0 (SteamVR), stereo shaders ready |
| `game/main.gd` | `--vr-observer` / `--as-headset` / `--vr-open` docs and the one `XrObserverHost` hook |
| `scripts/play_vr.sh` | launcher (`--xr-mode on -- --vr-observer`) |
| `docs/vr-observer.md` | this file |

No simulation, AI, harness, replay or sim-data code was changed; no GitHub Actions workflows or Cloudflare integrations were added.

## Patterns reused from Degrees of Freedom

Read-only reference: Degrees of Freedom (`docs/headset.md`, `game/headset/headset.gd`, `controls.gd`, `controller.gd`, `board.gd`, `labels.gd`, `signs.gd`, `look.gd`, `veil.gd`, `game/command/nearby.gd`, `game/view/stage.gd` `rehearse`, `tests/headset.gd`, `tests/both_eyes.gd`).

- **Observer stands still, world moves:** `world_scale` = field units per metre and `place(size, room_point, field_point)`; `in_field(room_point) = global_position + global_basis * room_point * world_scale`; room children scaled by `world_scale`; camera pose scaled manually/auto; `world_scale` capped at 1000 (`headset.gd` `place`/`_fit`/`table`/`turn_about`).
- **Deck, boards and veil:** 0.8 m deck disc + rail, boards 0.86 m from the eyes below level facing the person, `SubViewport` on a `QuadMesh` redrawn a few times a second (`board.gd`), edge vignette only on flight/turn plus dark blink (`veil.gd`, `veil.gdshader`), shaders rendered after the veil (`look.gd`).
- **Comfort:** soft stick turn with ramp and latch, smooth flight ramp, blink of 0.10 s dark and 0.22 s fade, "head calm and upright" start, `_upright()` table reset, two-hand scale/rotate about grabbed field points, haptic pulses, Index squeeze gating.
- **Rehearsal:** draw one of every world mesh/multimesh in the dark before first light (`Stage.rehearse`), restore exactly.
- **Made-up headset:** synthetic XRServer trackers with Index profile and grip/grip_force inputs (`tests/headset.gd` pattern), driving the same rig as real OpenXR.
- **Waist minimap + console is new** (Degrees of Freedom has no waist console): built on the same `SubViewport`-on-quad board pattern, with ray hit testing in room metres, minimap-to-field mapping, scale buttons anchored in front of the observer, and coach-note chips/read area.

Not brought into this slice: voice commands (`Nearby`), plaques/about windows, per-ship name signs, controller render models, model titles/menus in VR, and the seat/commander AI conversation UI. Those remain desktop-only.

## Tests

Headless, no runtime needed:

```sh
godot --headless --path game -s res://xr/tests/run_all.gd
godot --headless --path game -s res://xr/tests/run_all.gd -- --only=math
```

`run_all.gd` runs four suites and prints `XR SELFTEST PASS: N checks, 0 failed`:

- **math**: `world_scale` clamped at 1000 and minimum (including NaN/∞ and `table_scale`), `place`/`room_to_field`/`field_to_room` round-trips with a rotated basis, anchored `scale_about`, two-hand scale/rotation/single-hand placement, minimap tap ↔ field for square and non-square maps, board quad ray hit front/back/outside, console zones, layout distances (boards 0.86 m, console waist height/tilt), ground ray/entity pick, veil/comfort/blink formulas, coach-note model.
- **controls**: Index vs generic grip thresholds and hysteresis (resting fingers never grab), double-trigger window (single pull, double pull, slow second pull, moved aim > 8°, other hand, continuous hold, board click, trigger hysteresis), rehearsal snapshot/draw/restore.
- **rig**: drives `XrObserverRig` through real `XRServer` trackers with `XrFakeHeadset` and fixed 1/60 s steps: dark wait/rehearsal/first light, table math and camera, boards/console not head-locked and fixed in room while the head moves, summon buttons, `place` 1000 clamp on the actual `XROrigin3D`, grip resting/squeeze/one-hand move/two-hand draw/rotate/1000 clamp, double-trigger jump with dark-only change, B whole-field toggle and remembered view, right stick both axes, left stick flight, veil only while flying/turning, console `−`/`+`/`Table`/clamp, minimap tap jump, coach-note chip and read area, hidden console not clickable.
- **fallback**: `probe_openxr()` fails cleanly in a headless run, `begin()` with no runtime leaves a mock desktop screen untouched (HUD, camera, input, viewport, no rig), fake-headset host integration publishes/removes trackers, hides HUD, runs rehearsal/restore and begins at the table.

The project's existing checks (sim selftests, AI suite, harness, `harness/v1_lock.py check`) should also be run before merging; this slice does not modify sim/AI code.

## What a live headset must test

Everything below needs the real PC (Pollux), SteamVR 2.x and a Valve Index (and ideally another OpenXR controller for the generic path); it has **not** been measured yet:

1. **OpenXR session startup:** `--xr-mode on` with `openxr/target_api_version="1.0.0"` against the installed SteamVR, head tracking, recenter (`pose_recentered` is not wired to re-settle the deck in this slice; call `settle` on recenter if wanted), and the mirror window.
2. **Action map bindings:** the Index controller actions (`trigger`, `grip`, `grip_force`, `primary`, `primary_click`, `by_button`) actually arriving in `XRController3D`; Touch/Vive fallback bindings in `openxr_action_map.tres`; whether `grip_force` on the Index behaves as assumed (resting fingers ≈ 0, squeeze > 0.7/1.8).
3. **Hand aim and pointing precision:** the controller's `aim` pose vs the felt controller tip; whether pointing at the waist console and tapping the minimap is comfortable and accurate; whether `primary_click` on the right/left stick is easy to press without moving the stick.
4. **Comfort and legibility:** waist console text at 0.67 m and 0.42 m below the eyes in the Index lenses (2× SubViewport at 2048×1024 per board), below-eye boards at 0.86 m, vignette strength while flying/turning, blink timing, whether the 34° console tilt needs adjusting, and seated vs standing eye height (clamped 0.8–2.1 m).
5. **Performance and rehearsal:** frame time at the table and after first jump with a real match (182 `.glb` models, world 2D/3D), whether `XrRehearsal` actually removes the first-jump hitch on SteamVR, whether GPU-side custom AABB/LOD bias changes cause artefacts while hidden in the dark, stereo shader settings with the `mobile` renderer, and the cost of refreshing three SubViewports (console + two boards).
6. **Haptics:** `trigger_haptic_pulse("haptic", ...)` on grab, jump, tap, summon (the 5-argument call follows Degrees of Freedom).
7. **Live match path:** `--vr-observer` over `--spectate`, `--replay=`, `--match=`, `--ruleset=v1`/`v2`, end-of-match; hiding the desktop HUD and disabling GameScreen input while keeping sim stepping, trace and replay unchanged; the `WorldView` warm-up curtain/prewarm does not conflict with `XrRehearsal`; the coach-note chip reaching a real coached LLM seat through `submit_order`.
8. **Fallback on a PC without SteamVR running:** `--vr-observer` prints the reason and shows the normal desktop window with no XR initialisation errors or broken camera.
