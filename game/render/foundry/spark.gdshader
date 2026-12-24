shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;
// Sparks and tracers: streaks drawn out along their way (render/foundry/havoc.gd).
// INSTANCE_CUSTOM: speed x, y, z and the second of the start. COLOR: color times strength, alpha = seconds it lives.
// The instance's scale: x = width, y = how many seconds of its way it is long, z = 1 falls and bounces, 0 flies straight.
uniform float now = 0.0;
varying vec3 tint;
varying float k;
void vertex() {
	vec3 size = vec3(length(MODEL_MATRIX[0].xyz), length(MODEL_MATRIX[1].xyz), length(MODEL_MATRIX[2].xyz) - 1.0);
	float t = now - INSTANCE_CUSTOM.w;
	k = t / max(COLOR.a, 0.001);
	vec3 v = INSTANCE_CUSTOM.xyz;
	vec3 at = MODEL_MATRIX[3].xyz;
	float G = 9.0 * size.z;
	if (size.z > 0.5) {
		float down = (v.y + sqrt(max(v.y * v.y + 2.0 * G * max(at.y, 0.02), 0.0))) / G;
		if (t > down) {
			at += vec3(v.x * down, 0.0, v.z * down);
			at.y = at.y < -1.0 ? at.y : 0.02;
			v = vec3(v.x * 0.5, (G * down - v.y) * 0.45, v.z * 0.5);
			t -= down;
		}
	}
	at += v * t - vec3(0.0, 0.5 * G * t * t, 0.0);
	v.y -= G * t;
	vec3 way = normalize(v + vec3(0.0001));
	vec3 across = normalize(cross(way, CAMERA_POSITION_WORLD - at));
	float on = step(0.0, k) * step(k, 1.0);
	float long = clamp(length(v) * size.y, size.x, 6.0);
	if (size.z < 0.5) long = min(long, length(v) * max(t, 0.0) + 0.05);      // a tracer does not begin behind the gun
	VERTEX = at + (across * VERTEX.x * size.x + way * (VERTEX.y - 0.5) * long) * on;
	MODELVIEW_MATRIX = VIEW_MATRIX;
	tint = COLOR.rgb * mix(1.0, (1.0 - k) * (1.0 - k), step(0.5, size.z));
}
void fragment() {
	float x = abs(UV.x * 2.0 - 1.0);
	float along = 1.0 - UV.y;                                  // 1 at the head
	float core = smoothstep(0.42, 0.0, x), hull = 1.0 - x;
	ALBEDO = (tint * hull * hull + vec3(dot(tint, vec3(0.34))) * core) * along * along * smoothstep(1.0, 0.96, along);
}
