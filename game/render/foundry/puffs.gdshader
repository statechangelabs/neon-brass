shader_type spatial;
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled;
// All puffs of fire, smoke and dust in one draw call (render/foundry/havoc.gd): the picture of fire.gdshader, with its way
// worked out here. The instance's transform carries numbers and not a turn: origin = where it began, first column = the
// speed it drifts at, second = size and how much neon is in it, third = the neon's color.
// INSTANCE_CUSTOM: second it began, seconds it lives, heat, seed. COLOR: its tint.
uniform float now = 0.0;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
varying float age;
varying float heat;
varying float seed;
varying vec4 tint;
varying vec4 gas;

void vertex() {
	float t = now - INSTANCE_CUSTOM.x;
	age = clamp(t / max(INSTANCE_CUSTOM.y, 0.001), 0.0, 1.0);
	heat = INSTANCE_CUSTOM.z;
	seed = INSTANCE_CUSTOM.w;
	tint = COLOR;
	gas = vec4(MODEL_MATRIX[2].xyz, MODEL_MATRIX[1].y);
	float size = MODEL_MATRIX[1].x * step(0.0, t) * step(t, INSTANCE_CUSTOM.y);
	vec3 way = MODEL_MATRIX[0].xyz;
	vec3 at = MODEL_MATRIX[3].xyz + way * t * vec3(1.0, 1.0 - 0.25 * age, 1.0);      // it climbs slower and slower
	at += INV_VIEW_MATRIX[2].xyz * size * 0.36;          // nearer to the camera, or the street would cut its lower edge off straight
	VERTEX = at + (INV_VIEW_MATRIX[0].xyz * VERTEX.x + INV_VIEW_MATRIX[1].xyz * VERTEX.y) * size;
	MODELVIEW_MATRIX = VIEW_MATRIX;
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
