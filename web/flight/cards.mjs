// Packs the pictures of the game's screen that scripts/web_shots.gd has taken (docs/web.md, "The flight"):
//   node web/flight/cards.mjs <folder of the pictures>
// web/statechange/img/screen-<name>-large, -small ("wide", or all of it), -phone ("cut") and -detail, as web/flight/cards.json
// says, and web/statechange/flight/stops.js, the stops of the flight in the order of the page. Needs cwebp.
import { readFileSync, writeFileSync, existsSync } from "node:fs";
import { execFileSync } from "node:child_process";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url)), from = process.argv[2];
if (!from) { console.error("cards: name the folder of the pictures"); process.exit(2); }
const { shots } = JSON.parse(readFileSync(join(here, "cards.json"), "utf8"));
for (const { name, cut, wide, detail } of shots) {
	const src = [join(from, name + ".png"), join(from, name, name + ".png")].find(existsSync), to = join(here, "../statechange/img/screen-" + name);
	if (!src) { console.log("no picture for", name); continue; }
	const png = readFileSync(src), k = png.readUInt32BE(16) / 1600; // taken at once or twice the size the parts are given in
	const webp = (part, most, end) => execFileSync("cwebp", ["-quiet", "-q", "80", "-m", "6", "-sharp_yuv", ...(part ? ["-crop", ...part.map((v) => String(Math.round(v * k)))] : []),
		"-resize", String(Math.round(Math.min(most, (part ? part[2] : 1600) * k))), "0", src, "-o", `${to}-${end}.webp`]);
	webp(wide, 2200, "large"); webp(wide, 1200, "small"); webp(cut, 1080, "phone");
	if (detail) webp(detail, 900, "detail");
}
const stops = [{ free: true, el: ".hero" }, ...shots.map(({ name, cut, wide }) => ({ name, cut, wide })), { free: true, last: true, el: ".landed" }];
writeFileSync(join(here, "../statechange/flight/stops.js"), `// Written by web/flight/cards.mjs from web/flight/cards.json.\nexport const STOPS = ${JSON.stringify(stops, null, "\t")};\n`);
