shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;
// What a fire throws on the wet street around it: same instances as blaze.gdshader. With INSTANCE_CUSTOM.w = 1 it is the short
// light of a shot or a blast in the color COLOR.rgb, and the instance's scale is how far it reaches.
#include "canals.gdshaderinc"
uniform float now = 0.0;
uniform sampler2D relief_tex : filter_linear_mipmap, repeat_enable;
varying vec3 wpos;
varying float power;
varying vec3 tint;
void vertex() {
	float t = now - INSTANCE_CUSTOM.y;
	power = smoothstep(0.0, 0.5, t) * smoothstep(0.0, min(6.0, INSTANCE_CUSTOM.z * 0.45), INSTANCE_CUSTOM.z - t) * COLOR.a;
	power *= 0.82 + 0.18 * sin(now * 17.0 + INSTANCE_CUSTOM.x * 60.0) * sin(now * 7.3 + INSTANCE_CUSTOM.x * 20.0);
	tint = vec3(0.78, 0.25, 0.05);                  // many fires add up: each is an island in the dark and not a piece of day
	float reach = 3.6;
	if (INSTANCE_CUSTOM.w > 0.5) {
		float k = t / max(INSTANCE_CUSTOM.z, 0.001);
		power = step(0.0, k) * step(k, 1.0) * (1.0 - k) * (1.0 - k) * COLOR.a;
		tint = COLOR.rgb;
		reach = 2.0;
	}
	float size = length(MODEL_MATRIX[0].xyz) * step(0.01, power);
	wpos = vec3(MODEL_MATRIX[3].x, MODEL_MATRIX[3].y < -1.0 ? MODEL_MATRIX[3].y : 0.045, MODEL_MATRIX[3].z) + vec3(VERTEX.x, 0.0, -VERTEX.y) * reach * size;
	VERTEX = wpos;
	MODELVIEW_MATRIX = VIEW_MATRIX;
}
void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float k = pow(1.0 - clamp(length(p), 0.0, 1.0), 2.0);
	float stone = texture(relief_tex, wpos.xz / 2.1).b;
	ALBEDO = tint * k * power * 0.62 * on_ground(wpos.xz, 0.35 + 1.3 * smoothstep(0.35, 0.80, stone));
}
