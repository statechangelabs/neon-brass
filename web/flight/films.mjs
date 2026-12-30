// Packs what scripts/web_war.gd has filmed into web/statechange/flight/ (docs/web.md, "The flight"):
//   node web/flight/films.mjs <folder with one folder per battle> [--only=<battle>,...] [--part=wide|phone] [--draft]
// <battle>.avif       the empty place, <battle>_first.avif the film's first picture
// <battle>.av1.mp4    the film: what one sees, and below it the heights at half the size; .hevc.mp4 the same for Safari
// <battle>_s*.mp4     on machines without AV1; _s for phones, the middle of the field
// city.png            the heights of the whole map
// war.json            the battles, where they lie, and the way of the camera, from web/flight/war.json
// --draft encodes fast and large, to look at. Needs ffmpeg with SVT-AV1 and x265, and avifenc.
import { readFileSync, writeFileSync, existsSync, readdirSync, statSync, mkdirSync } from "node:fs";
import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url)), to = join(here, "../statechange/flight");
const args = process.argv.slice(2), from = args.find((a) => !a.startsWith("--")), draft = args.includes("--draft");
const only = (args.find((a) => a.startsWith("--only=")) || "").slice(7).split(",").filter(Boolean);
if (!from) { console.error("films: name the folder of the filmed battles"); process.exit(2); }
const war = JSON.parse(readFileSync(join(here, "war.json"), "utf8")), FPS = 30;
const map = JSON.parse(readFileSync(join(here, `../../game/data/maps/${war.map}.json`), "utf8"));
mkdirSync(to, { recursive: true });
const mac = process.platform === "darwin"; // the Mac's own encoder is quick, and half as heavy again: for drafts
const run = (cmd, a) => execFileSync(cmd, a, { stdio: ["ignore", "ignore", "inherit"] });
const ff = (...a) => run("ffmpeg", ["-nostdin", "-v", "error", "-threads", "2", "-y", ...a]);
const avif = (png, out, q) => run("avifenc", ["-q", String(q), "-s", draft ? "8" : "4", "-j", "2", "--cicp", "1/13/1", png, out]);
const part = (args.find((a) => a.startsWith("--part=")) || "").slice(7);
// What a phone sees of a battle: seventeen tiles round where its camera flies.
function narrow(b) {
	const key = war.way.find((k) => Math.abs(k.p - b.phone) < 0.01), x = key.tall?.x ?? key.x, half = 8.5;
	return [Math.round(Math.min(Math.max(x, b.area[0] - b.area[2] / 2 + half), b.area[0] + b.area[2] / 2 - half) * 4) / 4, b.area[1], half * 2, b.area[3]];
}
const kb = (f) => Math.round(statSync(f).size / 1024) + " KB";

for (const b of war.battles) {
	const dir = join(from, b.name), name = (end) => join(to, b.name + end);
	if ((only.length && !only.includes(b.name)) || !existsSync(join(dir, "c_0001.jpg"))) continue;
	const n = readdirSync(dir).filter((f) => /^c_\d+\.jpg$/.test(f)).length;
	const input = ["-framerate", String(FPS), "-i", join(dir, "c_%04d.jpg"), "-framerate", String(FPS), "-i", join(dir, "h_%04d.png")];
	const tags = ["-colorspace", "bt709", "-color_primaries", "bt709", "-color_trc", "bt709", "-color_range", "tv", "-movflags", "+faststart", "-an"];
	if (existsSync(join(dir, "plate.png")) && !part) avif(join(dir, "plate.png"), name(".avif"), draft ? 60 : 52);
	for (const [end, area, av1, x265] of [["", b.area, 54, 31.5], ["_s", narrow(b), 55, 32.5]]) {
		if (part && part !== (end ? "phone" : "wide")) continue;
		// The field, or for phones its middle; both parts of the picture even, the heights half as large as what one sees.
		const w = Math.round(area[2] * war.ppt), h = Math.round(area[3] * war.ppt / 4) * 4, x = Math.round((area[0] - area[2] / 2 - b.area[0] + b.area[2] / 2) * war.ppt / 2) * 2;
		const both = (c, f) => `[0]crop=${w}:${h}:${x}:0,${c}[c];[1]crop=${w / 2}:${h / 2}:${x / 2}:0,${c},pad=${w}:${h / 2}:0:0[h];[c][h]vstack${f}`;
		const film = both("scale=out_color_matrix=bt709:out_range=tv,format=yuv420p", ",setsar=1"), still = join(dir, `first${end}.png`);
		ff(...input, "-frames:v", "1", "-filter_complex", both("format=rgb24", ""), still);
		avif(still, name(end + "_first.avif"), draft ? 60 : 50);
		ff(...input, "-filter_complex", film, "-c:v", "libsvtav1", "-preset", draft ? "11" : "4", "-crf", String(av1), "-g", "150", "-svtav1-params", "tune=0:lp=2", ...tags, name(end + ".av1.mp4"));
		ff(...input, "-filter_complex", film, ...(mac && draft ? ["-c:v", "hevc_videotoolbox", "-b:v", end ? "1900k" : "2900k", "-maxrate", end ? "3200k" : "4800k", "-bufsize", "7M"] : ["-c:v", "libx265", "-preset", draft ? "veryfast" : "slow", "-crf", String(x265), "-x265-params", "log-level=error:pools=2:aq-mode=3"]), "-tag:v", "hvc1", "-g", "150", "-pix_fmt", "yuv420p", ...tags, name(end + ".hevc.mp4"));
	}
	console.log(`${b.name}: ${n} pictures, place ${kb(name(".avif"))}, first ${kb(name("_first.avif"))}, film ${kb(name(".av1.mp4"))} / ${kb(name(".hevc.mp4"))}, for phones ${kb(name("_s.av1.mp4"))} / ${kb(name("_s.hevc.mp4"))}`);
}
const city = join(from, "city/plate_h.png");
if (existsSync(city)) ff("-i", city, "-pix_fmt", "gray", "-compression_level", "100", join(to, "city.png"));
const out = {
	pitch: 57, tall: 12, ppt: war.ppt, lens: war.lens, map: [map.width, map.height], city: war.city,
	films: [{ end: ".av1.mp4", type: 'video/mp4; codecs="av01.0.12M.08"' }, { end: ".hevc.mp4", type: 'video/mp4; codecs="hvc1.1.6.L123.B0"' }],
	places: war.battles.map((b) => ({ name: b.name, over: b.over, area: b.area, narrow: narrow(b), plate: b.plate })),
	way: war.way,
};
const sum = createHash("sha256").update(JSON.stringify(out));
for (const f of readdirSync(to).sort()) if (/\.(mp4|avif|png)$/.test(f)) sum.update(readFileSync(join(to, f)));
// The films are not in the repository: scripts/web_films.py knows by these sums which ones belong to the page.
const sums = Object.fromEntries(readdirSync(to).filter((f) => f.endsWith(".mp4")).sort().map((f) => [f, createHash("sha256").update(readFileSync(join(to, f))).digest("hex").slice(0, 16)]));
writeFileSync(join(to, "war.json"), JSON.stringify({ v: sum.digest("hex").slice(0, 8), ...out, sums }));
console.log("war.json written");
