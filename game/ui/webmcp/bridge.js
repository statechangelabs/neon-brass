// Neon Brass's WebMCP tools (#86, docs/webmcp.md): the browser side of ui/webmcp/webmcp_session.gd.
// Evaluated once by webmcp_bridge.gd in the web build.
(() => {
	if (window.nbWebMCP) return;

	// The spec (2026-12-14) registers on window.toolManager; Chrome (149 to 159) still registers on
	// document.modelContext; early previews used navigator.modelContext.
	const host = () =>
		window.toolManager ? { api: "toolManager", obj: window.toolManager }
			: document.modelContext ? { api: "document.modelContext", obj: document.modelContext }
				: navigator.modelContext ? { api: "navigator.modelContext", obj: navigator.modelContext }
					: null;

	let bridge = "off"; // off | loading | on | failed
	let registered = null; // { token, controller, names, host }
	let nextToken = 1;
	const calls = new Map(); // id -> resolve
	let nextId = 1;

	const script = (src, data = {}) => new Promise((resolve, reject) => {
		const el = document.createElement("script");
		el.src = src;
		for (const [k, v] of Object.entries(data)) el.dataset[k] = v;
		el.onload = resolve;
		el.onerror = () => reject(new Error("could not load " + src));
		document.head.appendChild(el);
	});

	// Opt-in only: the relay script looks for a relay server on this computer (127.0.0.1:9333-9348).
	let loading = null;
	function connectBridge() {
		if (bridge === "on" || bridge === "loading") return;
		bridge = "loading";
		loading = (async () => {
			try {
				if (!host()) await script("webmcp/polyfill.js");
				const port = new URLSearchParams(location.search).get("relayPort");
				await script("webmcp/embed.js", port ? { relayPort: port } : {});
				bridge = "on";
			} catch (e) {
				console.error("[neonbrass webmcp]", e);
				bridge = "failed";
			}
		})();
	}

	// Returns a token for unregister(), or 0 when this browser has no WebMCP. A match can start while the polyfill is
	// still loading (a page opened with ?webmcp=bridge): its tools are registered when the load ends.
	function register(defsJson, onCall, onCancel) {
		unregister();
		if (!host() && bridge !== "loading") return 0;
		const mine = { token: nextToken++, controller: new AbortController(), names: [], host: null };
		registered = mine;
		const add = () => {
			const h = host();
			if (!h || mine.controller.signal.aborted) return;
			mine.host = h;
			for (const d of JSON.parse(defsJson)) addTool(h, d, mine, onCall, onCancel);
		};
		if (host()) add();
		else loading.then(add);
		return mine.token;
	}

	function addTool(h, d, mine, onCall, onCancel) {
		const execute = (input, options) => new Promise((resolve) => {
			const id = String(nextId++);
			let timer = null;
			const done = (result) => {
				clearTimeout(timer);
				calls.delete(id);
				resolve(result);
			};
			const giveUp = (error) => {
				if (!calls.has(id)) return;
				onCancel(id);
				done({ error, tab_hidden: document.hidden });
			};
			calls.set(id, done);
			// setTimeout still runs in a hidden tab, where the game itself is stopped.
			timer = setTimeout(() => giveUp(document.hidden
				? "the game's tab is hidden, so the game is stopped: ask the player to bring it to the front, then call again"
				: "the game did not answer in time: call again"), 50000);
			options?.signal?.addEventListener("abort", () => giveUp("cancelled"), { once: true });
			onCall(id, d.name, JSON.stringify(input ?? {}));
		});
		const annotations = { readOnlyHint: d.readOnly };
		const tool = h.api === "toolManager"
			? { name: d.name, execute, naturalLanguageProperties: { description: d.description, inputSchema: d.inputSchema, outputSchema: { type: "object" }, annotations } }
			: { name: d.name, description: d.description, inputSchema: d.inputSchema, annotations, execute };
		try {
			const p = h.obj.registerTool(tool, { signal: mine.controller.signal });
			p?.catch?.((e) => { if (!mine.controller.signal.aborted) console.error("[neonbrass webmcp] " + d.name, e); });
			mine.names.push(d.name);
		} catch (e) {
			console.error("[neonbrass webmcp] " + d.name, e);
		}
	}

	// With a token, only that registration goes: a rematch registers its tools before the old screen is freed.
	function unregister(token) {
		if (!registered || (token && registered.token !== token)) return;
		const { controller, names, host: h } = registered;
		registered = null;
		controller.abort();
		// Older implementations unregister by name instead of by signal.
		if (h?.obj.unregisterTool) {
			for (const n of names) {
				try { h.obj.unregisterTool(n); } catch (e) { /* already gone */ }
			}
		}
	}

	window.nbWebMCP = {
		status: () => JSON.stringify({ api: host()?.api ?? "", bridge }),
		connectBridge: () => { connectBridge(); },
		register,
		unregister,
		reply: (id, json) => calls.get(id)?.(JSON.parse(json)),
	};

	if (new URLSearchParams(location.search).get("webmcp") === "bridge") connectBridge();
})();
