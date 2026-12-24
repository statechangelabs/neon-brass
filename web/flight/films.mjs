// Packs what scripts/web_war.gd has filmed into web/site/flight/ (docs/web.md, "The flight"):
//   node web/flight/films.mjs <folder with one folder per battle> [--only=<battle>,...] [--draft]
// <battle>.avif       the empty place, <battle>_first.avif the film's first picture
// <battle>.av1.mp4    the film: what one sees, and below it the heights at half the size; .mp4 the same in H.264 for
// <battle>_s*.mp4     browsers without AV1; _s for phones
// city.png            the heights of the whole map
// war.json            the battles, where they lie, and the way of the camera, from web/flight/war.json
// --draft encodes fast and large, to look at. Needs ffmpeg with SVT-AV1 and x264, and avifenc.
import { readFileSync, writeFileSync, existsSync, readdirSync, statSync, mkdirSync } from "node:fs";
import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url)), to = join(here, "../site/flight");
const args = process.argv.slice(2), from = args.find((a) => !a.startsWith("--")), draft = args.includes("--draft");
const only = (args.find((a) => a.startsWith("--only=")) || "").slice(7).split(",").filter(Boolean);
if (!from) { console.error("films: name the folder of the filmed battles"); process.exit(2); }
const war = JSON.parse(readFileSync(join(here, "war.json"), "utf8")), FPS = 30;
const map = JSON.parse(readFileSync(join(here, `../../game/data/maps/${war.map}.json`), "utf8"));
mkdirSync(to, { recursive: true });
const mac = process.platform === "darwin"; // the Mac's own encoder leaves the processor to others
const run = (cmd, a) => execFileSync(cmd, a, { stdio: ["ignore", "ignore", "inherit"] });
const ff = (...a) => run("ffmpeg", ["-nostdin", "-v", "error", "-threads", "2", "-y", ...a]);
const avif = (png, out, q) => run("avifenc", ["-q", String(q), "-s", draft ? "8" : "4", "-j", "2", "--cicp", "1/13/1", png, out]);
const kb = (f) => Math.round(statSync(f).size / 1024) + " KB";

for (const b of war.battles) {
	const dir = join(from, b.name), name = (end) => join(to, b.name + end);
	if ((only.length && !only.includes(b.name)) || !existsSync(join(dir, "c_0001.jpg"))) continue;
	const n = readdirSync(dir).filter((f) => /^c_\d+\.jpg$/.test(f)).length;
	const w = Math.round(b.area[2] * war.ppt), h = Math.round(b.area[3] * war.ppt / 6) * 6, hh = h / 2;   // both parts even
	const input = ["-framerate", String(FPS), "-i", join(dir, "c_%04d.jpg"), "-framerate", String(FPS), "-i", join(dir, "h_%04d.png")];
	const packed = (W, H) => `[0]scale=${W}:${H}:flags=lanczos:out_color_matrix=bt709:out_range=tv,format=yuv420p[c];[1]scale=${W / 2}:${H / 2}:flags=neighbor:out_color_matrix=bt709:out_range=tv,format=yuv420p,pad=${W}:${H / 2}:0:0[h];[c][h]vstack,setsar=1`;
	const tags = ["-colorspace", "bt709", "-color_primaries", "bt709", "-color_trc", "bt709", "-color_range", "tv", "-movflags", "+faststart", "-an"];
	if (existsSync(join(dir, "plate.png"))) avif(join(dir, "plate.png"), name(".avif"), draft ? 60 : 52);
	ff(...input, "-frames:v", "1", "-filter_complex", `[0]scale=${w}:${h}[c];[1]scale=${w / 2}:${hh}:flags=neighbor,format=rgb24,pad=${w}:${hh}:0:0[h];[c][h]vstack`, join(dir, "first.png"));
	avif(join(dir, "first.png"), name("_first.avif"), draft ? 60 : 50);
	for (const [end, W, H, av1, x264] of [["", w, h, 47, 26], ["_s", Math.round(w * 0.625 / 4) * 4, Math.round(h * 0.625 / 4) * 4, 48, 28]]) {
		ff(...input, "-filter_complex", packed(W, H), "-c:v", "libsvtav1", "-preset", draft ? "11" : "8", "-crf", String(av1), "-g", "150", "-svtav1-params", "tune=0:lp=2", ...tags, name(end + ".av1.mp4"));
		ff(...input, "-filter_complex", packed(W, H), ...(mac ? ["-c:v", "h264_videotoolbox", "-b:v", end ? "2200k" : "5200k", "-maxrate", end ? "3400k" : "8000k", "-bufsize", "9M"] : ["-c:v", "libx264", "-preset", draft ? "veryfast" : "slow", "-crf", String(x264)]), "-g", "150", "-profile:v", "high", "-pix_fmt", "yuv420p", ...tags, name(end + ".mp4"));
	}
	console.log(`${b.name}: ${n} pictures, place ${kb(name(".avif"))}, first ${kb(name("_first.avif"))}, film ${kb(name(".av1.mp4"))} / ${kb(name(".mp4"))}, for phones ${kb(name("_s.av1.mp4"))} / ${kb(name("_s.mp4"))}`);
}
const city = join(from, "city/plate_h.png");
if (existsSync(city)) ff("-i", city, "-pix_fmt", "gray", "-compression_level", "100", join(to, "city.png"));
const out = {
	pitch: 57, tall: 12, ppt: war.ppt, lens: war.lens, map: [map.width, map.height], city: war.city,
	films: [{ end: ".av1.mp4", type: 'video/mp4; codecs="av01.0.12M.08"' }, { end: ".mp4", type: "video/mp4" }],
	places: war.battles.map(({ name, over, area, plate }) => ({ name, over, area, plate })),
	way: war.way,
};
const sum = createHash("sha256").update(JSON.stringify(out));
for (const f of readdirSync(to).sort()) if (/\.(mp4|avif|png)$/.test(f)) sum.update(readFileSync(join(to, f)));
writeFileSync(join(to, "war.json"), JSON.stringify({ v: sum.digest("hex").slice(0, 8), ...out }));
console.log("war.json written");
