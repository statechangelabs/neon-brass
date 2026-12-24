shader_type spatial;
// The street of the new look (docs/new-look.md): basalt setts after rain, tram rails, pavements.
// map_tex: R = house, G = vent, B = pavement beside a house, 1 texel per tile (see WorldView._build_ground).

uniform sampler2D map_tex : filter_nearest;
uniform sampler2D fog_tex : filter_linear;
uniform sampler2D light_tex : filter_linear, repeat_disable;   // LightMap: rgb light, a openness
uniform sampler2D glint_tex : filter_linear, repeat_disable;   // LightMap: the lamps themselves, as small bright spots
uniform sampler2D street_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D street_relief : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D pavement_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D pavement_relief : filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec2 map_size = vec2(64.0);
uniform float fog_enabled = 1.0;
uniform vec4 rails_x = vec4(-9.0);     // tile columns with a tram line running north to south, -9 = none
uniform vec4 rails_y = vec4(-9.0);     // tile rows with one running west to east
uniform float wet = 1.0;
uniform float light_energy = 2.4;
uniform float streak_energy = 1.0;

varying vec3 wpos;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vnoise(vec2 p) {
	vec2 i = floor(p), f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), u.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), u.x), u.y);
}
float line(float d, float half_width, float w) { return 1.0 - smoothstep(half_width - w, half_width + w, abs(d)); }

// 1 where the pavement tile at uv borders on open street in direction d
float open_side(vec2 uv, vec2 d) {
	vec4 q = texture(map_tex, uv + d / map_size);
	return step(q.b, 0.5) * step(q.r, 0.5);
}

void vertex() { wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }

void fragment() {
	vec2 t = wpos.xz;
	vec2 uv = t / map_size;
	vec4 m = texture(map_tex, uv);
	vec2 f = fract(t);
	vec2 px = fwidth(t);
	float w = max(px.x, px.y);
	float n1 = vnoise(t * 0.21 + 3.0), n2 = vnoise(t * 0.63 + 11.0), n3 = vnoise(t * 2.3 + 5.0);

	// setts, laid along the street; every 12 by 12 field starts somewhere else in the pattern
	vec2 cell = floor(t / 12.0);
	vec2 suv = t / 2.1 + vec2(hash(cell), 0.0);
	vec3 col = texture(street_tex, suv).rgb;
	vec3 rel = texture(street_relief, suv).rgb;
	col = mix(vec3(dot(col, vec3(0.33))) * vec3(1.05, 1.0, 0.94), col, 0.35) * mix(0.60, 1.15, n1 * 0.6 + n2 * 0.4);
	float height = rel.b;
	vec2 slope = rel.rg - 0.5;

	float pave = step(0.5, m.b + m.r);
	float curb = 0.0;
	if (pave > 0.5) {
		vec2 puv = t / 3.4;
		col = texture(pavement_tex, puv).rgb * mix(0.75, 1.1, n2);
		vec3 pr = texture(pavement_relief, puv).rgb;
		height = mix(0.75, pr.b, 0.6);
		slope = (pr.rg - 0.5) * 0.6;
		if (m.r < 0.5) {
			curb = max(max(open_side(uv, vec2(1, 0)) * smoothstep(0.86, 0.86 + w, f.x), open_side(uv, vec2(-1, 0)) * smoothstep(0.14, 0.14 - w, f.x)),
				max(open_side(uv, vec2(0, 1)) * smoothstep(0.86, 0.86 + w, f.y), open_side(uv, vec2(0, -1)) * smoothstep(0.14, 0.14 - w, f.y)));
			col = mix(col, vec3(0.115, 0.115, 0.12) * (0.8 + 0.5 * n3), curb);
		}
	}
	float metal = 0.0;
	float shine = 0.0;
	// tram lines: two worn steel rails in a bed of long stones
	if (pave < 0.5) {
		for (int i = 0; i < 4; i++) {
			for (int k = 0; k < 2; k++) {
				float at = k == 0 ? rails_x[i] : rails_y[i];
				if (at < 0.0) continue;
				float d = (k == 0 ? t.x : t.y) - at;
				if (abs(d) > 0.8) continue;
				float rail = max(line(d - 0.48, 0.022, w), line(d + 0.48, 0.022, w));
				float bed = max(line(d - 0.48, 0.10, w), line(d + 0.48, 0.10, w));
				col = mix(col, vec3(0.03), bed * 0.7);
				col = mix(col, vec3(0.30, 0.30, 0.31) * (0.6 + 0.6 * n3), rail);
				metal = max(metal, rail * 0.7);
				shine = max(shine, rail);
				height = mix(height, 0.8, bed);
			}
		}
	}
	// cast-iron covers with a brass ring, one in every second field of six by six
	if (pave < 0.5 && m.g < 0.5) {
		vec2 c6 = floor(t / 6.0);
		vec2 c = (c6 + 0.5) * 6.0 + (vec2(hash(c6), hash(c6 + 11.0)) - 0.5) * 3.0;
		float r = length(t - c);
		if (hash(c6 + 3.7) > 0.5 && r < 0.5) {
			float disc = 1.0 - smoothstep(0.40 - w, 0.40 + w, r);
			float ring = disc * smoothstep(0.33 - w, 0.33 + w, r);
			float a = atan(t.y - c.y, t.x - c.x);
			float tooth = step(0.5, fract(a * 12.0 / 6.2832)) * smoothstep(0.12, 0.14, r) * (1.0 - smoothstep(0.27, 0.29, r));
			col = mix(col, mix(vec3(0.05, 0.05, 0.055), vec3(0.17, 0.16, 0.16), tooth), disc);
			col = mix(col, vec3(0.22, 0.15, 0.065), ring * 0.8);
			metal = max(metal, disc * 0.35);
			slope *= 1.0 - disc;
			height = mix(height, 0.7, disc);
		}
	}
	// grates under the steam
	if (m.g > 0.5) {
		vec2 e = abs(f - 0.5);
		float edge = smoothstep(0.38 - w, 0.38 + w, max(e.x, e.y)) * (1.0 - smoothstep(0.46 - w, 0.46 + w, max(e.x, e.y)));
		float inside = 1.0 - smoothstep(0.38 - w, 0.38 + w, max(e.x, e.y));
		float bar = smoothstep(0.30, 0.34, abs(fract(t.x * 6.0) - 0.5));
		col = mix(col, mix(vec3(0.02, 0.012, 0.008), vec3(0.05), bar), inside);
		col = mix(col, vec3(0.20, 0.14, 0.06), edge);
		metal = max(metal, max(edge, inside * bar) * 0.8);
	}

	// water: a film everywhere, standing in the joints and in shallow pools
	float pool_at = smoothstep(0.50, 0.72, n1 * 0.62 + n2 * 0.38 + (0.5 - height) * 0.18) * (1.0 - 0.75 * pave) * wet;
	float film = mix(0.55, 1.0, n2) * wet;
	col *= mix(1.0, 0.62, film);
	col = mix(col, col * 0.7, pool_at);
	slope *= 1.0 - 0.93 * pool_at;
	float rough = mix(mix(0.62, 0.34, film), 0.05, pool_at);
	rough = mix(rough, 0.25, max(shine, metal * 0.7));

	vec4 lm = texture(light_tex, uv);
	// Every lamp stands in the wet stone as a streak toward the viewer; the stones break it up.
	vec2 wob = vec2(slope.x * 0.9 + (n3 - 0.5) * 0.12, slope.y * 1.6);
	vec3 streak = texture(glint_tex, (t + wob) / map_size).rgb * 1.5;
	float mirror = mix(mix(0.25, 1.0, smoothstep(0.35, 0.75, height)), 1.15, pool_at) * mix(1.0, 0.45, pave) * film;

	float open = mix(0.42, 1.0, lm.a);
	float fog = mix(1.0, texture(fog_tex, uv).r, fog_enabled);
	float expl = smoothstep(0.15, 0.45, fog);
	float vis = mix(0.0, mix(0.42, 1.0, smoothstep(0.6, 0.95, fog)), expl);
	ALBEDO = col * open * vis;
	METALLIC = metal;
	ROUGHNESS = mix(1.0, rough, expl);
	SPECULAR = mix(0.5, 0.65, pool_at) * vis * mix(0.4, 1.0, lm.a);
	vec3 nm = normalize(vec3(slope * vec2(1.0, -1.0) * 1.5, 1.0));
	NORMAL_MAP = nm * 0.5 + 0.5;
	EMISSION = (col * lm.rgb * light_energy + streak * mirror * streak_energy) * vis;
	// what nobody has seen yet is only mist
	EMISSION += vec3(0.012, 0.017, 0.026) * (0.7 + 0.6 * vnoise(t * 0.35 + TIME * 0.05)) * (1.0 - expl) * fog_enabled;
}
