shader_type spatial;
// Under a unit (#49): a soft contact shadow and a thin team ring on one ground quad. Replaces
// the glowing team disc + torus, so the unit's own silhouette and accents carry the team.
render_mode unshaded, blend_mix, depth_draw_never, cull_back, shadows_disabled, fog_disabled;

uniform vec4 color : source_color = vec4(0.15, 0.95, 1.0, 1.0);
uniform float ring = 0.85;       // ring opacity (0 = shadow only)
uniform float shadow = 0.6;      // contact shadow strength
uniform int corners = 0;         // 0: a circle; else a ring with so many corners, one pointing up the screen (allies)

varying vec2 at;                     // -1..1 across the quad, along the map's axes: the corners do not turn with the unit

void vertex() {
	vec2 v = (UV - 0.5) * 2.0;
	at = v.x * normalize(MODEL_MATRIX[0].xyz).xz + v.y * normalize(MODEL_MATRIX[2].xyz).xz;
}

void fragment() {
	vec2 p = at;
	float r = length(p);
	// ring at 0.62 of the half-size (= 0.42 x footprint on a 1.36 x footprint quad)
	float d = r - 0.62;
	if (corners > 0) {                   // distance to the polygon's sides, as large as the circle to the eye
		float seg = TAU / float(corners);
		float a = atan(p.x, -p.y);         // 0 at the top, where a corner is
		d = cos(mod(a, seg) - seg * 0.5) * r;
		d -= 0.78 * cos(seg * 0.5);
	}
	float w = fwidth(d);
	float rg = (1.0 - smoothstep(0.012, 0.012 + w, abs(d))) * ring;
	float sh = (1.0 - smoothstep(0.1, 0.72, r)) * shadow;
	float a = 1.0 - (1.0 - rg) * (1.0 - sh);
	ALBEDO = color.rgb * rg / max(a, 1e-4);
	ALPHA = a;
}
