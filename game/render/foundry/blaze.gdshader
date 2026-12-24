shader_type spatial;
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled;
// A fire that goes on: one card per fire, all of them one draw call (render/foundry/havoc.gd).
// INSTANCE_CUSTOM: seed, second it was lit, seconds it lives. The instance's scale is its size. COLOR.a: how fierce.
uniform float now = 0.0;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
varying float seed;
varying float power;
void vertex() {
	float t = now - INSTANCE_CUSTOM.y;
	seed = INSTANCE_CUSTOM.x;
	float left = INSTANCE_CUSTOM.z - t;
	power = smoothstep(0.0, 0.5, t) * smoothstep(0.0, min(6.0, INSTANCE_CUSTOM.z * 0.45), left) * COLOR.a;
	float size = length(MODEL_MATRIX[0].xyz) * mix(0.45, 1.0, power) * step(0.01, power);
	vec3 right = INV_VIEW_MATRIX[0].xyz, up = normalize(mix(INV_VIEW_MATRIX[1].xyz, vec3(0.0, 1.0, 0.0), 0.35));
	vec3 at = MODEL_MATRIX[3].xyz + INV_VIEW_MATRIX[2].xyz * 0.3 * size;
	VERTEX = at + (right * VERTEX.x * 1.55 + up * (VERTEX.y + 0.42) * 2.1) * size;
	MODELVIEW_MATRIX = VIEW_MATRIX;
}
vec3 glow(float t) {
	return vec3(1.25, 0.25, 0.035) * smoothstep(0.02, 0.38, t) + vec3(0.75, 0.62, 0.10) * smoothstep(0.36, 0.85, t) + vec3(0.5, 0.45, 0.30) * smoothstep(0.86, 1.0, t);
}
void fragment() {
	float x = UV.x * 2.0 - 1.0, y = 1.0 - UV.y;
	float t = now * 0.9 + seed * 13.0;
	float n1 = texture(noise_tex, vec2(x * 0.16 + seed, y * 0.22 - t * 0.42)).r;
	float n2 = texture(noise_tex, vec2(x * 0.42 - seed * 3.0, y * 0.50 - t * 0.85)).r;
	float sway = (n1 - 0.5) * 1.5 * y;
	float wide = mix(0.80, 0.10, pow(y, 0.75)) * smoothstep(-0.05, 0.30, y);
	float body = 1.0 - abs(x + sway) / max(wide, 0.02);
	float f = body * 0.75 + (n2 - 0.5) * 2.4 - y * 0.50 + 0.02;
	float hot = clamp(f, 0.0, 1.0) * smoothstep(-0.6, 0.15, body);
	float a = smoothstep(0.02, 0.30, hot);
	a *= smoothstep(1.0, 0.8, abs(x)) * smoothstep(1.0, 0.85, y);
	ALBEDO = glow(hot) * a * mix(0.5, 1.0, power);
	ALPHA = a * 0.62;
}
