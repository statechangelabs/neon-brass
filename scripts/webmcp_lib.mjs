// Shared by scripts/webmcp_check.mjs and scripts/webmcp_screens.mjs: a static server for export/web/ and a headless
// Chrome driven over the DevTools protocol. No packages: Node 22+ has fetch and WebSocket.
import { spawn } from "node:child_process";
import { createReadStream, existsSync, mkdtempSync, readFileSync, rmSync, statSync, writeFileSync } from "node:fs";
import http from "node:http";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

export const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
export const WEB = path.join(ROOT, "export/web");
export const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

const TYPES = { ".html": "text/html", ".js": "text/javascript", ".wasm": "application/wasm", ".png": "image/png", ".txt": "text/plain" };

// Serves the export. `?args=--play,--p0=webmcp` on the page URL becomes the game's command line (test server only).
export async function serve(port = 0) {
	if (!existsSync(path.join(WEB, "index.pck"))) throw new Error("no web export: run scripts/web_bundle.sh --export first");
	const server = http.createServer((req, res) => {
		const url = new URL(req.url, "http://x");
		const file = path.join(WEB, url.pathname === "/" ? "index.html" : path.normalize(url.pathname));
		if (!file.startsWith(WEB) || !existsSync(file) || !statSync(file).isFile()) return void res.writeHead(404).end();
		res.setHeader("content-type", TYPES[path.extname(file)] ?? "application/octet-stream");
		const args = url.searchParams.get("args");
		if (file.endsWith("index.html") && args) {
			const json = JSON.stringify(["--", ...args.split(",")]);
			return void res.end(readFileSync(file, "utf8").replace('"args":[]', '"args":' + json));
		}
		createReadStream(file).pipe(res);
	});
	await new Promise((r) => server.listen(port, "127.0.0.1", r));
	return { url: `http://127.0.0.1:${server.address().port}/`, close: () => server.close() };
}

function chromePath() {
	const found = [process.env.CHROME_PATH, "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
		"/usr/bin/google-chrome", "/usr/bin/chromium"].find((p) => p && existsSync(p));
	if (!found) throw new Error("Chrome not found: set CHROME_PATH");
	return found;
}

// A headless Chrome with one tab. webmcp: turn on the browser's own WebMCP (the chrome://flags testing switch).
export async function launch({ webmcp = true, width = 1600, height = 900, flags = [] } = {}) {
	const dir = mkdtempSync(path.join(tmpdir(), "nb-webmcp-"));
	const args = ["--headless=new", "--remote-debugging-port=0", `--user-data-dir=${dir}`, "--no-first-run",
		`--window-size=${width},${height}`, "--autoplay-policy=no-user-gesture-required", "--mute-audio",
		"--enable-unsafe-swiftshader", ...(process.platform === "darwin" ? ["--use-angle=metal"] : []),
		...(webmcp ? ["--enable-blink-features=WebMCP"] : []), ...flags, "about:blank"];
	const proc = spawn(chromePath(), args, { stdio: "ignore" });
	const portFile = path.join(dir, "DevToolsActivePort");
	for (let i = 0; i < 200 && !existsSync(portFile); i++) await sleep(100);
	await sleep(300);
	const port = readFileSync(portFile, "utf8").split("\n")[0];
	const targets = await (await fetch(`http://127.0.0.1:${port}/json/list`)).json();
	const ws = new WebSocket(targets.find((t) => t.type === "page").webSocketDebuggerUrl);
	await new Promise((r, j) => { ws.onopen = r; ws.onerror = j; });
	const pending = new Map();
	const log = [];
	let id = 0;
	ws.onmessage = (m) => {
		const msg = JSON.parse(m.data);
		if (msg.id) {
			const p = pending.get(msg.id);
			pending.delete(msg.id);
			msg.error ? p.reject(new Error(msg.error.message)) : p.resolve(msg.result);
		} else if (msg.method === "Runtime.consoleAPICalled") {
			log.push(msg.params.args.map((a) => a.value ?? a.description ?? "").join(" "));
		} else if (msg.method === "Runtime.exceptionThrown") {
			log.push("EXCEPTION " + (msg.params.exceptionDetails.exception?.description ?? msg.params.exceptionDetails.text));
		}
	};
	const send = (method, params = {}) => new Promise((resolve, reject) => {
		pending.set(++id, { resolve, reject });
		ws.send(JSON.stringify({ id, method, params }));
	});
	await send("Runtime.enable");
	await send("Page.enable");
	await send("Emulation.setDeviceMetricsOverride", { width, height, deviceScaleFactor: 1, mobile: false });
	const evaluate = async (expression) => {
		const r = await send("Runtime.evaluate", { expression, awaitPromise: true, returnByValue: true });
		if (r.exceptionDetails) throw new Error(r.exceptionDetails.exception?.description ?? r.exceptionDetails.text);
		return r.result.value;
	};
	return {
		log, send, evaluate,
		goto: (url) => send("Page.navigate", { url }),
		screenshot: async (file) => {
			const shot = await send("Page.captureScreenshot", { format: file.endsWith(".jpg") ? "jpeg" : "png", ...(file.endsWith(".jpg") ? { quality: 85 } : {}) });
			writeFileSync(file, Buffer.from(shot.data, "base64"));
		},
		click: async (x, y) => {
			await send("Input.dispatchMouseEvent", { type: "mouseMoved", x, y });
			await sleep(150);
			for (const type of ["mousePressed", "mouseReleased"]) {
				await send("Input.dispatchMouseEvent", { type, x, y, button: "left", clickCount: 1 });
				await sleep(60);
			}
		},
		close: async () => {
			ws.close();
			const gone = new Promise((r) => proc.once("exit", r));
			proc.kill();
			await gone;
			rmSync(dir, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 });
		},
	};
}

export async function waitFor(what, fn, ms = 60000) {
	const t0 = Date.now();
	for (;;) {
		const v = await fn().catch(() => false);
		if (v) return v;
		if (Date.now() - t0 > ms) throw new Error("timed out waiting for " + what);
		await sleep(250);
	}
}

// The page's tools through the browser's own WebMCP, as an in-browser agent calls them.
export function webmcpTools(page) {
	const names = () => page.evaluate(`document.modelContext.getTools().then(t => t.map(x => x.name))`);
	const call = async (name, input = {}) => JSON.parse(await page.evaluate(
		`document.modelContext.getTools().then(t => document.modelContext.executeTool(t.find(x => x.name === "neonbrass_${name}"), ${JSON.stringify(input)}))`));
	return { names, call };
}
