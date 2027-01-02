shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled, depth_draw_never;
// The level deck the observer stands on: a quiet dark disc with a brass rim,
// drawn after the veil (priority 100) so it stays when the edges close in.
uniform float radius = 0.8;
uniform vec4 base_color : source_color = vec4(0.025, 0.035, 0.055, 0.88);
uniform vec4 rim_color : source_color = vec4(0.95, 0.66, 0.28, 0.85);
varying vec3 local_pos;

void vertex() {
	local_pos = VERTEX;
}

void fragment() {
	vec2 p = local_pos.xz;
	float r = length(p) / max(radius, 0.01);
	if (r > 1.0) {
		discard;
	}
	float rim = smoothstep(0.94, 0.985, r) * (1.0 - smoothstep(0.985, 1.0, r));
	float ring = smoothstep(0.86, 0.88, r) * (1.0 - smoothstep(0.88, 0.90, r));
	ALBEDO = mix(base_color.rgb, rim_color.rgb, clamp(rim + ring * 0.35, 0.0, 1.0));
	ALPHA = clamp(base_color.a + rim * 0.12, 0.0, 1.0);
}
