// Local protocol-1 host. RoomCore and LobbyCore own the rules, deadlines and wire messages.
import { randomInt } from "node:crypto";
import { mkdirSync, readFileSync, readdirSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { createServer } from "node:http";
import { join } from "node:path";
import { parseArgs } from "node:util";
import { pathToFileURL } from "node:url";
import { WebSocket, WebSocketServer } from "ws";
import { PROTO, LIMITS, RoomCore, LobbyCore, closeNote, newCode, normalizeCode } from "../web/online/src/core.js";

const rand = () => randomInt(2 ** 32) / 2 ** 32;

function send(ws, text) {
  if (ws.readyState === WebSocket.OPEN) ws.send(text);
}

function refuse(ws, error, message) {
  const answer = { t: "error", error, message };
  send(ws, JSON.stringify(answer));
  ws.close(4001, closeNote(answer));
}

function requestURL(req) {
  // The host is fixed. The request contributes only its path and query.
  const url = new URL("http://localhost" + (req.url.startsWith("/") ? req.url : "/unknown"));
  url.pathname = url.pathname.replace(/\/+$/, "") || "/";
  return url;
}

// One process owns a private directory. A record contains the seat tickets but no command history.
// A replacement process uses RoomCore.load to give returning players the same no-result verdict.
function records(directory) {
  mkdirSync(directory, { recursive: true, mode: 0o700 });
  return {
    *read() {
      for (const name of readdirSync(directory)) {
        if (!name.endsWith(".json")) continue;
        const code = name.slice(0, -5);
        if (!code || normalizeCode(code) !== code) continue;
        const meta = JSON.parse(readFileSync(join(directory, name), "utf8"));
        if (meta.code !== code) throw new Error("Room code does not match its file");
        yield meta;
      }
    },
    save(code, meta) {
      const file = join(directory, code + ".json");
      if (!meta) return rmSync(file, { force: true });
      writeFileSync(file + ".tmp", JSON.stringify(meta), { mode: 0o600 });
      renameSync(file + ".tmp", file);
    },
  };
}

export function createMatchServer(directory) {
  const store = records(directory);
  const rooms = new Map();
  const timers = new Map();
  let stopping = false;

  function schedule(key, at, callback) {
    clearTimeout(timers.get(key));
    timers.delete(key);
    if (at === null || stopping) return;
    timers.set(key, setTimeout(() => {
      timers.delete(key);
      callback();
    }, Math.max(0, at - Date.now())));
  }

  function host(code) {
    return {
      now: Date.now, rand, send,
      close: (ws, status, reason) => ws.close(status, reason),
      setAlarm: (at) => schedule(code, at, () => (code ? rooms.get(code) : lobby).alarm()),
      save(meta) {
        store.save(code, meta);
        // A client still reconnecting can ask how a finished match ended. Keep that
        // small verdict for two grace periods, then release the code and all seat data.
        if (!meta) schedule("ended-" + code, Date.now() + 2 * LIMITS.GRACE_MS, () => rooms.delete(code));
      },
    };
  }

  function allocate() {
    for (let n = 0; n < 8; n++) {
      const code = newCode(rand);
      if (!rooms.has(code)) {
        const room = new RoomCore(host(code));
        rooms.set(code, room);
        return { room, code };
      }
    }
    return null;
  }

  const lobby = new LobbyCore(host(""), (rules) => {
    const made = allocate();
    if (!made) return null;
    return { code: made.code, tickets: made.room.prepare(made.code, rules) };
  });
  for (const meta of store.read()) {
    const room = new RoomCore(host(meta.code));
    rooms.set(meta.code, room);
    room.load(meta);
    room.alarm();
  }

  function wire(ws, core) {
    ws.on("message", (data, binary) => {
      if (!stopping) core.message(ws, binary ? "" : data.toString());
    });
    ws.once("close", () => {
      if (!stopping) core.closed(ws);
    });
  }

  function connect(ws, path, query) {
    ws.on("error", () => ws.terminate());
    if (Number(query.get("proto")) !== PROTO) {
      return refuse(ws, "protocol", `This server speaks online protocol ${PROTO}: update the game.`);
    }
    if (path === "/v1/quick") {
      wire(ws, lobby);
      return lobby.join(ws);
    }
    if (path === "/v1/create") {
      const made = allocate();
      if (!made) return refuse(ws, "server", "Could not find a free match code. Try again.");
      wire(ws, made.room);
      return made.room.create(ws, made.code);
    }
    const [, , action, raw] = path.split("/");
    let code;
    try { code = normalizeCode(decodeURIComponent(raw)); } catch { code = ""; }
    if (!code) return refuse(ws, "no_such_code", "That is not a match code: codes are 6 letters and digits.");
    // Let the core report unknown codes without retaining a room for each lookup.
    const room = rooms.get(code) ?? new RoomCore(host(code));
    wire(ws, room);
    if (action === "join") return room.join(ws, Number(query.get("seats")) || 2);
    room.connect(ws, query.get("ticket") || "");
  }

  const sockets = new WebSocketServer({ noServer: true, maxPayload: 4 * LIMITS.MAX_MSG_BYTES, perMessageDeflate: false });
  const server = createServer((req, res) => {
    const path = requestURL(req).pathname;
    const status = path === "/" || path === "/v1/status";
    res.writeHead(status ? 200 : 404, {
      "Content-Type": "application/json", "Cache-Control": "no-store", "Access-Control-Allow-Origin": "*",
    });
    res.end(JSON.stringify(status
      ? { ok: true, service: "neon-brass-online", proto: PROTO, searching: lobby.count() }
      : { error: "not found" }));
  });
  server.on("upgrade", (req, socket, head) => {
    const url = requestURL(req);
    const path = url.pathname;
    if (!/^\/v1\/(create|quick|(join|room)\/[^/]+)$/.test(path)) {
      return socket.end("HTTP/1.1 404 Not Found\r\nConnection: close\r\n\r\n");
    }
    sockets.handleUpgrade(req, socket, head, (ws) => connect(ws, path, url.searchParams));
  });

  return {
    server,
    stop() {
      // Shutting down is not a player leaving. The next host will restore the saved metadata.
      stopping = true;
      for (const timer of timers.values()) clearTimeout(timer);
      timers.clear();
      for (const ws of sockets.clients) ws.terminate();
      sockets.close();
      server.close();
    },
  };
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const { values } = parseArgs({ options: {
    port: { type: "string", default: "8799" },
    state: { type: "string", default: "state" },
  } });
  const grace = Number(process.env.NB_GRACE_MS);
  if (Number.isFinite(grace) && grace >= 1000) LIMITS.GRACE_MS = grace;
  const match = createMatchServer(values.state);
  match.server.listen(Number(values.port), "127.0.0.1", () => {
    console.log(`Ready on http://127.0.0.1:${match.server.address().port}`);
  });
  process.once("SIGTERM", match.stop);
  process.once("SIGINT", match.stop);
}
