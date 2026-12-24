// Match server logic for online matches (docs/online.md, #74). No Cloudflare APIs here: worker.js wires these
// classes to Durable Objects and WebSockets, and test/core.test.js drives them with fake sockets and a fake clock.
//
// The server never runs the game. It pairs two players, hands each the match rules and the other's seat summary,
// relays each player's input batches to the other in order, keeps them so a player who drops can catch up, and
// ends the match: both report the same result, a player leaves, a dropped player does not come back in time, or a
// code is never used. It never sees model calls, keys or traces: clients send only orders and state hashes.
//
// A code match may have 3 or 4 seats (rules.seats, docs/online.md "Three and four"). Then a batch is relayed with its
// sender's seat ("s"), and a player who leaves for good does not end the match: the server adds a surrender to that
// seat's batches, at the first tick it had not promised yet, so every game takes it out at the same moment. Rooms of
// two send exactly the messages they always did, so older games keep working.

export const PROTO = 1;

export const LIMITS = {
  CODE_TTL_MS: 10 * 60 * 1000,      // an unused match code
  PREPARED_TTL_MS: 60 * 1000,       // a quick-match room both players must connect to
  GRACE_MS: 30 * 1000,              // a dropped player's window to reconnect
  SILENCE_MS: 20 * 1000,            // a connected player who sends nothing (clients ping every 2 s) counts as dropped
  OVER_WAIT_MS: 15 * 1000,          // after one player reports the end, how long to wait for the other's report
  MAX_MATCH_MS: 4 * 60 * 60 * 1000, // hard cap on a room's life once it starts
  TICK_MS: 5 * 1000,                // alarm interval while a match runs
  MAX_MSG_BYTES: 64 * 1024,
  MAX_LOG: 200000,                  // input batches kept per player (a 60-minute match sends about 36,000)
  QUICK_MAX_WAIT_MS: 10 * 60 * 1000,
};

export const CODE_ALPHABET = "23456789ABCDEFGHJKMNPQRSTUVWXYZ"; // no 0/O, 1/I/L
export const CODE_LEN = 6;

export const V1_DEFAULT_MAP = "res://data/maps/district_one.json";

// Depth (v2) is what players get unless they pick Rush (v1). v2 has no map here: the client fills in the v2 default map.
export const DEFAULT_RULES = {
  ruleset: "v2",
  max_ticks: 72000,
  speed: 1,
  input_delay: 5,
};

const SEAT_TYPES = ["human", "scripted", "llm", "remote_api", "profile"];
const FACTIONS = ["hackers", "suits"];
const FOREVER = 1000000000; // the tick up to which a seat that is gone has promised everything

export function newCode(rand = Math.random) {
  let s = "";
  for (let i = 0; i < CODE_LEN; i++) s += CODE_ALPHABET[Math.floor(rand() * CODE_ALPHABET.length)];
  return s;
}

/** "k7q-2mx" -> "K7Q2MX"; "" when it cannot be a code. */
export function normalizeCode(raw) {
  const c = String(raw || "").toUpperCase().replace(/[^A-Z0-9]/g, "");
  if (c.length !== CODE_LEN) return "";
  for (const ch of c) if (!CODE_ALPHABET.includes(ch)) return "";
  return c;
}

export function newTicket(rand = Math.random) {
  let s = "";
  for (let i = 0; i < 24; i++) s += "0123456789abcdef"[Math.floor(rand() * 16)];
  return s;
}

function str(v, max) {
  return typeof v === "string" ? v.slice(0, max) : "";
}

function num(v, lo, hi, dflt) {
  const n = Number(v);
  return Number.isFinite(n) ? Math.min(hi, Math.max(lo, n)) : dflt;
}

/** The match rules a creator may set, clamped; quick match uses DEFAULT_RULES with a random seed. */
export function sanitizeRules(r, rand = Math.random) {
  const src = r && typeof r === "object" ? r : {};
  const out = { ...DEFAULT_RULES };
  if (src.ruleset === "v1" || src.ruleset === "v2") out.ruleset = src.ruleset;
  const map = str(src.map, 120);
  if (/^[A-Za-z0-9_./:-]+$/.test(map)) out.map = map;
  else if (out.ruleset === "v1") out.map = V1_DEFAULT_MAP;
  out.seed = Number.isInteger(src.seed) && src.seed >= 0 && src.seed <= 999999 ? src.seed : Math.floor(rand() * 100000);
  out.max_ticks = Math.round(num(src.max_ticks, 1000, 144000, DEFAULT_RULES.max_ticks));
  out.speed = num(src.speed, 0.25, 32, DEFAULT_RULES.speed);
  out.input_delay = Math.round(num(src.input_delay, 2, 40, DEFAULT_RULES.input_delay));
  if (out.ruleset === "v2") {
    if (["low", "medium", "high"].includes(src.friction)) out.friction = src.friction;
    if (src.mechs === true) out.mechs = true;
    if (src.seats === 3 || src.seats === 4) out.seats = src.seats;
    if (out.seats === 4 && src.teams === "2v2") out.teams = "2v2";
  }
  return out;
}

/** What one player tells the other about their seat. Anything not listed here is dropped (keys never pass). */
export function sanitizeSeat(s) {
  const src = s && typeof s === "object" ? s : {};
  return {
    faction: FACTIONS.includes(src.faction) ? src.faction : "hackers",
    type: SEAT_TYPES.includes(src.type) ? src.type : "human",
    label: str(src.label, 60),
    model: str(src.model, 80),
    version: str(src.version, 40),
  };
}

/**
 * The last message again, compact, as the WebSocket close reason (at most 123 bytes). Some clients (Godot's
 * WebSocketPeer) drop frames still queued when the close arrives, so the game reads its result from here too. A message
 * that is too long for it is cut to its first sentence, or left out.
 */
export function closeNote(obj) {
  const short = String(obj.message ?? "").match(/^.*?[.?!](?=\s|$)/)?.[0];
  for (const o of [obj, { ...obj, message: short }, { t: obj.t, error: obj.error, reason: obj.reason }]) {
    const t = JSON.stringify(o);
    if (new TextEncoder().encode(t).length <= 123) return t;
  }
  return JSON.stringify({ t: obj.t });
}

/** What a player is told whose match was lost with the memory of the server. Older games show the reason as it stands. */
const RESTARTED = "server restarted";

function seat() {
  return { ticket: "", ws: null, info: null, log: [], away_since: 0, last_seen: 0, over: null, used: false, upto: -1, gone: false, ready: false };
}

/**
 * One match room, keyed by its code. `io` is what the host gives it:
 *   now() -> ms, send(ws, text), close(ws, code, reason), setAlarm(ms | null), save(meta | null), rand() -> [0, 1)
 */
export class RoomCore {
  constructor(io) {
    this.io = io;
    this.room = null;
  }

  /** Restore what save() stored. A running match whose input logs were lost cannot continue: it ends at once. */
  load(meta) {
    if (!meta) return;
    this.room = {
      code: meta.code, mode: meta.mode, state: meta.state, created: meta.created, expires: meta.expires,
      started: meta.started || 0, rules: meta.rules, over_deadline: 0, lost: meta.state === "playing",
      seats: meta.seats.map((m) => ({ ...seat(), ticket: m.ticket, info: m.info, used: m.used })),
    };
  }

  meta() {
    const r = this.room;
    return {
      code: r.code, mode: r.mode, state: r.state, created: r.created, expires: r.expires, started: r.started,
      rules: r.rules, seats: r.seats.map((s) => ({ ticket: s.ticket, info: s.info, used: s.used })),
    };
  }

  live() {
    return this.room !== null && this.room.state !== "ended";
  }

  /** More than two seats: batches carry their sender, and the match outlives a player who leaves. */
  many() {
    return this.room.seats.length > 2;
  }

  _others(i) {
    return this.room.seats.map((_, k) => k).filter((k) => k !== i);
  }

  _tell(i, obj) {
    for (const k of this._others(i)) this._send(k, this.many() ? { ...obj, seat: i, ...this._filled() } : obj);
  }

  _filled() {
    return { seats: this.room.seats.length, filled: this.room.seats.filter((s) => s.used).length };
  }

  _new(code, mode, rules, ttl) {
    const now = this.io.now();
    this.room = {
      code, mode, state: "open", created: now, expires: now + ttl, started: 0, rules, over_deadline: 0, lost: false,
      seats: [seat(), seat()],
    };
    for (const s of this.room.seats) s.ticket = newTicket(this.io.rand);
  }

  /** Match code: the creator connects. Returns false when the code is taken (the worker picks another). */
  create(ws, code) {
    if (this.live()) return false;
    this._new(code, "code", null, LIMITS.CODE_TTL_MS);
    this._attach(ws, 0);
    this._persist();
    return true;
  }

  /** Quick match: the lobby made a room for two queued players. Returns their tickets, or null if the code is taken. */
  prepare(code, rules) {
    if (this.live()) return null;
    this._new(code, "quick", sanitizeRules(rules, this.io.rand), LIMITS.PREPARED_TTL_MS);
    this._persist();
    return this.room.seats.map((s) => s.ticket);
  }

  /**
   * Match code: another player joins, in the first free seat. `can` is how many seats their game can play. Games from
   * before matches of three and four do not say it: they are told at the door, because once such a match began with
   * them it would end for everybody.
   */
  join(ws, can = 2) {
    const r = this.room;
    if (!this.live() || r.lost) return this._refuse(ws, "no_such_code", "No match with that code. Codes expire 10 minutes after they are made.");
    if (r.seats.length > can) return this._refuse(ws, "update_needed", `This match is for ${r.seats.length} players. Update the game to join it.`);
    const free = r.seats.findIndex((s, i) => i > 0 && !s.used);
    if (r.mode !== "code" || r.state !== "open" || free < 0) return this._refuse(ws, "match_full", this.many() ? "That match has all its players." : "That match already has two players.");
    this._attach(ws, free);
    this._tell(free, { t: "peer", state: "joined" });
    this._persist();
  }

  /** A first connection with a quick-match ticket, or a reconnection with any seat's ticket. */
  connect(ws, ticket) {
    const r = this.room;
    const i = r ? r.seats.findIndex((s) => s.ticket !== "" && s.ticket === ticket) : -1;
    if (r && r.last && r.started && i >= 0) return this._goodbye(ws, r.last); // it ended while this player was finding the way back
    if (!this.live()) return this._refuse(ws, "match_over", "This match is over.");
    if (r.lost && i >= 0) {
      // the server came back without the orders of this match: nobody wins, and everybody who returns is told so
      this._goodbye(ws, { t: "end", reason: RESTARTED, winner: -1 });
      r.seats[i].told = true;
      if (r.seats.every((s) => s.told || !s.used)) this.end(RESTARTED, -1);
      return;
    }
    if (i < 0) return this._refuse(ws, "bad_ticket", "This seat is not yours.");
    const s = r.seats[i];
    if (s.gone) return this._refuse(ws, "match_over", "You are out of this match: you left it, or were away for too long.");
    if (s.ws && s.ws !== ws) this.io.close(s.ws, 4000, "replaced");
    const was_away = s.away_since > 0;
    this._attach(ws, i);
    if (r.state === "playing" && was_away) this._tell(i, { t: "peer", state: "back" });
    this._persist();
  }

  _attach(ws, i) {
    const r = this.room;
    const s = r.seats[i];
    s.ws = ws;
    s.ready = false; // until its hello says what it already has, so that nothing reaches it out of order
    s.used = true;
    s.away_since = 0;
    s.last_seen = this.io.now();
    this._send(i, {
      t: "welcome", proto: PROTO, seat: i, code: r.code, mode: r.mode, ticket: s.ticket, state: r.state,
      got: s.log.length, expires_ms: r.state === "open" ? Math.max(0, r.expires - this.io.now()) : 0,
      peer: this._others(i).every((k) => r.seats[k].used), grace_ms: LIMITS.GRACE_MS, ...(this.many() ? this._filled() : {}),
    });
    this._schedule();
  }

  _goodbye(ws, end) {
    this.io.send(ws, JSON.stringify(end));
    this.io.close(ws, 1000, closeNote(end));
  }

  _refuse(ws, error, message) {
    this.io.send(ws, JSON.stringify({ t: "error", error, message }));
    this.io.close(ws, 4001, closeNote({ t: "error", error, message }));
  }

  seatOf(ws) {
    if (!this.room) return -1;
    return this.room.seats.findIndex((s) => s.ws === ws);
  }

  message(ws, text) {
    const i = this.seatOf(ws);
    if (i < 0 || !this.live()) return;
    const r = this.room;
    const s = r.seats[i];
    s.last_seen = this.io.now();
    if (typeof text !== "string" || text.length > LIMITS.MAX_MSG_BYTES) {
      return this._refuse(ws, "bad_message", "Message too large.");
    }
    let m;
    try {
      m = JSON.parse(text);
    } catch {
      return;
    }
    if (!m || typeof m !== "object") return;
    switch (m.t) {
      case "hello":
        return this._hello(i, m);
      case "in":
        return this._input(i, m, text);
      case "over":
        return this._over(i, m);
      case "leave":
        if (r.state === "playing") return this.many() ? this._drop(i) : this.end("forfeit", 1 - i, { by: i });
        if (this.many() && i > 0) return this.closed(ws);
        return this.end("cancelled", -1, { by: i });
      case "desync":
        if (r.state !== "playing") return;
        return this.end("desync", -1, { by: i, tick: Number(m.tick) || 0 });
      case "ping":
        return this._send(i, { t: "pong", ts: m.ts ?? 0 });
      default:
        return;
    }
  }

  _hello(i, m) {
    const r = this.room;
    if (m.proto !== PROTO) {
      return this._refuse(r.seats[i].ws, "protocol", "The other copy of the game speaks a different online protocol: update both to the same version.");
    }
    const s = r.seats[i];
    s.ready = true;
    if (r.state === "open") {
      s.info = sanitizeSeat(m.seat);
      if (i === 0 && r.mode === "code" && r.rules === null) {
        r.rules = sanitizeRules(m.rules, this.io.rand);
        while (r.seats.length < (r.rules.seats || 2)) r.seats.push({ ...seat(), ticket: newTicket(this.io.rand) });
      }
      if (r.seats.every((x) => x.info !== null && x.ws !== null) && r.rules !== null) this._start();
      else this._persist();
      return;
    }
    if (r.state === "playing") {
      // A reconnect: replay what the other player sent since this client last heard from them.
      const have = (k) => Math.max(0, Math.floor(Number(this.many() ? (m.have || {})[k] : m.have) || 0));
      const others = this._others(i);
      const away = others.filter((k) => r.seats[k].away_since > 0);
      this._send(i, { t: "resume", rules: r.rules, seats: r.seats.map((x) => x.info), you: i, peer_away: away.length > 0, ...(this.many() ? { away } : {}) });
      for (const k of others) for (const t of r.seats[k].log.slice(have(k))) this.io.send(s.ws, t);
    }
  }

  _start() {
    const r = this.room;
    const now = this.io.now();
    r.state = "playing";
    r.started = now;
    r.expires = now + LIMITS.MAX_MATCH_MS;
    for (const s of r.seats) s.last_seen = now;
    for (let i = 0; i < r.seats.length; i++) {
      this._send(i, { t: "start", code: r.code, mode: r.mode, rules: r.rules, seats: r.seats.map((x) => x.info), you: i });
    }
    this._persist();
    this._schedule();
  }

  _input(i, m, text) {
    const r = this.room;
    if (r.state !== "playing") return;
    const s = r.seats[i];
    const n = Number(m.n);
    if (!Number.isInteger(n) || n < s.log.length) return; // a resend the server already has
    if (n > s.log.length) return this._refuse(s.ws, "gap", "Input out of order.");
    if (s.log.length >= LIMITS.MAX_LOG) return this.end("aborted", -1, { detail: "too_long" });
    this._relay(i, this.many() ? JSON.stringify({ ...m, s: i }) : text, Number(m.u));
  }

  _relay(i, text, upto) {
    const s = this.room.seats[i];
    s.log.push(text);
    if (Number.isFinite(upto)) s.upto = Math.max(s.upto, upto);
    for (const x of this._others(i).map((k) => this.room.seats[k])) if (x.ws && x.ready) this.io.send(x.ws, text);
  }

  /** A player of three or four is gone for good: their side gives up at the first tick they had not promised. */
  _drop(i) {
    const s = this.room.seats[i];
    if (s.gone) return;
    s.gone = true;
    s.away_since = 0;
    if (s.ws) this.io.close(s.ws, 1000, closeNote({ t: "end", reason: "forfeit", winner: -1 }));
    s.ws = null;
    this._relay(i, JSON.stringify({ t: "in", n: s.log.length, s: i, u: FOREVER, c: [[s.upto + 1, { tool: "surrender" }]] }), FOREVER);
    this._tell(i, { t: "peer", state: "gone" });
    if (this.room.seats.every((x) => x.gone)) return this.end("aborted", -1, { detail: "all_left" });
    this._settle();
    if (this.live()) this._schedule();
  }

  /** Three or four: who counts for the end of the match. Whoever is away and has not reported it does not. */
  _in_room() {
    return this.room.seats.filter((s) => !s.gone && !(s.away_since > 0 && !s.over));
  }

  /** Ends the match once every player still in the room has reported the end. */
  _settle() {
    const in_room = this._in_room();
    const said = in_room.map((s) => s.over);
    if (in_room.length === 0 || said.some((o) => o === null)) return;
    const a = said[0];
    if (said.every((o) => o.tick === a.tick && o.winner === a.winner && o.hash === a.hash)) {
      return this.end("finished", a.winner, { tick: a.tick, hash: a.hash, agree: said.length > 1 });
    }
    return this.end("desync", -1, { reports: said });
  }

  /** Three or four, and somebody still has not reported the end: what more than half of them say counts, one voice does not. */
  _majority() {
    const in_room = this._in_room();
    const groups = new Map();
    for (const { over } of in_room) if (over) groups.set(JSON.stringify(over), (groups.get(JSON.stringify(over)) || 0) + 1);
    const [key, n] = [...groups].sort((x, y) => y[1] - x[1])[0] || ["", 0];
    if (n * 2 > in_room.length || (n > 0 && in_room.length <= 2)) {
      const o = JSON.parse(key);
      return this.end("finished", o.winner, { tick: o.tick, hash: o.hash, agree: false });
    }
    this.room.over_deadline = this.io.now() + LIMITS.OVER_WAIT_MS;
  }

  _over(i, m) {
    const r = this.room;
    if (r.state !== "playing") return;
    r.seats[i].over = { tick: Number(m.tick) || 0, winner: Number.isInteger(m.winner) ? m.winner : -1, hash: str(m.hash, 32) };
    if (this.many()) {
      this._settle();
      if (!this.live()) return;
      r.over_deadline ||= this.io.now() + LIMITS.OVER_WAIT_MS;
      return this._schedule();
    }
    const a = r.seats[0].over;
    const b = r.seats[1].over;
    if (a && b) {
      if (a.tick === b.tick && a.winner === b.winner && a.hash === b.hash) {
        return this.end("finished", a.winner, { tick: a.tick, hash: a.hash, agree: true });
      }
      return this.end("desync", -1, { reports: [a, b] });
    }
    r.over_deadline = this.io.now() + LIMITS.OVER_WAIT_MS;
    this._schedule();
  }

  closed(ws) {
    const i = this.seatOf(ws);
    if (i < 0 || !this.live()) return;
    const r = this.room;
    const s = r.seats[i];
    s.ws = null;
    if (r.state === "open") {
      if (r.mode === "code" && i > 0) {
        r.seats[i] = seat(); // a joiner left the lobby: the seat is free again
        r.seats[i].ticket = newTicket(this.io.rand);
        this._tell(i, { t: "peer", state: "left_lobby" });
        this._persist();
        return;
      }
      return this.end("cancelled", -1, { by: i });
    }
    if (s.over) return this._schedule(); // finished on its side; the over-wait decides
    s.away_since = this.io.now();
    if (this.many()) {
      this._tell(i, { t: "peer", state: "left", grace_ms: LIMITS.GRACE_MS });
      this._settle();
      if (this.live()) this._schedule();
      return;
    }
    const other = r.seats[1 - i].over;
    if (other) return this.end("finished", other.winner, { tick: other.tick, hash: other.hash, agree: false });
    if (r.seats[1 - i].ws === null) return this.end("aborted", -1, { detail: "both_left" });
    this._send(1 - i, { t: "peer", state: "left", grace_ms: LIMITS.GRACE_MS });
    this._schedule();
  }

  alarm() {
    const r = this.room;
    if (!this.live()) {
      this.io.setAlarm(null);
      return;
    }
    const now = this.io.now();
    if (r.lost) {
      // the players have their usual time to come back and hear of it
      r.lost_until = r.lost_until || now + 2 * LIMITS.GRACE_MS;
      return now >= r.lost_until ? this.end(RESTARTED, -1) : this.io.setAlarm(r.lost_until);
    }
    if (now >= r.expires) return this.end(r.state === "open" ? "expired" : "aborted", -1, { detail: r.state === "open" ? "code_unused" : "too_long" });
    if (r.state === "playing") {
      if (r.over_deadline && now >= r.over_deadline && this.many()) {
        this._majority();
        if (!this.live()) return;
      } else if (r.over_deadline && now >= r.over_deadline) {
        const rep = r.seats.map((s) => s.over).find((o) => o !== null);
        return this.end("finished", rep.winner, { tick: rep.tick, hash: rep.hash, agree: false });
      }
      for (let i = 0; i < r.seats.length; i++) {
        const s = r.seats[i];
        if (s.away_since && now - s.away_since >= LIMITS.GRACE_MS) {
          if (!this.many()) return this.end("disconnect", 1 - i, { dropped: i });
          this._drop(i);
          if (!this.live()) return;
        }
      }
      for (let i = 0; i < r.seats.length; i++) {
        const s = r.seats[i];
        if (s.ws && !s.over && now - s.last_seen >= LIMITS.SILENCE_MS) {
          const ws = s.ws;
          this.io.close(ws, 4002, "silent");
          this.closed(ws);
          if (!this.live()) return;
        }
      }
    }
    this._schedule();
  }

  _schedule() {
    const r = this.room;
    if (!this.live()) return;
    const now = this.io.now();
    let at = r.expires;
    if (r.state === "playing") {
      at = Math.min(at, now + LIMITS.TICK_MS);
      if (r.over_deadline) at = Math.min(at, r.over_deadline);
      for (const s of r.seats) if (s.away_since) at = Math.min(at, s.away_since + LIMITS.GRACE_MS);
    }
    this.io.setAlarm(at);
  }

  /** Tell everyone still connected how it ended, close them and forget the room (storage and alarm). */
  end(reason, winner, extra = {}) {
    const r = this.room;
    if (!this.live()) return;
    r.state = "ended";
    r.last = { t: "end", reason, winner };
    const msg = JSON.stringify({ t: "end", reason, winner, ...extra });
    const note = closeNote({ t: "end", reason, winner, ...(extra.agree !== undefined ? { agree: extra.agree } : {}) });
    for (const s of r.seats) {
      if (s.ws) {
        this.io.send(s.ws, msg);
        this.io.close(s.ws, 1000, note);
        s.ws = null;
      }
      s.log = [];
    }
    this.io.save(null);
    this.io.setAlarm(null);
  }

  _send(i, obj) {
    const s = this.room.seats[i];
    if (s.ws) this.io.send(s.ws, JSON.stringify(obj));
  }

  _persist() {
    if (this.live()) this.io.save(this.meta());
  }
}

/**
 * The quick-match queue (one per server). `prepare(rules)` asks a fresh room for two tickets and resolves to
 * { code, tickets } (worker.js retries other codes on a collision); null when it failed.
 */
export class LobbyCore {
  constructor(io, prepare) {
    this.io = io;
    this.prepare = prepare;
    this.queue = []; // [{ ws, since }]
  }

  count() {
    return this.queue.length;
  }

  async join(ws) {
    this.queue.push({ ws, since: this.io.now() });
    this.io.send(ws, JSON.stringify({ t: "searching", waiting: this.queue.length - 1, max_wait_ms: LIMITS.QUICK_MAX_WAIT_MS }));
    this._schedule();
    await this._pair();
  }

  async _pair() {
    while (this.queue.length >= 2) {
      const a = this.queue.shift();
      const b = this.queue.shift();
      let made = null;
      try {
        made = await this.prepare({ ...DEFAULT_RULES });
      } catch {
        made = null;
      }
      if (!made) {
        for (const w of [a, b]) {
          this.io.send(w.ws, JSON.stringify({ t: "error", error: "server", message: "Could not open a match room. Try again." }));
          this.io.close(w.ws, 1011, closeNote({ t: "error", error: "server" }));
        }
        continue;
      }
      [a, b].forEach((w, seatIdx) => {
        const m = { t: "matched", code: made.code, seat: seatIdx, ticket: made.tickets[seatIdx] };
        this.io.send(w.ws, JSON.stringify(m));
        this.io.close(w.ws, 1000, closeNote(m));
      });
    }
    this._schedule();
  }

  message(ws, text) {
    let m;
    try {
      m = JSON.parse(text);
    } catch {
      return;
    }
    if (m && m.t === "ping") this.io.send(ws, JSON.stringify({ t: "pong", ts: m.ts ?? 0 }));
    if (m && m.t === "cancel") {
      this.closed(ws);
      this.io.close(ws, 1000, "cancelled");
    }
  }

  closed(ws) {
    this.queue = this.queue.filter((w) => w.ws !== ws);
    this._schedule();
  }

  alarm() {
    const now = this.io.now();
    const keep = [];
    for (const w of this.queue) {
      if (now - w.since >= LIMITS.QUICK_MAX_WAIT_MS) {
        this.io.send(w.ws, JSON.stringify({ t: "error", error: "no_opponent", message: "Nobody else is looking for a match right now. Try again later, or share a match code." }));
        this.io.close(w.ws, 1000, closeNote({ t: "error", error: "no_opponent", message: "Nobody else is looking for a match right now." }));
      } else keep.push(w);
    }
    this.queue = keep;
    this._schedule();
  }

  _schedule() {
    if (this.queue.length === 0) return this.io.setAlarm(null);
    this.io.setAlarm(Math.min(...this.queue.map((w) => w.since + LIMITS.QUICK_MAX_WAIT_MS)));
  }
}
