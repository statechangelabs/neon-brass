// How much of a broken building still stands, shared by its walls (thing.gdshaderinc) and by the heap inside it
// (ruin.gdshader), so that both break along the same ragged line. q: place on the footprint, -0.5 to 0.5;
// broken: 0 = whole, 1 = fallen; wound: 0 to 1, which side was hit. The answer is a share of the height of its eaves.
float ruin_hash(vec2 p) { return fract(sin(dot(p, vec2(41.3, 289.1))) * 23758.5453); }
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
