shader_type spatial;
render_mode unshaded, shadows_disabled;
// The rest of the city, far below the terrace the match is played on.
uniform sampler2D far_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
varying vec3 wpos;
void vertex() { wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	vec3 a = texture(far_tex, wpos.xz / 58.0).rgb;
	vec3 mist = texture(far_tex, wpos.zx / 170.0 + vec2(TIME * 0.0015, 0.0)).rgb;
	ALBEDO = a * 1.25 + mist * vec3(0.22, 0.27, 0.36);
}
