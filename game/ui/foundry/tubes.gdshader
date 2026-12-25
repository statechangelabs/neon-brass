shader_type canvas_item;
render_mode blend_add;
// Neon tubes: lines of glass with a corner each, given by their three points in pixels. The glow is worked out from the distance.
uniform vec2 room = vec2(600.0, 400.0);        // the size of the sign, pixels
uniform vec4 lines[4];                          // from.xy, corner.xy
uniform vec4 ends[4];                           // end.xy, how brightly it burns, 0 = left color, 1 = right color
uniform float thick = 2.4;
uniform vec4 left : source_color = vec4(0.10, 0.95, 1.0, 1.0);
uniform vec4 right : source_color = vec4(1.0, 0.18, 0.85, 1.0);

float seg(vec2 p, vec2 a, vec2 b) {
	vec2 d = b - a;
	return length(p - a - d * clamp(dot(p - a, d) / max(dot(d, d), 0.001), 0.0, 1.0));
}
void fragment() {
	vec2 p = UV * room;
	vec3 c = vec3(0.0);
	for (int i = 0; i < 4; i++) {
		float r = thick * 4.0;
		// bent glass: the corner is cut by an arc
		vec2 a = lines[i].xy, k = lines[i].zw, b = ends[i].xy;
		vec2 u = normalize(a - k), v = normalize(b - k);
		vec2 m = k + (u + v) * r;
		float d = min(seg(p, a, k + u * r), seg(p, k + v * r, b));
		vec2 q = p - m;
		if (dot(q, u) < 0.0 && dot(q, v) < 0.0) {
			d = min(d, abs(length(q) - r));
		}
		vec3 tint = mix(left.rgb, right.rgb, ends[i].w);
		float on = ends[i].z;
		float tube = 1.0 - smoothstep(thick - 0.8, thick + 0.8, d);
		c += tint * on * (0.55 * exp(-max(d - thick, 0.0) / (thick * 2.2)) + 0.16 * exp(-d / (thick * 11.0)));
		c += mix(tint * 0.05, mix(tint, vec3(1.0), 0.75 * (1.0 - smoothstep(0.0, thick, d))), on) * tube;
	}
	COLOR = vec4(c, 1.0);
}
