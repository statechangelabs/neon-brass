shader_type spatial;
render_mode unshaded, shadows_disabled;
// The rest of the city, far below the terrace the match is played on, in the air of the hour.
uniform sampler2D far_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec3 air = vec3(0.04, 0.07, 0.10);      // as on a screen, see data/light.json
uniform float day = 0.2;
varying vec3 wpos;
void vertex() { wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	vec3 a = texture(far_tex, wpos.xz / 58.0).rgb;
	float mist = texture(far_tex, wpos.zx / 170.0 + vec2(TIME * 0.0015, 0.0)).g;
	vec3 haze = pow(air, vec3(2.2));
	ALBEDO = a * mix(1.1, 2.6, day) + haze * (0.35 + 9.0 * mist);
}
