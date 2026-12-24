shader_type spatial;
render_mode unshaded, cull_front, shadows_disabled, fog_disabled;
// A thin dark line round people and machines, so that each stands out of a crowd: the same form, a little larger, seen from inside.
uniform float width = 0.030;           // in tiles
instance uniform float built = 99.0;
void vertex() {
	float size = length(MODEL_MATRIX[0].xyz);
	VERTEX += NORMAL * width / max(size, 0.001);
}
void fragment() { ALBEDO = vec3(0.004, 0.005, 0.008); }
