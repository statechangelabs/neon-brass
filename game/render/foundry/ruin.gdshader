shader_type spatial;
// What lies inside a broken house and what is left of it: beams, bricks and slates, black, with fire deep in the gaps.
// A sheet of 28 by 28 fields over the footprint that stays under whatever still stands (see art/roofs.py).
#include "res://render/foundry/ruin.gdshaderinc"
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform sampler2D roof_tex : filter_linear, repeat_disable;     // the roof over each place, 1 = the eaves
uniform sampler2D light_tex : filter_linear, repeat_disable;
uniform sampler2D fog_tex : filter_linear;
uniform vec2 map_size = vec2(64.0);
uniform float fog_enabled = 0.0;
uniform float lamps = 1.0;
uniform vec3 body = vec3(1.0);            // wide, high up to the eaves, deep
uniform float wound = 0.0;
uniform float broken = 0.0;
uniform float ember = 1.0;                // cools with the years
varying vec3 wpos;
varying vec2 place;

float heap(vec2 q) {
	float top = ruin_top(q, broken, wound);
	float lumps = ruin_noise(q * 9.0 + 3.0) * 0.75 + ruin_noise(q * 19.0) * 0.25;
	float roof = texture(roof_tex, q + 0.5).r;
	float mound = 0.42 * exp(-dot(q, q) * 9.0) * smoothstep(0.7, 1.0, broken);
	return max(min(top - 0.10 + mound, roof - 0.08) - 0.16 * lumps, 0.02) + 0.10 * lumps * smoothstep(0.6, 1.0, broken);
}

void vertex() {
	vec2 q = UV - 0.5;
	place = q;
	float spread = 0.97 + 0.16 * smoothstep(0.7, 1.0, broken) * ruin_noise(q * 5.0 + 9.0);
	float rim = smoothstep(0.5, 0.40, max(abs(q.x), abs(q.y)));
	float y = heap(q) * mix(1.0, rim, smoothstep(0.7, 1.0, broken));
	float e = 0.03;
	float dx = heap(q + vec2(e, 0.0)) - heap(q - vec2(e, 0.0)), dz = heap(q + vec2(0.0, e)) - heap(q - vec2(0.0, e));
	VERTEX = vec3(q.x * body.x * spread, y * body.y + 0.06 * rim, q.y * body.z * spread);      // above the glow on the street
	NORMAL = normalize(vec3(-dx * body.y / (2.0 * e * body.x), 2.2, -dz * body.y / (2.0 * e * body.z)));
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

// One layer of pieces that lie at every angle. xy: which way a piece leans, z: its number, w: 1 where a piece lies.
vec4 pieces(vec2 t, vec2 size, float salt) {
	vec2 c = floor(t);
	float id = ruin_hash(c + salt), id2 = ruin_hash(c.yx + salt * 1.7 + 3.0);
	float a = id * 6.2832;
	vec2 p = fract(t) - 0.5 + (vec2(id2, fract(id2 * 7.3)) - 0.5) * 0.35;
	p = mat2(vec2(cos(a), sin(a)), vec2(-sin(a), cos(a))) * p;
	vec2 e = size * (0.6 + 0.7 * id2) - abs(p);
	float w = fwidth(t.x) + fwidth(t.y);
	return vec4(vec2(fract(id * 31.0), fract(id2 * 17.0)) - 0.5, id2, smoothstep(0.0, w, min(e.x, e.y)));
}

void fragment() {
	vec2 t = wpos.xz + wpos.y * vec2(0.3, 0.6);
	float n = texture(noise_tex, t * 0.55).r, m = texture(noise_tex, t * 0.23 + 0.4).r;
	vec3 c = vec3(0.030, 0.028, 0.030) * (0.5 + n);
	vec2 lean = vec2(0.0);
	float open = 1.0;                                                   // where no piece lies, the fire below is seen
	vec4 q = pieces(t * 5.1 + 2.0, vec2(0.42, 0.27), 1.0);               // bricks and slates
	c = mix(c, mix(vec3(0.085, 0.050, 0.040), vec3(0.075, 0.082, 0.095), step(0.5, q.z)) * (0.5 + 1.1 * fract(q.z * 9.0)), q.w);
	lean = mix(lean, q.xy, q.w); open *= 1.0 - q.w;
	q = pieces(t * 3.3 + 7.7, vec2(0.45, 0.32), 5.0);                    // broken walls
	c = mix(c, vec3(0.095, 0.080, 0.078) * (0.4 + 1.0 * fract(q.z * 5.0)), q.w * step(0.45, q.z));
	lean = mix(lean, q.xy, q.w * step(0.45, q.z)); open *= 1.0 - q.w * step(0.45, q.z);
	q = pieces(t * 1.25 + 4.1, vec2(0.62, 0.035), 11.0);                  // beams
	c = mix(c, vec3(0.018, 0.014, 0.012), q.w);
	lean = mix(lean, q.xy, q.w); open *= 1.0 - q.w;
	q = pieces(t.yx * 1.05 + 9.4, vec2(0.60, 0.030), 17.0);
	c = mix(c, vec3(0.060, 0.045, 0.030), q.w);
	lean = mix(lean, q.xy, q.w); open *= 1.0 - q.w;
	float hearth = smoothstep(0.50, 0.74, m);                             // it burns in some places and not in others
	float hot = texture(noise_tex, t * 1.9 + vec2(0.0, -TIME * 0.03)).r * 0.6 + texture(noise_tex, t * 4.3 + 0.7).r * 0.4;
	hot = smoothstep(0.42, 0.78, hot);                                    // mostly dull red, bright only in small spots
	vec3 embers = mix(vec3(0.10, 0.008, 0.001), vec3(1.5, 0.46, 0.07), hot * hot);
	float beat = 0.70 + 0.30 * sin(TIME * 2.3 + m * 50.0) * sin(TIME * 5.1 + n * 30.0);
	vec4 pool = texture(light_tex, wpos.xz / map_size);
	float fog = mix(1.0, texture(fog_tex, wpos.xz / map_size).r, fog_enabled);
	float vis = mix(0.45, 1.0, smoothstep(0.6, 0.95, fog)) * smoothstep(0.15, 0.45, fog);
	NORMAL = normalize(NORMAL + (VIEW_MATRIX * vec4(lean.x, 0.0, lean.y, 0.0)).xyz * 1.1);
	ALBEDO = c * 2.2 * vis;
	ROUGHNESS = 0.95;
	SPECULAR = 0.08 * vis;
	EMISSION = ((embers * open + c * vec3(1.3, 0.35, 0.06)) * hearth * beat * ember + c * pool.rgb * 0.7 * lamps) * vis;
}
