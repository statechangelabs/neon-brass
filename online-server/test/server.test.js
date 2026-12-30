import assert from "node:assert/strict";
import { once } from "node:events";
import { mkdtempSync, readdirSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import { WebSocket } from "ws";
import { PROTO } from "../../web/online/src/core.js";
import { createMatchServer } from "../server.js";

// Buffer messages from connection time. The server can send a welcome and start back to back.
function client(url) {
  const socket = new WebSocket(url);
  const messages = [];
  const pending = [];
  socket.on("message", (data) => {
    const msg = JSON.parse(data);
    if (pending.length) pending.shift()(msg);
    else messages.push(msg);
  });
  socket.on("error", () => {}); // stop() deliberately severs live connections
  const closed = once(socket, "close").catch(() => [1006]);
  return {
    closed, socket,
    send: (msg) => socket.send(JSON.stringify(msg)),
    async next(type) {
      const msg = messages.length ? messages.shift() : await new Promise((resolve) => pending.push(resolve));
      assert.equal(msg.t, type, JSON.stringify(msg));
      return msg;
    },
  };
}

async function fixture(t) {
  const dir = mkdtempSync(join(tmpdir(), "nb-rooms-"));
  let match, base;
  async function start() {
    match = createMatchServer(dir);
    match.server.listen(0, "127.0.0.1");
    await once(match.server, "listening");
    base = "127.0.0.1:" + match.server.address().port;
  }
  async function stop() {
    const gone = once(match.server, "close");
    match.stop();
    await gone;
  }
  await start();
  t.after(async () => {
    await stop();
    rmSync(dir, { recursive: true, force: true });
  });
  return {
    dir,
    open: (path, params = {}) => client(`ws://${base}/v1/${path}?${new URLSearchParams({ proto: PROTO, ...params })}`),
    http: (path) => fetch(`http://${base}${path}`),
    async restart() { await stop(); await start(); },
  };
}

const options = { timeout: 10000 };

test("status, quick queue and the two assigned seats", options, async (t) => {
  const host = await fixture(t);
  const status = { ok: true, service: "neon-brass-online", proto: PROTO, searching: 0 };
  assert.deepEqual(await (await host.http("/")).json(), status);
  assert.equal((await host.http("/v1/join")).status, 404);
  const a = host.open("quick");
  await a.next("searching");
  assert.deepEqual(await (await host.http("/v1/status/")).json(), { ...status, searching: 1 });
  const b = host.open("quick");
  await b.next("searching");
  const ma = await a.next("matched"), mb = await b.next("matched");
  assert.equal(ma.code, mb.code);
  assert.deepEqual([ma.seat, mb.seat], [0, 1]);
  assert.deepEqual(await (await host.http("/v1/status")).json(), status);
  for (const m of [ma, mb]) {
    const p = host.open("room/" + m.code, { ticket: m.ticket });
    assert.equal((await p.next("welcome")).seat, m.seat);
  }
});

test("protocol and unknown-code refusals reach clients in the message and close reason", options, async (t) => {
  const host = await fixture(t);
  for (const [path, params, error] of [
    ["create", { proto: PROTO + 1 }, "protocol"], ["join/bad", {}, "no_such_code"], ["join/ZZZZZZ", {}, "no_such_code"],
  ]) {
    const p = host.open(path, params);
    assert.equal((await p.next("error")).error, error);
    const [status, why] = await p.closed;
    assert.equal(status, 4001);
    assert.equal(JSON.parse(why).error, error);
  }
  assert.deepEqual(readdirSync(host.dir), []);
});

test("during a drop only missed inputs are replayed, in order, after resume", options, async (t) => {
  const host = await fixture(t);
  const a = host.open("create");
  const { code } = await a.next("welcome");
  a.send({ t: "hello", proto: PROTO, rules: { seed: 7 } });
  const b = host.open("join/" + code.toLowerCase());
  const { ticket } = await b.next("welcome");
  b.send({ t: "hello", proto: PROTO });
  await a.next("peer");
  await a.next("start"); await b.next("start");
  const batch = (n) => ({ t: "in", n, u: 10 + n * 2, c: [] });
  a.send(batch(0));
  assert.deepEqual(await b.next("in"), batch(0));
  b.socket.terminate();
  assert.equal((await a.next("peer")).state, "left");
  a.send(batch(1)); a.send(batch(2)); a.send({ t: "ping" });
  await a.next("pong");
  const back = host.open("room/" + code, { ticket });
  await back.next("welcome");
  back.send({ t: "hello", proto: PROTO, have: 1 });
  await back.next("resume");
  assert.deepEqual(await back.next("in"), batch(1));
  assert.deepEqual(await back.next("in"), batch(2));
  back.send({ t: "leave" });
  assert.equal((await a.next("peer")).state, "back");
  assert.equal((await a.next("end")).reason, "forfeit");
  assert.deepEqual(readdirSync(host.dir), []);
});

test("a restarted process remembers the room and gives every returning player no result", options, async (t) => {
  const host = await fixture(t);
  const a = host.open("create");
  const wa = await a.next("welcome");
  a.send({ t: "hello", proto: PROTO });
  const b = host.open("join/" + wa.code);
  const wb = await b.next("welcome");
  b.send({ t: "hello", proto: PROTO });
  await a.next("peer"); await a.next("start"); await b.next("start");
  assert.deepEqual(readdirSync(host.dir), [wa.code + ".json"]);
  await host.restart();
  for (const { code, ticket } of [wa, wb]) {
    const p = host.open("room/" + code, { ticket });
    assert.deepEqual(await p.next("end"), { t: "end", reason: "server restarted", winner: -1 });
  }
  assert.deepEqual(readdirSync(host.dir), []);
});

test("an open room keeps its code and available seats across a restart", options, async (t) => {
  const host = await fixture(t);
  const a = host.open("create");
  const { ticket, code } = await a.next("welcome");
  a.send({ t: "hello", proto: PROTO, rules: { seats: 3 } });
  a.send({ t: "ping" });
  await a.next("pong");
  await host.restart();
  const back = host.open("room/" + code, { ticket });
  assert.equal((await back.next("welcome")).seats, 3);
  back.send({ t: "hello", proto: PROTO });
  const old = host.open("join/" + code);
  assert.equal((await old.next("error")).error, "update_needed");
  const b = host.open("join/" + code, { seats: 4 });
  assert.equal((await b.next("welcome")).seat, 1);
  b.socket.close();
  assert.equal((await back.next("peer")).state, "joined");
  assert.equal((await back.next("peer")).state, "left_lobby");
  const c = host.open("join/" + code, { seats: 3 });
  assert.equal((await c.next("welcome")).seat, 1);
});

test("disconnecting from quick match removes the waiting entry", options, async (t) => {
  const host = await fixture(t);
  const a = host.open("quick");
  await a.next("searching");
  a.send({ t: "cancel" });
  await a.closed;
  assert.equal((await (await host.http("/v1/status")).json()).searching, 0);
  assert.deepEqual(readdirSync(host.dir), []);
});
