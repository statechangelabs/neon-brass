// The flight over a real map of the game (docs/web.md, "The flight"). Scroll moves a camera with the
// game's own lens over the city that scripts/web_bake.gd photographed. At each stop the camera takes the
// exact pose of a picture of the game's screen, so the picture lies on the city like a pane of glass.
//
// Files in /flight/: city.json (sizes, lamps, where units went), city.bin (the shape), *_far (the whole map,
// small), ground_c_r and city_c_r (the map in sheets, fetched as the camera nears them), east / west
// (walls the game's angle does not show), units (every unit from eight sides).

const DEG = Math.PI / 180;
const LENS = Math.tan(12.5 * DEG); // CameraRig.FOV is 25 degrees
const DIST_K = 1.7311;             // CameraRig.DIST_K
const SHOT = [1600, 900];          // the game's screen, in the units of the plan's cuts
const TICKS = 20;                  // the simulation's ticks a second
const LIFT = "0.70";               // how far the city is lit up in flight: 1 not at all, smaller is brighter
const LEVELS = 4;                  // sizes kept of a sheet; its border is 8 px, so no more
const root = document.documentElement;

const clamp = (v, a, b) => Math.min(b, Math.max(a, v));
const mix = (a, b, t) => a + (b - a) * t;
const ease = (t) => t * t * t * (t * (t * 6 - 15) + 10);
const smooth = (a, b, v) => { const t = clamp((v - a) / (b - a), 0, 1); return t * t * (3 - 2 * t); };

const HEAD = "#version 300 es\nprecision highp float;\nprecision highp sampler2DArray;\n";
const HAZE = `
uniform vec3 uEye; uniform float uLift;
// In flight the city is lit up, its colours kept, so that the map reads on a phone in daylight; at a stop
// it has the light of the game's own picture.
vec3 lift(vec3 c) {
	float l = dot(c, vec3(0.299, 0.587, 0.114)) + 0.004;
	return mix(c, min(c * (pow(l, ${LIFT}) * 1.1 / l), vec3(1.0)), uLift);
}
vec3 haze(vec3 c, vec3 p) {
	float d = length(p.xz - uEye.xz);
	return lift(mix(c, vec3(0.020, 0.030, 0.052), 1.0 - exp(-pow(d * 0.0115, 2.4))));
}`;
const CITY_V = HEAD + `
in vec4 aPos;
uniform mat4 uCam; uniform vec2 uQuant; uniform vec4 uView; // sin and cos of the game's pitch, the picture's corner
uniform mat3 uEast, uWest;
out vec3 vPos; out vec2 vUv; flat out int vPic;
void main() {
	vec3 p = aPos.xyz / uQuant.x - vec3(uQuant.y, 0.0, uQuant.y);
	vPos = p; vPic = int(aPos.w + 0.5);
	if (vPic == 0) vUv = vec2(p.x - uView.z, p.z * uView.x - p.y * uView.y - uView.w);
	else vUv = ((vPic == 1 ? uEast : uWest) * p).xy;
	gl_Position = uCam * vec4(p, 1.0);
}`;
const CITY_F = HEAD + `
in vec3 vPos; in vec2 vUv; flat in int vPic;
uniform sampler2DArray uSheets; uniform sampler2D uFar, uEastT, uWestT;
uniform vec4 uGrid;            // columns, tiles a sheet, pixels a tile, border in pixels
uniform vec4 uSheet[64];       // two sheets each: which layer holds it (-1 none), how far it has faded in
uniform float uFarSpan, uSideSpan; uniform vec4 uMids; uniform float uEdge; uniform vec2 uSize;
out vec4 color;${HAZE}
void main() {
	vec3 c;
	if (vPic == 0) {
		vec2 dx = dFdx(vUv), dy = dFdy(vUv);
		vec2 f = vUv / uFarSpan;
		c = textureGrad(uFar, f, dx / uFarSpan, dy / uFarSpan).rgb;
		vec2 cell = floor(vUv / uGrid.y);
		int i = int(cell.y * uGrid.x + cell.x);
		vec4 pair = i >= 0 && i < 128 ? uSheet[i / 2] : vec4(-1.0);
		vec2 sheet = i % 2 == 0 ? pair.xy : pair.zw;
		if (cell.x >= 0.0 && cell.x < uGrid.x && sheet.x >= 0.0) {
			vec2 q = ((vUv - cell * uGrid.y) * uGrid.z + uGrid.w) / 1024.0;
			float k = uGrid.z / 1024.0;
			c = mix(c, textureGrad(uSheets, vec3(q, sheet.x), dx * k, dy * k).rgb, sheet.y);
		}
	} else {
		vec2 q = (vUv - (vPic == 1 ? uMids.xy : uMids.zw)) / uSideSpan + 0.5;
		c = (vPic == 1 ? texture(uEastT, q) : texture(uWestT, q)).rgb;
	}
	vec2 past = max(-vPos.xz, vPos.xz - uSize);
	float beyond = max(past.x, past.y);
	if (uEdge < 0.5 && beyond > 0.0) c = mix(c, vec3(0.020, 0.030, 0.052), max(smoothstep(0.0, 9.0, beyond) * 0.85, 0.96 * (1.0 - smoothstep(0.0, 6.5, vPos.y))));
	if (uEdge > 0.5) {
		vec2 e = min(vPos.xz, uSize - vPos.xz);
		c = mix(vec3(0.020, 0.030, 0.052), c, smoothstep(-0.2, 3.5, min(e.x, e.y)));
	}
	color = vec4(haze(c, vPos), 1.0);
}`;
const UNIT_V = HEAD + `
in vec2 aCorner; in vec4 aUnit; in float aHigh; // x, z, picture, alpha; signs hang at a height
uniform mat4 uCam; uniform vec4 uCell; uniform vec2 uPitch; // cells a row, tiles a cell, lift, cell share of the sheet
out vec2 vUv; out float vA; out vec3 vPos;
void main() {
	vec3 foot = vec3(aUnit.x, aHigh, aUnit.y);
	vec3 up = vec3(0.0, uPitch.y, -uPitch.x);
	vec3 p = foot + up * (aHigh > 0.0 ? 0.0 : uCell.z) + vec3(aCorner.x * uCell.y, 0.0, 0.0) + up * aCorner.y * uCell.y;
	vec4 at = uCam * vec4(p, 1.0), f = uCam * vec4(foot + vec3(0.0, 0.5, 0.35), 1.0);
	gl_Position = vec4(at.xy, f.z / f.w * at.w, at.w);
	float col = mod(aUnit.z, uCell.x), row = floor(aUnit.z / uCell.x);
	vUv = (vec2(col, row) + vec2(aCorner.x + 0.5, 0.5 - aCorner.y)) * uCell.w;
	vA = aUnit.w; vPos = foot;
}`;
const UNIT_F = HEAD + `
in vec2 vUv; in float vA; in vec3 vPos; uniform sampler2D uUnits; out vec4 color;${HAZE}
void main() {
	vec4 t = texture(uUnits, vUv);
	if (t.a < 0.01) discard;
	color = vec4(haze(t.rgb / t.a, vPos) * t.a, t.a) * vA;
}`;
// Light: soft discs for lamps and signs, streaks for shots. a and b are the two ends (the same for a disc).
const GLOW_V = HEAD + `
in vec2 aCorner; in vec3 aA, aB; in vec4 aTint; in float aR;
uniform mat4 uCam; uniform vec2 uFocal;
out vec2 vQ; out vec4 vTint; out float vLen; out vec3 vPos;
void main() {
	vec4 a = uCam * vec4(aA, 1.0), b = uCam * vec4(aB, 1.0);
	vec2 pa = a.xy / a.w / uFocal, pb = b.xy / b.w / uFocal;
	vec2 d = pb - pa; float len = length(d);
	vec2 along = len > 1e-5 ? d / len : vec2(1.0, 0.0), across = vec2(-along.y, along.x);
	float t = aCorner.x + 0.5; vec4 at = mix(a, b, t);
	float r = aR / at.w;
	vec2 p = mix(pa, pb, t) + along * r * aCorner.x * 2.0 + across * r * aCorner.y * 2.0;
	vQ = vec2(aCorner.x * (len + 2.0 * r) / r, aCorner.y * 2.0); vLen = len * 0.5 / r; vTint = aTint; vPos = aA;
	gl_Position = vec4(p * uFocal * at.w, at.z - 0.004 * at.w, at.w);
}`;
const GLOW_F = HEAD + `
in vec2 vQ; in vec4 vTint; in float vLen; in vec3 vPos; uniform vec3 uEye; out vec4 color;
void main() {
	float d = length(vec2(max(abs(vQ.x) - vLen, 0.0), vQ.y));
	float k = exp(-d * d * 4.5) - 0.011;
	if (k <= 0.0) discard;
	color = vec4(vTint.rgb * vTint.a * k * exp(-pow(length(vPos.xz - uEye.xz) * 0.0115, 2.4)), 0.0);
}`;
const RAIN_V = HEAD + `
uniform float uTime; uniform vec2 uRain; out float vA; // sideways lean, how much
float h(float n) { return fract(sin(n * 91.7) * 47453.5); }
void main() {
	float i = float(gl_VertexID / 2), end = float(gl_VertexID % 2), near = 0.5 + h(i + 0.3);
	float y = 1.2 - fract(h(i) + uTime * (0.55 + 0.35 * near)) * 2.4;
	float x = (h(i + 0.7) * 2.0 - 1.0) * 1.15 + y * uRain.x;
	gl_Position = vec4(x + end * uRain.x * 0.07 * near, y + end * 0.07 * near, 0.0, 1.0);
	vA = (0.05 + 0.09 * h(i + 0.9)) * (1.0 - end * 0.8) * uRain.y;
}`;
const RAIN_F = HEAD + `in float vA; out vec4 color; void main() { color = vec4(vec3(0.55, 0.68, 0.95) * vA, 0.0); }`;

function program(gl, vs, fs) {
	const p = gl.createProgram();
	for (const [type, src] of [[gl.VERTEX_SHADER, vs], [gl.FRAGMENT_SHADER, fs]]) {
		const s = gl.createShader(type);
		gl.shaderSource(s, src); gl.compileShader(s);
		if (!gl.getShaderParameter(s, gl.COMPILE_STATUS) && !gl.isContextLost()) throw new Error(gl.getShaderInfoLog(s));
		gl.attachShader(p, s);
	}
	gl.linkProgram(p);
	if (!gl.getProgramParameter(p, gl.LINK_STATUS) && !gl.isContextLost()) throw new Error(gl.getProgramInfoLog(p));
	const at = {};
	for (let i = gl.getProgramParameter(p, gl.ACTIVE_UNIFORMS) - 1; i >= 0; i--) {
		const n = gl.getActiveUniform(p, i).name.replace("[0]", "");
		at[n] = gl.getUniformLocation(p, n);
	}
	return { p, at, a: (n) => gl.getAttribLocation(p, n) };
}

async function bitmap(url, signal) {
	const r = await fetch(url, { signal });
	if (!r.ok) throw new Error(url + ": " + r.status);
	return createImageBitmap(await r.blob(), { premultiplyAlpha: "premultiply", colorSpaceConversion: "none" });
}

async function shape(info) {
	const r = await fetch("/flight/city.bin?v=" + info.v);
	if (!r.ok) throw new Error("city.bin: " + r.status);
	const buf = await new Response(r.body.pipeThrough(new DecompressionStream("gzip"))).arrayBuffer();
	const n = info.mesh.vertices, flat = new Uint16Array(buf, 0, n * 4), steps = new Int32Array(buf, n * 8);
	const verts = new Uint16Array(n * 4), index = new Uint32Array(steps.length);
	for (let k = 0; k < 4; k++) for (let i = 0, v = 0; i < n; i++) verts[i * 4 + k] = v = (v + flat[k * n + i]) & 65535;
	for (let i = 0, v = 0; i < steps.length; i++) index[i] = v += steps[i];
	return { verts, index };
}

export async function startFlight(canvas, stops, onReady, onFail) {
	const phone = Math.min(innerWidth, innerHeight) < 640;
	let dpr = Math.min(devicePixelRatio || 1, phone ? 2 : 1.75);
	const gl = canvas.getContext("webgl2", { alpha: false, antialias: true, powerPreference: "high-performance" });
	if (!gl) throw new Error("WebGL 2 is not available");
	const info = await (await fetch("/flight/city.json", { cache: "no-cache" })).json();
	const V = info.view, sinP = Math.sin(V.pitch * DEG), cosP = Math.cos(V.pitch * DEG), near = info.near;
	const pCity = program(gl, CITY_V, CITY_F), pUnit = program(gl, UNIT_V, UNIT_F), pGlow = program(gl, GLOW_V, GLOW_F), pRain = program(gl, RAIN_V, RAIN_F);

	// --- Pictures -------------------------------------------------------------------------------
	const aniso = gl.getExtension("EXT_texture_filter_anisotropic");
	function filter(target) {
		gl.texParameteri(target, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR);
		gl.texParameteri(target, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
		gl.texParameteri(target, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
		if (aniso) gl.texParameterf(target, aniso.TEXTURE_MAX_ANISOTROPY_EXT, 4);
	}
	function whole(img, rgba) {
		const t = gl.createTexture();
		gl.bindTexture(gl.TEXTURE_2D, t);
		gl.texImage2D(gl.TEXTURE_2D, 0, rgba ? gl.RGBA8 : gl.RGB8, rgba ? gl.RGBA : gl.RGB, gl.UNSIGNED_BYTE, img);
		gl.generateMipmap(gl.TEXTURE_2D); filter(gl.TEXTURE_2D);
		img.close && img.close();
		return t;
	}
	const dark = gl.createTexture();
	gl.bindTexture(gl.TEXTURE_2D, dark);
	gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array(4));
	filter(gl.TEXTURE_2D);
	const tex = { ground: dark, city: dark, east: dark, west: dark, units: dark };

	// The sheets share one stack of layers. Each layer is lent to a sheet the camera is near, nearest first,
	// and taken back from the one farthest away.
	const room = phone ? 10 : 22;
	const stack = gl.createTexture();
	gl.bindTexture(gl.TEXTURE_2D_ARRAY, stack);
	gl.texStorage3D(gl.TEXTURE_2D_ARRAY, LEVELS, gl.RGB8, near.size, near.size, room);
	filter(gl.TEXTURE_2D_ARRAY);
	gl.texParameteri(gl.TEXTURE_2D_ARRAY, gl.TEXTURE_MAX_LEVEL, LEVELS - 1);
	const layers = Array(room).fill(null), sheets = [];
	for (const kind of ["ground", "city"]) for (const [c, r] of near.sheets[kind]) sheets.push({ kind, c, r, i: r * near.cols + c, layer: -1, shown: 0, want: 1e9 });
	const small = document.createElement("canvas"), brush = small.getContext("2d");
	function lend(sheet, img) {
		let l = layers.indexOf(null);
		if (l < 0) {
			const far = layers.reduce((a, b) => (b.want > a.want ? b : a));
			if (far.want <= sheet.want) return;
			l = far.layer; far.layer = -1;
		}
		gl.bindTexture(gl.TEXTURE_2D_ARRAY, stack);
		gl.texSubImage3D(gl.TEXTURE_2D_ARRAY, 0, 0, 0, l, near.size, near.size, 1, gl.RGB, gl.UNSIGNED_BYTE, img);
		for (let k = 1; k < LEVELS; k++) {
			small.width = small.height = near.size >> k;
			brush.imageSmoothingQuality = "high";
			brush.drawImage(img, 0, 0, small.width, small.width);
			gl.texSubImage3D(gl.TEXTURE_2D_ARRAY, k, 0, 0, l, small.width, small.width, 1, gl.RGB, gl.UNSIGNED_BYTE, small);
		}
		layers[l] = sheet; sheet.layer = l; sheet.shown = performance.now();
	}
	let fetching = 0, misses = 0, dead = false;
	function keepUp() {
		if (dead || fetching >= 2) return;
		const next = sheets.filter((s) => s.layer < 0 && !s.coming && s.want < 1e6).sort((a, b) => a.want - b.want)[0];
		if (!next) return;
		const full = !layers.includes(null);
		if (full && layers.every((s) => s.want <= next.want)) return;
		next.coming = true; fetching++;
		bitmap(`/flight/${next.kind}_${next.c}_${next.r}.avif?v=${info.v}`).then((img) => { if (!dead) lend(next, img); img.close(); misses = 0; }, () => { misses++; })
			.finally(() => { fetching--; setTimeout(() => { next.coming = false; keepUp(); }, misses ? 1500 * misses : 0); keepUp(); });
	}

	// --- Shapes ---------------------------------------------------------------------------------
	const buffer = (data, usage) => { const b = gl.createBuffer(); gl.bindBuffer(gl.ARRAY_BUFFER, b); gl.bufferData(gl.ARRAY_BUFFER, data, usage || gl.STATIC_DRAW); return b; };
	function attribute(loc, size, type, stride, offset, each) {
		if (loc < 0) return;
		gl.enableVertexAttribArray(loc);
		gl.vertexAttribPointer(loc, size, type, false, stride, offset);
		if (each) gl.vertexAttribDivisor(loc, 1);
	}
	const { verts, index } = await shape(info);
	const Q = info.mesh.quant, O = info.mesh.origin, W = info.map.w, H = info.map.h;
	const vCity = gl.createVertexArray();
	gl.bindVertexArray(vCity);
	buffer(verts); attribute(pCity.a("aPos"), 4, gl.UNSIGNED_SHORT, 8, 0);
	gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, gl.createBuffer());
	gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, index, gl.STATIC_DRAW);
	const vGround = gl.createVertexArray();
	gl.bindVertexArray(vGround);
	const g = (x, z) => [(x + O) * Q, 0, (z + O) * Q, 0];
	buffer(new Uint16Array([...g(0, 0), ...g(0, H), ...g(W, 0), ...g(W, H)])); attribute(pCity.a("aPos"), 4, gl.UNSIGNED_SHORT, 8, 0);
	const corners = buffer(new Float32Array([-0.5, -0.5, 0.5, -0.5, -0.5, 0.5, 0.5, 0.5]));

	const MOST = 300, unitData = new Float32Array(MOST * 5);
	const vUnit = gl.createVertexArray();
	gl.bindVertexArray(vUnit);
	gl.bindBuffer(gl.ARRAY_BUFFER, corners); attribute(pUnit.a("aCorner"), 2, gl.FLOAT, 0, 0);
	const bUnit = buffer(unitData, gl.DYNAMIC_DRAW); attribute(pUnit.a("aUnit"), 4, gl.FLOAT, 20, 0, true); attribute(pUnit.a("aHigh"), 1, gl.FLOAT, 20, 16, true);

	const LIGHTS = 420, glowData = new Float32Array(LIGHTS * 11);
	const vGlow = gl.createVertexArray();
	gl.bindVertexArray(vGlow);
	gl.bindBuffer(gl.ARRAY_BUFFER, corners); attribute(pGlow.a("aCorner"), 2, gl.FLOAT, 0, 0);
	const bGlow = buffer(glowData, gl.DYNAMIC_DRAW);
	attribute(pGlow.a("aA"), 3, gl.FLOAT, 44, 0, true); attribute(pGlow.a("aB"), 3, gl.FLOAT, 44, 12, true);
	attribute(pGlow.a("aTint"), 4, gl.FLOAT, 44, 24, true); attribute(pGlow.a("aR"), 1, gl.FLOAT, 44, 40, true);
	const vNone = gl.createVertexArray();

	// --- Camera ---------------------------------------------------------------------------------
	let width = 0, height = 0, poses = [], marks = [];
	function measure() {
		const w = canvas.clientWidth, h = canvas.clientHeight;
		if (!w || !h) return;
		if (w !== width || h !== height) {
			width = w; height = h;
			canvas.width = Math.round(w * dpr); canvas.height = Math.round(h * dpr);
		}
		const tall = w / h < 0.85;
		marks = []; poses = [];
		for (const s of stops) {
			const top = s.el.getBoundingClientRect().top + scrollY, vh = innerHeight;
			marks.push(s.free ? { from: s.last ? top - vh * 0.35 : 0, to: s.last ? 1e9 : vh * 0.12 } : { from: top, to: top + s.el.offsetHeight - vh });
			const pose = { x: s.at[0], z: s.at[1], dist: (tall && s.distTall) || s.dist, pitch: s.pitch || V.pitch, yaw: s.yaw || 0 };
			if (s.free) {
				// Nothing to line up with: the frame is the window, the place a little off its middle.
				pose.focal = h / 2 / LENS / (tall ? 1.15 : 1.35); pose.ax = 0; pose.ay = h * (s.lift || 0);
			} else {
				// The lens and middle of the game's screen, laid where its picture is on the page.
				const box = s.screen.getBoundingClientRect(), pane = s.pane.getBoundingClientRect();
				const cut = (tall ? s.cut : s.wide) || [0, 0, SHOT[0], SHOT[1]], k = box.height / cut[3];
				pose.focal = SHOT[1] * k / 2 / LENS;
				const midX = box.left + box.width / 2 - (cut[0] + cut[2] / 2 - SHOT[0] / 2) * k;
				const midY = box.top - pane.top + box.height / 2 - (cut[1] + cut[3] / 2 - SHOT[1] / 2) * k;
				pose.ax = midX - w / 2; pose.ay = h / 2 - midY;
			}
			poses.push(pose);
		}
	}
	// Where the scroll is on the way: 2 at the third stop, 2.5 halfway to the fourth.
	function along(y) {
		for (let k = 0; k < marks.length; k++) {
			if (y <= marks[k].to) return y >= marks[k].from || !k ? k : k - 1 + clamp((y - marks[k - 1].to) / (marks[k].from - marks[k - 1].to), 0, 1);
		}
		return marks.length - 1;
	}
	const cam = new Float32Array(16), eye = [0, 0, 0];
	let rays;
	function aim(p, t, px, py) {
		const k = Math.min(Math.floor(p), poses.length - 1), a = poses[k], b = poses[Math.min(k + 1, poses.length - 1)];
		const u = ease(p - k), far = Math.hypot(b.x - a.x, b.z - a.z), arc = Math.sin(Math.PI * u) * smooth(4, 40, far) * smooth(-2, 12, a.z - b.z), still = 1 - smooth(0, 0.06, Math.min(p - k, k + 1 - p));
		const drift = 1 - still;
		const x = mix(a.x, b.x, u) + arc * 3 * Math.sign(b.x - a.x) + px * 0.5 * drift, z = mix(a.z, b.z, u);
		const dist = mix(a.dist, b.dist, u) * (1 + arc * 0.12), pitch = (mix(a.pitch, b.pitch, u) - arc * 21 + py * 1.2 * drift + Math.sin(t * 0.19) * 0.35 * drift) * DEG;
		const yaw = (mix(a.yaw, b.yaw, u) - arc * 13 * Math.sign(b.x - a.x) - px * 1.6 * drift + Math.sin(t * 0.13) * 0.5 * drift) * DEG;
		const f = mix(a.focal, b.focal, u), ax = mix(a.ax, b.ax, u), ay = mix(a.ay, b.ay, u);
		const sy = Math.sin(yaw), cy = Math.cos(yaw), sp = Math.sin(pitch), cp = Math.cos(pitch);
		const X = [cy, 0, -sy], Y = [-sy * sp, cp, -cy * sp], Z = [sy * cp, sp, cy * cp], D = dist * DIST_K;
		eye[0] = x + Z[0] * D; eye[1] = Z[1] * D; eye[2] = z + Z[2] * D;
		const e = (r) => -(r[0] * eye[0] + r[1] * eye[1] + r[2] * eye[2]);
		const n = Math.max(2, D * 0.25), fr = 320, A = (fr + n) / (n - fr), B = 2 * fr * n / (n - fr);
		const fx = 2 * f / width, fy = 2 * f / height, ox = 2 * ax / width, oy = 2 * ay / height;
		const row = (r, s, o) => [r[0] * s - Z[0] * o, r[1] * s - Z[1] * o, r[2] * s - Z[2] * o, e(r) * s - e(Z) * o];
		const r0 = row(X, fx, ox), r1 = row(Y, fy, oy), r2 = [Z[0] * A, Z[1] * A, Z[2] * A, e(Z) * A + B], r3 = [-Z[0], -Z[1], -Z[2], -e(Z)];
		for (let c = 0; c < 4; c++) { cam[c * 4] = r0[c]; cam[c * 4 + 1] = r1[c]; cam[c * 4 + 2] = r2[c]; cam[c * 4 + 3] = r3[c]; }
		rays = { X, Y, Z, f, ax, ay, fx, fy };
	}
	// The street point under a point of the window, kept within sight.
	function street(sx, sy) {
		const { X, Y, Z, f, ax, ay } = rays, vx = (sx - width / 2 - ax) / f, vy = (height / 2 - sy - ay) / f;
		const d = [0, 1, 2].map((i) => X[i] * vx + Y[i] * vy - Z[i]);
		const t = d[1] < -0.02 ? Math.min(-eye[1] / d[1], 90) : 90;
		return [eye[0] + d[0] * t, eye[2] + d[2] * t];
	}
	function wishes(weight) {
		const c = [street(0, 0), street(width, 0), street(0, height), street(width, height)], mid = street(width / 2, height * 0.55);
		const x0 = Math.min(...c.map((q) => q[0])), x1 = Math.max(...c.map((q) => q[0])), z0 = Math.min(...c.map((q) => q[1])), z1 = Math.max(...c.map((q) => q[1]));
		for (const s of sheets) {
			const l = V.x + s.c * near.inner, t = V.y + s.r * near.inner, b = t + near.inner, up = s.kind === "city" ? 5 * cosP : 0;
			if (l > x1 || l + near.inner < x0 || t > z1 * sinP || b + up < z0 * sinP) continue;
			const dx = l + near.inner / 2 - mid[0], dz = (t + near.inner / 2) / sinP - mid[1], d = Math.hypot(dx, dz);
			if (d < 62) s.want = Math.min(s.want, d + weight + (s.kind === "city" ? 6 : 0));
		}
	}

	// --- What moves -----------------------------------------------------------------------------
	const kinds = info.units.kinds, cols = Math.floor(info.units.size / info.units.cell);
	const signs = info.signs || [];
	function people(track, at, alpha) {
		const s = at / track.step, i = Math.floor(s), f = s - i, live = signs.map((q) => [q.x, q.z, q.at, 1, q.y]);
		for (const u of track.units) {
			const j = i - u.s, last = u.p.length / 3 - 1;
			if (j < 0 || j > last) continue;
			const a = j * 3, b = Math.min(j + 1, last) * 3, x = mix(u.p[a], u.p[b], f) / 16, z = mix(u.p[a + 1], u.p[b + 1], f) / 16;
			const go = Math.hypot(u.p[b] - u.p[a], u.p[b + 1] - u.p[a + 1]) / 16, kind = kinds[u.k];
			if (!kind) continue;
			const pose = kind.poses > 1 && go > 0.05 ? 1 + Math.floor((at * 0.32 + u.s * 1.7 + (u.p[0] % 7)) % 4) : 0;
			live.push([x, z, kind.at + u.p[a + 2] * kind.poses + pose, alpha, 0]);
		}
		live.sort((a, b) => a[1] - b[1]);
		live.length = Math.min(live.length, MOST);
		live.forEach((q, n) => unitData.set(q, n * 5));
		return live.length;
	}
	function light(n, a, b, tint, k, r) {
		if (n >= LIGHTS) return n;
		glowData.set([...a, ...b, ...tint, k, r], n * 11);
		return n + 1;
	}

	// --- One frame ------------------------------------------------------------------------------
	let p = 0, bright = 1, last = 0, raf = 0, px = 0, py = 0, tx = 0, ty = 0, slow = 0, stillSince = 0, odd = false, wished = 0, shownAt = 0;
	const held = new Float32Array(256), times = [];
	const trackOf = (q) => clamp(q < 1.5 ? 0 : q < 2.5 ? 1 : 2, 0, info.tracks ? info.tracks.length - 1 : 0);
	let track = 0, trackIn = 0;
	function sheetUniforms(kind, now) {
		held.fill(-1);
		for (const s of sheets) if (s.kind === kind && s.layer >= 0) { held[s.i * 2] = s.layer; held[s.i * 2 + 1] = clamp((now - s.shown) / 700, 0, 1); }
		gl.uniform4fv(pCity.at.uSheet, held);
	}
	function use(unit, target, t) { gl.activeTexture(gl.TEXTURE0 + unit); gl.bindTexture(target, t); }
	function draw(now) {
		const t = now / 1000;
		gl.viewport(0, 0, canvas.width, canvas.height);
		const night = [0.020, 0.030, 0.052], l = 0.030, k = mix(1, Math.pow(l + 0.004, +LIFT) * 1.1 / (l + 0.004), bright);
		gl.clearColor(night[0] * k, night[1] * k, night[2] * k, 1);
		gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
		gl.enable(gl.DEPTH_TEST); gl.depthMask(true); gl.disable(gl.BLEND);
		gl.useProgram(pCity.p);
		const u = pCity.at, S = info.sides;
		gl.uniformMatrix4fv(u.uCam, false, cam); gl.uniform3fv(u.uEye, eye); gl.uniform1f(u.uLift, bright); gl.uniform2f(u.uQuant, Q, O);
		gl.uniform4f(u.uView, sinP, cosP, V.x, V.y); gl.uniform4f(u.uGrid, near.cols, near.inner, (near.size - 2 * near.gutter) / near.inner, near.gutter);
		gl.uniform1f(u.uFarSpan, info.far.span); gl.uniform2f(u.uSize, W, H);
		if (S) {
			const m = (s) => [s.right[0], -s.up[0], 0, s.right[1], -s.up[1], 0, s.right[2], -s.up[2], 0];
			gl.uniformMatrix3fv(u.uEast, false, m(S.east)); gl.uniformMatrix3fv(u.uWest, false, m(S.west));
			gl.uniform1f(u.uSideSpan, S.east.span); gl.uniform4f(u.uMids, ...S.east.mid, ...S.west.mid);
		}
		gl.uniform1i(u.uSheets, 0); gl.uniform1i(u.uFar, 1); gl.uniform1i(u.uEastT, 2); gl.uniform1i(u.uWestT, 3);
		use(0, gl.TEXTURE_2D_ARRAY, stack); use(2, gl.TEXTURE_2D, tex.east); use(3, gl.TEXTURE_2D, tex.west); use(1, gl.TEXTURE_2D, tex.ground);
		sheetUniforms("ground", now); gl.uniform1f(u.uEdge, 1);
		gl.bindVertexArray(vGround); gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
		use(1, gl.TEXTURE_2D, tex.city); sheetUniforms("city", now); gl.uniform1f(u.uEdge, 0);
		gl.bindVertexArray(vCity); gl.drawElements(gl.TRIANGLES, index.length, gl.UNSIGNED_INT, 0);

		gl.enable(gl.BLEND); gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA); gl.depthMask(false);
		let lights = 0;
		const tr = info.tracks && info.tracks[track];
		if (tr && tex.units !== dark) {
			const len = (tr.samples - 1) * tr.step, at = ((t - trackIn) * TICKS) % len;
			const a = Math.min(smooth(0, 14, at), 1 - smooth(len - 14, len, at));
			const n = people(tr, at, a);
			gl.useProgram(pUnit.p); gl.bindVertexArray(vUnit);
			gl.bindBuffer(gl.ARRAY_BUFFER, bUnit); gl.bufferSubData(gl.ARRAY_BUFFER, 0, unitData.subarray(0, n * 5));
			gl.uniformMatrix4fv(pUnit.at.uCam, false, cam); gl.uniform3fv(pUnit.at.uEye, eye); gl.uniform1f(pUnit.at.uLift, bright); gl.uniform2f(pUnit.at.uPitch, sinP, cosP);
			gl.uniform4f(pUnit.at.uCell, cols, info.units.tiles, info.units.lift, info.units.cell / info.units.size);
			gl.uniform1i(pUnit.at.uUnits, 4); use(4, gl.TEXTURE_2D, tex.units);
			gl.drawArraysInstanced(gl.TRIANGLE_STRIP, 0, 4, n);
			for (const [when, who, x0, z0, x1, z1] of tr.shots) {
				const age = at - when;
				if (age < 0 || age > 9) continue;
				const k = clamp(age / 3, 0, 1), k0 = clamp((age - 1.6) / 3, 0, 1), c = info.teams[who];
				if (k0 < 1) lights = light(lights, [mix(x0, x1, k0), 0.55, mix(z0, z1, k0)], [mix(x0, x1, k), 0.5, mix(z0, z1, k)], c, 1.3 * a, 0.13);
				if (age > 2.5) lights = light(lights, [x1, 0.45, z1], [x1, 0.45, z1], [1, 0.72, 0.4], 0.9 * a * (1 - (age - 2.5) / 6.5), 0.65);
				else lights = light(lights, [x0, 0.55, z0], [x0, 0.55, z0], c, 0.7 * a * (1 - age / 2.5), 0.5);
			}
		}
		for (const at of info.glows) lights = light(lights, at, at, [1, 0.8, 0.58], 0.34, 0.9);
		signs.forEach((q, i) => {
			const at = [q.x, q.y, q.z + 0.1], flick = 0.8 + 0.2 * Math.sin(t * (1.3 + (i % 5) * 0.4) + i * 2.1);
			lights = light(lights, at, at, q.tint, 0.3 * flick, 1.7);
		});
		for (let i = 0; i < info.steam.length; i++) for (let j = 0; j < 3; j++) {
			const s = info.steam[i], k = (t * 0.28 + j / 3 + i * 0.37) % 1, at = [s[0] + k * 0.5, s[1] + k * 1.7, s[2]];
			lights = light(lights, at, at, [0.55, 0.62, 0.75], 0.17 * Math.sin(k * Math.PI), 0.35 + k * 0.75);
		}
		gl.blendFunc(gl.ONE, gl.ONE);
		gl.useProgram(pGlow.p); gl.bindVertexArray(vGlow);
		gl.bindBuffer(gl.ARRAY_BUFFER, bGlow); gl.bufferSubData(gl.ARRAY_BUFFER, 0, glowData.subarray(0, lights * 11));
		gl.uniformMatrix4fv(pGlow.at.uCam, false, cam); gl.uniform3fv(pGlow.at.uEye, eye); gl.uniform2f(pGlow.at.uFocal, rays.fx, rays.fy);
		gl.drawArraysInstanced(gl.TRIANGLE_STRIP, 0, 4, lights);
		gl.disable(gl.DEPTH_TEST);
		gl.useProgram(pRain.p); gl.bindVertexArray(vNone);
		gl.uniform1f(pRain.at.uTime, t); gl.uniform2f(pRain.at.uRain, 0.12, phone ? 0.9 : 1);
		gl.drawArrays(gl.LINES, 0, phone ? 240 : 520);
	}
	function frame(now) {
		raf = requestAnimationFrame(frame);
		const gap = now - last, dt = Math.min(gap / 1000, 0.1), goal = along(scrollY);
		if (scrollY > document.body.scrollHeight) return;
		if (Math.abs(goal - p) > 0.0015) stillSince = now;
		if (now - stillSince > 1500 && (odd = !odd) && gap < 24) return; // only the city's own life: half the frames do
		last = now;
		if (gap < 250 && now - stillSince < 1500) {
			times.push(gap); if (times.length > 600) times.shift();
			slow = gap > 24 ? slow + 1 : Math.max(0, slow - 0.5); // smooth before sharp
			if (slow > 24 && dpr > 1) { dpr = Math.max(1, dpr - 0.35); slow = 0; width = 0; measure(); }
		}
		p += (goal - p) * (1 - Math.exp(-dt * 6));
		if (Math.abs(goal - p) < 0.0005) p = goal;
		px += (tx - px) * Math.min(1, dt * 2.5); py += (ty - py) * Math.min(1, dt * 2.5);
		if (trackOf(p) !== track) { track = trackOf(p); trackIn = now / 1000; }
		if (now - wished > 160) {
			wished = now;
			for (const s of sheets) s.want = 1e9;
			if (scrollY > 40) { aim(clamp(goal + Math.sign(goal - p || 1) * 0.45, 0, poses.length - 1), now / 1000, 0, 0); wishes(40); }
			aim(p, now / 1000, px, py); wishes(0);
			keepUp();
		}
		aim(p, now / 1000, px, py);
		bright = 1;
		stops.forEach((s, k) => { if (!s.free) bright = Math.min(bright, smooth(0.04, 0.3, Math.abs(p - k))); });
		stops.forEach((s, k) => {
			const on = s.free ? 1 : 1 - smooth(0.05, 0.16, Math.abs(p - k));
			if (s.on !== on) { s.on = on; s.pane.style.setProperty("--on", on.toFixed(3)); s.pane.toggleAttribute("data-away", on < 0.02); }
		});
		draw(now);
	}

	// --- Begin ----------------------------------------------------------------------------------
	const [ground, city] = await Promise.all([bitmap("/flight/ground_far.avif?v=" + info.v), bitmap("/flight/city_far.avif?v=" + info.v)]);
	tex.ground = whole(ground); tex.city = whole(city);
	measure();
	p = along(scrollY); track = trackOf(p); trackIn = performance.now() / 1000 - 1;
	const pointer = (e) => { if (e.pointerType === "mouse") { tx = e.clientX / innerWidth * 2 - 1; ty = 1 - e.clientY / innerHeight * 2; } };
	const sight = () => { cancelAnimationFrame(raf); if (!document.hidden && !dead) { last = performance.now(); stillSince = last; raf = requestAnimationFrame(frame); } };
	const lost = (e) => { e.preventDefault(); end(); onFail(); };
	const sizes = new ResizeObserver(measure);
	function end() {
		dead = true; cancelAnimationFrame(raf); sizes.disconnect();
		removeEventListener("pointermove", pointer); document.removeEventListener("visibilitychange", sight); canvas.removeEventListener("webglcontextlost", lost);
	}
	sizes.observe(canvas); sizes.observe(document.body);
	for (const s of stops) if (s.screen) sizes.observe(s.screen);
	addEventListener("pointermove", pointer, { passive: true });
	document.addEventListener("visibilitychange", sight); canvas.addEventListener("webglcontextlost", lost);
	aim(p, 0, 0, 0); wishes(0); keepUp();
	sight();
	Promise.all([bitmap("/flight/units.webp?v=" + info.v), info.sides && bitmap("/flight/east.avif?v=" + info.v), info.sides && bitmap("/flight/west.avif?v=" + info.v)]).then(([a, b, c]) => {
		if (dead) return;
		tex.units = whole(a, true); if (b) { tex.east = whole(b); tex.west = whole(c); }
	}).catch(() => { /* a city without its people still flies */ });
	// Shown once what is in front of the camera is sharp, or after two and a half seconds as it is.
	const begun = performance.now(), wait = setInterval(() => {
		if (dead) return clearInterval(wait);
		const missing = sheets.some((s) => s.want < 26 && s.layer < 0);
		if (!missing || performance.now() - begun > 2500) { clearInterval(wait); shownAt = performance.now(); onReady(); }
	}, 80);
	return {
		end() { end(); const x = gl.getExtension("WEBGL_lose_context"); x && x.loseContext(); },
		// For checks (web/flight/look.mjs): the scroll that leads to a place on the way, and how it runs.
		scrollFor(q) {
			const k = Math.min(Math.floor(q), marks.length - 1), m = marks[k], next = marks[k + 1];
			return q === k || !next ? (m.from + Math.min(m.to, m.from + innerHeight)) / 2 * (k ? 1 : 0) : m.to + (next.from - m.to) * (q - k);
		},
		settled: () => p === along(scrollY) && !sheets.some((s) => s.want < 40 && (s.layer < 0 || performance.now() - s.shown < 900) && !(s.layer < 0 && layers.every((l) => l && l.want <= s.want))),
		stats() {
			const s = [...times].sort((a, b) => a - b);
			return { p: +p.toFixed(3), fps: Math.round(1000 / (times.reduce((a, b) => a + b, 0) / Math.max(1, times.length))), worst: Math.round(s[Math.floor(s.length * 0.95)] || 0), dpr, sheets: layers.filter(Boolean).length, readyAfter: Math.round(shownAt) };
		},
	};
}
