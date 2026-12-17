// Match server logic for online matches (docs/online.md, #74). No Cloudflare APIs here: worker.js wires these
// classes to Durable Objects and WebSockets, and test/core.test.js drives them with fake sockets and a fake clock.
//
// The server never runs the game. It pairs two players, hands each the match rules and the other's seat summary,
// relays each player's input batches to the other in order, keeps them so a player who drops can catch up, and
// ends the match: both report the same result, a player leaves, a dropped player does not come back in time, or a
// code is never used. It never sees model calls, keys or traces: clients send only orders and state hashes.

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
 * WebSocketPeer) drop frames still queued when the close arrives, so the game reads its result from here too.
 */
export function closeNote(obj) {
  const t = JSON.stringify(obj);
  return t.length <= 123 ? t : JSON.stringify({ t: obj.t, error: obj.error, reason: obj.reason }).slice(0, 123);
}

function seat() {
  return { ticket: "", ws: null, info: null, log: [], away_since: 0, last_seen: 0, over: null, used: false };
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

  /** Match code: the second player joins. */
  join(ws) {
    const r = this.room;
    if (!this.live() || r.lost) return this._refuse(ws, "no_such_code", "No match with that code. Codes expire 10 minutes after they are made.");
    if (r.mode !== "code" || r.state !== "open" || r.seats[1].used) return this._refuse(ws, "match_full", "That match already has two players.");
    this._attach(ws, 1);
    this._send(0, { t: "peer", state: "joined" });
    this._persist();
  }

  /** A first connection with a quick-match ticket, or a reconnection with any seat's ticket. */
  connect(ws, ticket) {
    const r = this.room;
    if (!this.live()) return this._refuse(ws, "match_over", "This match is over.");
    if (r.lost) {
      this._refuse(ws, "server_restarted", "The match server restarted and lost this match.");
      return this.end("aborted", -1, { detail: "server_restarted" });
    }
    const i = r.seats.findIndex((s) => s.ticket !== "" && s.ticket === ticket);
    if (i < 0) return this._refuse(ws, "bad_ticket", "This seat is not yours.");
    const s = r.seats[i];
    if (s.ws && s.ws !== ws) this.io.close(s.ws, 4000, "replaced");
    const was_away = s.away_since > 0;
    this._attach(ws, i);
    if (r.state === "playing" && was_away) this._send(1 - i, { t: "peer", state: "back" });
    this._persist();
  }

  _attach(ws, i) {
    const r = this.room;
    const s = r.seats[i];
    s.ws = ws;
    s.used = true;
    s.away_since = 0;
    s.last_seen = this.io.now();
    this._send(i, {
      t: "welcome", proto: PROTO, seat: i, code: r.code, mode: r.mode, ticket: s.ticket, state: r.state,
      got: s.log.length, expires_ms: r.state === "open" ? Math.max(0, r.expires - this.io.now()) : 0,
      peer: r.seats[1 - i].used, grace_ms: LIMITS.GRACE_MS,
    });
    this._schedule();
  }

  _refuse(ws, error, message) {
    this.io.send(ws, JSON.stringify({ t: "error", error, message }));
    this.io.close(ws, 4001, closeNote({ t: "error", error }));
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
        if (r.state === "playing") return this.end("forfeit", 1 - i, { by: i });
        return this.end("cancelled", -1, { by: i });
      case "desync":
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
    if (r.state === "open") {
      s.info = sanitizeSeat(m.seat);
      if (i === 0 && r.mode === "code" && r.rules === null) r.rules = sanitizeRules(m.rules, this.io.rand);
      if (r.seats.every((x) => x.info !== null && x.ws !== null) && r.rules !== null) this._start();
      else this._persist();
      return;
    }
    if (r.state === "playing") {
      // A reconnect: replay what the other player sent since this client last heard from them.
      const have = Math.max(0, Math.floor(Number(m.have) || 0));
      const peer = r.seats[1 - i];
      this._send(i, { t: "resume", rules: r.rules, seats: r.seats.map((x) => x.info), you: i, peer_away: peer.away_since > 0 });
      for (const t of peer.log.slice(have)) this.io.send(s.ws, t);
    }
  }

  _start() {
    const r = this.room;
    const now = this.io.now();
    r.state = "playing";
    r.started = now;
    r.expires = now + LIMITS.MAX_MATCH_MS;
    for (const s of r.seats) s.last_seen = now;
    for (let i = 0; i < 2; i++) {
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
    s.log.push(text);
    const peer = r.seats[1 - i];
    if (peer.ws) this.io.send(peer.ws, text);
  }

  _over(i, m) {
    const r = this.room;
    if (r.state !== "playing") return;
    r.seats[i].over = { tick: Number(m.tick) || 0, winner: Number.isInteger(m.winner) ? m.winner : -1, hash: str(m.hash, 32) };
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
      if (r.mode === "code" && i === 1) {
        r.seats[1] = seat(); // the joiner left the lobby: the code is free again
        r.seats[1].ticket = newTicket(this.io.rand);
        this._send(0, { t: "peer", state: "left_lobby" });
        this._persist();
        return;
      }
      return this.end("cancelled", -1, { by: i });
    }
    if (s.over) return this._schedule(); // finished on its side; the over-wait decides
    s.away_since = this.io.now();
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
    if (r.lost) return this.end("aborted", -1, { detail: "server_restarted" });
    if (now >= r.expires) return this.end(r.state === "open" ? "expired" : "aborted", -1, { detail: r.state === "open" ? "code_unused" : "too_long" });
    if (r.state === "playing") {
      if (r.over_deadline && now >= r.over_deadline) {
        const rep = r.seats[0].over || r.seats[1].over;
        return this.end("finished", rep.winner, { tick: rep.tick, hash: rep.hash, agree: false });
      }
      for (let i = 0; i < 2; i++) {
        const s = r.seats[i];
        if (s.away_since && now - s.away_since >= LIMITS.GRACE_MS) return this.end("disconnect", 1 - i, { dropped: i });
      }
      for (let i = 0; i < 2; i++) {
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
        this.io.close(w.ws, 1000, closeNote({ t: "error", error: "no_opponent" }));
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
