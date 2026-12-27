shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
// The lit ground of one team of Lamplighters (LitGround): gaslight on wet stones. Strong at each lamp, thin far out, gathered once
// more along the edge of all lights together, which is the line that counts for the rules. In it the white fire of flares.
#include "canals.gdshaderinc"
uniform sampler2D relief_tex : filter_linear_mipmap, repeat_enable;
uniform vec4 lights[32];          // x, z, radius
uniform int count = 0;
uniform vec4 flares[8];           // x, z, radius, how brightly it still burns
uniform int flare_count = 0;
uniform float lamps = 1.0;
varying vec3 wpos;
void vertex() { wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	vec2 p = wpos.xz;
	float w = max(length(dFdx(p)), length(dFdy(p)));
	float inward = -99.0;                                                // tiles from the edge of all lights, below 0 it is dark
	float bright = 0.0;
	for (int i = 0; i < count; i++) {
		float d = distance(p, lights[i].xy);
		inward = max(inward, lights[i].z - d);
		bright = max(bright, pow(clamp(1.0 - d / lights[i].z, 0.0, 1.0), 2.2));
	}
	float stone = texture(relief_tex, p / 2.1).b;
	float wet = on_ground(p, 0.30 + 1.2 * smoothstep(0.35, 0.80, stone));
	float rim = exp(-max(inward, 0.0) * 2.4) * 0.13;
	float line = 1.0 - smoothstep(0.026, 0.026 + w * 1.2, abs(inward - 0.06));
	vec3 c = vec3(1.0, 0.60, 0.22) * ((bright * 0.26 + 0.016 + rim) * wet + line * 0.36) * smoothstep(-w, w, inward) * mix(0.55, 1.0, lamps);
	for (int i = 0; i < flare_count; i++) {
		float d = distance(p, flares[i].xy), r = flares[i].z;
		float in_it = r - d;
		float shiver = 0.86 + 0.14 * sin(TIME * 23.0 + float(i) * 2.0) * sin(TIME * 9.1 + d * 3.0);
		float hot = pow(clamp(1.0 - d / r, 0.0, 1.0), 2.6) * 0.95 + exp(-d * d * 16.0) * 1.5;
		float edge = 1.0 - smoothstep(0.02, 0.02 + w * 1.2, abs(in_it - 0.05));
		c += vec3(1.0, 0.90, 0.72) * (hot * wet * shiver + edge * 0.30 + exp(-max(in_it, 0.0) * 4.0) * 0.10 * wet) * smoothstep(-w, w, in_it) * flares[i].w;
	}
	ALBEDO = c;
}
