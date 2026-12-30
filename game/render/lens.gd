extends RefCounted
## Shared by the camera and spatial audio without loading the world renderer.
## Lens (#33): a narrow FOV with a steeper pitch keeps towers upright and roughly halves the
## ground hidden behind them. `dist` stays the logical zoom (what every framing, pan-speed
## and zoom-limit number is tuned in); the camera sits DIST_K further out so the same
## ground width as the old 42-degree lens fits on screen.
const FOV := 25.0
const DIST_K := 1.7311   # tan(42/2) / tan(25/2)
