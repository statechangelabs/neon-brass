shader_type spatial;
// Stones, bricks and torn iron that fly, bounce once and stay lying. The whole flight is worked out here from where,
// how fast and when a piece was thrown (render/foundry/havoc.gd), so a thousand of them cost one draw call.
// INSTANCE_CUSTOM: speed x, y, z and the second of the throw. COLOR: its color, and in alpha how hot it was.
uniform float now = 0.0;
uniform sampler2D light_tex : filter_linear, repeat_disable;
uniform sampler2D fog_tex : filter_linear;
uniform vec2 map_size = vec2(64.0);
uniform float fog_enabled = 0.0;
uniform float lamps = 1.0;
varying vec3 tint;
varying float hot;
varying vec3 wpos;
void vertex() {
	float t = max(now - INSTANCE_CUSTOM.w, 0.0);
	vec3 v = INSTANCE_CUSTOM.xyz;
	const float G = 11.0;
	float y0 = max(MODEL_MATRIX[3].y, 0.02);
	float down = (v.y + sqrt(max(v.y * v.y + 2.0 * G * y0, 0.0))) / G;       // when it lands
	float up2 = (G * down - v.y) * 0.32;                                    // and jumps once more
	float a = min(t, down), b = clamp(t - down, 0.0, 2.0 * up2 / G);
	vec3 d = vec3(v.x * (a + b * 0.4), v.y * a - 0.5 * G * a * a + up2 * b - 0.5 * G * b * b, v.z * (a + b * 0.4));
	float r = fract(sin(dot(v, vec3(12.9, 78.2, 37.7))) * 43758.5);
	vec3 axis = normalize(vec3(r - 0.5, fract(r * 7.7) - 0.5, fract(r * 31.3) - 0.5) + 0.001);
	float w = (6.0 + 12.0 * r) * (a + b * 0.6) + r * 6.0;
	float c = cos(w), s = sin(w);
	mat3 turn = mat3(c) + (1.0 - c) * outerProduct(axis, axis) + s * mat3(vec3(0.0, axis.z, -axis.y), vec3(-axis.z, 0.0, axis.x), vec3(axis.y, -axis.x, 0.0));
	float gone = smoothstep(75.0, 85.0, t);
	VERTEX = turn * VERTEX;
	NORMAL = turn * NORMAL;
	mat4 m = MODEL_MATRIX;
	m[3].xyz += d;
	m[3].y -= gone * 0.4;
	wpos = m[3].xyz;
	MODELVIEW_MATRIX = VIEW_MATRIX * m;
	MODELVIEW_NORMAL_MATRIX = mat3(MODELVIEW_MATRIX);
	tint = COLOR.rgb;
	hot = COLOR.a * exp(-t * 0.9);
}
void fragment() {
	float fog = mix(1.0, texture(fog_tex, wpos.xz / map_size).r, fog_enabled);
	float vis = smoothstep(0.15, 0.6, fog);
	ALBEDO = tint * vis;
	ROUGHNESS = 0.55;
	EMISSION = (vec3(2.2, 0.62, 0.10) * hot + tint * texture(light_tex, wpos.xz / map_size).rgb * 1.8 * lamps) * vis;
}
