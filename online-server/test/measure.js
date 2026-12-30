// Measure only the host process. Run each seat count in a fresh process with real loopback sockets.
import { fork } from "node:child_process";
import { once } from "node:events";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { WebSocket } from "ws";
import { PROTO } from "../../web/online/src/core.js";
import { createMatchServer } from "../server.js";

const rooms = 6;

async function host() {
  const dir = mkdtempSync(join(tmpdir(), "nb-measure-"));
  const match = createMatchServer(dir);
  match.server.listen(0, "127.0.0.1");
  await once(match.server, "listening");
  process.on("message", () => {
    global.gc();
    global.gc();
    const { heapUsed, rss } = process.memoryUsage();
    process.send({ heapUsed, rss });
  });
  process.once("disconnect", () => {
    match.stop();
    rmSync(dir, { recursive: true, force: true });
  });
  process.send(match.server.address().port);
}

function seat(url, count) {
  return new Promise((resolve, reject) => {
    const ws = new WebSocket(url + "?proto=" + PROTO + "&seats=" + count);
    const player = { ws, received: 0, next: null };
    ws.on("error", reject);
    ws.on("close", () => {
      const err = new Error("client disconnected before measurement");
      reject(err);
      player.next?.reject(err);
    });
    ws.on("message", (data) => {
      const m = JSON.parse(data);
      if (m.t === "welcome") {
        player.code = m.code;
        ws.send(JSON.stringify({ t: "hello", proto: PROTO, rules: { seed: 7, seats: count } }));
        ws.send(JSON.stringify({ t: "ping" }));
      }
      if (m.t === "pong") resolve(player);
      if (m.t === "in" && ++player.received === player.next?.target) player.next.resolve();
    });
    player.waitFor = (target) => new Promise((resolve, reject) => {
      if (ws.readyState !== WebSocket.OPEN) return reject(new Error("client disconnected"));
      player.next = { target, resolve, reject };
    });
  });
}

async function sample(count) {
  const child = fork(fileURLToPath(import.meta.url), ["host"]);
  const snapshot = async () => {
    const next = once(child, "message");
    child.send("sample");
    return (await next)[0];
  };
  try {
    const [port] = await once(child, "message");
    const base = `ws://127.0.0.1:${port}/v1/`;
    const before = await snapshot();
    const players = [];
    for (let i = 0; i < rooms; i++) {
      const first = await seat(base + "create", count);
      players.push(first);
      for (let j = 1; j < count; j++) players.push(await seat(base + "join/" + first.code, count));
    }
    let n = 0;
    for (const until of [0, 600, 12000]) {
      while (n < until) {
        const end = Math.min(until, n + 100);
        const drained = players.map((p) => p.waitFor(end * (count - 1)));
        for (; n < end; n++) {
          // Ten empty command batches per second per seat, one state hash every ten seconds.
          const frame = JSON.stringify({ t: "in", n, u: n * 2 + 5, c: [], ...(n % 100 ? {} : { k: [[n * 2, "00000000a5cfa916"]] }) });
          for (const { ws } of players) ws.send(frame);
        }
        await Promise.all(drained);
      }
      const after = await snapshot();
      const difference = (key) => Math.round((after[key] - before[key]) / rooms);
      console.log(JSON.stringify({ seats: count, rooms, batchesPerSeat: until, before, after,
        heapBytesPerRoom: difference("heapUsed"), rssBytesPerRoom: difference("rss") }));
    }
  } finally {
    child.disconnect();
    await once(child, "exit");
  }
}

if (process.argv[2] === "host") await host();
else for (const count of [2, 3, 4]) await sample(count);
