shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
// The ground that a lamp of the Lamplighters lights (a rule of the match, so its edge has to be read): gaslight that lies on the
// wet stones, strong at the lamp, thin far out, and gathered once more at the rim.
#include "canals.gdshaderinc"
uniform sampler2D relief_tex : filter_linear_mipmap, repeat_enable;
uniform float radius = 6.0;       // tiles
uniform float lamps = 1.0;
varying vec3 wpos;
void vertex() { wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	float r = length(UV * 2.0 - 1.0);
	float inward = (1.0 - r) * radius;                                   // tiles from the rim
	float w = fwidth(inward);
	float stone = texture(relief_tex, wpos.xz / 2.1).b;
	float wet = on_ground(wpos.xz, 0.30 + 1.2 * smoothstep(0.35, 0.80, stone));
	float near = pow(clamp(1.0 - r, 0.0, 1.0), 2.2) * 0.26;
	float rim = exp(-max(inward, 0.0) * 2.4) * 0.13;
	float line = 1.0 - smoothstep(0.022, 0.022 + w * 1.2, abs(inward - 0.05));
	float k = ((near + 0.014 + rim) * wet + line * 0.34) * smoothstep(-w, w, inward);
	ALBEDO = vec3(1.0, 0.60, 0.22) * k * mix(0.55, 1.0, lamps);
}
