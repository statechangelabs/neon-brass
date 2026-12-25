shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;
// The burning ship in the wet street: broken by the stones, drawn out toward the viewer.
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform sampler2D relief_tex : filter_linear_mipmap, repeat_enable;
instance uniform vec4 team : source_color = vec4(1.0, 0.2, 0.6, 1.0);
instance uniform float power = 0.0;
varying vec3 wpos;
void vertex() { wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float shape = exp(-p.x * p.x * 2.6) * smoothstep(-1.0, -0.55, p.y) * pow(1.0 - clamp((p.y + 0.55) / 1.55, 0.0, 1.0), 1.5);
	float stone = texture(relief_tex, wpos.xz / 2.1).b;
	float ripple = texture(noise_tex, vec2(wpos.x * 0.23, wpos.z * 0.05 - TIME * 0.35)).r;
	float glint = texture(noise_tex, vec2(wpos.x * 0.9 + TIME * 0.2, wpos.z * 0.35 - TIME * 0.8)).r;
	float k = shape * smoothstep(0.38, 0.72, ripple) * smoothstep(0.35, 0.80, stone) * (0.35 + 1.5 * smoothstep(0.45, 0.8, glint));
	vec3 col = mix(team.rgb, vec3(1.5, 0.75, 0.28), smoothstep(0.55, 0.85, ripple));
	ALBEDO = col * k * power * smoothstep(1.0, 0.9, abs(p.x));
}
