shader_type canvas_item;
// A painted page that lives (docs/new-look.md, "Pages"): clouds drift, lamps flicker, the wet street shimmers, lightning stands
// behind the roofs. The same picture is drawn twice: whole, and once more as the town alone, in front of what flies behind it.
uniform sampler2D sky_tex : filter_linear, repeat_disable;     // white = sky
uniform vec4 crop = vec4(0.0, 0.0, 1.0, 1.0);                   // the part of the picture that is seen: x, y, width, height
uniform float town_only = 0.0;
uniform float strike = 0.0;                                     // lightning, 0 to 1
uniform float strike_x = 0.6;
uniform vec4 fire : source_color = vec4(1.0, 0.45, 0.15, 1.0);  // a fire behind the roofs: at.xy, how strong at.z
uniform vec3 fire_at = vec3(0.5, 0.5, 0.0);
uniform vec4 road = vec4(0.0, 1.0, 0.0, 1.0);                   // the wet street: its left and right edge at 0.6 of the height, and at the foot
uniform float dim = 1.0;                                        // darker while a page of settings lies over it

// From the bits of p (PCG), not from fract(sin()): that depends on how a graphics card rounds, and two
// neighbouring cells of vnoise may not agree on the corner they share. See street.gdshader (#162, #164).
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
	vec2 i = floor(p), f = fract(p), u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), u.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), u.x), u.y);
}
vec3 clouds(sampler2D page, vec2 uv, float phase) {
	vec2 way = vec2(-0.030, 0.004) * (0.6 + 0.8 * vnoise(uv * vec2(5.0, 9.0)));
	way *= smoothstep(0.36, 0.22, uv.y);                        // the haze over the roofs stands still, or chimneys would drift with it
	vec2 p = uv - way * phase + (vec2(vnoise(uv * 14.0 + phase), vnoise(uv.yx * 14.0 - phase)) - 0.5) * 0.010 * phase * smoothstep(0.36, 0.22, uv.y);
	vec3 there = texture(page, p).rgb;
	return mix(texture(page, uv).rgb, there, texture(sky_tex, p).r);
}
void fragment() {
	vec2 uv = crop.xy + UV * crop.zw;
	float sky = texture(sky_tex, uv).r;
	// the street mirrors its lamps in water that is never still
	float down = clamp((uv.y - 0.6) / 0.4, 0.0, 1.0);
	float street = smoothstep(0.62, 0.80, uv.y) * smoothstep(-0.01, 0.02, uv.x - mix(road.x, road.z, down)) * smoothstep(-0.01, 0.02, mix(road.y, road.w, down) - uv.x);
	vec2 wave = vec2(vnoise(vec2(uv.x * 60.0, uv.y * 210.0 - TIME * 1.6)) - 0.5, 0.0) * 0.0030 * street;
	vec3 c = texture(TEXTURE, uv + wave).rgb;
	float warm = smoothstep(0.22, 0.60, c.r - c.b);
	float lamp = vnoise(vec2(TIME * 5.0, floor(uv.x * 9.0) * 7.0 + floor(uv.y * 5.0) * 31.0));
	c *= 1.0 + warm * (0.34 * lamp - 0.10);
	if (sky > 0.01) {
		float t = TIME * 0.045, a = fract(t), b = fract(t + 0.5);
		vec3 drift = mix(clouds(TEXTURE, uv, a * 2.0 - 1.0), clouds(TEXTURE, uv, b * 2.0 - 1.0), abs(a * 2.0 - 1.0));
		c = mix(c, drift, sky);
	}
	// lightning lies in the clouds and on the wet roofs
	float near = exp(-pow((uv.x - strike_x) * 2.6, 2.0)) * (1.0 - smoothstep(0.1, 0.62, uv.y));
	float l = dot(c, vec3(0.33));
	c += vec3(0.55, 0.72, 1.0) * strike * (sky * near * (0.25 + 3.0 * l) + (1.0 - sky) * 0.9 * l * (0.35 + near));
	// what burns behind the houses lights the haze from below
	float d = length((uv - fire_at.xy) * vec2(1.0, 1.7));
	float leap = 0.85 + 0.30 * vnoise(vec2(TIME * 6.0, 3.0));                       // fire never burns evenly
	c += fire.rgb * fire_at.z * leap * (exp(-d * 7.0) * (sky * 0.55 + (1.0 - sky) * l * 1.6) + exp(-d * 24.0) * sky * 0.6);
	COLOR = vec4(c * dim, town_only > 0.5 ? 1.0 - sky : 1.0);
}
