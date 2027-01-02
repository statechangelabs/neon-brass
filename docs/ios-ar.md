# iOS spectator, coach and future AR

Neon Brass already renders its 3D battlefield with Godot 4.7.2's Mobile renderer and
ships the same `WorldView`/`.glb` assets on iOS. The phone entry offers a scripted AI
match, a two-bot night-shift skirmish, and a phone-sized coach setup for an
OpenAI-compatible model server.
In a match, one finger orbits and pans, two fingers zoom, a double-tap moves the camera
focus, and the floating minimap jumps to another part of the field. The console follows
the safe area in portrait and landscape. Coach orders go through the existing coached
model path, and the Notes sheet keeps the model's strategy, current order and reasoning
readable. Phone coaching uses typed orders; microphone input and direct unit micro
controls are not part of this slice.

On iOS, the root canvas uses an orientation-matched logical base (430 × 932 portrait,
932 × 430 landscape) so touch targets and type stay legible without changing the
desktop or web canvas size.

This desktop-rendered portrait preview shows the phone console layout; it is not a
capture from the iPhone:

![Neon Brass portrait phone-console preview rendered on desktop](screens/ios/phone-portrait-desktop-preview.png)

The coach setup asks for an endpoint URL and model ID; it can also accept an optional
API key kept in process memory only. The phone app does not bundle a model server and
sends no request until the user starts the coached match. The entered endpoint receives
live match observations and coach orders, so remote model providers may charge per call.
Local network connections use iOS's local-network privacy description. The microphone
and photo-library strings say those APIs are unused in this iOS build.

![Phone-sized coach setup preview at 430 by 932](screens/ios/phone-coach-setup-portrait.png)

![Phone-sized coach setup preview at 932 by 430](screens/ios/phone-coach-setup-landscape.png)

## Build and deploy

The tracked iOS export preset targets iPhone, iOS 15+, and the public bundle identifier
`ai.statechange.neon-brass`. It keeps a placeholder Team ID; set `IOS_TEAM_ID` locally
to the team selected in Xcode Accounts, then let Xcode's automatic signing use its
development profile. The iOS 15 minimum matches the supported deployment range in the
installed Xcode 27.3. Keep the local team setting out of the repository. The preset
exports an Xcode project only; the Godot iOS template is `4.7.2.stable/ios.zip`.

From the repository root:

```sh
godot --headless --path game --import
godot --headless --path game --export-debug "iOS" "../export/ios/Neon Brass.xcodeproj"
xcodebuild -project "export/ios/Neon Brass.xcodeproj" -scheme "Neon Brass" -configuration Debug -sdk iphoneos -destination "id=$IOS_DEVICE_ID" -allowProvisioningUpdates -allowProvisioningDeviceRegistration -derivedDataPath "export/ios-derived" DEVELOPMENT_TEAM="$IOS_TEAM_ID" PRODUCT_BUNDLE_IDENTIFIER="ai.statechange.neon-brass" CODE_SIGN_STYLE=Automatic build
xcrun devicectl device install app --device "$IOS_DEVICE_ID" "export/ios-derived/Build/Products/Debug-iphoneos/Neon Brass.app"
xcrun devicectl device process launch --device "$IOS_DEVICE_ID" ai.statechange.neon-brass
```

Get `IOS_DEVICE_ID` from the local `xcrun devicectl list devices` output and set it in
the shell for that deploy. If the bundle identifier was changed locally, use that same
identifier for launch. Keep `export/` local; it contains the generated project and
signing changes. If Xcode asks for a device unlock, Trust prompt or Developer Mode
action, complete that on the phone and retry the install. Godot's 4.7 export notes that
the iOS Simulator only supports the Compatibility renderer. The 4.7.2 template on this
Mac contains an x86_64 simulator slice only: an arm64 Simulator link reports x86_64
objects and fails with an unresolved `_main`, while an x86_64 build cannot install on
the Apple Silicon simulator. Use the phone for the Mobile renderer and offscreen
430 × 932 / 932 × 430 captures for non-camera layout checks.

An earlier USB run of this branch captured the iPhone lobby and live 3D spectator view:

![Neon Brass phone lobby on iPhone 14 Pro](screens/ios/iphone-14-pro-launch.png)

![Neon Brass 3D spectator match on iPhone 14 Pro](screens/ios/iphone-14-pro-spectator.png)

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
  separate action meanings from controller hardware. Both grips hold-and-draw to resize,
  one grip moves, the right stick turns on both axes, the left stick flies,
  double-trigger jumps to a pointed place, and B switches between the full field and
  the table. Each move also has spoken words such as “take me to Crown” and “boards to
  me”, so the observer model is not tied to a controller.
- [`board.gd`](https://github.com/rhdeck/riches-at-the-edges/blob/a523d6c8290d10bcfa869b308e6d116c039b02b1/game/headset/board.gd)
  draws a Godot HUD into a SubViewport texture on a room board; `labels.gd`, `signs.gd`,
  `look.gd` and `veil.gd` cover world-aware text, visual treatment and comfort effects.
  [`game/command/nearby.gd`](https://github.com/rhdeck/riches-at-the-edges/blob/a523d6c8290d10bcfa869b308e6d116c039b02b1/game/command/nearby.gd)
  handles requests such as bringing boards or showing help without involving the model.
- Comfort and reach are part of the presentation adapter: use a vignette only while
  flying or turning; place boards below the eyes, about 86 cm away, and call them in
  when needed rather than pinning them to the head. Text below 0.6 degrees prompts the
  observer to call the board closer. A resting finger must not grab: require a squeeze.
- `Stage.rehearse(true/false)` in the headset warms shaders and materials in darkness
  before the first jump. This game's existing `WorldView._prewarm()` is the phone
  baseline; any AR camera or world-board materials need their own prewarm step.

The merged PC OpenXR observer now includes the waist-level minimap + console as well as
the below-eye boards. Its current architecture and controls are in
[`docs/vr-observer.md`](https://github.com/statechangelabs/neon-brass/blob/main/docs/vr-observer.md)
(merged from PR #222); the same observer, `world_scale`, `place(size, room_point,
field_point)` and field-focus model can carry between phone, tabletop AR and headset.
The source's comfort notes also include claims written before a headset session; recheck
those in a session before using them as settled design evidence.
