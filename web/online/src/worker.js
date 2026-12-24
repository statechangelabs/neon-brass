// Neon Brass match server (docs/online.md, #74): a Cloudflare Worker with two Durable Object classes.
//   Room   one per match code: pairs two seats, relays their input batches, handles reconnects and the end.
//   Lobby  one for the whole server: the quick-match queue.
// The logic lives in core.js; this file only connects it to WebSockets, storage and alarms.
//
// Routes (every WebSocket takes ?proto=<PROTO>, and &seats=<how many seats this game can play>; without it, 2):
//   GET /v1/status              {"ok", "service", "proto", "searching"}
//   WS  /v1/create              a new match code; this socket is seat 0
//   WS  /v1/join/<code>         seat 1 of that code's match
//   WS  /v1/room/<code>?ticket  a quick-match seat's first connection, or anyone's reconnection
//   WS  /v1/quick               the quick-match queue; answers {"t":"matched", code, seat, ticket}
// A refused WebSocket is still accepted, sent {"t":"error", error, message} and closed, so the game can show why.

import { DurableObject } from "cloudflare:workers";
import { PROTO, LIMITS, RoomCore, LobbyCore, newCode, normalizeCode, closeNote } from "./core.js";

const SERVICE = "neon-brass-online";

// Local test servers only (harness/tests/test_online.py): `wrangler dev --var NB_GRACE_MS:4000` shortens the
// reconnect window so a disconnect test does not wait 30 s. The deployed server sets no vars.
function applyEnv(env) {
  const g = Number(env && env.NB_GRACE_MS);
  if (Number.isFinite(g) && g >= 1000) LIMITS.GRACE_MS = g;
}

function json(obj, status = 200) {
  return new Response(JSON.stringify(obj), {
    status,
    headers: { "content-type": "application/json", "access-control-allow-origin": "*", "cache-control": "no-store" },
  });
}

function refuseSocket(error, message) {
  const pair = new WebSocketPair();
  const [client, server] = Object.values(pair);
  server.accept();
  server.send(JSON.stringify({ t: "error", error, message }));
  server.close(4001, closeNote({ t: "error", error, message }));
  return new Response(null, { status: 101, webSocket: client });
}

function safeSend(ws, text) {
  try {
    ws.send(text);
  } catch {
    // already closed: the close handler cleans up
  }
}

function safeClose(ws, code, reason) {
  try {
    ws.close(code, reason);
  } catch {
    // already closed
  }
}

function hostIo(ctx) {
  return {
    now: () => Date.now(),
    rand: Math.random,
    send: safeSend,
    close: safeClose,
    setAlarm: (ms) => {
      ctx.waitUntil(ms === null ? ctx.storage.deleteAlarm() : ctx.storage.setAlarm(ms));
    },
    save: (meta) => {
      ctx.waitUntil(meta === null ? ctx.storage.deleteAll() : ctx.storage.put("room", meta));
    },
  };
}

function wireSocket(server, onMessage, onClose) {
  server.accept();
  server.addEventListener("message", (ev) => onMessage(typeof ev.data === "string" ? ev.data : ""));
  server.addEventListener("close", onClose);
  server.addEventListener("error", onClose);
}

export class Room extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    applyEnv(env);
    this.core = new RoomCore(hostIo(ctx));
    ctx.blockConcurrencyWhile(async () => {
      this.core.load(await ctx.storage.get("room"));
    });
  }

  async fetch(request) {
    const url = new URL(request.url);
    const op = url.searchParams.get("op");
    const code = url.searchParams.get("code") || "";
    if (op === "prepare") {
      const tickets = this.core.prepare(code, await request.json());
      return tickets ? json({ code, tickets }) : json({ error: "taken" }, 409);
    }
    if (request.headers.get("Upgrade") !== "websocket") return json({ error: "expected a WebSocket" }, 426);
    const pair = new WebSocketPair();
    const [client, server] = Object.values(pair);
    if (op === "create" && this.core.live()) return json({ error: "taken" }, 409);
    wireSocket(server, (text) => this.core.message(server, text), () => this.core.closed(server));
    if (op === "create") this.core.create(server, code);
    else if (op === "join") this.core.join(server, Number(url.searchParams.get("seats")) || 2);
    else this.core.connect(server, url.searchParams.get("ticket") || "");
    return new Response(null, { status: 101, webSocket: client });
  }

  async alarm() {
    this.core.alarm();
  }
}

export class Lobby extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    applyEnv(env);
    this.core = new LobbyCore(hostIo(ctx), (rules) => prepareRoom(env, rules));
  }

  async fetch(request) {
    const url = new URL(request.url);
    if (url.searchParams.get("op") === "count") return json({ searching: this.core.count() });
    if (request.headers.get("Upgrade") !== "websocket") return json({ error: "expected a WebSocket" }, 426);
    const pair = new WebSocketPair();
    const [client, server] = Object.values(pair);
    wireSocket(server, (text) => this.core.message(server, text), () => this.core.closed(server));
    this.ctx.waitUntil(this.core.join(server));
    return new Response(null, { status: 101, webSocket: client });
  }

  async alarm() {
    this.core.alarm();
  }
}

function roomStub(env, code) {
  return env.ROOMS.get(env.ROOMS.idFromName(code));
}

async function prepareRoom(env, rules) {
  for (let attempt = 0; attempt < 8; attempt++) {
    const code = newCode();
    const res = await roomStub(env, code).fetch(`https://room/?op=prepare&code=${code}`, {
      method: "POST",
      body: JSON.stringify(rules),
    });
    if (res.status === 200) return await res.json();
  }
  return null;
}

function forward(request, stub, params) {
  const url = new URL(request.url);
  for (const [k, v] of Object.entries(params)) url.searchParams.set(k, v);
  return stub.fetch(new Request(url.toString(), request));
}

export default {
  async fetch(request, env) {
    applyEnv(env);
    const url = new URL(request.url);
    const path = url.pathname.replace(/\/+$/, "");
    const lobby = () => env.LOBBY.get(env.LOBBY.idFromName("quick"));

    if (path === "" || path === "/v1/status") {
      let searching = 0;
      try {
        searching = (await (await lobby().fetch("https://lobby/?op=count")).json()).searching;
      } catch {
        searching = 0;
      }
      return json({ ok: true, service: SERVICE, proto: PROTO, searching });
    }
    if (request.headers.get("Upgrade") !== "websocket") return json({ error: "not found" }, 404);
    if (Number(url.searchParams.get("proto")) !== PROTO) {
      return refuseSocket("protocol", `This server speaks online protocol ${PROTO}: update the game.`);
    }
    if (path === "/v1/create") {
      for (let attempt = 0; attempt < 8; attempt++) {
        const code = newCode();
        const res = await forward(request, roomStub(env, code), { op: "create", code });
        if (res.status !== 409) return res;
      }
      return refuseSocket("server", "Could not find a free match code. Try again.");
    }
    if (path === "/v1/quick") return lobby().fetch(request);
    const m = path.match(/^\/v1\/(join|room)\/([^/]+)$/);
    if (m) {
      const code = normalizeCode(decodeURIComponent(m[2]));
      if (!code) return refuseSocket("no_such_code", "That is not a match code: codes are 6 letters and digits.");
      return forward(request, roomStub(env, code), { op: m[1] === "join" ? "join" : "connect", code });
    }
    return json({ error: "not found" }, 404);
  },
};
