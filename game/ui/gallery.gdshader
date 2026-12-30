shader_type canvas_item;
// Keep the centre of a 1.41:1 shot in the open part of the menu at 60.5% of the canvas.
void fragment() {
	vec2 uv = vec2((UV.x - 0.21) / 0.79, UV.y);
	vec3 scene = texture(TEXTURE, clamp(uv, vec2(0.0), vec2(1.0))).rgb;
	float reveal = smoothstep(0.21, 0.41, UV.x);
	float bottom = smoothstep(0.69, 0.95, UV.y) * (1.0 - smoothstep(0.6, 0.88, UV.x));
	vec3 ink = vec3(0.012, 0.026, 0.044);
	COLOR = vec4(mix(ink, scene, reveal * (1.0 - 0.76 * bottom)), COLOR.a);
}
