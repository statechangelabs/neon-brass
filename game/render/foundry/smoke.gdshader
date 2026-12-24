shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled;
// The column of smoke over a fire: it climbs, leans with the wind and thins out. Same instances as blaze.gdshader.
uniform float now = 0.0;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform vec3 air = vec3(0.05, 0.07, 0.10);
uniform float flash = 0.0;
varying float seed;
varying float power;
varying float fire;
void vertex() {
	float t = now - INSTANCE_CUSTOM.y;
	seed = INSTANCE_CUSTOM.x;
	float left = INSTANCE_CUSTOM.z + 9.0 - t;                 // it goes on smoking when the fire is out
	power = smoothstep(0.2, 2.5, t) * smoothstep(0.0, 8.0, left);
	fire = smoothstep(0.0, 6.0, INSTANCE_CUSTOM.z - t);
	float size = length(MODEL_MATRIX[0].xyz) * step(0.01, power);
	float up = VERTEX.y + 0.5;
	vec3 way = vec3(0.75, 2.5, -0.55) * smoothstep(0.0, 4.0, t);
	vec3 across = INV_VIEW_MATRIX[0].xyz;
	vec3 at = MODEL_MATRIX[3].xyz + vec3(0.0, 0.25 * size, 0.0) + way * size * vec3(up * up, up, up * up);
	VERTEX = at + across * VERTEX.x * mix(0.9, 2.7, up) * size;
	MODELVIEW_MATRIX = VIEW_MATRIX;
}
void fragment() {
	float x = UV.x * 2.0 - 1.0, y = 1.0 - UV.y;
	float t = now * 0.16 + seed * 7.0;
	float n = texture(noise_tex, vec2(x * 0.20 + seed, y * 0.42 - t)).r * 0.55 + texture(noise_tex, vec2(x * 0.45 - seed, y * 0.95 - t * 1.7)).r * 0.45;
	float body = 1.0 - abs(x) + (n - 0.5) * 1.3;
	float d = smoothstep(0.12, 0.85, body) * smoothstep(0.0, 0.10, y) * smoothstep(1.0, 0.45, y) * smoothstep(1.0, 0.75, abs(x));
	ALBEDO = air * (0.45 + 1.1 * n) + vec3(0.62, 0.20, 0.05) * fire * exp(-y * 3.2) * n * n + vec3(0.4, 0.45, 0.55) * flash * n;
	ALPHA = d * 0.58 * power;
}
