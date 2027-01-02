shader_type canvas_item;
// The burning ship of the start page: what is bright and orange in the drawing is fire, and fire licks upward.
uniform vec4 haze : source_color = vec4(0.09, 0.14, 0.19, 1.0);
uniform float far = 0.2;               // how much air lies before it
uniform float dim = 1.0;
// From the bits of p (PCG), not from fract(sin()): that depends on how a graphics card rounds, and two
// neighbouring cells of vnoise may not agree on the corner they share. See street.gdshader (#162, #164).
float hash(vec2 p) {
	uvec2 v = floatBitsToUint(p);
	v = (v ^ (v >> 16u)) * 1664525u + 1013904223u;
	v.x += v.y * 1664525u;
	v.y += v.x * 1664525u;
	v ^= v >> 16u;
	v.x += v.y * 1664525u;
	v.y += v.x * 1664525u;
	return float((v.x ^ (v.x >> 16u)) >> 8u) / 16777216.0;
}
float vnoise(vec2 p) {
	vec2 i = floor(p), f = fract(p), u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), u.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), u.x), u.y);
}
float hot(vec4 q) { return smoothstep(0.42, 0.85, q.r) * smoothstep(0.18, 0.50, q.r - q.b) * q.a; }
void fragment() {
	vec4 c = texture(TEXTURE, UV);
	float still = hot(c);
	vec3 blaze = vec3(0.0);
	for (int i = 1; i <= 7; i++) {              // each flame is the fire below it, torn by the wind and moved up
		float k = float(i) / 7.0;
		vec2 n = vec2(vnoise(vec2(UV.x * 26.0, UV.y * 15.0 + TIME * 3.4) + k * 3.0), vnoise(vec2(UV.x * 40.0 + 9.0, UV.y * 20.0 + TIME * 4.4)));
		vec2 p = UV + vec2((n.x - 0.5) * 0.030 - 0.018 * k, k * 0.21 * (0.35 + n.y));
		vec4 q = texture(TEXTURE, p);
		blaze += q.rgb * hot(q) * (1.0 - k) * smoothstep(0.25, 0.75, n.y + 0.45 * (1.0 - k)) * step(p.y, 1.0);
	}
	float flicker = 0.80 + 0.45 * vnoise(vec2(TIME * 7.0, UV.x * 12.0));
	vec3 body = mix(c.rgb * (1.0 - 0.35 * still), haze.rgb, far) + c.rgb * still * flicker * 0.75;
	vec3 light = blaze * vec3(1.0, 0.72, 0.42) * 0.62;
	float glow = clamp(max(light.r, light.g), 0.0, 1.0);
	COLOR = vec4((mix(light / max(glow, 0.001), body, c.a) + light * c.a) * dim, max(c.a, glow));
}
