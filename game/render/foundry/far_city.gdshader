shader_type spatial;
render_mode unshaded, shadows_disabled;
// The rest of the city, far below the terrace the match is played on, asleep under low cloud, in the air of the hour. It is
// drawn bright and kept dim here: it lies behind everything and must never be louder than a fight.
uniform sampler2D far_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform vec3 air = vec3(0.04, 0.07, 0.10);      // as on a screen, see data/light.json
uniform float day = 0.2;
uniform float lamps = 1.0;
uniform float flash = 0.0;
varying vec3 wpos;
void vertex() { wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	vec3 a = texture(far_tex, wpos.xz / 29.0).rgb;
	float lit = smoothstep(0.06, 0.45, a.r - a.b * 0.8);           // streets and windows; the rest are roofs
	vec3 roofs = a * vec3(0.62, 0.86, 1.35) * mix(0.24, 1.5, day);
	vec3 city = mix(roofs, a * vec3(0.85, 0.72, 0.62) * mix(0.045, 0.095, lamps), lit);
	float n = texture(noise_tex, wpos.xz / 74.0 + vec2(TIME * 0.0030, TIME * 0.0012)).r * 0.6 + texture(noise_tex, wpos.xz / 31.0 - vec2(TIME * 0.0042, 0.0)).r * 0.4;
	float cloud = smoothstep(0.30, 0.56, n) * 0.93;
	vec3 haze = pow(air, vec3(2.2));
	vec3 bank = haze * (1.4 + 3.0 * day) + vec3(0.006, 0.009, 0.016) + a * lit * 0.03 * lamps + vec3(0.22, 0.27, 0.38) * flash;
	ALBEDO = mix(city, bank, cloud) + roofs * flash * 2.0;
}
