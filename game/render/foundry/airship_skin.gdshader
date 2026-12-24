shader_type spatial;
render_mode cull_disabled;
// Cloth, fins and cabin of an airship. color_tex: colors, alpha cuts the fins out. mask_tex as in thing.gdshaderinc.
#include "res://render/foundry/burn.gdshaderinc"
uniform sampler2D color_tex : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D mask_tex : filter_linear_mipmap_anisotropic;
instance uniform vec4 team : source_color = vec4(0.0, 0.0, 0.0, 1.0);
instance uniform float lit = 1.0;
instance uniform vec3 seat = vec3(0.0);   // where a turret stands on the ship
uniform float lamps = 1.0;
varying vec3 wnorm;

void vertex() {
	at = VERTEX + seat;
	wnorm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec4 t = texture(color_tex, UV);
	if (t.a < 0.5) discard;
	float b = burnt(at);
	// COLOR.g: 1 = cloth that burns away, 0 = metal that only blackens
	float rag = 0.0;
	if (b > 0.0 && COLOR.g > 0.5) {
		// Some panels between the ribs hold on: black, torn sheets with glowing edges that go piece by piece.
		vec2 panel = floor(vec2(at.z * 13.0, atan(at.x, at.y) * 1.59));
		float hold = fract(sin(dot(panel, vec2(127.1, 311.7))) * 43758.5453);
		float tear = texture(noise_tex, vec2(at.z * 4.3 + at.x * 2.1, at.y * 5.1 - at.x * 3.3) + panel * 0.13).r;
		rag = tear - mix(0.62, 0.24, step(0.34, hold)) - b * 0.40;
		if (rag < 0.0) discard;
	}
	vec3 c = t.rgb * COLOR.r;
	vec3 m = texture(mask_tex, UV).rgb;
	m.r = max(smoothstep(0.05, 0.50, m.r), smoothstep(0.05, 0.16, min(c.g, c.b) - c.r));   // only its owner's paint is cyan
	float lum = max(c.r, max(c.g, c.b));
	float scorch = smoothstep(-0.16, -0.02, b);
	float seam = smoothstep(-0.045, 0.0, b) * step(b, 0.0) + (b > 0.0 && COLOR.g > 0.5 ? 0.8 * (1.0 - smoothstep(0.0, 0.05, rag)) : 0.0);
	float dead = 1.0 - scorch;
	vec3 lamp = (team.rgb * lum * mix(0.55, 1.9, smoothstep(0.88, 0.99, lum)) * m.r + c * m.g * 1.9) * lit * dead * mix(0.45, 1.0, lamps);
	c = mix(c, team.rgb * 0.60 * lum, m.r);
	c = mix(c, vec3(0.012, 0.010, 0.009), scorch * 0.95);
	float rim = pow(1.0 - clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0), 3.0);
	if (!FRONT_FACING) { NORMAL = -NORMAL; c *= 0.35; }
	// iron is darker in its hollows and brighter on its worn edges than the drawing's even light shows it
	ALBEDO = c * mix(0.70, 1.55, smoothstep(0.10, 0.42, lum));
	METALLIC = max(m.b * 0.5, (1.0 - COLOR.g) * 0.35) * dead * (1.0 - m.r);
	ROUGHNESS = mix(mix(0.42, 0.62, m.r), 0.9, scorch);
	EMISSION = lamp + heat(seam * 0.8) * seam * 1.35 + heat(0.45) * smoothstep(-0.10, 0.0, b) * step(b, 0.0) * 0.35
		+ (c * 0.8 + 0.03) * rim * vec3(0.30, 0.42, 0.62) * step(0.0, wnorm.y);
}
