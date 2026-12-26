shader_type canvas_item;
// An icon from the drawings (art/icons.py): what is painted cyan there wears the owner's color here.
uniform vec4 team : source_color = vec4(0.08, 0.94, 1.0, 1.0);
uniform float on = 1.0;                 // 0 = it cannot be had now
void fragment() {
	vec4 c = texture(TEXTURE, UV);
	float paint = smoothstep(0.05, 0.22, min(c.g, c.b) - c.r);
	float lum = max(c.r, max(c.g, c.b));
	c.rgb = mix(c.rgb, team.rgb * lum + pow(lum, 6.0) * 0.12, paint);
	float grey = dot(c.rgb, vec3(0.30, 0.55, 0.15));
	c.rgb = mix(vec3(grey) * vec3(0.52, 0.55, 0.62), c.rgb * 1.12, on);
	c.a *= mix(0.62, 1.0, on);
	COLOR = c;
}
