shader_type spatial;
render_mode unshaded, blend_premul_alpha, cull_disabled, depth_draw_never, shadows_disabled;
// A wall of fire over the burning part of an airship: several copies of the hull, each lifted further
// by heat and wind and torn more. layer 0 lies on the hull, layer 1 carries the tips of the tongues.
#include "res://render/foundry/burn.gdshaderinc"
instance uniform vec4 team : source_color = vec4(1.0, 0.2, 0.6, 1.0);
instance uniform float layer = 0.0;
instance uniform float fierce = 1.0;
varying float up;

void vertex() {
	at = VERTEX;
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 nw = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	up = clamp(nw.y * 0.7 + 0.45, 0.0, 1.0);
	float n = textureLod(noise_tex, vec2(at.z * 1.7 - TIME * 0.55, at.x * 2.2 + TIME * 0.35), 0.0).r;
	float size = length(MODEL_MATRIX[0].xyz);
	vec3 lift = vec3(0.16, 0.34, -0.10) * (0.35 + 1.3 * n) * layer * up * fierce + nw * 0.012;
	VERTEX += (inverse(MODEL_MATRIX) * vec4(lift * size, 0.0)).xyz;
}

void fragment() {
	float b = burnt(at);
	float here = smoothstep(-0.05, 0.03, b) * (1.0 - smoothstep(0.16, 0.50, b));
	if (here < 0.02) discard;
	float a1 = texture(noise_tex, vec2(at.z * 2.1 + layer * 0.35 - TIME * 0.45, at.x * 2.6 - at.y * 1.1 + layer * 0.55 + TIME * 0.95)).r;
	float a2 = texture(noise_tex, vec2(at.z * 5.5 + layer * 0.8 - TIME * 1.0, at.x * 5.0 - at.y * 2.0 + layer * 1.3 + TIME * 1.9)).r;
	float n = a1 * 0.62 + a2 * 0.38;
	float cut = mix(0.36, 0.66, layer) + (1.0 - here) * 0.30 + (1.0 - up) * 0.10;
	float body = smoothstep(cut, cut + 0.14, n);
	if (body < 0.01) discard;
	float core = smoothstep(cut + 0.12, cut + 0.30, n) * (1.0 - layer);
	vec3 root = vec3(1.55, 0.50, 0.08);
	vec3 tip = team.rgb * 1.35;
	vec3 col = mix(root, tip, smoothstep(0.05, 0.55, layer + (0.55 - n) * 0.5));
	col = mix(col, vec3(1.7, 1.35, 0.75), core * 0.8);
	float a = body * mix(0.62, 0.40, layer) * here;
	ALBEDO = col * a;
	ALPHA = a * 0.55;         // partly additive: fire lights what is behind it, but does not bleach it
}
