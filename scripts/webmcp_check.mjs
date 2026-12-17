#!/usr/bin/env node
// The WebMCP agent seat in a real browser (#86, docs/webmcp.md): a headless Chrome loads the web export, and this
// script plays a whole match against the scripted bot through the page's WebMCP tools, as an agent would. Its
// "agent" takes the advisor suggestions the state lists, so it needs no model and no key.
//
//   scripts/web_bundle.sh --export            # once (needs Godot's web export template)
//   node scripts/webmcp_check.mjs             # the whole match through document.modelContext (a few minutes)
//   node scripts/webmcp_check.mjs --relay     # also: an MCP client (as Claude Code is) through the local relay (npx)
//   node scripts/webmcp_check.mjs --online    # also: the browser agent against a desktop game online (local server)
//     --shots=<dir> save screenshots and frames   --bot=easy|hard
//
// Prints one JSON line of checks; exit 0 = all passed.
import { spawn } from "node:child_process";
import { mkdirSync, mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { launch, ROOT, serve, sleep, waitFor, webmcpTools } from "./webmcp_lib.mjs";

const opt = Object.fromEntries(process.argv.slice(2).map((a) => a.replace(/^--/, "").split("=")).map(([k, v]) => [k, v ?? true]));
const shots = opt.shots ? path.resolve(opt.shots) : "";
if (shots) mkdirSync(shots, { recursive: true });
const checks = {};
const check = (name, ok, detail) => {
	checks[name] = !!ok;
	if (!ok) console.error("FAIL", name, detail ?? "");
};
// The relay runs start the match straight from the command line (the test server passes it on).
const gameArgs = ["--play", "--p0=webmcp", "--p1=scripted:easy", "--seed=7"].join(",");

// What an agent does with a state: issue every advisor suggestion, else wait a little.
const orders = (state, turn) => {
	const use = [...state.matchAll(/^\[(\d+)\]/gm)].map((m) => Number(m[1]));
	return { turn, plan: use.length ? "Take the advisor's suggestions." : "Nothing to do yet.", use, commands: [{ tool: "wait", ticks: 40 }] };
};

async function fullMatch(server) {
	const page = await openSetup(server.url, true);
	try {
		// Player 1: your agent. Player 2: the scripted bot.
		await tap(page, "p1");
		await tap(page, "agentItem1");
		await tap(page, "p2");
		await tap(page, opt.bot === "hard" ? "hardItem" : "easyItem");
		await tap(page, "start", 6000);
		// "+" doubles the speed: 1x to 8x, so a match takes under a minute.
		for (let i = 0; i < 3; i++) {
			for (const type of ["keyDown", "keyUp"]) await page.send("Input.dispatchKeyEvent", { type, key: "=", code: "Equal", windowsVirtualKeyCode: 187 });
			await sleep(200);
		}
		const tools = webmcpTools(page);
		await waitFor("the tools", async () => (await tools.names()).length === 4, 120000);
		const names = await tools.names();
		check("tools_registered", names.every((n) => n.startsWith("neonbrass_")), names);
		const how = await tools.call("how_to_play");
		check("how_to_play", how.how_to_play.includes("NEON BRASS") && how.commands.some((c) => c.tool === "gather") && how.seat === 1, how);
		check("clock_held_until_the_agent_looks", (await tools.call("match_status")).phase === "waiting_to_start" && (await tools.call("match_status")).tick === 0);
		let s = await tools.call("get_state");
		check("first_turn", s.turn === 1 && s.state.includes("STATE") && s.phase === "playing", s);
		const stale = await tools.call("give_orders", { turn: 999, commands: [] });
		check("stale_turn_refused", /turn 999/.test(stale.error ?? ""), stale);
		const junk = await tools.call("give_orders", { turn: s.turn, commands: [{ tool: "launch_nukes" }], wait_seconds: 20 });
		check("bad_command_has_a_reason", junk.orders?.rejected?.[0]?.error === "bad_tool", junk.orders);
		s = junk;
		let turns = 0;
		let charged = 0;
		let nextShot = Date.now() + 500;
		let frame = 0;
		const t0 = Date.now();
		while (s.phase !== "over" && Date.now() - t0 < 15 * 60000) {
			if (s.turn && s.state) {
				s = await tools.call("give_orders", orders(s.state, s.turn));
				turns++;
				charged += s.orders?.think_ticks ?? 0;
			} else {
				s = await tools.call("get_state");
			}
			if (s.error) console.error("note:", s.error);
			if (shots && Date.now() >= nextShot) {
				await page.screenshot(path.join(shots, `frame_${String(frame++).padStart(3, "0")}.jpg`));
				nextShot = Date.now() + 500;
			}
		}
		check("match_finished", s.phase === "over" && ["you won", "you lost", "draw or no result"].includes(s.result), s);
		check("many_turns", turns > 20, turns);
		check("think_time_charged", charged > 0, charged);
		check("status_after_the_end", (await tools.call("match_status")).result === s.result);
		if (shots) {
			await new Promise((r) => setTimeout(r, 2000)); // let the result banner fade in
			await page.screenshot(path.join(shots, "match_end.png"));
		}
		check("no_script_errors", !page.log.some((l) => /SCRIPT ERROR|EXCEPTION/.test(l)), page.log.filter((l) => /ERROR|EXCEPTION/.test(l)).slice(0, 5));
		console.error(`match: ${s.result} (${s.end_reason ?? ""}) at ${s.clock}, ${turns} turns, ${Math.round((Date.now() - t0) / 1000)} s`);
	} finally {
		await page.close();
	}
}

// The real menus, by clicks at their 1600x900 positions: the seat is off without WebMCP, "Connect a local agent"
// turns it on, a human plays the agent on one screen, and leaving the match takes the tools away.
const AT = { play: [280, 413], p1: [576, 193], p2: [1136, 193], agentItem1: [488, 338], agentItem: [1048, 338], easyItem: [1062, 257], hardItem: [1062, 311], connect: [370, 277], start: [1230, 847] };

const shot = async (page, name) => shots && (await page.screenshot(path.join(shots, name + ".png")));
const tap = async (page, at, ms = 1500) => { await page.click(...AT[at]); await sleep(ms); };
// The game at its main menu, then Play (match setup).
async function openSetup(url, webmcp) {
	const page = await launch({ webmcp });
	await page.goto(url);
	await waitFor("the game", async () => page.log.some((l) => l.includes("Godot Engine")), 120000);
	await sleep(6000);
	await tap(page, "play");
	return page;
}

async function menus(server) {
	const open = (webmcp) => openSetup(server.url, webmcp);
	let page = await open(false);
	try {
		const st = () => page.evaluate(`JSON.parse(window.nbWebMCP.status())`);
		check("unavailable_without_webmcp", (await st()).api === "" && (await st()).bridge === "off", await st());
		await tap(page, "p2");
		await shot(page, "picker_unavailable");
		await tap(page, "agentItem");   // disabled: clicking it picks nothing
		await page.click(20, 20);
		await sleep(500);
		await tap(page, "connect", 2500);
		check("local_agent_button_turns_it_on", (await st()).api === "document.modelContext" && (await st()).bridge === "on", await st());
		await shot(page, "picker_local_agent");
	} finally {
		await page.close();
	}
	page = await open(true);
	try {
		const tools = webmcpTools(page);
		check("no_tools_before_a_match", (await tools.names()).length === 0);
		await tap(page, "p2");
		await shot(page, "picker_available");
		await tap(page, "agentItem");
		await shot(page, "setup_agent_picked");
		await tap(page, "start", 6000);
		await waitFor("the tools", async () => (await tools.names()).length === 4);
		check("human_vs_agent_registers_tools", true);
		await shot(page, "waiting_for_agent");
		let s = await tools.call("get_state");
		check("agent_is_the_second_seat", s.seat === 2 && s.faction === "suits", s);
		for (let i = 0; i < 25; i++) s = s.turn && s.state ? await tools.call("give_orders", orders(s.state, s.turn)) : await tools.call("get_state");
		await shot(page, "human_vs_agent");
		// F10 opens the game menu; "Quit to menu" is its button.
		await page.send("Input.dispatchKeyEvent", { type: "keyDown", key: "Escape", code: "Escape", windowsVirtualKeyCode: 27 });
		await page.send("Input.dispatchKeyEvent", { type: "keyUp", key: "Escape", code: "Escape", windowsVirtualKeyCode: 27 });
		await sleep(1200);
		await shot(page, "game_menu");
		check("menus_no_script_errors", !page.log.some((l) => /SCRIPT ERROR|EXCEPTION/.test(l)), page.log.filter((l) => /ERROR|EXCEPTION/.test(l)).slice(0, 5));
	} finally {
		await page.close();
	}
}

// Claude Code's and Claude Desktop's route: MCP over stdio to the local relay, which reaches the page's tools through
// the relay script the page loads on request (?webmcp=bridge). Runs once with the browser's own WebMCP and once
// without it (then the page's polyfill provides it).
async function relayMatch(server, native) {
	const tag = native ? "relay_native" : "relay_polyfill";
	const port = 9461 + (native ? 0 : 1);
	const relay = spawn("npx", ["-y", "@mcp-b/webmcp-local-relay@7.1.2", "--port", String(port), "--widget-origin", new URL(server.url).origin], { stdio: ["pipe", "pipe", "ignore"] });
	const pending = new Map();
	let buf = "";
	let id = 0;
	relay.stdout.on("data", (d) => {
		buf += d;
		for (let i; (i = buf.indexOf("\n")) >= 0; buf = buf.slice(i + 1)) {
			const msg = JSON.parse(buf.slice(0, i));
			pending.get(msg.id)?.(msg);
			pending.delete(msg.id);
		}
	});
	const rpc = (method, params) => new Promise((resolve, reject) => {
		const t = setTimeout(() => reject(new Error(method + " timed out")), 60000);
		pending.set(++id, (m) => { clearTimeout(t); resolve(m); });
		relay.stdin.write(JSON.stringify({ jsonrpc: "2.0", id, method, params }) + "\n");
	});
	const page = await launch({ webmcp: native, flags: ["--disable-features=LocalNetworkAccessChecks"] });
	try {
		await rpc("initialize", { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "webmcp-check", version: "1" } });
		relay.stdin.write(JSON.stringify({ jsonrpc: "2.0", method: "notifications/initialized" }) + "\n");
		await page.goto(`${server.url}?webmcp=bridge&relayPort=${port}&args=${encodeURIComponent(gameArgs)}`);
		const listed = async () => (await rpc("tools/list", {})).result.tools.map((t) => t.name);
		await waitFor(tag + " tools", async () => (await listed()).filter((n) => n.startsWith("neonbrass_")).length === 4, 90000);
		check(tag + "_tools_listed", true);
		const call = async (name, args) => {
			const r = (await rpc("tools/call", { name: "neonbrass_" + name, arguments: args })).result;
			return JSON.parse(r.content[0].text);
		};
		const s = await call("get_state", {});
		check(tag + "_state", s.turn === 1 && s.state.includes("STATE"), s);
		const next = await call("give_orders", orders(s.state, s.turn));
		check(tag + "_orders", next.orders?.accepted?.length > 0 && next.turn === 2, next);
	} catch (e) {
		check(tag, false, e.message + "\n" + page.log.slice(-10).join("\n"));
	} finally {
		relay.kill();
		await page.close();
	}
}

// Online (docs/online.md): the agent in the browser build against a headless desktop game, through a local copy of the
// match server. The two builds compare state hashes as they go, so this also checks that wasm and native agree.
async function onlineMatch(server) {
	const port = 8797;
	const ws = `ws://127.0.0.1:${port}`;
	const out = mkdtempSync(path.join(tmpdir(), "nb-online-"));
	const match = spawn(path.join(ROOT, "scripts/online_server.sh"), [String(port)], { stdio: "ignore", detached: true });
	let page;
	let desktop;
	try {
		await waitFor("the match server", async () => (await fetch(`http://127.0.0.1:${port}/v1/status`)).status < 500, 90000);
		const lines = [];
		desktop = spawn(process.env.GODOT ?? "godot", ["--headless", "--path", path.join(ROOT, "game"), "-s", "res://runner/online_cli.gd", "--",
			`--server=${ws}`, "--create", "--p=scripted:easy", "--faction=hackers", "--seed=7", "--max-ticks=2400", `--out=${out}`], { stdio: ["ignore", "pipe", "ignore"] });
		let buf = "";
		desktop.stdout.on("data", (d) => {
			buf += d;
			for (let i; (i = buf.indexOf("\n")) >= 0; buf = buf.slice(i + 1)) if (buf.startsWith("{")) lines.push(JSON.parse(buf.slice(0, i)));
		});
		const event = (name) => waitFor("the desktop game's " + name, async () => lines.find((l) => l.event === name), 200000);
		const code = (await event("code")).code;
		page = await launch();
		const args = [`--online=join:${code}`, "--p0=webmcp", "--f0=suits", `--online-server=${ws}`].join(",");
		await page.goto(`${server.url}?args=${encodeURIComponent(args)}`);
		const tools = webmcpTools(page);
		await waitFor("the tools online", async () => (await tools.names()).length === 4, 120000);
		let s = await tools.call("get_state");
		check("online_agent_gets_its_seat", s.seat === 2 && s.faction === "suits", s);
		const t0 = Date.now();
		while (s.phase !== "over" && Date.now() - t0 < 4 * 60000) {
			s = s.turn && s.state ? await tools.call("give_orders", orders(s.state, s.turn)) : await tools.call("get_state");
		}
		check("online_match_finished", s.phase === "over", s);
		if (shots) await page.screenshot(path.join(shots, "online_end.png"));
		const result = await event("result");
		console.error("online, desktop side:", JSON.stringify(result));
		check("online_builds_agree", !/desync/.test(JSON.stringify(result)), result);
		check("online_no_script_errors", !page.log.some((l) => /SCRIPT ERROR|EXCEPTION/.test(l)), page.log.slice(-10));
	} finally {
		await page?.close();
		desktop?.kill();
		process.kill(-match.pid);
		rmSync(out, { recursive: true, force: true });
	}
}

const server = await serve();
try {
	await menus(server);
	await fullMatch(server);
	if (opt.online) await onlineMatch(server);
	if (opt.relay) {
		await relayMatch(server, true);
		await relayMatch(server, false);
	}
} catch (e) {
	check("ran", false, e.stack);
} finally {
	server.close();
}
const failed = Object.values(checks).filter((v) => !v).length;
console.log(JSON.stringify({ webmcp_check: failed ? "FAIL" : "ok", checks }));
process.exit(failed ? 1 : 0);
