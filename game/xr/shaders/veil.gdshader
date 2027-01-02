shader_type spatial;
render_mode unshaded, depth_test_disabled, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
// A sheet 20 cm before the eyes: open in the middle, closing in from the edges
// while flying or turning, or dark altogether for a jump blink. Pattern and
// measures from Degrees of Freedom game/headset/shaders/veil.gdshader.
uniform float edge = 0.0;
uniform float dark = 0.0;
uniform float tight = 0.0;
varying vec2 at;

void vertex() {
	at = VERTEX.xy;
	VERTEX.z -= 0.2;
}

void fragment() {
	float r = length(at) / 0.22;
	ALBEDO = vec3(0.004, 0.006, 0.012);
	ALPHA = max(dark, edge * smoothstep(mix(0.7, 0.40, tight), mix(1.25, 0.95, tight), r));
}
