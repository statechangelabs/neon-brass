shader_type spatial;
render_mode cull_disabled;
// The brass ribs inside: hidden by the cloth until it is gone, white-hot when the fire has just passed, then cooling.
#include "res://render/foundry/burn.gdshaderinc"
instance uniform float cooling = 1.0;    // grows on the ground: the wreck goes dark
void vertex() { at = VERTEX; }
void fragment() {
	float b = burnt(at);
	if (b < -0.03) discard;
	float n = texture(noise_tex, at.zy * 5.0 + at.x * 2.0).r;
	float hot = clamp(exp(-max(b, 0.0) * 2.1 * cooling) * (0.72 + 0.5 * n), 0.0, 1.0);
	ALBEDO = mix(vec3(0.035, 0.028, 0.022), vec3(0.30, 0.19, 0.08), n * 0.5);
	METALLIC = 0.5;
	ROUGHNESS = 0.5;
	EMISSION = heat(hot * 0.80) * hot * hot * 0.80;
}
