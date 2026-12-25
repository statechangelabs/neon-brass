shader_type canvas_item;
// Letters cast in brass (docs/new-look.md, "Pages"). TEXTURE is plain text drawn white on nothing; its edges become a bevel that the
// light from the upper left finds, its face old metal, and the neon beside it throws its color on it.
uniform sampler2D metal_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform vec2 px = vec2(0.001);                 // one pixel of the text, in UV
uniform float deep = 7.0;                      // how wide the bevel is, in pixels
uniform vec4 left : source_color = vec4(0.10, 0.95, 1.0, 1.0);
uniform vec4 right : source_color = vec4(1.0, 0.18, 0.85, 1.0);
uniform vec4 face : source_color = vec4(0.80, 0.55, 0.27, 1.0);
uniform float glow = 1.0;
uniform float tubes[4];                        // heights of the tubes, in UV; below 0 there is none

float at(sampler2D text, vec2 uv) { return texture(text, uv).a; }

void fragment() {
	float a = at(TEXTURE, UV);
	// how deep inside the letter this place is, and which way its edge slopes
	float inside = 0.0;
	vec2 slope = vec2(0.0);
	for (int i = 0; i < 12; i++) {
		float w = 6.2831853 * float(i) / 12.0;
		vec2 d = vec2(cos(w), sin(w));
		for (int j = 1; j <= 3; j++) {
			float k = at(TEXTURE, UV + d * px * deep * float(j) / 3.0);
			inside += k;
			slope += d * k;
		}
	}
	inside /= 36.0;
	slope /= 18.0;
	vec2 wide = UV / px;
	vec2 m = wide / 700.0;
	float grain = dot(texture(metal_tex, m).rgb, vec3(0.333));
	// its pores and scratches stand in the light like the bevel does
	vec2 pits = vec2(grain - dot(texture(metal_tex, m + vec2(0.004, 0.0)).rgb, vec3(0.333)), grain - dot(texture(metal_tex, m + vec2(0.0, 0.004)).rgb, vec3(0.333)));
	float bevel = 1.0 - smoothstep(0.0, 0.55, length(slope));
	vec3 n = normalize(vec3(-slope * 2.6 + pits * 2.8, 0.55));
	float light = clamp(dot(n, normalize(vec3(-0.45, -0.75, 0.62))), 0.0, 1.0);
	float worn = smoothstep(0.085, 0.215, grain);                           // soot in the pores, bright where hands have rubbed it
	float soot = smoothstep(0.10, 0.19, texture(metal_tex, wide / 2600.0 + 0.37).g * 0.6 + grain * 0.4);     // and whole stretches that the weather has darkened
	vec3 c = mix(vec3(0.085, 0.055, 0.036), face.rgb, worn) * mix(0.34, 1.0, soot) * (0.10 + 0.95 * light);
	c += vec3(1.0, 0.86, 0.60) * pow(light, 16.0) * 0.85 * (1.0 - bevel) * (0.25 + worn) * soot;
	c *= mix(0.62, 1.0, smoothstep(0.0, 0.35, inside));                     // the foot of the bevel lies in the dark
	// the tubes shine on what is near them
	vec3 neon = vec3(0.0);
	for (int i = 0; i < 4; i++) {
		if (tubes[i] >= 0.0) {
			neon += mix(left.rgb, right.rgb, smoothstep(0.30, 0.70, UV.x)) * exp(-abs(UV.y - tubes[i]) / px.y / 26.0);
		}
	}
	c += neon * glow * (0.10 + 0.55 * light) * (0.35 + worn * 0.4);
	// a dark rim lifts the letters off the picture
	float rim = 0.0;
	for (int i = 0; i < 12; i++) {
		float w = 6.2831853 * float(i) / 12.0;
		rim = max(rim, at(TEXTURE, UV + vec2(cos(w), sin(w)) * px * 5.0));
		rim = max(rim, at(TEXTURE, UV + vec2(cos(w), sin(w)) * px * 10.0 - vec2(0.0, 6.0) * px) * 0.75);
	}
	COLOR = vec4(mix(vec3(0.012, 0.012, 0.018), c, a), max(a, rim * 0.92));
}
