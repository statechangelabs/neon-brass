shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled;
// The beam of a searchlight in wet air: strongest at the lamp, gone before the street, soft at its rim.
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
instance uniform vec4 tint : source_color = vec4(1.0, 0.93, 0.80, 1.0);
instance uniform float power = 1.0;
varying vec3 wpos;
void vertex() { wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	float down = UV.y * 2.0;      // the side of a cylinder: 0 at its upper rim, 1 at the lower one
	float rim = pow(clamp(abs(dot(normalize(NORMAL), VIEW)), 0.0, 1.0), 2.2);
	float air = 0.55 + 0.9 * texture(noise_tex, vec2(wpos.x * 0.21 + TIME * 0.05, wpos.z * 0.21 + wpos.y * 0.3)).r;
	ALBEDO = tint.rgb * power * rim * air * pow(1.0 - clamp(down, 0.0, 1.0), 1.6) * 0.34;
}
