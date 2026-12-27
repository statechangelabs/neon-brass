shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;
// The light a lantern, a furnace or a headlamp throws on the wet street before it: broken by the stones.
#include "canals.gdshaderinc"
uniform sampler2D relief_tex : filter_linear_mipmap, repeat_enable;
uniform vec4 tint : source_color = vec4(1.0, 0.62, 0.25, 1.0);
uniform float power = 0.5;
uniform float lamps = 1.0;
varying vec3 wpos;
void vertex() { wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float k = pow(1.0 - clamp(length(p), 0.0, 1.0), 2.4) * 1.35;      // no rim: light has none
	float stone = texture(relief_tex, wpos.xz / 2.1).b;
	ALBEDO = tint.rgb * k * power * mix(0.35, 1.0, lamps) * on_ground(wpos.xz, 0.45 + 1.1 * smoothstep(0.35, 0.80, stone));
}
