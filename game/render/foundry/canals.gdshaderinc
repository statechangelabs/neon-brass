// Light that lies on the street lies differently on water: the stones that break it are gone, and small waves take their place.
uniform sampler2D water_tex : filter_linear, repeat_disable, hint_default_black;     // Foundry.water, set by Foundry.wet
uniform vec2 map_size = vec2(64.0);
uniform float canals = 0.0;
float ripple(vec2 p) {
	vec2 q = p * vec2(5.0, 11.0) + vec2(TIME * 0.5, TIME * -0.3);
	return 0.5 + 0.5 * sin(q.x + 1.7 * sin(q.y * 0.7 + TIME * 0.4)) * sin(q.y + 1.3 * sin(q.x * 0.6));
}
// `stones` is how strongly the street gives the light back here; on water it is little, and in short bright strokes.
float on_ground(vec2 xz, float stones) {
	if (canals < 0.5) return stones;
	float water = smoothstep(0.46, 0.54, texture(water_tex, xz / map_size).r);
	return water > 0.0 ? mix(stones, 0.10 + 0.55 * pow(ripple(xz), 5.0), water) : stones;
}
