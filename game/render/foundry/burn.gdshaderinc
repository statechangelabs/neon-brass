// How an airship burns (render/foundry/airship.gd). The fire starts at `wound` (in the model's own space,
// where the ship is 1 long) and runs along the hull: `front` is how far it has come.
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
instance uniform vec3 wound = vec3(0.0);
instance uniform float front = -1.0;     // below 0: nothing burns yet
varying vec3 at;

// How long ago the fire passed this place, in lengths of the ship: below 0 = still to come.
float burnt(vec3 p) {
	float n = texture(noise_tex, vec2(p.z * 1.6 + p.x * 0.7, p.y * 1.9 + p.x * 1.3)).r;
	float fine = texture(noise_tex, vec2(p.z * 6.0 + p.x * 3.0, p.y * 7.0 - p.x * 4.0)).r;
	vec3 d = (p - wound) * vec3(0.8, 0.8, 1.0);
	return front - length(d) - (n - 0.5) * 0.24 - (fine - 0.5) * 0.05;
}

vec3 heat(float t) {     // from dull red over orange and gold to white
	return vec3(1.5, 0.22, 0.03) * smoothstep(0.0, 0.35, t) + vec3(1.6, 0.9, 0.22) * smoothstep(0.3, 0.7, t) + vec3(1.0, 1.4, 1.8) * smoothstep(0.7, 1.0, t);
}
