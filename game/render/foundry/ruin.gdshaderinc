// How much of a broken building still stands, shared by its walls (thing.gdshaderinc) and by the heap inside it
// (ruin.gdshader), so that both break along the same ragged line. q: place on the footprint, -0.5 to 0.5;
// broken: 0 = whole, 1 = fallen; wound: 0 to 1, which side was hit. The answer is a share of the height of its eaves.
// From the bits of p (PCG), not from fract(sin()): that depends on how a graphics card rounds, and two
// neighbouring cells of ruin_noise may not agree on the corner they share. See street.gdshader (#162, #164).
float ruin_hash(vec2 p) {
	uvec2 v = floatBitsToUint(p);
	v = (v ^ (v >> 16u)) * 1664525u + 1013904223u;
	v.x += v.y * 1664525u;
	v.y += v.x * 1664525u;
	v ^= v >> 16u;
	v.x += v.y * 1664525u;
	v.y += v.x * 1664525u;
	return float((v.x ^ (v.x >> 16u)) >> 8u) / 16777216.0;
}
float ruin_noise(vec2 p) {
	vec2 i = floor(p), f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(ruin_hash(i), ruin_hash(i + vec2(1, 0)), f.x), mix(ruin_hash(i + vec2(0, 1)), ruin_hash(i + vec2(1, 1)), f.x), f.y);
}
float ruin_top(vec2 q, float broken, float wound) {
	if (broken <= 0.001) return 9.0;
	float a = wound * 6.2832;
	float side = smoothstep(-0.45, 0.60, dot(q, vec2(cos(a), sin(a))));
	float n = ruin_noise(q * 6.0 + wound * 40.0) * 0.55 + ruin_noise(q * 15.0 + wound * 9.0) * 0.45;
	float lost = broken * mix(mix(0.0, 2.1, side * side), 1.25, smoothstep(0.55, 1.0, broken)) + (n - 0.5) * 0.55 * smoothstep(0.0, 0.25, broken) * mix(side, 1.0, smoothstep(0.5, 0.8, broken));
	return lost < 0.04 ? 9.0 : max(1.0 - lost, 0.03 + 0.20 * n);
}
