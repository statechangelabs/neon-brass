shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_back, shadows_disabled, fog_disabled;
// The glass of a Neon Mast (art/mast.py builds its iron). It says at a glance who holds the mast: the gas in it burns in the
// owner's color, and while somebody takes it, their light rises from the foot as far as they have come.
uniform vec3 held = vec3(0.8, 0.76, 1.0);     // the owner's color
uniform float owned = 0.0;                     // 0 = nobody's: only a spark at the foot
uniform vec3 taker = vec3(1.0);
uniform float taken = 0.0;                     // how far the capture is, 0 to 1
uniform float high = 1.56;                     // tiles
varying float up;
varying float turn;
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
void vertex() {
	up = VERTEX.y / high + 0.5;
	turn = atan(VERTEX.x, VERTEX.z);
}
void fragment() {
	float face = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float across = sqrt(max(1.0 - face * face, 0.0));
	// threads of light that wind upward in the gas
	float w = 0.42 * sin(up * 17.0 - TIME * 5.0) + 0.30 * sin(up * 31.0 + TIME * 7.3);
	float side = sign(sin(turn)) * across;
	float thread = exp(-pow((side - w * 0.55) * 6.5, 2.0)) + 0.7 * exp(-pow((side + w * 0.45) * 8.0, 2.0));
	float gas = 0.55 + 0.6 * vnoise(vec2(turn * 2.0, up * 9.0 - TIME * 2.4));
	float edge = 0.02 + 0.015 * sin(TIME * 23.0 + turn * 3.0);
	float below = 1.0 - smoothstep(taken - edge, taken + edge, up);
	below *= step(0.001, taken);
	vec3 light = held * mix(0.10 + 1.3 * exp(-up * 16.0), 1.0, owned) * (1.0 - 0.55 * step(0.001, taken) * (1.0 - below));
	light = mix(light, taker * (1.15 + 0.5 * step(0.4, hash(vec2(floor(TIME * 18.0), 3.0)))), below);
	float rise = below * exp(-abs(up - taken) * 26.0) * step(0.001, taken);          // the front of the rising light is the brightest
	float power = max(owned, below);
	light = pow(light, vec3(1.35));                                                   // deep color, and not the pastel that the film makes of bright light
	vec3 c = light * (0.34 * gas + 0.85 * thread * (0.25 + 0.75 * power) + 0.16 * face) + taker * rise * 1.3;
	c += mix(vec3(0.0), vec3(1.0), 0.16 * thread * power * face);                     // the threads are white at heart
	float rim = pow(1.0 - face, 2.2);
	c += vec3(0.42, 0.50, 0.60) * rim * 0.30;                                          // the glass itself
	c += vec3(0.8, 0.9, 1.0) * smoothstep(0.93, 1.0, cos(turn + 0.9)) * 0.16;          // and the sky in it
	ALBEDO = c;
	ALPHA = clamp(0.20 + 0.62 * power * (0.5 + 0.5 * face) + 0.35 * thread * (0.2 + power) + 0.4 * rim + exp(-up * 16.0) * 0.5, 0.0, 0.96);
}
