shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled;
// The neon gas in its cells. It flares in the owner's color where the cloth has just burned away.
#include "res://render/foundry/burn.gdshaderinc"
instance uniform vec4 team : source_color = vec4(1.0, 0.2, 0.6, 1.0);
void vertex() { at = VERTEX; }
void fragment() {
	float b = burnt(at * vec3(1.15, 1.15, 1.0));
	float here = smoothstep(-0.02, 0.05, b) * (1.0 - smoothstep(0.10, 0.42, b));
	if (here < 0.01) discard;
	float n = texture(noise_tex, vec2(at.z * 3.0 - TIME * 0.9, at.y * 3.5 + at.x * 2.0 + TIME * 0.5)).r;
	float m = texture(noise_tex, vec2(at.z * 7.0 + TIME * 1.4, at.x * 6.0 - TIME * 0.8)).r;
	float curl = smoothstep(0.38, 0.75, n * 0.6 + m * 0.45);
	float face = 0.35 + 0.65 * abs(dot(NORMAL, VIEW));
	vec3 col = mix(team.rgb * 1.7, heat(0.85), smoothstep(0.55, 0.95, curl) * (1.0 - smoothstep(0.0, 0.2, b)));
	ALBEDO = col * here * curl * face * 0.85;
	ALPHA = 1.0;
}
