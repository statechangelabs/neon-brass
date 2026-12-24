shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;
// Rain of the new look (docs/new-look.md, "Hours and weather"). Every streak is one card that the vertex
// shader lets fall, so a downpour costs one draw call and no work per frame. A streak is almost black in the
// dark and takes the color of the lamp, sign or fire whose light it falls through.
// INSTANCE_CUSTOM: place in the box (x, z), when it falls, and how hard it must rain for this one to fall.
uniform sampler2D light_tex : filter_linear, repeat_disable;
uniform sampler2D fog_tex : filter_linear;
uniform vec2 map_size = vec2(64.0);
uniform float fog_enabled = 0.0;
uniform float rain = 1.0;
uniform float lamps = 1.0;
uniform float flash = 0.0;
uniform vec3 sky = vec3(0.16, 0.20, 0.28);
uniform vec3 focus = vec3(0.0);
uniform vec3 box = vec3(46.0, 13.0, 40.0);
uniform vec2 wind = vec2(0.20, 0.05);         // tiles sideways per tile of fall
varying vec3 tint;

void vertex() {
	float speed = 17.0 + 6.0 * fract(INSTANCE_CUSTOM.z * 7.31);
	float y = box.y - mod(TIME * speed + INSTANCE_CUSTOM.z * box.y * 9.0, box.y);
	vec2 at = INSTANCE_CUSTOM.xy * box.xz + (box.y - y) * wind;
	at = mod(at - focus.xz + box.xz * 0.5, box.xz) + focus.xz - box.xz * 0.5;     // the box follows the camera, the drops do not
	vec3 way = normalize(vec3(-wind.x, 1.0, -wind.y));
	vec3 view = normalize(CAMERA_POSITION_WORLD - vec3(at.x, y, at.y));
	vec3 across = normalize(cross(way, view));
	float falls = step(INSTANCE_CUSTOM.w, rain);
	float near = fract(INSTANCE_CUSTOM.w * 13.7);
	vec3 p = vec3(at.x, y, at.y) + (across * VERTEX.x * mix(0.013, 0.024, near) + way * VERTEX.y * mix(0.45, 0.95, near)) * falls;
	vec2 uv = clamp(at / map_size, vec2(0.0), vec2(1.0));
	vec3 lamp = textureLod(light_tex, uv, 0.0).rgb * exp(-max(y - 0.6, 0.0) * 0.30) * lamps;
	float seen = mix(1.0, smoothstep(0.1, 0.6, textureLod(fog_tex, uv, 0.0).r), fog_enabled);
	tint = (sky * mix(0.6, 1.2, near) + lamp * 0.85 + vec3(0.75, 0.85, 1.0) * flash) * mix(0.25, 1.0, seen);
	VERTEX = p;
	MODELVIEW_MATRIX = VIEW_MATRIX;
}

void fragment() {
	float k = (1.0 - abs(UV.x * 2.0 - 1.0)) * smoothstep(0.0, 0.25, UV.y) * smoothstep(1.0, 0.55, UV.y);
	ALBEDO = tint * k;
}
