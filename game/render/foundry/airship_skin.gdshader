shader_type spatial;
render_mode cull_disabled;
// Cloth, fins and cabin of an airship. color_tex: colors, alpha cuts the fins out. mask_tex as in thing.gdshaderinc.
#include "res://render/foundry/burn.gdshaderinc"
uniform sampler2D color_tex : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D mask_tex : filter_linear_mipmap_anisotropic;
instance uniform vec4 team : source_color = vec4(0.0, 0.0, 0.0, 1.0);
instance uniform float lit = 1.0;
varying vec3 wnorm;

void vertex() {
	at = VERTEX;
	wnorm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec4 t = texture(color_tex, UV);
	if (t.a < 0.5) discard;
	float b = burnt(at);
	// COLOR.g: 1 = cloth that burns away, 0 = metal that only blackens
	if (b > 0.0 && COLOR.g > 0.5) discard;
	vec3 c = t.rgb * COLOR.r;
	vec3 m = texture(mask_tex, UV).rgb;
	float lum = max(c.r, max(c.g, c.b));
	float scorch = smoothstep(-0.16, -0.02, b);
	float seam = smoothstep(-0.045, 0.0, b) * step(b, 0.0);
	float dead = 1.0 - scorch;
	vec3 lamp = (team.rgb * lum * 1.9 * m.r + c * m.g * 1.3) * lit * dead;
	c = mix(c, team.rgb * 0.35 * lum, m.r);
	c = mix(c, vec3(0.012, 0.010, 0.009), scorch * 0.95);
	float rim = pow(1.0 - clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0), 3.0);
	if (!FRONT_FACING) { NORMAL = -NORMAL; c *= 0.35; }
	ALBEDO = c * 1.25;
	METALLIC = m.b * 0.5 * dead;
	ROUGHNESS = mix(0.38, 0.9, scorch);
	EMISSION = lamp + heat(seam * 0.9) * seam * 1.7 + heat(0.45) * smoothstep(-0.10, 0.0, b) * step(b, 0.0) * 0.35
		+ (c * 0.8 + 0.03) * rim * vec3(0.30, 0.42, 0.62) * step(0.0, wnorm.y);
}
