shader_type spatial;
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled;
// One puff of fire, smoke or steam on a card that faces the camera (docs/new-look.md).
// age 0..1 is its life. heat 1 = a blast that cools to soot, 0 = only smoke in the color `tint`.
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
instance uniform float age = 0.0;
instance uniform float heat = 1.0;
instance uniform float seed = 0.0;
instance uniform vec4 tint = vec4(0.05, 0.045, 0.05, 1.0);
instance uniform vec4 gas = vec4(0.0, 0.0, 0.0, 0.0);   // neon in the fire: color, and how much of it

void vertex() {
	mat4 m = mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	m[0] *= length(MODEL_MATRIX[0]); m[1] *= length(MODEL_MATRIX[1]); m[2] *= length(MODEL_MATRIX[2]);
	MODELVIEW_MATRIX = VIEW_MATRIX * m;
}

vec3 ember(float t) {      // color of glowing gas from dull red to white
	return vec3(1.9, 0.52, 0.10) * smoothstep(0.05, 0.40, t) + vec3(1.6, 1.25, 0.40) * smoothstep(0.35, 0.75, t) + vec3(1.1, 1.0, 0.75) * smoothstep(0.75, 1.0, t);
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float grow = 0.45 + 0.55 * (1.0 - pow(1.0 - age, 3.0));
	vec2 q = p / grow;
	float r = length(q);
	vec2 s = vec2(seed * 0.37, seed * 0.71);
	float n1 = texture(noise_tex, q * 0.16 + s + vec2(0.0, age * 0.10)).r;
	float n2 = texture(noise_tex, q * 0.38 - s + (n1 - 0.5) * 0.35 + vec2(0.0, age * 0.22)).r;
	float n = n1 * 0.55 + n2 * 0.45;
	float body = 1.0 - r + (n - 0.5) * 1.1;                 // ragged ball
	float dens = smoothstep(0.0, 0.42 + age * 0.5, body - age * age * 0.45);
	float hot = heat * clamp(body * 1.5 + 0.30 - age * 2.7 + (n2 - 0.5) * 0.6, 0.0, 1.0);
	// smoke is lit from above and by its own fire
	float lit = 0.55 + 0.65 * clamp(-p.y * 0.6 + (n2 - 0.4), 0.0, 1.0);
	vec3 smoke = tint.rgb * lit + vec3(0.32, 0.09, 0.02) * heat * (1.0 - age) * smoothstep(0.2, 0.7, n);
	float a = dens * tint.a * (1.0 - smoothstep(0.55, 1.0, age));
	a *= smoothstep(1.0, 0.86, length(p));
	vec3 flame = mix(ember(hot), gas.rgb * 2.2 * smoothstep(0.05, 0.3, hot), gas.a * (1.0 - smoothstep(0.35, 0.85, hot)));
	ALBEDO = smoke * a + flame * a * mix(0.95, 0.62, gas.a);   // many puffs lie over each other: each stays modest
	ALPHA = a;
}
