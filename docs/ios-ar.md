# iOS spectator, coach and future AR

Neon Brass already renders its 3D battlefield with Godot 4.7.2's Mobile renderer and
ships the same `WorldView`/`.glb` assets on iOS. The phone entry offers a scripted AI
match, a two-bot night-shift skirmish, and the existing model setup for a coached match.
In a match, one finger orbits and pans, two fingers zoom, a double-tap moves the camera
focus, and the floating minimap jumps to another part of the field. The console follows
the safe area in portrait and landscape. Coach orders go through the existing coached
model path, and the Notes sheet keeps the model's strategy, current order and reasoning
readable. There are no direct unit micro controls in this phone slice.

On iOS, the root canvas uses an orientation-matched logical base (430 × 932 portrait,
932 × 430 landscape) so touch targets and type stay legible without changing the
desktop or web canvas size.

The coached order field needs a model seat configured as **Coached** in the existing
Spectate setup. A model server or API is not bundled with the phone app. Selecting a
provider that charges for calls remains the user's choice when configuring that match.

## Build and deploy

The tracked iOS export preset targets iPhone and iOS 15+, with a placeholder bundle
identifier and placeholder Team ID. The iOS 15 minimum matches the supported deployment
range in the installed Xcode 27.3. Replace the placeholders only in a local preset copy
or in the generated Xcode project, then choose the existing Apple Developer account
with Xcode's automatic signing. Keep the local identity out of the repository. The
preset exports an Xcode project only; the Godot iOS template is `4.7.2.stable/ios.zip`.

From the repository root:

```sh
/Users/ray/.orca/bots/money/skills/game-turns/turn.sh --quick godot --headless --path game --import
/Users/ray/.orca/bots/money/skills/game-turns/turn.sh --quick godot --headless --path game --export-debug "iOS" "../export/ios/Neon Brass.xcodeproj"
xcodebuild -project "export/ios/Neon Brass.xcodeproj" -scheme "Neon Brass" -configuration Debug -sdk iphoneos -destination "id=$IOS_DEVICE_ID" -allowProvisioningUpdates -derivedDataPath "export/ios-derived" build
xcrun devicectl device install app --device "$IOS_DEVICE_ID" "export/ios-derived/Build/Products/Debug-iphoneos/Neon Brass.app"
xcrun devicectl device process launch --device "$IOS_DEVICE_ID" com.example.neonbrass
```

Get `IOS_DEVICE_ID` from the local `xcrun devicectl list devices` output and set it in
the shell for that deploy. If the bundle identifier was changed locally, use that same
identifier for launch. Keep `export/` local; it contains the generated project and
signing changes. If Xcode asks for a device unlock, Trust prompt or Developer Mode
action, complete that on the phone and retry the install. Godot's 4.7 export notes that
the iOS Simulator only supports the Compatibility renderer, so the USB iPhone is the
renderer proof for this Mobile preset.

## AR and XR design

Keep simulation coordinates, observations, match decisions and coach orders in the
existing game. Change only the presentation adapter at the edge:

- The phone adapter maps touch, pinch and minimap taps to `CameraRig` focus/orbit/zoom
  and `GameScreen.look_at_tile`. It keeps the same `WorldView`, minimap entity data,
  seat vision and `MatchDriver.submit_order` path.
- A tabletop AR adapter can place the battlefield under a detected horizontal surface.
  It should retain the table anchor while mapping map tiles to room metres, then let
  field size and place change around that anchor. A room-scale view can use the same
  map and coach data with a different scale and camera transform.
- A PC OpenXR/SteamVR observer can keep the person stationary and transform the field
  around them. Its controller adapter can map grips to resize or move, sticks to turn
  or fly, and a trigger double-press to jump to the hand's target. The console can be
  a called-in world-space board while the minimap and coach state stay in the same
  observer model.

There are two AR routes to evaluate. A Godot iOS plugin can feed ARKit camera frames
and plane anchors into a Godot presentation node, preserving `WorldView` and the
existing game-side coach console. A small Swift/RealityKit viewer can instead load the
existing `.glb` models and consume a match view/event stream, leaving the Godot game
running the simulation. The first route shares more renderer code; the second keeps
ARKit and RealityKit native and needs a stable view stream. The choice depends on frame
cost, camera integration and how much of the foundry look RealityKit can reproduce.

Godot 4.7 does not provide ARKit as a built-in game API, and iOS is not the OpenXR
headset target. The current phone build therefore stays in the hand. `WorldView`
already warms its models, effects and shader paths before revealing the first match
frame; an AR/XR presenter must also warm any new camera-frame or world-space-board
materials before its first placement/jump.

## Degrees of Freedom patterns

The concrete reference is `rhdeck/riches-at-the-edges` `origin/main` at
`a523d6c8290d10bcfa869b308e6d116c039b02b1`:

- [`docs/phone.md`](https://github.com/rhdeck/riches-at-the-edges/blob/a523d6c8290d10bcfa869b308e6d116c039b02b1/docs/phone.md),
  [`game/phone/glass.gd`](https://github.com/rhdeck/riches-at-the-edges/blob/a523d6c8290d10bcfa869b308e6d116c039b02b1/game/phone/glass.gd)
  and [`game/phone/held.gd`](https://github.com/rhdeck/riches-at-the-edges/blob/a523d6c8290d10bcfa869b308e6d116c039b02b1/game/phone/held.gd)
  keep swipe, two-finger movement and zoom, object focus, and AR placement as input
  and presentation concerns.
- [`docs/headset.md`](https://github.com/rhdeck/riches-at-the-edges/blob/a523d6c8290d10bcfa869b308e6d116c039b02b1/docs/headset.md)
  and [`game/headset/headset.gd`](https://github.com/rhdeck/riches-at-the-edges/blob/a523d6c8290d10bcfa869b308e6d116c039b02b1/game/headset/headset.gd)
  use one `world_scale` value in battlefield units per metre and
  `place(size, room_point, field_point)` to keep a chosen point of the field at a
  chosen point in the room. The established examples are about 1000 units/metre on a
  table, about 60 among ships and 2.5 beside a fighter. Godot caps XR `world_scale` at
  1000, so a larger field moves farther away.
- [`controls.gd`](https://github.com/rhdeck/riches-at-the-edges/blob/a523d6c8290d10bcfa869b308e6d116c039b02b1/game/headset/controls.gd)
  and [`controller.gd`](https://github.com/rhdeck/riches-at-the-edges/blob/a523d6c8290d10bcfa869b308e6d116c039b02b1/game/headset/controller.gd)
  separate action meanings from controller hardware. Two grips resize, one grip moves,
  the right stick turns, the left stick flies, double-trigger jumps to a pointed place,
  and B switches between the full field and the table.
- [`board.gd`](https://github.com/rhdeck/riches-at-the-edges/blob/a523d6c8290d10bcfa869b308e6d116c039b02b1/game/headset/board.gd)
  draws a Godot HUD into a SubViewport texture on a room board; `labels.gd`, `signs.gd`,
  `look.gd` and `veil.gd` cover world-aware text, visual treatment and comfort effects.
  [`game/command/nearby.gd`](https://github.com/rhdeck/riches-at-the-edges/blob/a523d6c8290d10bcfa869b308e6d116c039b02b1/game/command/nearby.gd)
  handles requests such as bringing boards or showing help without involving the model.
- `Stage.rehearse(true/false)` in the headset warms shaders and materials in darkness
  before the first jump. This game's existing `WorldView._prewarm()` is the phone
  baseline; any AR camera or world-board materials need their own prewarm step.

Degrees of Freedom has physical boards below the eyes and a whole-battle table, not a
separate waist-level minimap console. Neon Brass can add that compact console while
reusing the same scale/place and field-focus model. The source's comfort notes also
include claims written before a headset session; recheck those in a session before
using them as settled design evidence.
