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
uniform sampler2D water_tex : filter_linear, repeat_disable, hint_default_black;   // canals and basins, 1 texel per tile: read softly, 0.5 is their rim
uniform float canals = 0.0;            // 1 = this map has any
uniform vec2 map_size = vec2(64.0);
uniform float fog_enabled = 1.0;
uniform vec4 rails_x = vec4(-9.0);     // tile columns with a tram line running north to south, -9 = none
uniform vec4 rails_y = vec4(-9.0);     // tile rows with one running west to east
uniform float wet = 1.0;
uniform float lamps = 1.0;
uniform float rain = 0.0;
uniform float cloud = 0.0;
uniform float light_energy = 3.6;
uniform float streak_energy = 1.0;

varying vec3 wpos;

// From the bits of p (PCG), not from fract(sin()): that depends on how a graphics card rounds. There two neighbouring
// cells of vnoise did not agree on the corner they share, and a pool ended in a straight edge.
float hash(vec2 p) {
	uvec2 v = floatBitsToUint(p);
	v = (v ^ (v >> 16u)) * 1664525u + 1013904223u;
	v.x += v.y * 1664525u;
	v.y += v.x * 1664525u;
	v ^= v >> 16u;
	v.x += v.y * 1664525u;
	v.y += v.x * 1664525u;
	return float((v.x ^ (v.x >> 16u)) >> 8u) / 16777216.0;
}
float vnoise(vec2 p) {
	vec2 i = floor(p), f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), u.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), u.x), u.y);
}
// rings of the drops that hit standing water: in every cell one drop at a time, somewhere else each time
vec3 rings(vec2 p, float turn_offset) {
	vec2 c = floor(p);
	float t = TIME * 1.5 + hash(c + turn_offset) * 7.0;
	vec2 o = vec2(hash(c + floor(t) * 0.31), hash(c.yx + floor(t) * 0.57 + 9.0)) * 0.4 + 0.3;
	vec2 d = fract(p) - o;
	float r = length(d), age = fract(t);
	float k = (r - age * 0.30) * 34.0;
	float wave = exp(-k * k * 0.5) * (1.0 - age) * step(hash(c + turn_offset + floor(t)), rain);
	return vec3(d / max(r, 0.001) * wave * -sign(k), wave);
}
const float DEEP = 0.46;               // the water lies that much below the street, in tiles
float wet_at(vec2 t) { return texture(water_tex, t / map_size).r - 0.5; }        // above 0 it is water; near the rim about the distance to it in tiles
float line(float d, float half_width, float w) { return 1.0 - smoothstep(half_width - w, half_width + w, abs(d)); }

void vertex() { wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }

void fragment() {
	vec2 t = wpos.xz;
	vec2 uv = t / map_size;
	vec4 m = texture(map_tex, uv);
	vec2 f = fract(t);
	vec2 px = fwidth(t);
	float w = max(px.x, px.y);
	float n1 = vnoise(t * 0.21 + 3.0), n2 = vnoise(t * 0.63 + 11.0), n3 = vnoise(t * 2.3 + 5.0);

	float rim = canals > 0.5 ? wet_at(t) : -0.5;
	bool afloat = rim > w;                    // all water: nothing of what lies on a street is looked for here

	// setts, laid along the street; every 12 by 12 field starts somewhere else in the pattern
	vec2 cell = floor(t / 12.0);
	vec2 suv = t / 2.1 + vec2(hash(cell), 0.0);
	vec3 col = texture(street_tex, suv).rgb;
	vec3 rel = texture(street_relief, suv).rgb;
	col = mix(vec3(dot(col, vec3(0.33))) * vec3(0.80, 0.95, 1.18), col, 0.12) * mix(0.26, 0.74, smoothstep(0.2, 0.8, n1 * 0.65 + n2 * 0.35));
	col *= mix(vec3(1.05, 1.0, 0.95), vec3(0.90, 1.0, 1.12), vnoise(t * 0.11 + 40.0));   // whole streets lean to brown or to blue
	float height = rel.b;
	vec2 slope = rel.rg - 0.5;

	// the pavement runs one tile wide around every house, with round corners
	float dist = 9.0;
	vec2 tile = floor(t);
	for (int j = -1; j <= 1 && !afloat; j++) {
		for (int i = -1; i <= 1; i++) {
			vec2 q = tile + vec2(float(i), float(j));
			if (texture(map_tex, (q + 0.5) / map_size).r > 0.5) {
				vec2 e = max(max(q - t, t - q - 1.0), 0.0);
				dist = min(dist, length(e));
			}
		}
	}
	float pave = 1.0 - smoothstep(0.93 - w, 0.93 + w, dist);
	float curb = smoothstep(0.76 - w, 0.76 + w, dist) * pave;
	float lip = smoothstep(0.86, 0.93, dist) * pave;                                   // its rounded outer edge catches light
	float foot = (1.0 - smoothstep(0.93, 1.22, dist)) * (1.0 - pave);                 // and throws the street before it into shade
	if (pave > 0.01) {
		vec2 puv = t / 3.4;
		vec3 pc = texture(pavement_tex, puv).rgb * mix(0.75, 1.1, n2);
		vec3 pr = texture(pavement_relief, puv).rgb;
		pc = mix(pc, vec3(0.105, 0.105, 0.11) * (0.75 + 0.5 * n3) * (1.0 - 0.5 * line(fract((abs(t.x - t.y) + t.x + t.y) * 0.9) - 0.5, 0.02, w)), curb);
		col = mix(col, pc, pave);
		height = mix(height, mix(0.75, pr.b, 0.6), pave);
		slope = mix(slope, (pr.rg - 0.5) * 0.6, pave);
	}
	col *= 1.0 - 0.62 * foot;
	float metal = 0.0;
	float shine = 0.0;
	// tram lines: two worn steel rails in a bed of long stones
	if (dist > 1.0 && !afloat) {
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
	if (pave < 0.5 && m.g < 0.5 && !afloat) {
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

	// A canal: a kerb of granite at its rim, then the quay wall, which one sees on the far side, and black water below. The line of
	// sight is followed down from the street until it meets one or the other. Nobody can walk there, and it has to look like it.
	float canal = 0.0, on_wall = 0.0;
	vec2 on = t;                            // where the line of sight ends
	if (rim > -0.45) {
		float kerb = smoothstep(-0.25 - w, -0.25 + w, rim) * (1.0 - smoothstep(-w, w, rim));
		if (kerb > 0.0) {
			vec2 along = normalize(vec2(wet_at(t + vec2(0.1, 0.0)) - wet_at(t - vec2(0.1, 0.0)), wet_at(t + vec2(0.0, 0.1)) - wet_at(t - vec2(0.0, 0.1))) + 1e-5);
			float joint = line(fract(dot(t, vec2(-along.y, along.x)) * 0.8) - 0.5, 0.022, w);
			vec3 stone = vec3(0.190, 0.192, 0.200) * (0.72 + 0.56 * n3) * (1.0 - 0.75 * joint);
			col = mix(col, stone, kerb);
			height = mix(height, 0.75, kerb);
			slope = mix(slope, along * -0.22 * smoothstep(-0.10, 0.0, rim), kerb);
			metal *= 1.0 - kerb;
			shine *= 1.0 - kerb;
			lip = max(lip, smoothstep(-0.09, -0.02, rim) * kerb * 1.6);
		}
		canal = smoothstep(-w, w, rim);
		if (canal > 0.0) {
			vec3 look = normalize(wpos - CAMERA_POSITION_WORLD);
			vec2 way = look.xz / max(-look.y, 0.25) * DEEP;
			float fall = 1.0;
			// far from any bank there is nothing to meet but the water
			int steps = rim > 0.49 && wet_at(t + way) > 0.49 ? 0 : 6;
			for (int i = 1; i <= steps; i++) {
				float k = float(i) / 6.0;
				float here = wet_at(t + way * k);
				if (here < 0.0) {
					float before = wet_at(t + way * (k - 1.0 / 6.0));
					fall = k - (1.0 / 6.0) * here / min(here - before, -1e-4);
					on_wall = 1.0;
					break;
				}
			}
			on = t + way * fall;
			if (on_wall > 0.5) {        // big wet blocks, slimy toward the water
				vec2 b = vec2((on.x + on.y) / 1.9, fall * DEEP / 1.1);
				vec3 brick = texture(street_tex, b).rgb;
				vec3 cut = texture(street_relief, b).rgb;
				float slime = smoothstep(0.45, 1.0, fall + (n3 - 0.5) * 0.3);
				vec3 wall = mix(vec3(dot(brick, vec3(0.33))) * vec3(0.95, 0.98, 1.05), vec3(0.020, 0.034, 0.024) * (0.6 + n3), slime * 0.8) * mix(0.85, 0.40, fall);
				col = mix(col, wall, canal);
				height = mix(height, cut.b * 0.6, canal);
				slope = mix(slope, vec2(0.0, 0.30) + (cut.rg - 0.5) * 0.6, canal);
			}
			metal *= 1.0 - canal;
			shine *= 1.0 - canal;
			lip *= 1.0 - canal;
			pave *= 1.0 - canal;
		}
	}

	// water: a film everywhere, standing in the joints and in shallow pools
	float pool_at = smoothstep(0.44, 0.70, n1 * 0.62 + n2 * 0.38 + (0.5 - height) * 0.18) * (1.0 - 0.75 * pave) * wet;
	float film = mix(0.55, 1.0, n2) * wet;
	col *= mix(1.0, 0.62, film);
	col = mix(col, col * 0.7, pool_at);
	slope *= 1.0 - 0.93 * pool_at;
	float open_water = canal * (1.0 - on_wall);
	float shore = 0.0;
	if (open_water > 0.0) {
		// slow swell that drifts one way, and a skin of small waves across it; their slope is read off the neighbouring pixels
		float h0 = vnoise(on * vec2(1.7, 2.6) + vec2(TIME * 0.16, TIME * 0.05)) * 0.6 + vnoise(on * vec2(4.6, 6.3) - vec2(TIME * 0.21, TIME * -0.13)) * 0.4;
		vec2 swell = clamp(vec2(-dFdx(h0), -dFdy(h0)) * 0.1 / max(vec2(abs(dFdx(on.x)), abs(dFdy(on.y))), 1e-4), -0.3, 0.3);
		shore = 1.0 - smoothstep(0.0, 0.16, wet_at(on) + (vnoise(on * 5.0 + TIME * 0.2) - 0.5) * 0.10);
		vec3 deep = mix(vec3(0.0030, 0.0115, 0.0150), vec3(0.0075, 0.0215, 0.0240), smoothstep(0.35, 0.75, vnoise(on * 0.45 + TIME * 0.03)));
		col = mix(col, deep + vec3(0.030, 0.034, 0.030) * shore * n3, open_water);
		slope = mix(slope, swell * 0.42, open_water);
		pool_at = mix(pool_at, 1.0, open_water);
		film = mix(film, 1.0, open_water);
	}
	vec3 ring = vec3(0.0);
	if (rain > 0.02) {
		ring = rings(on * 1.9, 3.0) + rings(on * 2.7 + 0.5, 17.0) * 0.8;
		ring *= mix(0.12, 1.0, pool_at) * (1.0 - smoothstep(0.02, 0.07, w));      // far off they are too small to see
		slope += ring.xy * 0.55;
	}
	float rough = mix(mix(0.62, 0.34, film), 0.05, pool_at);
	rough = mix(rough, 0.25, max(shine, metal * 0.7));

	vec4 lm = texture(light_tex, uv);
	// a wet street shows more than its own dark stone: lamps and signs lie in the film of water as a soft gleam
	vec3 sheen = lm.rgb * film * mix(0.035, 0.12, pool_at);
	// Every lamp stands in the wet stone as a streak toward the viewer; the stones break it up.
	vec2 wob = vec2(slope.x * 0.9 + (n3 - 0.5) * 0.12, slope.y * 1.6);
	vec3 streak = texture(glint_tex, (on + wob * mix(1.0, 2.6, open_water)) / map_size).rgb * mix(1.5, 2.3, pool_at);
	// single stones catch the light and others do not; only standing water shows it whole
	float glitter = smoothstep(0.40, 0.80, height) * (0.25 + 1.5 * smoothstep(0.35, 0.75, vnoise(t * vec2(4.7, 7.3) + 7.0))) + 0.10;
	float mirror = mix(glitter, 1.0, pool_at) * mix(1.0, 0.45, pave) * film;
	// what the sky leaves on black water: a cold gleam on the backs of the waves, so that it is told from a street at any hour
	vec3 gleam = vec3(0.030, 0.062, 0.078) * open_water * (0.30 + 1.5 * smoothstep(0.02, 0.13, abs(slope.y)) * smoothstep(0.35, 0.7, vnoise(on * vec2(0.9, 2.2) + vec2(TIME * 0.07, 0.0))) + 0.8 * shore);

	float open = mix(0.42, 1.0, lm.a);
	float fog = mix(1.0, texture(fog_tex, uv).r, fog_enabled);
	float expl = smoothstep(0.15, 0.45, fog);
	float vis = mix(0.0, mix(0.42, 1.0, smoothstep(0.6, 0.95, fog)), expl);
	ALBEDO = col * open * vis * (1.0 - 0.55 * cloud * smoothstep(0.35, 0.75, vnoise(t * 0.055 + TIME * 0.035)));
	METALLIC = metal;
	ROUGHNESS = mix(1.0, rough, expl);
	SPECULAR = mix(0.5, 0.65 - 0.22 * open_water, pool_at) * vis * mix(0.4, 1.0, lm.a);
	vec3 nm = normalize(vec3(slope * vec2(1.0, -1.0) * 1.5, 1.0));
	NORMAL_MAP = nm * 0.5 + 0.5;
	EMISSION = ((col * lm.rgb * light_energy * 1.6 + streak * mirror * streak_energy + sheen + (lm.rgb * 0.35 + 0.012) * ring.z) * lamps + lip * vec3(0.030, 0.036, 0.048) + gleam) * vis;
	// what nobody has seen yet is only mist
	EMISSION += vec3(0.012, 0.017, 0.026) * (0.7 + 0.6 * vnoise(t * 0.35 + TIME * 0.05)) * (1.0 - expl) * fog_enabled;
}
