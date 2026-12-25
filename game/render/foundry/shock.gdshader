shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;
// The gas of a crashed airship as it rushes over the street in the owner's color.
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
instance uniform float age = 0.0;
instance uniform vec4 team : source_color = vec4(1.0, 0.2, 0.6, 1.0);
void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	float a = atan(p.y, p.x);
	float n = texture(noise_tex, vec2(a * 0.48, r * 0.5 - age * 0.35)).r * 0.6 + texture(noise_tex, vec2(a * 1.27 + 0.3, r * 1.3 - age * 0.9)).r * 0.4;
	float reach = 0.12 + 0.80 * (1.0 - pow(1.0 - age, 2.6));
	float wall = smoothstep(reach - 0.34, reach, r + (n - 0.5) * 0.25) * (1.0 - smoothstep(reach, reach + 0.06, r + (n - 0.5) * 0.25));
	float veins = smoothstep(0.42, 0.72, n);
	float k = wall * (0.25 + 1.3 * veins) * pow(1.0 - age, 1.4) * (1.0 - smoothstep(0.9, 1.0, r));
	ALBEDO = mix(team.rgb, vec3(1.6, 1.3, 1.0), smoothstep(0.8, 1.0, wall * veins) * (1.0 - age)) * k * 2.2;
}
