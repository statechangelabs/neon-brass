shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;
// Where a drop lands: a small crown of water that stands for a moment, in the light of the place (see rain.gdshader).
uniform sampler2D light_tex : filter_linear, repeat_disable;
uniform sampler2D fog_tex : filter_linear;
uniform vec2 map_size = vec2(64.0);
uniform float fog_enabled = 0.0;
uniform float rain = 1.0;
uniform float lamps = 1.0;
uniform float flash = 0.0;
uniform vec3 sky = vec3(0.16, 0.20, 0.28);
uniform vec3 focus = vec3(0.0);
uniform vec2 box = vec2(40.0, 30.0);
varying vec3 tint;
varying float age;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }

void vertex() {
	float t = TIME * 2.6 + INSTANCE_CUSTOM.z * 31.0;
	float turn = floor(t);
	age = fract(t);
	vec2 at = vec2(hash(INSTANCE_CUSTOM.xy + turn * 0.37), hash(INSTANCE_CUSTOM.yx + turn * 0.73 + 5.0)) * box;
	at = mod(at - focus.xz + box * 0.5, box) + focus.xz - box * 0.5;
	float size = (0.05 + 0.09 * age) * mix(0.7, 1.4, INSTANCE_CUSTOM.x) * step(INSTANCE_CUSTOM.w, rain);
	vec3 right = vec3(1.0, 0.0, 0.0), up = vec3(0.0, 1.0, 0.0);
	vec2 uv = clamp(at / map_size, vec2(0.0), vec2(1.0));
	vec4 lm = textureLod(light_tex, uv, 0.0);
	float seen = mix(1.0, smoothstep(0.1, 0.6, textureLod(fog_tex, uv, 0.0).r), fog_enabled);
	tint = (sky * 0.8 + lm.rgb * 1.3 * lamps + vec3(0.75, 0.85, 1.0) * flash) * seen * smoothstep(0.2, 0.5, lm.a);
	VERTEX = vec3(at.x, 0.03, at.y) + (right * VERTEX.x * 1.7 + up * (VERTEX.y + 0.5)) * size;
	MODELVIEW_MATRIX = VIEW_MATRIX;
}

void fragment() {
	vec2 p = vec2(UV.x * 2.0 - 1.0, 1.0 - UV.y);
	float arc = p.x * p.x * 0.9;                                   // two arms that part
	float k = smoothstep(0.30, 0.0, abs(p.y - arc)) * smoothstep(1.0, 0.7, abs(p.x));
	ALBEDO = tint * k * (1.0 - age) * (1.0 - age);
}
