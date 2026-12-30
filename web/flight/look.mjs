// Looks at the flight in a browser without a window (docs/web.md, "The flight"):
//   node web/flight/look.mjs <out folder> [--at=0,0.5,1,...] [--sizes=1600x900,390x844] [--still] [--first] [--url=<address>] [--slow]
// Serves web/statechange as it is (or looks at a published address), flies to each place on the way (2.5 is halfway from the second stop to the third, 2.5@8 the same with its film at second 8),
// saves a picture and prints how fast it ran. --still looks at the page for visitors with reduced motion.
// --slow loads it once at 4 Mbit/s with 80 ms of delay and says when the first words and the flight were there.
// --first writes the flight's own first view to web/statechange/img/flight-first-{wide,tall}.webp, the picture
// that stands in for it until it is ready. Needs Chrome; CHROME names another one.
import { createServer } from "node:http";
import { readFileSync, existsSync, mkdirSync, writeFileSync, mkdtempSync, rmSync, statSync } from "node:fs";
import { spawn, execFileSync } from "node:child_process";
import { join, dirname, extname } from "node:path";
import { tmpdir } from "node:os";
import { fileURLToPath } from "node:url";

const site = join(dirname(fileURLToPath(import.meta.url)), "../statechange");
const args = process.argv.slice(2), out = args.find((a) => !a.startsWith("--")) || ".";
const opt = (n, d) => { const a = args.find((x) => x === "--" + n || x.startsWith(`--${n}=`)); return a ? a.split("=")[1] ?? true : d; };
const first = opt("first", false), still = opt("still", false);
const places = String(opt("at", first ? "0" : "0,0.5,1,1.5,2,2.5,3,3.5,4,4.5,5,5.6,6")).split(",").map((s) => s.split("@").map(Number));   // [place, second of the film there]
const sizes = String(opt("sizes", first ? "1600x1000,780x1688" : "1600x900,390x844")).split(",").map((s) => s.split("x").map(Number));
mkdirSync(out, { recursive: true });

const TYPES = { ".html": "text/html", ".js": "text/javascript", ".css": "text/css", ".json": "application/json", ".avif": "image/avif", ".webp": "image/webp", ".svg": "image/svg+xml", ".woff2": "font/woff2", ".ttf": "font/ttf", ".mp4": "video/mp4", ".jpg": "image/jpeg" };
const headers = Object.fromEntries((readFileSync(join(site, "_headers"), "utf8").match(/Content-Security-Policy: .*/) || [""]).map((l) => l.split(": ")).filter((l) => l[1]));
const server = createServer((q, r) => {
	const path = decodeURIComponent(q.url.split("?")[0]);
	if (path === "/download/latest.json") { r.writeHead(200, { "Content-Type": "application/json" }); return r.end(JSON.stringify({ version: "0.1.4", published_at: "2026-12-21T19:15:16Z", files: { mac: { size: 129064867 }, windows: { size: 105897564 }, linux: { size: 96604906 } } })); }
	const f = join(site, path === "/" ? "index.html" : path);
	if (!f.startsWith(site) || !existsSync(f) || !statSync(f).isFile()) { r.writeHead(404); return r.end(); }
	const type = { "Content-Type": TYPES[extname(f)] || "application/octet-stream", ...headers }, all = readFileSync(f), part = /bytes=(\d+)-(\d*)/.exec(q.headers.range || "");
	if (part) { // films are asked for in parts
		const a = +part[1], b = Math.min(part[2] ? +part[2] : all.length - 1, all.length - 1);
		r.writeHead(206, { ...type, "Accept-Ranges": "bytes", "Content-Range": `bytes ${a}-${b}/${all.length}`, "Content-Length": b - a + 1 });
		return r.end(all.subarray(a, b + 1));
	}
	r.writeHead(200, { ...type, "Accept-Ranges": "bytes", "Content-Length": all.length });
	r.end(all);
});
await new Promise((ok) => server.listen(0, "127.0.0.1", ok));
const url = opt("url", `http://127.0.0.1:${server.address().port}/`);

const home = mkdtempSync(join(tmpdir(), "nb-look-"));
const chrome = spawn(process.env.CHROME || "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
	["--headless=new", "--remote-debugging-port=0", `--user-data-dir=${home}`, "--use-angle=metal", "--hide-scrollbars", "--mute-audio", "--no-first-run", "about:blank"], { stdio: ["ignore", "ignore", "pipe"] });
const ws = await new Promise((ok, no) => {
	let log = "";
	chrome.stderr.on("data", (d) => { log += d; const m = /DevTools listening on (ws:\S+)/.exec(log); if (m) ok(m[1]); });
	chrome.on("exit", () => no(new Error("Chrome did not start: " + log.slice(-400))));
});
const sock = new WebSocket(ws);
await new Promise((ok) => (sock.onopen = ok));
let id = 0; const waiting = new Map(), notes = [];
sock.onmessage = (e) => {
	const m = JSON.parse(e.data);
	if (m.id) { const w = waiting.get(m.id); waiting.delete(m.id); m.error ? w[1](new Error(m.error.message)) : w[0](m.result); }
	else if (m.method === "Runtime.consoleAPICalled" && /warn|error/.test(m.params.type)) notes.push(m.params.args.map((a) => a.value || a.description).join(" "));
	else if (m.method === "Runtime.exceptionThrown") notes.push(m.params.exceptionDetails.exception?.description || m.params.exceptionDetails.text);
	else if (m.method === "Log.entryAdded" && m.params.entry.level === "error") notes.push(m.params.entry.text + " " + (m.params.entry.url || ""));
};
const pause = (ms) => new Promise((ok) => setTimeout(ok, ms));
let failed = 0;
try {
	for (const [w, h] of sizes) {
		const cdp = (method, params = {}, sessionId) => new Promise((ok, no) => { waiting.set(++id, [ok, no]); sock.send(JSON.stringify({ id, method, params, sessionId })); });
		const { targetId } = await cdp("Target.createTarget", { url: "about:blank" });
		const { sessionId: s } = await cdp("Target.attachToTarget", { targetId, flatten: true });
		const js = async (expression) => (await cdp("Runtime.evaluate", { expression, awaitPromise: true, returnByValue: true }, s)).result.value;
		await Promise.all(["Page", "Runtime", "Log"].map((d) => cdp(d + ".enable", {}, s)));
		const phone = w < 600;
		await cdp("Emulation.setDeviceMetricsOverride", { width: w, height: h, deviceScaleFactor: phone ? 2 : 1, mobile: phone }, s);
		if (phone) { // a phone says so, and can share
			await cdp("Emulation.setUserAgentOverride", { userAgent: "Mozilla/5.0 (iPhone; CPU iPhone OS 19_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/19.0 Mobile/15E148 Safari/604.1", platform: "iPhone" }, s);
			await cdp("Page.addScriptToEvaluateOnNewDocument", { source: "navigator.share ||= async () => {};" }, s);
		}
		await cdp("Page.bringToFront", {}, s);
		if (still) await cdp("Emulation.setEmulatedMedia", { features: [{ name: "prefers-reduced-motion", value: "reduce" }] }, s);
		if (opt("slow", false)) { await cdp("Network.enable", {}, s); await cdp("Network.emulateNetworkConditions", { offline: false, latency: 80, downloadThroughput: 5e5, uploadThroughput: 2e5 }, s); }
		await cdp("Page.navigate", { url }, s);
		const save = async (name, clip) => writeFileSync(join(out, name), Buffer.from((await cdp("Page.captureScreenshot", { format: "png", ...(clip ? { clip: { ...clip, scale: 1 }, captureBeyondViewport: true } : {}) }, s)).data, "base64"));
		if (still) {
			await pause(1500);
			const tall = await js("document.body.scrollHeight");
			for (let y = 0; y < tall; y += h) { await js(`scrollTo({top:${y},behavior:"instant"})`); await pause(120); } // wake the lazy pictures
			await js('scrollTo({top:0,behavior:"instant"})'); await pause(300);
			await save(`still-${w}x${h}.png`, { x: 0, y: 0, width: w, height: Math.min(tall, 12000) });
			console.log(`${w}x${h} still, ${tall} px long, flight ${await js("document.documentElement.dataset.flight || 'off'")}`);
		} else {
			let up = false;
			for (let i = 0; i < 80 && !up; i++) { await pause(100); up = await js('document.getElementById("flight").dataset.ready === ""'); }
			if (opt("slow", false)) {
				for (let i = 0; i < 300 && !up; i++) { await pause(100); up = await js('document.getElementById("flight").dataset.ready === ""'); }
				console.log(`${w}x${h} at 4 Mbit/s:`, JSON.stringify(await js(`({ words: Math.round(performance.getEntriesByName("first-contentful-paint")[0]?.startTime), picture: Math.round(performance.getEntriesByType("resource").find((e) => /flight-first/.test(e.name))?.responseEnd), flight: ${up} && flight.stats().readyAfter })`)));
				await save(`slow-${w}x${h}.png`);
				await cdp("Target.closeTarget", { targetId });
				continue;
			}
			if (!up) { failed = 1; console.log(`${w}x${h}: the flight did not start`); await save(`fail-${w}x${h}.png`); continue; }
			if (first) await js('document.head.insertAdjacentHTML("beforeend", ""); for (const e of document.querySelectorAll(".nav,.hero-copy,.rail")) e.hidden = true');
			for (const [p, second] of places) {
				await js(`scrollTo({top: flight.scrollFor(${p}), behavior: "instant"})`);
				for (let i = 0; i < 60; i++) { await pause(100); if (i > 8 && (await js("flight.settled()"))) break; }
				if (second !== undefined) { await js(`flight.film(${second})`); await pause(450); }
				// The picture must be of now: two drawn frames after the last change, and where the page says it is.
				await js("new Promise((ok) => requestAnimationFrame(() => requestAnimationFrame(ok)))");
				const at = await js("flight.stats().p");
				if (Math.abs(at - p) > 0.02) { failed = 1; console.log(`${w}x${h}: asked for ${p}, the flight is at ${at}, scroll ${await js("scrollY")}`); }
				if (first) {
					const png = join(home, `first-${w}.png`), name = w > h ? "wide" : "tall";
					writeFileSync(png, Buffer.from((await cdp("Page.captureScreenshot", { format: "png" }, s)).data, "base64"));
					execFileSync("cwebp", ["-quiet", "-q", "62", "-m", "6", png, "-o", join(site, `img/flight-first-${name}.webp`)]);
				} else await save(`${w}x${h}-${p.toFixed(1)}${second === undefined ? "" : "at" + second}.png`);
			}
			console.log(`${w}x${h}:`, JSON.stringify(await js("flight.stats()")), "bytes", await js('performance.getEntriesByType("resource").reduce((a, e) => a + (e.encodedBodySize || 0), 0)'));
			if (!first) { // one flight from end to end, for the speed
				await js('scrollTo({top:0,behavior:"instant"})'); await pause(800);
				await js(`new Promise((ok) => { const t0 = performance.now(), far = flight.scrollFor(6); (function go(t) { const k = Math.min(1, (t - t0) / 9000); scrollTo({ top: far * k, behavior: "instant" }); k < 1 ? requestAnimationFrame(go) : ok(); })(t0); })`);
				console.log(`${w}x${h} end to end in 9 s:`, JSON.stringify(await js("flight.stats()")));
			}
		}
		await cdp("Target.closeTarget", { targetId });
	}
} finally {
	for (const n of [...new Set(notes)]) console.log("page:", n);
	sock.close(); chrome.kill(); server.close();
	await pause(400);
	rmSync(home, { recursive: true, force: true, maxRetries: 5 });
}
process.exit(failed);
