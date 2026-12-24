shader_type spatial;
render_mode unshaded, shadows_disabled;
// The rest of the city, far below the terrace the match is played on: dark roofs, lit windows, streets with moving lamps,
// and low cloud that takes their light. In the air of the hour.
uniform sampler2D far_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec3 air = vec3(0.04, 0.07, 0.10);      // as on a screen, see data/light.json
uniform float day = 0.2;
uniform float lamps = 1.0;
uniform float flash = 0.0;
varying vec3 wpos;
float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
void vertex() { wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	vec2 uv = wpos.xz / 58.0;
	vec3 a = texture(far_tex, uv).rgb;
	vec3 haze = pow(air, vec3(2.2));
	// the drawing is made of roofs in blue haze and warm windows: the haze goes, the windows glow
	float warm = max(a.r - a.b * 0.92, 0.0), cold = max(a.g - a.r * 1.25, 0.0);
	vec3 roofs = max(a - vec3(0.008, 0.011, 0.015), vec3(0.0)) * vec3(1.5, 1.8, 2.5) * mix(0.9, 3.0, day);
	vec3 light = (vec3(1.0, 0.55, 0.18) * smoothstep(0.004, 0.05, warm) * 0.75 + vec3(0.1, 0.85, 1.0) * smoothstep(0.012, 0.05, cold) * 0.35) * lamps;
	// small lamps in rows, some of them on their way
	vec2 g = wpos.xz * vec2(0.9, 0.55) + vec2(0.0, 0.0);
	vec2 c = floor(g);
	float row = step(0.80, hash(vec2(c.y, 3.0)));
	vec2 q = fract(g + vec2(TIME * 0.10 * (hash(vec2(c.y, 9.0)) - 0.5) * row, 0.0)) - 0.5;
	c.x = floor(g.x + TIME * 0.10 * (hash(vec2(c.y, 9.0)) - 0.5) * row);
	float on = step(0.72, hash(c));
	float dot_ = exp(-dot(q * vec2(1.0, 1.6), q * vec2(1.0, 1.6)) * 260.0);
	vec3 tint = hash(c + 5.0) > 0.9 ? vec3(1.0, 0.15, 0.6) : (hash(c + 5.0) > 0.8 ? vec3(0.1, 0.8, 1.0) : vec3(1.0, 0.6, 0.25));
	light += tint * dot_ * on * 0.9 * lamps;
	float bank = texture(far_tex, wpos.zx / 170.0 + vec2(TIME * 0.0015, 0.0)).g + texture(far_tex, wpos.xz / 93.0 - vec2(TIME * 0.0022, TIME * 0.0008)).g;
	float mist = smoothstep(0.045, 0.16, bank);
	vec3 cloud = haze * (0.9 + 3.0 * day) + vec3(0.010, 0.014, 0.024) + light * 0.10 + vec3(0.25, 0.30, 0.42) * flash;
	ALBEDO = mix(roofs + light, cloud, mist * 0.72);
}
