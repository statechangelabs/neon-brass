// The flight over the city at war (docs/web.md, "The flight").
//
// Every battle on the way was played by the game's own simulation and filmed by the game itself, from the
// angle its camera always has, through a very long lens, together with how high every point of the picture
// stands above the street. Here a camera flies over those films. For every point of the window the line of
// sight is followed down through the heights, so gunships float over the lines and houses hide what is
// behind them; round the films lies the same city, empty, in the same light. Rain, mist, clouds and
// lightning are made here. No library.
//
// /flight/war.json: the battles, where their pictures lie on the map, and the way of the camera.
// /flight/city.png: heights of the whole map. <battle>.avif: the empty place. <battle>_first.avif and
// <battle>*.mp4: the film; its lower third holds the heights, at half the size.

const DEG = Math.PI / 180;
const clamp = (v, a, b) => Math.min(b, Math.max(a, v)), mix = (a, b, t) => a + (b - a) * t;
const smooth = (a, b, v) => { const t = clamp((v - a) / (b - a), 0, 1); return t * t * (3 - 2 * t); };

const VERT = `#version 300 es
void main() { gl_Position = vec4(vec2(gl_VertexID & 1, gl_VertexID >> 1) * 4.0 - 1.0, 0.0, 1.0); }`;

const FRAG = (steps, drops) => `#version 300 es
precision highp float;
precision highp sampler2D;
uniform vec2 uRes, uPitch;                 // the window; sine and cosine of the angle the films were taken from
uniform vec3 uEye, uX, uY, uZ, uLens;      // the camera; uLens: focal length and shift of the middle, in points
uniform float uLod, uSoft, uTime, uTall, uFlash, uRain, uCloud, uMist, uExpose, uColor;
uniform vec3 uTint;
uniform sampler2D uCity, uNoise, uPlate0, uPlate1, uPlate2, uFilm0, uFilm1;
uniform vec4 uCityAt, uPlateAt0, uPlateAt1, uPlateAt2, uFilmAt0, uFilmAt1;   // left, top, 1/width, 1/height, in tiles of the picture
uniform vec3 uPlateOn;
uniform vec2 uFilmOn, uStill, uMap;         // uStill: 1 while only the first picture of a film is there
out vec4 color;

vec2 on(vec2 q, vec4 at) { return (q - at.xy) * at.zw; }
float within(vec2 p, vec4 at, float soft) { vec2 e = min(p, 1.0 - p) / at.zw; return smoothstep(0.0, soft, min(e.x, e.y)); }
float city(vec2 q) { return textureLod(uCity, on(q, uCityAt), 0.0).r * uTall; }
float height(sampler2D film, vec4 at, vec2 q) {
	vec2 p = on(q, at);
	if (p.x <= 0.002 || p.y <= 0.004 || p.x >= 0.998 || p.y >= 0.996) return 0.0;
	return textureLod(film, vec2(p.x * 0.5, (2.0 + p.y) / 3.0), 0.0).r * uTall;
}
float films(vec2 q) { return max(uFilmOn.x > 0.0 ? height(uFilm0, uFilmAt0, q) : 0.0, uFilmOn.y > 0.0 ? height(uFilm1, uFilmAt1, q) : 0.0); }
float hash(vec2 p) { p = fract(p * vec2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
float noise(vec2 p) { return texture(uNoise, p).r; }

void plate(sampler2D t, vec4 at, float weight, vec2 q, float lod, inout vec3 c, inout float sum) {
	vec2 p = on(q, at);
	float w = weight * within(p, at, 7.0);
	if (w <= 0.0) return;
	vec2 far = (p - 0.5) / at.zw / vec2(20.0, 14.0);
	w *= exp(-dot(far, far) * 3.0) + 1e-4;
	c += textureLod(t, p, lod).rgb * w; sum += w;
}
vec3 plates(vec2 q, float lod) {
	vec3 c = vec3(0.0); float sum = 0.0;
	plate(uPlate0, uPlateAt0, uPlateOn.x, q, lod, c, sum); plate(uPlate1, uPlateAt1, uPlateOn.y, q, lod, c, sum); plate(uPlate2, uPlateAt2, uPlateOn.z, q, lod, c, sum);
	return sum > 0.0 ? c / sum * smoothstep(0.0, 2e-4, sum) : vec3(0.0);
}
void film(sampler2D t, vec4 at, float weight, float still, vec2 q, float h, inout vec3 c) {
	vec2 p = on(q, at);
	float w = weight * within(p, at, 2.6);
	if (w <= 0.0) return;
	float there = height(t, at, q);
	if (there - h > 0.5) {              // something hangs over this place in the picture: what lies beside it goes on behind it
		for (int i = 1; i < 7; i++) for (float side = -1.0; side < 2.0; side += 2.0) {
			vec2 r = on(q + vec2(0.0, side * 0.24 * float(i)), at);
			if (height(t, at, q + vec2(0.0, side * 0.24 * float(i))) - h < 0.5) { c = mix(c, textureLod(t, vec2(r.x, clamp(r.y, 0.002, 0.996) * 2.0 / 3.0), 0.0).rgb, w * 0.9); return; }
		}
		return;
	}
	#define SEE(P) textureLod(t, vec2((P).x, clamp((P).y, 0.002, 0.996) * 2.0 / 3.0), 0.0).rgb
	vec3 f = SEE(p);
	if (uSoft > 0.01) {                 // out of focus while a picture of the interface is read
		vec2 r = at.zw * 0.24 * uSoft;
		f = (f + SEE(p + r) + SEE(p - r) + SEE(p + r * vec2(1.0, -1.0)) + SEE(p - r * vec2(1.0, -1.0)) + SEE(p + vec2(r.x * 1.7, 0.0)) + SEE(p - vec2(r.x * 1.7, 0.0)) + SEE(p + vec2(0.0, r.y * 1.7)) + SEE(p - vec2(0.0, r.y * 1.7))) / 9.0;
	}
	float fire = smoothstep(0.12, 0.6, f.r - f.b * 0.75);     // in a picture that stands still, fire and lamps flicker all the same
	f *= 1.0 + still * fire * 1.5 * (noise(q * 0.11 + uTime * vec2(0.23, -0.41)) - 0.5);
	c = mix(c, f, w);
}

void main() {
	vec2 s = vec2(gl_FragCoord.xy - uRes * 0.5 - uLens.yz) / uLens.x;
	vec3 d = normalize(uX * s.x + uY * s.y - uZ);
	#define PIC(H) (uEye.xz + d.xz * (((H) - uEye.y) / d.y)) * vec2(1.0, uPitch.x) - vec2(0.0, (H) * uPitch.y)
	const float TOP = 5.4;
	float h = 0.0, stride = TOP / float(${steps});
	vec2 q = PIC(0.0);
	for (int i = 0; i < ${steps}; i++) {
		float k = TOP - stride * float(i);
		vec2 at = PIC(k);
		if (city(at) >= k) {
			float a = k, b = k + stride;     // where between two steps
			for (int j = 0; j < 4; j++) { float m = (a + b) * 0.5; if (city(PIC(m)) >= m) a = m; else b = m; }
			h = a; q = PIC(a); break;
		}
		float f = films(at);
		if (f > 0.16 && f >= k && f < k + stride + 0.12) {
			vec2 to = PIC(f);
			if (abs(films(to) - f) < 0.6) { h = f; q = to; break; }   // else it was only grazed: go on down
		}
	}
	vec3 c = plates(q, uLod + uSoft * 3.2);
	if (uFilmOn.x > 0.0) film(uFilm0, uFilmAt0, uFilmOn.x, uStill.x, q, h, c);
	if (uFilmOn.y > 0.0) film(uFilm1, uFilmAt1, uFilmOn.y, uStill.y, q, h, c);
	vec2 street = uEye.xz + d.xz * (-uEye.y / d.y), edge = min(street, uMap - street);
	c *= smoothstep(-5.0, 0.5, min(edge.x, edge.y));    // beyond the last street is night
	vec3 lamp = plates(PIC(0.6), 5.0);     // the light of lamps, windows and signs around here
	float lum = dot(lamp, vec3(0.3, 0.59, 0.11));

	// rain on the street: rings that spread where a drop has hit
	if (uRain > 0.02 && h < 0.2) {
		vec2 g = street * vec2(2.3, 2.3), cell = floor(g);
		float beat = uTime * 1.7 + hash(cell) * 9.0, n = floor(beat), life = fract(beat);
		vec2 mid = 0.25 + 0.5 * vec2(hash(cell + n * 3.1), hash(cell + n * 7.7 + 4.0));
		float r = length(fract(g) - mid), ring = (1.0 - smoothstep(0.0, 0.05, abs(r - life * 0.22))) * (1.0 - life) * step_(hash(cell + n), uRain);
		c += ring * (lamp * 0.8 + 0.02);
	}
	// mist that lies between the houses and takes the color of the lamps
	float m = noise(street * 0.021 + uTime * vec2(0.0045, 0.0012)) * 0.62 + noise(street * 0.055 - uTime * vec2(0.006, 0.002)) * 0.38;
	m = smoothstep(0.44, 0.78, m) * uMist * (1.0 - smoothstep(0.0, 3.4, h));
	c = mix(c, lamp * 0.85 + vec3(0.035, 0.046, 0.062) * (1.0 + uFlash * 3.0), m * 0.62);

	// lightning: the whole wet city for a moment
	c = c * (1.0 + uFlash * 1.5) + vec3(0.05, 0.065, 0.095) * uFlash * (0.4 + h * 0.12);

	// clouds between the camera and the city, in two storeys
	for (int i = 0; i < 2; i++) {
		float up = 9.0 + 7.0 * float(i);
		vec2 w = uEye.xz + d.xz * ((up - uEye.y) / d.y);
		float n = noise(w * 0.0125 + vec2(uTime * 0.004, float(i) * 0.37)) * 0.6 + noise(w * 0.034 + vec2(uTime * 0.007, 0.2 + float(i) * 0.21)) * 0.28 + noise(w * 0.09 - uTime * 0.004) * 0.12;
		float a = smoothstep(0.60 - uCloud * 0.20, 0.86 - uCloud * 0.12, n) * smoothstep(0.0, 0.25, uCloud) * 0.80;
		vec3 body = vec3(0.028, 0.036, 0.050) * (0.7 + n) + lamp * 0.16 + vec3(0.42, 0.50, 0.66) * uFlash * n;
		c = mix(c, body, a);
	}
	// rain in the air: dark until it falls through light
	if (uRain > 0.02) {
		vec2 f = gl_FragCoord.xy / uRes.y;
		float fall = 0.0;
		for (int i = 0; i < ${drops}; i++) {
			float z = 1.0 + float(i) * 0.62;
			vec2 g = vec2((f.x + f.y * (0.07 + 0.012 * float(i))) * 46.0 * z, f.y * 2.5 * z + uTime * (4.6 + float(i) * 0.5) + float(i) * 3.3);
			float col = floor(g.x), off = hash(vec2(col, float(i) * 7.0));
			g.y += off * 11.0;
			float row = floor(g.y), born = hash(vec2(col * 1.31 + float(i), row));
			float x = fract(g.x) - 0.2 - 0.6 * hash(vec2(row, col)), y = fract(g.y);
			fall += step_(born, 0.62 * uRain) * (1.0 - smoothstep(0.0, 0.075, abs(x))) * smoothstep(0.0, 0.1, y) * (1.0 - smoothstep(0.12, 0.55, y)) / z;
		}
		c += fall * (vec3(0.040, 0.050, 0.066) + lamp * 1.15 + vec3(0.25, 0.3, 0.4) * uFlash);
	}
	c *= uExpose * uTint;
	float l = dot(c, vec3(0.3, 0.59, 0.11));
	c = max(vec3(0.0), l + (c - l) * uColor);
	c = mix(c, 0.72 + 0.28 * (1.0 - exp(-(c - 0.72) / 0.28)), step(0.72, c));    // fire keeps its color and does not burn out
	vec2 e = gl_FragCoord.xy / uRes - 0.5;
	c *= 1.0 - dot(e, e) * 0.55;
	color = vec4(c + (hash(gl_FragCoord.xy + fract(uTime)) - 0.5) / 255.0, 1.0);
}`.replace("void main", "float step_(float a, float b) { return a < b ? 1.0 : 0.0; }\nvoid main");

function program(gl, vert, frag) {
	const p = gl.createProgram();
	for (const [type, src] of [[gl.VERTEX_SHADER, vert], [gl.FRAGMENT_SHADER, frag]]) {
		const s = gl.createShader(type);
		gl.shaderSource(s, src); gl.compileShader(s); gl.attachShader(p, s);
		if (!gl.getShaderParameter(s, gl.COMPILE_STATUS) && !gl.isContextLost()) throw new Error("shader: " + gl.getShaderInfoLog(s));
	}
	gl.linkProgram(p);
	if (!gl.getProgramParameter(p, gl.LINK_STATUS) && !gl.isContextLost()) throw new Error("program: " + gl.getProgramInfoLog(p));
	const at = {};
	for (let i = 0, n = gl.getProgramParameter(p, gl.ACTIVE_UNIFORMS); i < n; i++) { const u = gl.getActiveUniform(p, i); at[u.name] = gl.getUniformLocation(p, u.name); }
	return { p, at };
}

export async function startFlight(canvas, stops, onReady, onFail) {
	const phone = Math.min(innerWidth, innerHeight) < 640;
	let dpr = Math.min(devicePixelRatio || 1, phone ? 1.75 : 1.5);
	const gl = canvas.getContext("webgl2", { alpha: false, antialias: false, depth: false, powerPreference: "high-performance" });
	if (!gl) throw new Error("WebGL 2 is not available");
	const info = await (await fetch("/flight/war.json", { cache: "no-cache" })).json(), sinP = Math.sin(info.pitch * DEG), cosP = Math.cos(info.pitch * DEG);
	const prog = program(gl, VERT, FRAG(phone ? 14 : 22, phone ? 2 : 3)), U = prog.at;
	gl.bindVertexArray(gl.createVertexArray());

	// --- Pictures and films ---------------------------------------------------------------------
	const corner = (a) => [a[0] - a[2] / 2, a[1] * sinP - a[3] / 2, 1 / a[2], 1 / a[3]];
	function texture(img, { mips = false, near = false } = {}) {
		const t = gl.createTexture();
		gl.activeTexture(gl.TEXTURE8); gl.bindTexture(gl.TEXTURE_2D, t);
		gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, gl.RGBA, gl.UNSIGNED_BYTE, img);
		if (mips) gl.generateMipmap(gl.TEXTURE_2D);
		gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, near ? gl.NEAREST : mips ? gl.LINEAR_MIPMAP_LINEAR : gl.LINEAR);
		gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, near ? gl.NEAREST : gl.LINEAR);
		for (const w of [gl.TEXTURE_WRAP_S, gl.TEXTURE_WRAP_T]) gl.texParameteri(gl.TEXTURE_2D, w, gl.CLAMP_TO_EDGE);
		return t;
	}
	const bitmap = async (name) => {
		const r = await fetch(`/flight/${name}?v=${info.v}`);
		if (!r.ok) throw new Error(name + " " + r.status);
		return createImageBitmap(await r.blob(), { premultiplyAlpha: "none", colorSpaceConversion: "none" });
	};
	const dark = texture(new ImageData(1, 1));
	const clouds = (() => { // a noise that repeats, for mist and clouds
		const n = 256, a = new Float32Array(n * n);
		let seed = 7; const rnd = () => (seed = (seed * 16807) % 2147483647) / 2147483647;
		for (let o = 8, amp = 1; o <= 128; o *= 2, amp *= 0.52) {
			const g = Float32Array.from({ length: o * o }, rnd), k = n / o;
			for (let y = 0; y < n; y++) for (let x = 0; x < n; x++) {
				const fx = x / k, fy = y / k, i = fx | 0, j = fy | 0, u = smooth(0, 1, fx - i), v = smooth(0, 1, fy - j), i1 = (i + 1) % o, j1 = (j + 1) % o;
				a[y * n + x] += amp * mix(mix(g[j * o + i], g[j * o + i1], u), mix(g[j1 * o + i], g[j1 * o + i1], u), v);
			}
		}
		let lo = 1e9, hi = -1e9; for (const v of a) { lo = Math.min(lo, v); hi = Math.max(hi, v); }
		const d = new ImageData(n, n); a.forEach((v, i) => { d.data[i * 4] = d.data[i * 4 + 1] = d.data[i * 4 + 2] = (v - lo) / (hi - lo) * 255; d.data[i * 4 + 3] = 255; });
		const t = texture(d, { mips: true });
		for (const w of [gl.TEXTURE_WRAP_S, gl.TEXTURE_WRAP_T]) gl.texParameteri(gl.TEXTURE_2D, w, gl.REPEAT);
		return t;
	})();
	let dead = false, cityT = dark;
	const places = info.places.map((q, i) => ({ ...q, i, line: document.querySelector(`[data-battle="${q.name}"]`), plateAt: corner(q.plate), filmAt: corner(phone ? q.narrow : q.area), plateT: null, filmT: null, video: null, shown: 0, fresh: false, last: 0 }));
	function fetchPlate(q) {
		return q.coming ||= bitmap(q.name + ".avif").then((img) => { if (!dead) { q.plateT = texture(img, { mips: true }); q.plateIn = performance.now(); } img.close(); }, () => { q.coming = null; });
	}
	// The first picture of a film stands until the film itself runs; where a browser will not play it, it stays.
	function fetchStill(q) {
		return q.asked ||= bitmap(q.name + (phone ? "_s" : "") + "_first.avif").then((img) => { if (!dead && !q.filmT) { q.filmT = texture(img); q.shown = performance.now(); } img.close(); }, () => { q.asked = null; });
	}
	function fetchFilm(q) {
		if (q.video) return;
		const v = q.video = document.createElement("video");
		v.muted = v.playsInline = v.loop = true; v.preload = "auto"; v.disableRemotePlayback = true; v.setAttribute("muted", ""); v.setAttribute("playsinline", "");
		for (const f of info.films) {
			const s = document.createElement("source");
			s.src = `/flight/${q.name}${phone ? "_s" : ""}${f.end}?v=${info.v}`; s.type = f.type; v.append(s);
		}
		const next = () => { q.fresh = true; if (!dead && q.video === v) v.requestVideoFrameCallback(next); };
		if (v.requestVideoFrameCallback) v.requestVideoFrameCallback(next); else v.addEventListener("timeupdate", () => { q.fresh = true; });
		v.load();
	}
	function drop(q) { // far behind or ahead: give its film back
		if (q.video) { q.video.pause(); q.video.removeAttribute("src"); q.video.replaceChildren(); q.video.load(); q.video = null; }
		q.asked = null; q.runs = false; q.moves = 0;
		if (q.filmT) { gl.deleteTexture(q.filmT); q.filmT = null; }
	}
	function run(q, go) {
		const v = q.video;
		if (!v) return;
		if (go && v.paused && !q.trying) { q.trying = true; v.play().then(() => { q.runs = true; }, () => { /* the first picture stays */ }).finally(() => { setTimeout(() => { q.trying = false; }, 400); }); }
		else if (!go && !v.paused) v.pause();
		if (q.fresh && v.readyState >= 2 && v.videoWidth) {
			q.fresh = false; q.moves ||= performance.now();
			gl.activeTexture(gl.TEXTURE8);
			if (!q.filmT) { q.filmT = texture(v); q.shown = performance.now(); } else { gl.bindTexture(gl.TEXTURE_2D, q.filmT); gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, gl.RGBA, gl.UNSIGNED_BYTE, v); }
			if (v.currentTime < q.last - 1) strike(1); // the battle begins anew under a flash of lightning
			else if (v.duration - v.currentTime < 0.09) strike(1);
			q.last = v.currentTime;
		}
	}

	// --- The way ---------------------------------------------------------------------------------
	// Keys at whole numbers are the stops of the page, those between are the battles.
	const keys = info.way, fields = ["x", "z", "dist", "pitch", "yaw", "side", "lift", "rain", "cloud", "mist", "expose", "color", "storm", "r", "g", "b"];
	let width = 0, height = 0, marks = [];
	const now_ = {};
	function measure() {
		const w = canvas.clientWidth, h = canvas.clientHeight;
		if (!w || !h) return;
		if (w !== width || h !== height) { width = w; height = h; canvas.width = Math.round(w * dpr); canvas.height = Math.round(h * dpr); }
		marks = stops.map((s) => {
			const top = s.el.getBoundingClientRect().top + scrollY, vh = innerHeight;
			return s.free ? { from: s.last ? top - vh * 1.12 : 0, to: s.last ? 1e9 : vh * 0.12 } : { from: top, to: top + s.el.offsetHeight - vh };
		});
	}
	function along(y) { // where the scroll is on the way: 2 at the third stop, 2.5 over the battle after it
		for (let k = 0; k < marks.length; k++) if (y <= marks[k].to) return y >= marks[k].from || !k ? k : k - 1 + clamp((y - marks[k - 1].to) / (marks[k].from - marks[k - 1].to), 0, 1);
		return marks.length - 1;
	}
	function pose(p) {
		const tall = width / height < 0.85;
		let i = 0; while (i < keys.length - 2 && p >= keys[i + 1].p) i++;
		const a = keys[i], b = keys[i + 1], z = keys[Math.max(i - 1, 0)], c = keys[Math.min(i + 2, keys.length - 1)], w = b.p - a.p, u = clamp((p - a.p) / w, 0, 1), u2 = u * u, u3 = u2 * u;
		const val = (k, f) => (tall && k.tall && f in k.tall ? k.tall[f] : k[f]);
		for (const f of fields) {
			const A = val(a, f), B = val(b, f), ta = a === z ? 0 : (B - val(z, f)) / (b.p - z.p) * w * (a.calm ?? 0.55), tb = b === c ? 0 : (val(c, f) - A) / (c.p - a.p) * w * (b.calm ?? 0.55);
			now_[f] = (2 * u3 - 3 * u2 + 1) * A + (u3 - 2 * u2 + u) * ta + (3 * u2 - 2 * u3) * B + (u3 - u2) * tb;
		}
		return now_;
	}

	// --- Lightning ---------------------------------------------------------------------------------
	let flash = 0, bolt = -9, power = 0, due = 4;
	function strike(k) { if (time - bolt > 0.4) { bolt = time; power = k; } }
	function storm(k) {
		if (time > due) { if (k > 0.3) strike(0.45 + Math.random() * 0.5); due = time + 3.5 + Math.random() * 6; }
		const t = time - bolt;
		flash = t < 0 || t > 1.2 ? 0 : power * (Math.exp(-t * 13) + (t > 0.16 ? 0.75 * Math.exp(-(t - 0.16) * 8) : 0));
	}

	// --- One picture ---------------------------------------------------------------------------------
	let p = 0, dim = 0, time = 0, last = 0, raf = 0, px = 0, py = 0, tx = 0, ty = 0, slow = 0, shownAt = 0;
	const times = [];
	const use = (unit, name, t) => { gl.activeTexture(gl.TEXTURE0 + unit); gl.bindTexture(gl.TEXTURE_2D, t); gl.uniform1i(U[name], unit); };
	function draw(now) {
		const c = pose(p), sway = 1 - dim * 0.7, f = height / 2 / Math.tan(info.lens / 2 * DEG);
		const pitch = (c.pitch + py * 1.1 * sway + Math.sin(time * 0.21) * 0.35) * DEG, yaw = (c.yaw - px * 1.7 * sway + Math.sin(time * 0.15) * 0.5) * DEG;
		const sy = Math.sin(yaw), cy = Math.cos(yaw), sp = Math.sin(pitch), cp = Math.cos(pitch), D = c.dist * Math.tan(21 * DEG) / Math.tan(info.lens / 2 * DEG);
		const X = [cy, 0, -sy], Y = [-sy * sp, cp, -cy * sp], Z = [sy * cp, sp, cy * cp];
		gl.viewport(0, 0, canvas.width, canvas.height);
		gl.useProgram(prog.p);
		gl.uniform2f(U.uRes, canvas.width, canvas.height); gl.uniform2f(U.uPitch, sinP, cosP);
		gl.uniform3f(U.uEye, c.x + Z[0] * D, Z[1] * D, c.z + Z[2] * D); gl.uniform3fv(U.uX, X); gl.uniform3fv(U.uY, Y); gl.uniform3fv(U.uZ, Z);
		gl.uniform3f(U.uLens, f * dpr, c.side * canvas.width, c.lift * canvas.height);
		gl.uniform1f(U.uSoft, dim); gl.uniform1f(U.uLod, Math.max(0, Math.log2(info.ppt * D / (f * dpr)))); // how much finer the pictures are than the window
		storm(c.storm);
		gl.uniform1f(U.uTime, time % 600); gl.uniform1f(U.uTall, info.tall); gl.uniform2fv(U.uMap, info.map); gl.uniform1f(U.uFlash, flash * (1 - dim * 0.5));
		gl.uniform1f(U.uRain, clamp(c.rain, 0, 1)); gl.uniform1f(U.uCloud, clamp(c.cloud, 0, 1)); gl.uniform1f(U.uMist, clamp(c.mist, 0, 1));
		gl.uniform1f(U.uExpose, c.expose * (1 - dim * 0.5)); gl.uniform1f(U.uColor, c.color * (1 - dim * 0.25)); gl.uniform3f(U.uTint, c.r, c.g, c.b);
		use(0, "uCity", cityT); gl.uniform4fv(U.uCityAt, corner(info.city)); use(1, "uNoise", clouds);
		// the three places the camera is nearest to
		const three = near(p).slice(0, 3), on = [];
		three.forEach((q, i) => { use(2 + i, "uPlate" + i, (q && q.plateT) || dark); gl.uniform4fv(U["uPlateAt" + i], q ? q.plateAt : [0, 0, 1, 1]); on.push(q && q.plateT ? smooth(0, 500, now - q.plateIn) : 0); });
		gl.uniform3fv(U.uPlateOn, on);
		const two = near(p).slice(0, 2), runs = [], stand = [];
		for (let i = 0; i < 2; i++) {
			const q = two[i], there = q && q.filmT && q.plateT;
			use(5 + i, "uFilm" + i, there ? q.filmT : dark); gl.uniform4fv(U["uFilmAt" + i], q ? q.filmAt : [0, 0, 1, 1]);
			runs.push(there ? smooth(0, 700, now - Math.max(q.shown, q.plateIn)) * smooth(1.15, 0.95, Math.abs(p - q.over)) : 0);
			stand.push(there ? 1 - (q.moves ? smooth(0, 900, now - q.moves) : 0) : 0);
		}
		gl.uniform2fv(U.uFilmOn, runs); gl.uniform2fv(U.uStill, stand);
		gl.drawArrays(gl.TRIANGLES, 0, 3);
	}
	const near = (at) => [...places].sort((a, b) => Math.abs(a.over - at) - Math.abs(b.over - at));
	// Nothing is loaded before somebody wants to see it. At the opening one battle stands still in the rain; the film of a battle
	// comes when somebody flies toward it, not when the page rushes past it or lies below the flight. So most of what a visit
	// weighs is what was looked at.
	let kept = 0, was = -1;
	function keep(goal) {
		const slowly = Math.abs(goal - was) < 0.2, flying = goal > 0.02, end = marks[marks.length - 1].from + innerHeight, best = near(goal);
		was = goal;
		best.forEach((q, i) => {
			const far = Math.abs(q.over - goal);
			if (!i || (flying && slowly && i < 3 && far < 1.7)) fetchPlate(q);
			if (!i || (flying && slowly && i < 2 && far < 1.2)) fetchStill(q);
			if (flying && slowly && far < (q.over > goal ? 0.62 : 0.45) && scrollY < end) fetchFilm(q); // at a stop: the one ahead
			if (far > 2.4 && Math.abs(q.over - p) > 2.4) drop(q);
		});
		stops.forEach((s, k) => { if (!s.free && !s.near && flying && slowly && Math.abs(k - goal) < 0.85) { s.near = true; s.pane.dataset.near = ""; } }); // its pictures load now (style.css)
	}
	function frame(now) {
		raf = requestAnimationFrame(frame);
		const gap = now - last, dt = Math.min(gap / 1000, 0.1), goal = along(scrollY);
		if (scrollY > document.body.scrollHeight) return;
		last = now; time += dt;
		if (gap < 250) {
			times.push(gap); if (times.length > 600) times.shift();
			slow = gap > 24 ? slow + 1 : Math.max(0, slow - 0.5); // smooth before sharp
			if (slow > 24 && dpr > 0.8) { dpr = Math.max(0.8, dpr - 0.25); slow = 0; width = 0; measure(); }
		}
		p += (goal - p) * (1 - Math.exp(-dt * 5));
		if (Math.abs(goal - p) < 0.0005) p = goal;
		px += (tx - px) * Math.min(1, dt * 2.5); py += (ty - py) * Math.min(1, dt * 2.5);
		if (now - kept > 200) { kept = now; keep(goal); }
		const seen = near(p).slice(0, 2);
		for (const q of places) run(q, seen.includes(q) && Math.abs(q.over - p) < 1.05);
		dim = 0;
		stops.forEach((s, k) => {
			const on = s.free ? 1 : 1 - smooth(0.07, 0.2, Math.abs(p - k));
			if (!s.free) dim = Math.max(dim, 1 - smooth(0.05, 0.3, Math.abs(p - k)));
			if (s.on !== on) { s.on = on; s.pane.style.setProperty("--on", on.toFixed(3)); s.pane.toggleAttribute("data-away", on < 0.02); }
		});
		for (const q of places) {
			if (!q.line) continue;
			const far = Math.abs(p - q.over), on = q.i ? 1 - smooth(0.2, 0.34, far) : smooth(0.1, 0.2, p) * (1 - smooth(0.5, 0.66, p)); // the first one waits until the headline has gone
			if (q.said !== on) { q.said = on; q.line.style.setProperty("--on", on.toFixed(3)); q.line.toggleAttribute("data-away", on < 0.02); }
		}
		draw(now);
	}

	// --- Begin ----------------------------------------------------------------------------------
	measure();
	p = along(scrollY);
	const first = near(p)[0];
	fetchStill(first);
	await Promise.all([bitmap("city.png").then((img) => { cityT = texture(img, { near: true }); img.close(); }), fetchPlate(first), first.asked]);
	const pointer = (e) => { if (e.pointerType === "mouse") { tx = e.clientX / innerWidth * 2 - 1; ty = 1 - e.clientY / innerHeight * 2; } };
	let held = false;
	const sight = () => {
		cancelAnimationFrame(raf);
		if (dead) return;
		if (document.hidden || held) for (const q of places) run(q, false); else { last = performance.now(); raf = requestAnimationFrame(frame); }
	};
	const lost = (e) => { e.preventDefault(); end(); onFail(); };
	const sizes = new ResizeObserver(measure);
	function end() {
		dead = true; cancelAnimationFrame(raf); sizes.disconnect(); places.forEach((q) => { if (q.video) { q.video.pause(); q.video = null; } });
		removeEventListener("pointermove", pointer); document.removeEventListener("visibilitychange", sight); canvas.removeEventListener("webglcontextlost", lost);
	}
	sizes.observe(canvas); sizes.observe(document.body);
	addEventListener("pointermove", pointer, { passive: true });
	document.addEventListener("visibilitychange", sight); canvas.addEventListener("webglcontextlost", lost);
	sight();
	requestAnimationFrame(() => requestAnimationFrame(() => { shownAt = performance.now(); onReady(); }));
	return {
		hold(on) { held = on; sight(); }, // it stands still while the trailer plays over it
		end() { end(); const x = gl.getExtension("WEBGL_lose_context"); x && x.loseContext(); },
		// For checks (web/flight/look.mjs): the scroll that leads to a place on the way, and how it runs.
		scrollFor(q) {
			const k = Math.min(Math.floor(q), marks.length - 1), m = marks[k], next = marks[k + 1];
			return q === k || !next ? (m.from + Math.min(m.to, m.from + innerHeight)) / 2 * (k ? 1 : 0) : m.to + (next.from - m.to) * (q - k);
		},
		settled: () => p === along(scrollY) && near(p).slice(0, 2).every((q) => q.plateT && performance.now() - q.plateIn > 600 && (Math.abs(q.over - p) > 1 || (q.filmT && (!q.video || q.last > 0.3)))),
		film(at) { for (const q of near(p).slice(0, 2)) if (q.video) q.video.currentTime = at; },
		stats() {
			const s = [...times].sort((a, b) => a - b);
			return { p: +p.toFixed(3), fps: Math.round(1000 / (times.reduce((a, b) => a + b, 0) / Math.max(1, times.length))), worst: Math.round(s[Math.floor(s.length * 0.95)] || 0), dpr, films: places.filter((q) => q.runs).map((q) => q.name).join(), readyAfter: Math.round(shownAt) };
		},
	};
}
