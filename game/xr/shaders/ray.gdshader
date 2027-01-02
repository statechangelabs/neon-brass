shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled, depth_draw_never;
// A thin pointer ray from each hand, hardly there until it has something to
// point at. Pattern from Degrees of Freedom game/headset/shaders/ray.gdshader.
uniform float has = 0.0;
uniform vec4 tint : source_color = vec4(0.55, 0.80, 1.0, 1.0);

void fragment() {
	float core = 1.0 - abs(UV.x - 0.5) * 2.0;
	ALBEDO = mix(vec3(0.55, 0.80, 1.0) * 0.35, tint.rgb, has);
	ALPHA = mix(0.16, 0.72, has) * smoothstep(0.0, 0.6, core);
}
