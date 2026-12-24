// Packs a bake of scripts/web_bake.gd into web/site/flight/ (docs/web.md, "The flight"):
//   node web/flight/pack.mjs <bake folder> [<folder of scripts/web_shots.gd>]
// and the pictures of the game's screen into web/site/img/. scripts/web_flight.sh does all of it. Needs ffmpeg, avifenc and cwebp. Writes city.json, city.bin (gzipped: positions and triangles), the
// map's sheets as AVIF and the units as WebP, always under the same names.
import { readFileSync, writeFileSync, mkdirSync, readdirSync, rmSync, statSync } from "node:fs";
import { execFileSync } from "node:child_process";
import { gzipSync } from "node:zlib";
import { createHash } from "node:crypto";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { MeshoptSimplifier, MeshoptEncoder } from "meshoptimizer";

const here = dirname(fileURLToPath(import.meta.url));
const from = process.argv[2], screens = process.argv[3];
if (!from) { console.error("pack: name the bake folder, or - to pack the screens alone"); process.exit(2); }
const to = join(here, "../site/flight");
mkdirSync(to, { recursive: true });
const run = (cmd, args) => execFileSync(cmd, args, { stdio: ["ignore", "ignore", "pipe"] });
if (from !== "-") await city();

async function city() {
const info = JSON.parse(readFileSync(join(from, "city.json"), "utf8"));

// --- The shape: weld, simplify to what can be seen from the air, choose each face's picture again ---
const { vertices, triangles, quant } = info.mesh;
const raw = readFileSync(join(from, "city.bin"));
const v16 = new Uint16Array(raw.buffer.slice(raw.byteOffset, raw.byteOffset + vertices * 8));
const t32 = new Uint32Array(raw.buffer.slice(raw.byteOffset + vertices * 8, raw.byteOffset + vertices * 8 + triangles * 12));
const seen = new Map(), pos = [], weld = new Uint32Array(vertices);
for (let i = 0; i < vertices; i++) {
	const x = v16[i * 4], y = v16[i * 4 + 1], z = v16[i * 4 + 2], key = x + y * 65536 + z * 4294967296;
	let at = seen.get(key);
	if (at === undefined) { at = pos.length / 3; seen.set(key, at); pos.push(x / quant, y / quant, z / quant); }
	weld[i] = at;
}
let index = t32.map((i) => weld[i]);
const points = new Float32Array(pos);
await MeshoptSimplifier.ready;
await MeshoptEncoder.ready;
const TILE_ERROR = 0.06; // how far, in tiles, the simplified shape may stray (about 3 px at the closest)
index = MeshoptSimplifier.simplify(index, points, 3, 0, TILE_ERROR, ["ErrorAbsolute", "Prune"])[0];

const rad = Math.PI / 180;
const toward = (yaw, pitch) => [Math.sin(yaw * rad) * Math.cos(pitch * rad), Math.sin(pitch * rad), Math.cos(yaw * rad) * Math.cos(pitch * rad)];
const eyes = [toward(0, info.view.pitch), toward(55, 40), toward(-55, 40)];
const dot = (a, b) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
const split = new Map(), out = [], tri = [];
for (let t = 0; t < index.length; t += 3) {
	const p = [0, 1, 2].map((k) => { const i = index[t + k] * 3; return [points[i], points[i + 1], points[i + 2]]; });
	const a = p[1].map((c, i) => c - p[0][i]), b = p[2].map((c, i) => c - p[0][i]);
	const n = [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
	const len = Math.hypot(...n);
	if (len < 1e-7) continue;
	n.forEach((_, i) => (n[i] /= len));
	let pic = 0;
	if (dot(n, eyes[0]) < 0.25) { pic = n[0] > 0 ? 1 : 2; if (dot(n, eyes[pic]) < 0.1) continue; }
	for (const q of p) {
		const key = q.join() + pic;
		let at = split.get(key);
		if (at === undefined) { at = out.length / 4; split.set(key, at); out.push(Math.round(q[0] * quant), Math.round(q[1] * quant), Math.round(q[2] * quant), pic); }
		tri.push(at);
	}
}
const order = new Uint32Array(tri);
const [remap, unique] = MeshoptEncoder.reorderMesh(order, true, true);
const verts = new Uint16Array(unique * 4);
for (let i = 0; i < out.length / 4; i++) if (remap[i] !== 0xffffffff) for (let k = 0; k < 4; k++) verts[remap[i] * 4 + k] = out[i * 4 + k];
// Shadows need far less: a coarse copy of the same shape, on the same points.
const spots = new Float32Array(unique * 3);
for (let i = 0; i < unique; i++) for (let k = 0; k < 3; k++) spots[i * 3 + k] = verts[i * 4 + k] / quant;
const coarse = MeshoptSimplifier.simplifySloppy(order, spots, 3, null, Math.floor(order.length * 0.2 / 3) * 3, 0.01)[0];
// Columns and differences pack far better than rows: x, y, z and picture apart, each as steps.
const flat = new Uint16Array(unique * 4);
for (let k = 0; k < 4; k++) for (let i = 0; i < unique; i++) flat[k * unique + i] = verts[i * 4 + k] - (i ? verts[(i - 1) * 4 + k] : 0);
const steps = new Int32Array(order.length);
for (let i = 0; i < order.length; i++) steps[i] = order[i] - (i ? order[i - 1] : 0);
const dim = new Int32Array(coarse.length);
for (let i = 0; i < coarse.length; i++) dim[i] = coarse[i] - (i ? coarse[i - 1] : 0);
const packed = gzipSync(Buffer.concat([Buffer.from(flat.buffer), Buffer.from(steps.buffer), Buffer.from(dim.buffer)]), { level: 9 });
writeFileSync(join(to, "city.bin"), packed);
info.mesh = { vertices: unique, triangles: order.length / 3, shade: coarse.length / 3, quant, origin: info.mesh.origin };
console.log(`shape: ${triangles} -> ${order.length / 3} triangles (${coarse.length / 3} for shadows), ${(packed.length / 1024).toFixed(0)} KB`);
delete info.config_ruleset;
for (const kind of Object.values(info.near?.sheets || {})) kind.sort((a, b) => a[1] - b[1] || a[0] - b[0]);

// --- The pictures ---
for (const f of readdirSync(to)) if (/\.(avif|webp)$/.test(f)) rmSync(join(to, f));
let total = 0;
for (const f of readdirSync(from).filter((f) => f.endsWith(".png") && f !== "half.png")) {
	const src = join(from, f), name = f.slice(0, -4);
	const dst = join(to, name + (name === "units" ? ".webp" : ".avif"));
	if (name === "units") run("cwebp", ["-quiet", "-q", "82", "-alpha_q", "80", "-m", "6", src, "-o", dst]);
	else if (name.startsWith("glowground_") && name !== "glowground_far") { // pools of light are soft: half the size will do
		run("ffmpeg", ["-nostdin", "-v", "error", "-threads", "2", "-y", "-i", src, "-threads", "2", "-vf", "scale=iw/2:-1:flags=area", join(from, "half.png")]);
		run("avifenc", ["-q", "55", "-s", "6", "-j", "2", "-y", "420", join(from, "half.png"), dst]);
	} else run("avifenc", ["-q", /far|east|west/.test(name) ? "55" : "50", "-s", "6", "-j", "2", "-y", "420", src, dst]);
	total += statSync(dst).size;
}
console.log(`pictures: ${(total / 1e6).toFixed(2)} MB in ${to}`);
// Everything keeps its name from one bake to the next, so its contents are in the address the page asks for.
const mark = createHash("sha1");
for (const f of readdirSync(to).sort()) if (/\.(avif|webp|bin)$/.test(f)) mark.update(f).update(readFileSync(join(to, f)));
info.v = mark.digest("hex").slice(0, 10);
writeFileSync(join(to, "city.json"), JSON.stringify(info));

}

// --- The stops: the plan, with the pose each picture was really taken from ---
const plan = JSON.parse(readFileSync(join(here, "plan.json"), "utf8"));
const read = (f) => { try { return JSON.parse(readFileSync(f, "utf8")); } catch { return {}; } };
const poses = screens ? read(join(screens, "shots.json")) : {}, livePoses = screens ? read(join(screens, "live/shots.json")) : {};
// Each stop has one of the shared lights, or a mix of two, as numbers.
const { lights } = [join(here, "../../game/data/light.json"), join(here, "light.json")].map(read).find((f) => f.lights);
const rgb = (hex) => [1, 3, 5].map((i) => +(parseInt(hex.slice(i, i + 2), 16) / 255).toFixed(4));
function light(spec) {
	const [a, b, t] = typeof spec === "string" ? [spec, spec, 0] : spec, out = {};
	for (const k in lights[a]) {
		const hex = typeof lights[a][k] === "string", [u, v] = [lights[a][k], lights[b][k]].map((x) => (hex ? rgb(x) : x));
		out[k] = hex ? u.map((x, i) => +(x + (v[i] - x) * t).toFixed(4)) : +(u + (v - u) * t).toFixed(4);
	}
	return out;
}
const stops = [{ free: true, el: ".hero", ...plan.start, light: light(plan.start.light) }];
// "then" is the light half way to the next stop, where a plain mix of the two would be neither.
for (const { name, at, dist, cut, wide, live, light: l, then } of plan.shots) stops.push({ name, at, dist, cut, wide, light: light(l), then: then && light(then), ...(live ? livePoses[live] : poses[name]) });
stops.push({ free: true, last: true, el: ".landed", ...plan.end, light: light(plan.end.light) });
writeFileSync(join(to, "stops.js"), `// Written by web/flight/pack.mjs from web/flight/plan.json and the poses the pictures were taken from.\nexport const STOPS = ${JSON.stringify(stops, null, "\t")};\n`);

// --- The game's screen: "wide" (or all of it) at two sizes, "cut" for phones, and "detail", held closer ---
for (const f of readdirSync(join(here, "../site/img"))) if (screens && f.startsWith("screen-")) rmSync(join(here, "../site/img", f));
if (screens) for (const { name, cut, wide, detail, live } of plan.shots) {
	const src = join(screens, live ? `live/${live}.png` : name + ".png"), dst = join(here, "../site/img/screen-" + name);
	const webp = (args, end) => run("cwebp", ["-quiet", "-q", "80", "-m", "6", "-sharp_yuv", ...args, src, "-o", `${dst}-${end}.webp`]);
	try { statSync(src); } catch { console.log("no picture for", name); continue; }
	const png = readFileSync(src), k = png.readUInt32BE(16) / 1600; // taken at once or twice the plan's size
	const crop = (c) => (c ? ["-crop", ...c.map((v) => String(Math.round(v * k)))] : []), size = (c, w) => ["-resize", String(Math.round(Math.min(w, (c ? c[2] : 1600) * k))), "0"];
	webp([...crop(wide), ...size(wide, 2200)], "large"); webp([...crop(wide), ...size(wide, 1200)], "small");
	webp([...crop(cut), ...size(cut, 1080)], "phone");
	if (detail) webp([...crop(detail), ...size(detail, 900)], "detail");
}
