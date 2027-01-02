// Every built and moving thing of the new look (docs/new-look.md), made by art/model.py.
// color_tex: its colors. mask_tex: red = lit in the owner's color, green = glows warm, blue = metal.
#include "res://render/foundry/ruin.gdshaderinc"
uniform sampler2D color_tex : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D mask_tex : filter_linear_mipmap_anisotropic;
uniform sampler2D relief_tex : filter_linear_mipmap_anisotropic;   // buildings: slope of bricks and slates
uniform float relief = 0.0;
uniform float lamps = 1.0;              // how strongly lamps and windows burn at this hour (Hours)
uniform float cloud = 0.0;
uniform float wet = 0.0;                // rain on roofs, coats and armor: what looks up shines
uniform sampler2D light_tex : filter_linear, repeat_disable;   // LightMap: rgb = light on the street
uniform sampler2D fog_tex : filter_linear;                     // 1 = seen now, 0.5 = seen before
uniform vec2 map_size = vec2(64.0);
uniform float fog_enabled = 0.0;
uniform float team_energy = 1.7;
uniform float warm_energy = 1.25;
uniform float edge = 0.0;               // light in the owner's color around people and vehicles
uniform float calm = 0.0;               // small things: duller metal and coarser detail, so that they do not glitter
uniform float tower = 0.0;              // 1 = a gun tower
uniform float owned = 0.0;              // 1 = a thing of a side: whatever is cyan in its drawing is its owner's paint
uniform vec3 grade = vec3(1.0);        // a side's own cast: black lacquer, rust, dust; brass, paint and lamps are left out
uniform vec3 own = vec3(1.0);          // takes half of the sun's color back, so that at dusk every side keeps its own (Hours)
uniform float lift = 1.0;               // people and vehicles are small and take a little more light
instance uniform vec4 team : source_color = vec4(0.0, 0.0, 0.0, 1.0);
instance uniform float lit = 1.0;      // lamps and windows: 0 = dark, above 1 = at work
instance uniform float hurt = 0.0;     // 0 = whole, 1 = about to fall
instance uniform float broken = 0.0;   // buildings: 0 = whole, 1 = fallen; what is above the ragged line is gone
uniform vec3 body = vec3(1.0);          // wide, high up to the eaves, deep, in the model's own measure
instance uniform float wound = 0.0;    // 0 to 1: the side it was hit from
instance uniform float built = 99.0;   // height up to which it stands; the rest is not there yet
#ifdef FADE
uniform float fade = 0.30;
#endif
#ifdef CUT
instance uniform float legs = 1.0;     // 0 = the Caravan's flagship walks: the legs in its picture are away (EntityVisual._build_drawn_legs)
#endif

varying vec3 wpos;
varying vec3 lpos;
varying vec3 wnorm;

// From the bits of p (PCG), not from fract(sin()): that depends on how a graphics card rounds, and two
// neighbouring cells of noise3 may not agree on the corner they share. See street.gdshader (#162, #164).
float hash(vec3 p) {
	uvec3 v = floatBitsToUint(p);
	v = (v ^ (v >> 16u)) * 1664525u + 1013904223u;
	v.x += v.y * 1664525u;
	v.y += v.x * 1664525u;
	v.z += v.y * 1664525u;
	v.y += v.z * 1664525u;
	v.x += v.y * 1664525u;
	v.z += v.x * 1664525u;
	v ^= v >> 16u;
	v.x += v.y * 1664525u;
	v.y += v.x * 1664525u;
	v.z += v.y * 1664525u;
	return float((v.x ^ (v.x >> 16u)) >> 8u) / 16777216.0;
}
float noise3(vec3 p) {
	vec3 i = floor(p), f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(hash(i), hash(i + vec3(1, 0, 0)), f.x), mix(hash(i + vec3(0, 1, 0)), hash(i + vec3(1, 1, 0)), f.x), f.y),
		mix(mix(hash(i + vec3(0, 0, 1)), hash(i + vec3(1, 0, 1)), f.x), mix(hash(i + vec3(0, 1, 1)), hash(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}

void vertex() {
	lpos = VERTEX;
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnorm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
#ifdef CUT
	if (texture(color_tex, UV).a < 0.5 || (legs < 0.5 && UV.y > 0.811)) discard;
#endif
	vec3 c = texture(color_tex, UV, calm * 1.3).rgb;
	vec3 m = texture(mask_tex, UV, calm * 0.7).rgb;      // small lamps blur into one instead of sparkling
	c *= COLOR.r * COLOR.r;                      // what lies low between other things is darker
	m.r = max(smoothstep(0.05, 0.50, m.r), smoothstep(0.05, 0.16, min(c.g, c.b) - c.r)) * owned + m.r * (1.0 - owned);
	c = mix(c * grade, c * 1.12, max(m.b, max(m.r, m.g)));
	if (relief > 0.0) {
		vec2 s = (texture(relief_tex, UV).rg - 0.5) * relief;
		vec3 dp1 = dFdx(VERTEX), dp2 = dFdy(VERTEX);
		vec2 du1 = dFdx(UV), du2 = dFdy(UV);
		vec3 p1 = cross(NORMAL, dp1), p2 = cross(dp2, NORMAL);
		vec3 T = p2 * du1.x + p1 * du2.x, B = p2 * du1.y + p1 * du2.y;
		float k = inversesqrt(max(dot(T, T), dot(B, B)) + 1e-12);
		NORMAL = normalize(NORMAL + (T * s.x - B * s.y) * k);
	}
	vec3 glow = vec3(0.0);
	if (built < 90.0) {
		if (wpos.y > built) discard;
		float seam = smoothstep(built - 0.16, built, wpos.y);
		glow += vec3(1.0, 0.55, 0.2) * seam * seam * 2.2 * (0.6 + 0.4 * noise3(wpos * 9.0 + TIME * 3.0));
	}
	if (broken > 0.001 && relief > 0.0) {
		float top = ruin_top(lpos.xz / body.xz, broken, wound);
		float h = lpos.y / body.y;
		if (h > top) discard;
		float grit = noise3(wpos * 13.0) * 0.6 + noise3(wpos * 29.0) * 0.4;
		float charred = smoothstep(top - 0.42, top - 0.02, h + (grit - 0.5) * 0.22);      // black far into what still stands
		float torn = smoothstep(top - 0.045, top, h);
		c *= 1.0 - 0.93 * charred;
		m *= 1.0 - charred;
		glow += vec3(1.0, 0.27, 0.04) * (torn * torn * smoothstep(0.38, 0.72, grit) * 1.1 + charred * smoothstep(0.66, 0.80, grit) * 0.9)
			* (0.7 + 0.3 * sin(TIME * 2.7 + grit * 40.0));
	}
	float lum = max(c.r, max(c.g, c.b));
	float rough = mix(0.62, mix(0.30, 0.46, calm), m.b);
	float metal = m.b * mix(0.55, 0.35, calm);
	c = mix(c, c * vec3(0.95, 0.86, 0.72), m.b * calm);
	if (hurt > 0.0) {   // soot that grows, with embers in its cracks
		vec3 q = lpos * (relief > 0.0 ? 3.4 : 1.0);         // a building is one unit wide, however many tiles it covers
		float n = noise3(q * 5.0) * 0.6 + noise3(q * 13.0) * 0.4;
		float soot = smoothstep(0.75 - hurt * 0.55, 1.0 - hurt * 0.55, n);
		float ember = smoothstep(0.018, 0.0, abs(n - (0.92 - hurt * 0.55))) * smoothstep(0.35, 0.9, hurt) * smoothstep(0.42, 0.68, noise3(q * 2.3 + 7.0));
		c *= mix(1.0, 0.16, soot);
		m.rg *= 1.0 - soot;
		metal *= 1.0 - soot;
		rough = mix(rough, 0.9, soot);
		glow += vec3(1.0, 0.32, 0.06) * ember * (1.2 + 0.8 * sin(TIME * 3.0 + n * 40.0));
	}
	// paint shines a little by itself so that a side is told at night; on a house, whose fields are broad, far less: there it is
	// enamel, which mirrors the street and lets rust and rivets through
	float house = step(0.001, relief);
	// firelight has no blue in it: cyan paint turns brown there where magenta stays. So a cold color brings more light of its own
	float cold = clamp(min(team.g, team.b) - team.r, 0.0, 1.0);
	vec3 lamp = team.rgb * lum * mix(mix(0.42 + 0.55 * cold, 0.17 + 0.16 * lum, house), team_energy, smoothstep(0.90, 0.99, lum)) * m.r + c * m.g * warm_energy * vec3(1.12, 0.90, 0.70);
	c = mix(c, team.rgb * 0.80 * lum * mix(lum, 1.0, 0.35), m.r);      // paint: worn places stay dark
	rough = mix(rough, 0.34, m.r * house);
	// light pools of the street reach up the walls and onto whatever stands in them
	vec4 pool = texture(light_tex, (wpos.xz + wnorm.xz * 0.6) / map_size);
	vec3 bounce = pool.rgb * exp(-wpos.y * 0.75) * (0.55 + 0.45 * clamp(0.6 - wnorm.y, 0.0, 1.0));
	if (relief > 0.0) bounce *= 1.0 - smoothstep(0.1, 0.6, wnorm.y);   // the light at its foot does not reach a roof
	bounce *= 1.0 - 0.85 * tower;                                     // nor color a gun tower like the street it stands on
	// a thin cold line of moonlight where a surface turns away, so that every form keeps its edge
	float rim = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
	float ground = smoothstep(-0.05, 0.7, wpos.y);
	float fog = mix(1.0, texture(fog_tex, wpos.xz / map_size).r, fog_enabled);
	float vis = mix(0.45, 1.0, smoothstep(0.6, 0.95, fog)) * smoothstep(0.15, 0.45, fog);
	c *= lift * own;
	c *= mix(1.0, mix(0.50, 1.45, smoothstep(0.25, 1.35, wpos.y)), calm);   // light head and shoulders, dark feet
	ALBEDO = c * mix(0.55, 1.0, ground) * vis;
	METALLIC = metal;
	float up = smoothstep(0.35, 0.9, wnorm.y) * smoothstep(0.75, 1.0, wet);
	ROUGHNESS = mix(rough, rough * mix(0.55, 0.85, calm), up);
	ALBEDO *= 1.0 - 0.18 * up;
	SPECULAR = 0.5 * vis;
	ALBEDO *= 1.0 - 0.45 * cloud * smoothstep(0.35, 0.75, noise3(vec3(wpos.xz * 0.055 + TIME * 0.035, 0.0)));
	EMISSION = (lamp * lit * mix(0.35, 1.0, lamps) + glow + c * bounce * 2.4 * lamps + (c * 0.8 + 0.04) * rim * vec3(0.30, 0.42, 0.62) * wnorm.y * step(0.0, wnorm.y)
		+ team.rgb * smoothstep(0.62, 0.95, 1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0)) * edge) * vis;
#ifdef FADE
	ALPHA = mix(1.0, fade, smoothstep(0.15, 0.7, wpos.y));
#endif
}
