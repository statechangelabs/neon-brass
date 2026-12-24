shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;
// A flash of light: ragged star toward the camera. INSTANCE_CUSTOM: start, seconds, turn, how far drawn out (0 = round).
uniform float now = 0.0;
varying vec3 tint;
varying float k;
varying float turn;
varying float star;
void vertex() {
	k = (now - INSTANCE_CUSTOM.x) / max(INSTANCE_CUSTOM.y, 0.001);
	float on = step(0.0, k) * step(k, 1.0);
	float size = length(MODEL_MATRIX[0].xyz) * (0.7 + 0.5 * k) * on;
	mat4 m = mat4(INV_VIEW_MATRIX[0] * size, INV_VIEW_MATRIX[1] * size, INV_VIEW_MATRIX[2] * size, MODEL_MATRIX[3]);
	m[3].xyz += INV_VIEW_MATRIX[2].xyz * (0.2 + 0.7 * size);      // see puffs.gdshader
	MODELVIEW_MATRIX = VIEW_MATRIX * m;
	tint = COLOR.rgb;
	turn = INSTANCE_CUSTOM.z;
	star = INSTANCE_CUSTOM.w;
}
void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p), a = atan(p.y, p.x) + turn;
	float ray = 0.55 + 0.30 * sin(a * 5.0) + 0.22 * sin(a * 9.0 + turn * 7.0) + 0.12 * sin(a * 17.0 - turn * 3.0);
	float edge = mix(1.0, clamp(ray, 0.12, 1.0), star);
	float glow = pow(clamp(1.0 - r / edge, 0.0, 1.0), 2.0) + 0.35 * pow(1.0 - clamp(r, 0.0, 1.0), 3.0);
	float core = smoothstep(0.34 * edge, 0.0, r);
	float fade = (1.0 - k) * (1.0 - k);
	ALBEDO = (tint * glow + vec3(1.0, 0.93, 0.8) * core * 1.5) * fade;
}
