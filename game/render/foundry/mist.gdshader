shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled;
// A sheet of moving air over the map. Low down it is ground mist that takes the color of lamps and signs and
// lets everything taller than a knee stand out of it; high up it is a bank of cloud that passes under the camera.
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform sampler2D light_tex : filter_linear, repeat_disable;
uniform sampler2D fog_tex : filter_linear;
uniform sampler2D water_tex : filter_linear, repeat_disable, hint_default_black;     // 1 over canals: there it never quite lifts
uniform vec2 map_size = vec2(64.0);
uniform float fog_enabled = 0.0;
uniform float lamps = 1.0;
uniform float flash = 0.0;
uniform float amount = 0.3;
uniform float over_water = 0.24;
uniform float high = 0.0;                 // 1 = the cloud bank
uniform float scale = 17.0;               // tiles from bank to bank
uniform vec2 drift = vec2(0.010, 0.004);
uniform vec3 air = vec3(0.05, 0.07, 0.10);
varying vec3 wpos;
void vertex() { wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	vec2 q = wpos.xz / scale;
	float n = texture(noise_tex, q * 0.5 + TIME * drift).r;
	float m = texture(noise_tex, q * 0.83 - TIME * drift * 1.7 + 0.37).r;
	float d = n * 0.6 + m * 0.4;
	vec2 uv = wpos.xz / map_size;
	float fog = mix(1.0, smoothstep(0.15, 0.6, texture(fog_tex, uv).r), fog_enabled);
	float water = texture(water_tex, uv).r;
	float a = smoothstep(0.38, 0.86, d) * amount + water * over_water * smoothstep(0.2, 0.75, d);
	vec3 lamp = texture(light_tex, uv).rgb * lamps;
	vec2 out_of = smoothstep(vec2(-6.0), vec2(2.0), wpos.xz) * smoothstep(map_size + 6.0, map_size - 2.0, wpos.xz);
	ALBEDO = air * (0.7 + 0.8 * d) + lamp * mix(0.30, 0.05, high) + vec3(0.5, 0.6, 0.8) * flash * mix(0.35, 0.8, high);
	ALPHA = clamp(a, 0.0, 0.75) * mix(0.3, 1.0, fog) * out_of.x * out_of.y;
}
