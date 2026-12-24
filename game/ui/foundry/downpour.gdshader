shader_type canvas_item;
render_mode blend_add;
// Rain before a painted page: three depths of streaks.
uniform float amount = 1.0;
uniform float wide = 1.78;
uniform float strike = 0.0;
float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
void fragment() {
	float c = 0.0;
	for (int i = 0; i < 3; i++) {
		float k = float(i);
		vec2 p = vec2(UV.x * wide, UV.y);
		p.x += p.y * (0.13 + 0.02 * k);                          // the wind
		vec2 g = p * vec2(58.0 - 15.0 * k, 3.4 - 0.9 * k);
		float col = floor(g.x);
		g.y -= TIME * (4.6 + 1.6 * k) * (0.85 + 0.3 * hash(vec2(col, k))) + hash(vec2(col, k + 5.0)) * 9.0;
		float h = hash(vec2(col, floor(g.y) + k * 17.0));
		float x = abs(fract(g.x) - 0.5), y = fract(g.y);
		c += step(0.70, h) * smoothstep(0.055 + 0.012 * k, 0.0, x) * smoothstep(0.0, 0.7, y) * smoothstep(1.0, 0.92, y) * (0.075 + 0.03 * k);
	}
	COLOR = vec4(vec3(0.62, 0.74, 0.88) * c * amount * (1.0 + 3.0 * strike), 1.0);
}
