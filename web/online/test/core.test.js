// Room and lobby logic with fake sockets and a fake clock: `node --test test/` from web/online (no dependencies).
import { test } from "node:test";
import assert from "node:assert/strict";
import { RoomCore, LobbyCore, LIMITS, PROTO, normalizeCode, sanitizeSeat, sanitizeRules, newCode, closeNote } from "../src/core.js";

function host() {
  const h = {
    t: 1000,
    alarm: null,
    saved: undefined,
    now: () => h.t,
    rand: Math.random,
    send: (ws, text) => ws.inbox.push(JSON.parse(text)),
    close: (ws, code, reason) => {
      ws.closed = { code, reason };
    },
    setAlarm: (ms) => {
      h.alarm = ms;
    },
    save: (meta) => {
      h.saved = meta;
    },
  };
  return h;
}

function sock(name) {
  return { name, inbox: [], closed: null, last(t) { return [...this.inbox].reverse().find((m) => !t || m.t === t); } };
}

const hello = (seat, extra = {}) => JSON.stringify({ t: "hello", proto: PROTO, seat, have: 0, ...extra });

function startedRoom() {
  const io = host();
  const room = new RoomCore(io);
  const a = sock("a");
  const b = sock("b");
  assert.equal(room.create(a, "K7Q2MX"), true);
  room.message(a, hello({ faction: "hackers", type: "human", label: "Human" }, { rules: { ruleset: "v1", seed: 42 } }));
  room.join(b);
  room.message(b, hello({ faction: "suits", type: "llm", label: "Local LLM", model: "qwen3:1.7b", api_key: "sk-secret" }));
  return { io, room, a, b };
}

test("codes: six characters from the unambiguous alphabet, normalised from what people type", () => {
  for (let i = 0; i < 200; i++) assert.match(newCode(), /^[23456789ABCDEFGHJKMNPQRSTUVWXYZ]{6}$/);
  assert.equal(normalizeCode("k7q-2mx"), "K7Q2MX");
  assert.equal(normalizeCode(" k7q 2mx "), "K7Q2MX");
  assert.equal(normalizeCode("K7Q2M"), "");
  assert.equal(normalizeCode("K7Q2M0"), ""); // 0 is not in the alphabet
});

test("seat summaries keep only the listed fields: a key or a URL never reaches the other player", () => {
  const s = sanitizeSeat({ faction: "suits", type: "remote_api", label: "Remote API model", model: "claude-sonnet-5-5",
    api_key: "sk-ant-secret", api_key_env: "ANTHROPIC_API_KEY", base_url: "http://10.0.0.5:8080/v1" });
  assert.deepEqual(Object.keys(s).sort(), ["faction", "label", "model", "type", "version"]);
  assert.ok(!JSON.stringify(s).includes("secret"));
  assert.ok(!JSON.stringify(s).includes("10.0.0.5"));
});

test("rules are clamped; v2 keeps friction and mechs, v1 drops them", () => {
  const r = sanitizeRules({ ruleset: "v1", seed: 7, speed: 100, input_delay: 0, friction: "high", mechs: true, map: "bad map!" });
  assert.equal(r.seed, 7);
  assert.equal(r.speed, 32);
  assert.equal(r.input_delay, 2);
  assert.equal(r.friction, undefined);
  assert.equal(r.map, "res://data/maps/district_one.json");
  const v2 = sanitizeRules({ ruleset: "v2", map: "district_two", friction: "low", mechs: true });
  assert.equal(v2.map, "district_two");
  assert.equal(v2.friction, "low");
  assert.equal(v2.mechs, true);
  assert.ok(Number.isInteger(v2.seed));
  const d = sanitizeRules({});
  assert.equal(d.ruleset, "v2");
  assert.equal(d.map, undefined);
});

test("create, join, start: both get the creator's rules and both seat summaries", () => {
  const { room, a, b, io } = startedRoom();
  assert.equal(a.inbox[0].t, "welcome");
  assert.equal(a.inbox[0].seat, 0);
  assert.equal(a.inbox[0].code, "K7Q2MX");
  assert.equal(a.inbox[0].expires_ms, LIMITS.CODE_TTL_MS);
  assert.equal(b.inbox[0].seat, 1);
  assert.ok(a.inbox.some((m) => m.t === "peer" && m.state === "joined"));
  const sa = a.last("start");
  const sb = b.last("start");
  assert.equal(sa.you, 0);
  assert.equal(sb.you, 1);
  assert.equal(sa.rules.seed, 42);
  assert.deepEqual(sa.rules, sb.rules);
  assert.equal(sa.seats[1].model, "qwen3:1.7b");
  assert.ok(!JSON.stringify(sa).includes("sk-secret"));
  assert.equal(room.room.state, "playing");
  assert.equal(io.saved.state, "playing");
});

test("input batches are relayed in order, duplicates dropped, gaps refused", () => {
  const { room, a, b } = startedRoom();
  room.message(a, JSON.stringify({ t: "in", n: 0, u: 5, c: [] }));
  room.message(a, JSON.stringify({ t: "in", n: 0, u: 5, c: [] })); // a resend
  room.message(a, JSON.stringify({ t: "in", n: 1, u: 7, c: [[6, { tool: "stop", units: [3] }]] }));
  const got = b.inbox.filter((m) => m.t === "in");
  assert.deepEqual(got.map((m) => m.n), [0, 1]);
  room.message(a, JSON.stringify({ t: "in", n: 5, u: 9, c: [] }));
  assert.equal(a.last("error").error, "gap");
});

test("a code nobody joins expires and frees its storage", () => {
  const io = host();
  const room = new RoomCore(io);
  const a = sock("a");
  room.create(a, "ABCDEF");
  room.message(a, hello({ faction: "hackers", type: "human" }, { rules: {} }));
  assert.equal(io.alarm, 1000 + LIMITS.CODE_TTL_MS);
  io.t = io.alarm;
  room.alarm();
  assert.equal(a.last("end").reason, "expired");
  assert.ok(a.closed);
  assert.equal(io.saved, null);
  assert.equal(io.alarm, null);
  assert.equal(room.live(), false);
  const late = sock("late");
  room.join(late);
  assert.equal(late.last("error").error, "no_such_code");
});

test("a dropped player who comes back within the window catches up on what they missed", () => {
  const { room, a, b } = startedRoom();
  room.message(a, JSON.stringify({ t: "in", n: 0, u: 5, c: [] }));
  room.closed(b);
  assert.equal(a.last("peer").state, "left");
  room.message(a, JSON.stringify({ t: "in", n: 1, u: 7, c: [] }));
  room.message(a, JSON.stringify({ t: "in", n: 2, u: 9, c: [] }));
  const ticket = b.inbox[0].ticket;
  const b2 = sock("b2");
  room.connect(b2, ticket);
  assert.equal(b2.inbox[0].t, "welcome");
  assert.equal(b2.inbox[0].state, "playing");
  assert.equal(a.last("peer").state, "back");
  room.message(b2, hello({}, { have: 1 }));
  assert.equal(b2.inbox[1].t, "resume");
  assert.deepEqual(b2.inbox.filter((m) => m.t === "in").map((m) => m.n), [1, 2]);
  const wrong = sock("x");
  room.connect(wrong, "not-a-ticket");
  assert.equal(wrong.last("error").error, "bad_ticket");
});

test("a dropped player who does not come back loses; the room is freed", () => {
  const { io, room, a, b } = startedRoom();
  room.closed(b);
  io.t += LIMITS.GRACE_MS - 1;
  room.message(a, JSON.stringify({ t: "ping", ts: 1 })); // a real client pings every 2 s
  room.alarm();
  assert.equal(room.live(), true);
  io.t += 1;
  room.alarm();
  const end = a.last("end");
  assert.equal(end.reason, "disconnect");
  assert.equal(end.winner, 0);
  assert.equal(io.saved, null);
  assert.equal(io.alarm, null);
});

test("a silent connection counts as dropped", () => {
  const { io, room, a, b } = startedRoom();
  io.t += LIMITS.SILENCE_MS - 1000;
  room.message(a, JSON.stringify({ t: "ping", ts: 1 }));
  io.t += 1000;
  room.alarm();
  assert.ok(b.closed);
  assert.equal(a.last("peer").state, "left");
  io.t += LIMITS.GRACE_MS;
  room.message(a, JSON.stringify({ t: "ping", ts: 2 }));
  room.alarm();
  assert.equal(a.last("end").reason, "disconnect");
});

test("leaving forfeits; both matching end reports finish the match", () => {
  const one = startedRoom();
  one.room.message(one.b, JSON.stringify({ t: "leave" }));
  assert.equal(one.a.last("end").reason, "forfeit");
  assert.equal(one.a.last("end").winner, 0);
  const two = startedRoom();
  two.room.message(two.a, JSON.stringify({ t: "over", tick: 9000, winner: 1, hash: "abc" }));
  assert.equal(two.room.live(), true);
  two.room.message(two.b, JSON.stringify({ t: "over", tick: 9000, winner: 1, hash: "abc" }));
  assert.equal(two.a.last("end").reason, "finished");
  assert.equal(two.a.last("end").agree, true);
  assert.equal(two.io.saved, null);
  const three = startedRoom();
  three.room.message(three.a, JSON.stringify({ t: "over", tick: 9000, winner: 1, hash: "abc" }));
  three.room.message(three.b, JSON.stringify({ t: "over", tick: 9000, winner: 0, hash: "def" }));
  assert.equal(three.a.last("end").reason, "desync");
});

test("one end report and then silence still ends the match", () => {
  const { io, room, a, b } = startedRoom();
  room.message(a, JSON.stringify({ t: "over", tick: 500, winner: 0, hash: "h" }));
  io.t += LIMITS.OVER_WAIT_MS;
  room.alarm();
  assert.equal(b.last("end").reason, "finished");
  assert.equal(b.last("end").winner, 0);
});

test("the creator leaving the lobby cancels the code; the joiner leaving frees the seat", () => {
  const io = host();
  const room = new RoomCore(io);
  const a = sock("a");
  room.create(a, "ABCDEF");
  room.message(a, hello({ faction: "hackers", type: "human" }, { rules: {} }));
  const b = sock("b");
  room.join(b);
  room.closed(b);
  assert.equal(a.last("peer").state, "left_lobby");
  const c = sock("c");
  room.join(c);
  assert.equal(c.inbox[0].t, "welcome");
  room.message(c, hello({ faction: "suits", type: "scripted" }));
  assert.equal(c.last("start").you, 1);
  const io2 = host();
  const r2 = new RoomCore(io2);
  const d = sock("d");
  r2.create(d, "ZZZZZZ");
  r2.closed(d);
  assert.equal(r2.live(), false);
  assert.equal(io2.saved, null);
});

/** A started room of n seats: { io, room, s: [sockets] }. */
function room_of(n, rules = {}) {
  const io = host();
  const room = new RoomCore(io);
  const s = [..."abcd"].slice(0, n).map(sock);
  room.create(s[0], "K7Q2MX");
  room.message(s[0], hello({ faction: "hackers", type: "human" }, { rules: { ruleset: "v2", seats: n, ...rules } }));
  for (const x of s.slice(1)) {
    room.join(x, 4);
    room.message(x, hello({ faction: "suits", type: "scripted" }));
  }
  return { io, room, s };
}
const batch = (n, u, c = []) => JSON.stringify({ t: "in", n, u, c });
const ins = (ws) => ws.inbox.filter((m) => m.t === "in");

test("rules: three and four seats and 2v2 are v2 only", () => {
  assert.equal(sanitizeRules({ seats: 4, teams: "2v2" }).teams, "2v2");
  assert.equal(sanitizeRules({ seats: 3, teams: "2v2" }).teams, undefined);
  assert.equal(sanitizeRules({ seats: 5 }).seats, undefined);
  assert.equal(sanitizeRules({ ruleset: "v1", seats: 4 }).seats, undefined);
});

test("four seats: it starts when all are in, and every batch goes to the others with its sender", () => {
  const { room, s } = room_of(4, { teams: "2v2" });
  assert.deepEqual(s.map((x) => x.last("start").you), [0, 1, 2, 3]);
  assert.equal(s[3].last("start").rules.teams, "2v2");
  assert.equal(s[0].last("start").seats.length, 4);
  assert.equal(s[1].inbox[0].filled, 2);
  room.message(s[2], batch(0, 5, [[3, { tool: "stop", units: [1] }]]));
  assert.deepEqual([0, 1, 3].map((i) => ins(s[i]).map((m) => [m.s, m.n])), [[[2, 0]], [[2, 0]], [[2, 0]]]);
  assert.equal(ins(s[2]).length, 0);
  const late = sock("late");
  room.join(late, 4);
  assert.equal(late.last("error").error, "match_full");
});

test("three seats: the lobby keeps the code open until the last seat, and a joiner may leave it", () => {
  const io = host();
  const room = new RoomCore(io);
  const [a, b, c, d] = ["a", "b", "c", "d"].map(sock);
  room.create(a, "ABCDEF");
  room.message(a, hello({ faction: "hackers", type: "human" }, { rules: { seats: 3 } }));
  room.join(b, 4);
  room.message(b, hello({ faction: "suits", type: "human" }));
  assert.equal(a.last("start"), undefined);
  room.message(b, JSON.stringify({ t: "leave" }));
  assert.equal(a.last("peer").state, "left_lobby");
  assert.equal(room.live(), true);
  for (const x of [c, d]) {
    room.join(x, 4);
    room.message(x, hello({ faction: "suits", type: "human" }));
  }
  assert.deepEqual([c, d].map((x) => x.last("start").you), [1, 2]);
});

test("four seats: whoever leaves surrenders at the first tick they had not promised, and the others play on", () => {
  const { room, s } = room_of(4);
  room.message(s[1], batch(0, 40));
  room.message(s[1], JSON.stringify({ t: "leave" }));
  assert.equal(room.live(), true);
  const last = ins(s[0]).at(-1);
  assert.deepEqual([last.s, last.n, last.c], [1, 1, [[41, { tool: "surrender" }]]]);
  assert.ok(last.u > 1000000);
  assert.equal(s[3].last("peer").state, "gone");
  const again = sock("again");
  room.connect(again, s[1].inbox[0].ticket);
  assert.equal(again.last("error").error, "match_over");
  // the three who stayed report the same end
  for (const i of [0, 2]) room.message(s[i], JSON.stringify({ t: "over", tick: 900, winner: 2, hash: "h" }));
  assert.equal(room.live(), true);
  room.message(s[3], JSON.stringify({ t: "over", tick: 900, winner: 2, hash: "h" }));
  assert.deepEqual([s[0].last("end").reason, s[0].last("end").winner, s[0].last("end").agree], ["finished", 2, true]);
});

test("three seats: a dropped player catches up on both others, or is out after the wait", () => {
  const { io, room, s } = room_of(3);
  room.message(s[0], batch(0, 5));
  room.message(s[1], batch(0, 5));
  room.closed(s[2]);
  assert.equal(s[0].last("peer").state, "left");
  room.message(s[0], batch(1, 9));
  const back = sock("back");
  room.connect(back, s[2].inbox[0].ticket);
  room.message(back, hello({}, { have: { 0: 1, 1: 1 } }));
  assert.deepEqual(ins(back).map((m) => [m.s, m.n]), [[0, 1]]);
  room.closed(back);
  io.t += LIMITS.GRACE_MS;
  for (const i of [0, 1]) room.message(s[i], JSON.stringify({ t: "ping", ts: 1 }));
  room.alarm();
  assert.equal(room.live(), true);
  assert.deepEqual(ins(s[1]).at(-1).c, [[0, { tool: "surrender" }]]);
  room.message(s[0], JSON.stringify({ t: "leave" }));
  room.message(s[1], JSON.stringify({ t: "over", tick: 60, winner: 1, hash: "h" }));
  assert.equal(s[1].last("end").reason, "finished");
  const all = room_of(3);
  for (const x of all.s) all.room.closed(x);
  assert.equal(all.room.live(), true, "one fault on the way can drop all of them: they have their time to come back");
  all.io.t += LIMITS.GRACE_MS;
  all.room.alarm();
  assert.equal(all.room.live(), false);
});

test("three seats: nothing reaches a returning player before their hello, so no batch is skipped", () => {
  const { room, s } = room_of(3);
  const tickets = s.map((x) => x.inbox[0].ticket);
  room.message(s[2], batch(0, 5));
  room.closed(s[1]);
  room.message(s[2], batch(1, 9));
  room.closed(s[2]);
  const [b, c] = [sock("b2"), sock("c2")];
  room.connect(b, tickets[1]);
  room.connect(c, tickets[2]);
  room.message(c, batch(2, 12)); // resent before b has said what it is missing
  room.message(c, hello({}, { have: {} }));
  assert.deepEqual(ins(b), []);
  room.message(b, hello({}, { have: { 0: 0, 2: 1 } }));
  assert.deepEqual(ins(b).map((m) => m.n), [1, 2]);
  assert.deepEqual([b.last("resume").away, b.last("resume").peer_away], [[], false]);
  room.message(c, batch(3, 14));
  assert.deepEqual(ins(b).map((m) => m.n), [1, 2, 3]);
});

test("three seats: the last player keeps their time to come back when the others leave", () => {
  const { room, s } = room_of(3);
  room.message(s[0], JSON.stringify({ t: "leave" }));
  room.closed(s[2]);
  room.message(s[1], JSON.stringify({ t: "leave" }));
  assert.equal(room.live(), true);
  const back = sock("back");
  room.connect(back, s[2].inbox[0].ticket);
  room.message(back, hello({}, { have: {} }));
  assert.equal(ins(back).filter((m) => m.c.length === 1 && m.c[0][1].tool === "surrender").length, 2);
  room.message(back, JSON.stringify({ t: "over", tick: 60, winner: 2, hash: "h" }));
  assert.deepEqual([back.last("end").reason, back.last("end").winner], ["finished", 2]);
});

test("three seats: one voice does not end the match for the others; two of three do", () => {
  const { io, room, s } = room_of(3);
  const over = (i, winner) => room.message(s[i], JSON.stringify({ t: "over", tick: 900, winner, hash: "h" }));
  const wait = () => {
    io.t += LIMITS.OVER_WAIT_MS;
    for (const x of s) room.message(x, JSON.stringify({ t: "ping", ts: 1 }));
    room.alarm();
  };
  over(0, 0);
  wait();
  assert.equal(room.live(), true);
  over(0, 1);
  over(1, 1);
  wait();
  assert.deepEqual([s[2].last("end").reason, s[2].last("end").winner, s[2].last("end").agree], ["finished", 1, false]);
  const lobby = new RoomCore(host());
  const a = sock("a");
  lobby.create(a, "K7Q2MX");
  lobby.message(a, JSON.stringify({ t: "desync", tick: 1 }));
  assert.equal(lobby.live(), true);
});

test("four seats: different ends are a desync", () => {
  const { room, s } = room_of(4);
  s.forEach((x, i) => room.message(x, JSON.stringify({ t: "over", tick: 900, winner: 2, hash: i === 3 ? "x" : "h" })));
  assert.equal(s[0].last("end").reason, "desync");
});

test("four seats: a game from before them is told at the door to update; the seat stays free and nobody else hears of it", () => {
  const io = host();
  const room = new RoomCore(io);
  const [a, old, b] = [sock("a"), sock("old"), sock("b")];
  room.create(a, "ABC234");
  room.message(a, hello({ faction: "hackers", type: "human" }, { rules: { seats: 4 } }));
  const before = a.inbox.length;
  room.join(old); // says nothing about seats, as the games before three and four
  assert.equal(old.last("error").error, "update_needed");
  assert.match(old.last("error").message, /4 players.*Update the game/);
  assert.match(JSON.parse(old.closed.reason).message, /4 players.*Update the game/); // all that Godot is sure to read
  assert.equal(a.inbox.length, before);
  room.join(b, 4);
  assert.equal(b.last("welcome").seat, 1);
  const two = new RoomCore(host());
  const [c, d] = [sock("c"), sock("d")];
  two.create(c, "ABC235");
  two.message(c, hello({ faction: "hackers", type: "human" }, { rules: {} }));
  two.join(d); // a match of two is open to them as ever
  assert.equal(d.last("welcome").seat, 1);
});

test("a protocol mismatch is refused with a message", () => {
  const io = host();
  const room = new RoomCore(io);
  const a = sock("a");
  room.create(a, "ABCDEF");
  room.message(a, JSON.stringify({ t: "hello", proto: PROTO + 1, seat: {} }));
  assert.equal(a.last("error").error, "protocol");
});

test("a room restored from storage mid-match (memory lost) ends instead of hanging", () => {
  const { io, room } = startedRoom();
  const meta = io.saved;
  const io2 = host();
  const fresh = new RoomCore(io2);
  fresh.load(meta);
  const [a, b, again] = [sock("a"), sock("b"), sock("again")];
  fresh.connect(b, meta.seats[1].ticket);
  assert.deepEqual([b.last("end").reason, b.last("end").winner], ["server restarted", -1]);
  assert.deepEqual(JSON.parse(b.closed.reason), { t: "end", reason: "server restarted", winner: -1 }); // Godot reads it here
  fresh.alarm(); // the alarm from before the restart does not take the room from the one who is still on the way
  fresh.connect(a, meta.seats[0].ticket);
  assert.deepEqual([a.last("end").reason, a.last("end").winner], ["server restarted", -1]);
  assert.equal(fresh.live(), false);
  assert.equal(io2.saved, null);
  fresh.connect(again, meta.seats[1].ticket); // whoever asks once more hears the same
  assert.equal(again.last("end").reason, "server restarted");
  assert.ok(room);
});

test("a player who comes back after the end is told how it ended, not that they lost", () => {
  const { room, a, b } = startedRoom();
  const ticket = b.last("welcome").ticket;
  room.closed(b);
  room.message(a, JSON.stringify({ t: "over", tick: 900, winner: 1, hash: "abc" }));
  room.end("finished", 1, { tick: 900 });
  const back = sock("back");
  room.connect(back, ticket);
  assert.deepEqual([back.last("end").reason, back.last("end").winner], ["finished", 1]);
});

test("the close reason carries the sentence, cut to its first one, and never more than 123 bytes", () => {
  const long = "Nobody else is looking for a match right now. Try again later, or share a match code with a friend of yours.";
  assert.equal(JSON.parse(closeNote({ t: "error", error: "x", message: "Update the game." })).message, "Update the game.");
  assert.equal(JSON.parse(closeNote({ t: "error", error: "no_opponent", message: long })).message, "Nobody else is looking for a match right now.");
  assert.equal(JSON.parse(closeNote({ t: "error", error: "x", message: "ä".repeat(200) })).message, undefined);
});

test("quick match pairs the first two in the queue and lets one cancel", async () => {
  const io = host();
  const made = [];
  const rooms = {};
  const lobby = new LobbyCore(io, async (rules) => {
    const code = "QQQQQ" + made.length;
    const r = new RoomCore(host());
    rooms[code] = r;
    made.push(rules);
    return { code, tickets: r.prepare(code, rules) };
  });
  const a = sock("a");
  const b = sock("b");
  const c = sock("c");
  await lobby.join(a);
  assert.equal(a.last("searching").waiting, 0);
  assert.equal(lobby.count(), 1);
  lobby.message(a, JSON.stringify({ t: "cancel" }));
  assert.equal(lobby.count(), 0);
  await lobby.join(b);
  await lobby.join(c);
  const mb = b.last("matched");
  const mc = c.last("matched");
  assert.equal(mb.code, mc.code);
  assert.equal(mb.seat, 0);
  assert.equal(mc.seat, 1);
  assert.equal(lobby.count(), 0);
  assert.equal(made[0].ruleset, "v2");
  assert.equal(made[0].map, undefined);
  const room = rooms[mb.code];
  const sb = sock("sb");
  const sc = sock("sc");
  room.connect(sb, mb.ticket);
  room.connect(sc, mc.ticket);
  room.message(sb, hello({ faction: "hackers", type: "human" }));
  room.message(sc, hello({ faction: "suits", type: "human" }));
  assert.equal(sb.last("start").rules.ruleset, "v2");
  assert.equal(sb.last("start").rules.map, undefined); // the client fills the v2 default map
  assert.deepEqual(sb.last("start").rules, sc.last("start").rules);
});

test("quick match gives up after the maximum wait", async () => {
  const io = host();
  const lobby = new LobbyCore(io, async () => null);
  const a = sock("a");
  await lobby.join(a);
  io.t += LIMITS.QUICK_MAX_WAIT_MS;
  lobby.alarm();
  assert.equal(a.last("error").error, "no_opponent");
  assert.equal(lobby.count(), 0);
  assert.equal(io.alarm, null);
});

test("a prepared quick-match room nobody connects to expires", () => {
  const io = host();
  const room = new RoomCore(io);
  room.prepare("ABCDEF", {});
  io.t += LIMITS.PREPARED_TTL_MS;
  room.alarm();
  assert.equal(room.live(), false);
  assert.equal(io.saved, null);
});
