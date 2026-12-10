import { DurableObject } from "cloudflare:workers";

const MAX_PLAYERS_PER_ROOM = 12;
const COUNTDOWN_MS = 3000;
const RESULTS_MS = 15000;
const RESULTS_RESET_MS = 8000;
const PLAYER_TIMEOUT_MS = 300000;
const MIN_RACE_MS = 8000;
const MAX_RACE_MS = 180000;
const COLORS = [
  [1.0, 0.36, 0.45],
  [0.36, 0.85, 0.54],
  [1.0, 0.84, 0.18],
  [0.24, 0.72, 0.95],
  [0.55, 0.42, 1.0],
  [1.0, 0.55, 0.25],
  [0.95, 0.35, 0.75],
  [0.3, 0.9, 0.78],
  [0.65, 0.82, 0.25],
  [0.95, 0.62, 0.52],
  [0.5, 0.58, 0.95],
  [0.9, 0.82, 0.42]
];

const MIME_TYPES = {
  ".html": "text/html; charset=utf-8",
  ".js": "text/javascript; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".wasm": "application/wasm",
  ".pck": "application/octet-stream",
  ".png": "image/png",
  ".jpg": "image/jpeg",
  ".jpeg": "image/jpeg",
  ".svg": "image/svg+xml",
  ".json": "application/json; charset=utf-8",
  ".ico": "image/x-icon",
  ".woff": "font/woff",
  ".woff2": "font/woff2"
};

function cleanText(value, fallback, maxLength) {
  const text = String(value || "").replace(/[^\p{L}\p{N}_ .-]/gu, "").trim().slice(0, maxLength);
  return text || fallback;
}

function fallbackRoomName(value) {
  const raw = String(value || "").trim().toLowerCase();
  if (!raw) return "castle";
  let hash = 0;
  for (const char of raw) hash = (hash * 31 + char.codePointAt(0)) >>> 0;
  return `room-${hash.toString(36)}`;
}

function cleanRoom(value) {
  const cleaned = cleanText(value, "", 24).toLowerCase().replace(/\s+/g, "-").replace(/[^a-z0-9_-]/g, "");
  return cleaned || fallbackRoomName(value);
}

function send(ws, payload) {
  try {
    ws.send(JSON.stringify(payload));
  } catch (_) {
    // The close handler removes broken sockets.
  }
}

function formatMs(ms) {
  const totalSeconds = Math.max(0, Math.floor(ms / 1000));
  const minutes = Math.floor(totalSeconds / 60);
  const seconds = totalSeconds % 60;
  return `${String(minutes).padStart(2, "0")}:${String(seconds).padStart(2, "0")}`;
}

function validVec3(value) {
  return Array.isArray(value) && value.length === 3 && value.every((n) => Number.isFinite(n));
}

function clampedVec3(value, limit) {
  return value.map((n) => Math.max(-limit, Math.min(limit, n)));
}

function checkpointIsValid(checkpoint, pos) {
  if (!validVec3(pos || [])) return false;
  const requiredZ = { 1: -8, 2: -55, 3: -78 };
  return pos[2] <= (requiredZ[checkpoint] || 999);
}

function publicPlayer(meta) {
  return {
    id: meta.id,
    name: meta.name,
    color: meta.color,
    spawn: meta.spawn,
    slot: meta.slot,
    checkpoint: meta.checkpoint || 0,
    finished: Boolean(meta.finished),
    finishTime: meta.finishTime || null,
    pos: meta.pos || null
  };
}

function defaultRoomState() {
  return {
    phase: "lobby",
    countdownEndAt: 0,
    roundStartAt: 0,
    firstFinishAt: 0,
    resultsResetAt: 0,
    placements: []
  };
}

export class RumbleRoom extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    this.roomState = null;
    this.ctx.blockConcurrencyWhile(async () => {
      this.roomState = (await this.ctx.storage.get("roomState")) || defaultRoomState();
    });
  }

  persistRoomState() {
    this.ctx.waitUntil(this.ctx.storage.put("roomState", this.ensureRoomState()));
  }

  ensureRoomState() {
    if (!this.roomState) {
      this.roomState = defaultRoomState();
    }
    return this.roomState;
  }

  roomPayload() {
    const state = this.ensureRoomState();
    return {
      phase: state.phase,
      countdownEndAt: state.countdownEndAt,
      roundStartAt: state.roundStartAt,
      serverNow: Date.now(),
      placements: state.placements
    };
  }

  async fetch(request) {
    if (request.headers.get("Upgrade") !== "websocket") {
      return new Response("Expected WebSocket upgrade", { status: 426 });
    }
    const pair = new WebSocketPair();
    const [client, server] = Object.values(pair);
    server.serializeAttachment({ joined: false, lastStateAt: 0, lastSeenAt: 0 });
    this.ctx.acceptWebSocket(server);
    return new Response(null, { status: 101, webSocket: client });
  }

  playerSockets() {
    return this.ctx.getWebSockets()
      .map((ws) => ({ ws, meta: ws.deserializeAttachment() || {} }))
      .filter((entry) => entry.meta.joined && entry.meta.id);
  }

  broadcast(payload, except) {
    for (const entry of this.playerSockets()) {
      if (entry.ws !== except) send(entry.ws, payload);
    }
  }

  broadcastAll(payload) {
    this.broadcast(payload, null);
  }

  nextFreeSlot(players) {
    const used = new Set(players.map((entry) => entry.meta.slot).filter((slot) => Number.isInteger(slot)));
    for (let slot = 0; slot < MAX_PLAYERS_PER_ROOM; slot += 1) {
      if (!used.has(slot)) return slot;
    }
    return 0;
  }

  resetRaceProgress() {
    for (const entry of this.playerSockets()) {
      entry.meta.checkpoint = 0;
      entry.meta.finished = false;
      entry.meta.finishTime = null;
      entry.meta.finishMs = null;
      entry.ws.serializeAttachment(entry.meta);
    }
  }

  async scheduleAlarmAt(time) {
    const existing = await this.ctx.storage.getAlarm();
    if (existing === null || existing > time) {
      await this.ctx.storage.setAlarm(time);
    }
  }

  async enterCountdown() {
    const state = this.ensureRoomState();
    const now = Date.now();
    if (state.phase === "countdown" || state.phase === "racing") return;
    state.phase = "countdown";
    state.countdownEndAt = now + COUNTDOWN_MS;
    state.roundStartAt = 0;
    state.firstFinishAt = 0;
    state.resultsResetAt = 0;
    state.placements = [];
    this.resetRaceProgress();
    this.persistRoomState();
    this.broadcastAll({ type: "race_countdown", ...this.roomPayload(), players: this.playerSockets().map((entry) => publicPlayer(entry.meta)) });
    await this.scheduleAlarmAt(state.countdownEndAt);
  }

  enterRace() {
    const state = this.ensureRoomState();
    state.phase = "racing";
    state.roundStartAt = state.countdownEndAt || Date.now();
    state.firstFinishAt = 0;
    state.resultsResetAt = 0;
    state.placements = [];
    this.resetRaceProgress();
    this.persistRoomState();
    this.broadcastAll({ type: "race_started", ...this.roomPayload(), players: this.playerSockets().map((entry) => publicPlayer(entry.meta)) });
  }

  enterResults() {
    const state = this.ensureRoomState();
    if (state.phase !== "racing") return;
    state.phase = "results";
    state.resultsResetAt = Date.now() + RESULTS_RESET_MS;
    this.persistRoomState();
    this.broadcastAll({ type: "race_results", ...this.roomPayload(), players: this.playerSockets().map((entry) => publicPlayer(entry.meta)) });
  }

  enterLobby() {
    const state = this.ensureRoomState();
    state.phase = "lobby";
    state.countdownEndAt = 0;
    state.roundStartAt = 0;
    state.firstFinishAt = 0;
    state.resultsResetAt = 0;
    state.placements = [];
    this.resetRaceProgress();
    this.persistRoomState();
    this.broadcastAll({ type: "race_reset", ...this.roomPayload(), players: this.playerSockets().map((entry) => publicPlayer(entry.meta)) });
  }

  allPlayersFinished() {
    const players = this.playerSockets();
    return players.length > 0 && players.every((entry) => entry.meta.finished);
  }

  async webSocketMessage(ws, message) {
    if (typeof message !== "string" || message.length > 1024) return;
    let data;
    try {
      data = JSON.parse(message);
    } catch (_) {
      return;
    }
    if (!data || typeof data !== "object") return;
    let meta = ws.deserializeAttachment() || { joined: false, lastStateAt: 0, lastSeenAt: 0 };
    const now = Date.now();

    if (data.type === "join") {
      if (meta.joined) return;
      const players = this.playerSockets();
      if (players.length >= MAX_PLAYERS_PER_ROOM) {
        send(ws, { type: "error", message: "Room is full (12 players)." });
        return;
      }
      const slot = this.nextFreeSlot(players);
      const id = crypto.randomUUID().slice(0, 8);
      const angle = (slot / MAX_PLAYERS_PER_ROOM) * Math.PI * 2;
      meta = {
        joined: true,
        id,
        slot,
        name: cleanText(data.name, `Rumbler ${slot + 1}`, 18),
        color: COLORS[slot % COLORS.length],
        spawn: [Math.sin(angle) * 2.2, 0.8, 8.7 + Math.cos(angle) * 1.1],
        checkpoint: 0,
        finished: false,
        finishTime: null,
        finishMs: null,
        pos: null,
        vel: null,
        anim: "idle",
        joinedAt: now,
        lastStateAt: now,
        lastSeenAt: now,
        lastPosAt: 0
      };
      ws.serializeAttachment(meta);
      send(ws, {
        type: "welcome",
        id,
        color: meta.color,
        spawn: meta.spawn,
        slot,
        players: players.map((entry) => publicPlayer(entry.meta)),
        ...this.roomPayload()
      });
      this.broadcast({ type: "player_joined", player: publicPlayer(meta), ...this.roomPayload() }, ws);
      await this.scheduleAlarmAt(now + 10000);
      return;
    }

    if (!meta.joined) return;
    meta.lastSeenAt = now;

    if (data.type === "ping") {
      ws.serializeAttachment(meta);
      send(ws, { type: "pong", serverNow: now });
      return;
    }

    if (data.type === "start_race") {
      ws.serializeAttachment(meta);
      await this.enterCountdown();
      return;
    }

    if (data.type === "state") {
      if (now - (meta.lastStateAt || 0) < 35) {
        ws.serializeAttachment(meta);
        return;
      }
      meta.lastStateAt = now;
      if (validVec3(data.pos || [])) {
        const nextPos = clampedVec3(data.pos, 200);
        let allowPosition = true;
        if (validVec3(meta.pos || []) && meta.lastPosAt) {
          const elapsed = Math.max(0.001, (now - meta.lastPosAt) / 1000);
          const dx = nextPos[0] - meta.pos[0];
          const dy = nextPos[1] - meta.pos[1];
          const dz = nextPos[2] - meta.pos[2];
          const speed = Math.sqrt(dx * dx + dy * dy + dz * dz) / elapsed;
          const respawnLike = nextPos[1] < 3 && nextPos[2] > 4 && Math.abs(nextPos[0]) < 5;
          if (speed > 45 && !respawnLike) allowPosition = false;
        }
        if (allowPosition) {
          meta.pos = nextPos;
          meta.lastPosAt = now;
        }
      }
      if (validVec3(data.vel || [])) {
        meta.vel = clampedVec3(data.vel, 30);
      }
      const anim = cleanText(data.anim, "run", 12);
      meta.anim = ["idle", "run", "jump", "dive", "fall", "finish"].includes(anim) ? anim : "run";
      const requestedCheckpoint = Math.floor(Number(data.checkpoint) || 0);
      if (requestedCheckpoint === (meta.checkpoint || 0) + 1 && checkpointIsValid(requestedCheckpoint, meta.pos)) {
        meta.checkpoint = requestedCheckpoint;
      }
      ws.serializeAttachment(meta);
      this.broadcast({
        type: "player_state",
        id: meta.id,
        pos: meta.pos,
        vel: meta.vel,
        anim: meta.anim,
        rot: Number.isFinite(data.rot) ? data.rot : 0,
        checkpoint: meta.checkpoint,
        finished: meta.finished
      }, ws);
      return;
    }

    if (data.type === "checkpoint") {
      const requestedCheckpoint = Math.floor(Number(data.checkpoint) || 0);
      if (requestedCheckpoint === (meta.checkpoint || 0) + 1 && checkpointIsValid(requestedCheckpoint, meta.pos)) {
        meta.checkpoint = requestedCheckpoint;
      }
      ws.serializeAttachment(meta);
      return;
    }

    if (data.type === "finish") {
      const state = this.ensureRoomState();
      const elapsed = state.roundStartAt ? now - state.roundStartAt : 0;
      const validFinish = state.phase === "racing" && !meta.finished && (meta.checkpoint || 0) >= 3 && validVec3(meta.pos || []) && meta.pos[2] <= -90 && elapsed >= MIN_RACE_MS;
      if (!validFinish) {
        ws.serializeAttachment(meta);
        return;
      }
      meta.finished = true;
      meta.finishMs = elapsed;
      meta.finishTime = formatMs(elapsed);
      state.placements.push({
        id: meta.id,
        name: meta.name,
        time: meta.finishTime,
        finishMs: elapsed,
        placement: state.placements.length + 1
      });
      if (!state.firstFinishAt) state.firstFinishAt = now;
      this.persistRoomState();
      ws.serializeAttachment(meta);
      this.broadcastAll({
        type: "player_finished",
        id: meta.id,
        name: meta.name,
        time: meta.finishTime,
        finishMs: elapsed,
        placement: state.placements.length,
        ...this.roomPayload()
      });
      if (this.allPlayersFinished()) {
        this.enterResults();
      }
      await this.scheduleAlarmAt(now + (this.allPlayersFinished() ? RESULTS_RESET_MS : RESULTS_MS));
    }
  }

  async alarm() {
    const now = Date.now();
    const state = this.ensureRoomState();
    let nextAlarm = now + 10000;

    if (state.phase === "countdown") {
      if (now >= state.countdownEndAt) {
        this.enterRace();
      } else {
        nextAlarm = Math.min(nextAlarm, state.countdownEndAt);
      }
    }

    if (state.phase === "racing") {
      const raceExpiresAt = (state.roundStartAt || now) + MAX_RACE_MS;
      if (now >= raceExpiresAt) {
        this.enterResults();
      } else if (state.firstFinishAt) {
        if (this.allPlayersFinished() || now - state.firstFinishAt >= RESULTS_MS) {
          this.enterResults();
        } else {
          nextAlarm = Math.min(nextAlarm, state.firstFinishAt + RESULTS_MS);
        }
      } else {
        nextAlarm = Math.min(nextAlarm, raceExpiresAt);
      }
    }

    if (state.phase === "results") {
      if (now >= state.resultsResetAt) {
        this.enterLobby();
      } else {
        nextAlarm = Math.min(nextAlarm, state.resultsResetAt);
      }
    }

    let hasActivePlayer = false;
    for (const ws of this.ctx.getWebSockets()) {
      const meta = ws.deserializeAttachment() || {};
      if (!meta.joined || !meta.id) continue;
      const lastSeen = meta.lastSeenAt || meta.lastStateAt || meta.joinedAt || 0;
      if (now - lastSeen <= PLAYER_TIMEOUT_MS) {
        hasActivePlayer = true;
        continue;
      }
      this.broadcast({ type: "player_left", id: meta.id }, ws);
      try {
        ws.close(1000, "Player timed out");
      } catch (_) {
        // Already closed.
      }
    }
    if (hasActivePlayer || state.phase !== "lobby") {
      await this.ctx.storage.setAlarm(nextAlarm);
    }
  }

  async webSocketClose(ws, code, reason, wasClean) {
    const meta = ws.deserializeAttachment() || {};
    if (meta.joined && meta.id) {
      this.broadcast({ type: "player_left", id: meta.id }, ws);
    }
    if (this.playerSockets().length === 0) {
      this.roomState = null;
      this.ctx.waitUntil(this.ctx.storage.delete("roomState"));
    }
    try {
      if (code >= 1000 && code < 5000 && ![1004, 1005, 1006, 1015].includes(code)) {
        ws.close(code, reason);
      } else {
        ws.close();
      }
    } catch (_) {
      // Already closed.
    }
  }

  async webSocketError(ws) {
    const meta = ws.deserializeAttachment() || {};
    if (meta.joined && meta.id) {
      this.broadcast({ type: "player_left", id: meta.id }, ws);
    }
  }
}

function extensionFor(pathname) {
  const index = pathname.lastIndexOf(".");
  return index >= 0 ? pathname.slice(index) : "";
}

function assetHeaders(pathname, gzip) {
  const extension = extensionFor(pathname);
  const headers = new Headers({
    "Content-Type": MIME_TYPES[extension] || "application/octet-stream",
    "Cache-Control": "no-store",
    "Cross-Origin-Opener-Policy": "same-origin",
    "Cross-Origin-Embedder-Policy": "require-corp",
    "Cross-Origin-Resource-Policy": "same-origin",
    "Vary": "Accept-Encoding"
  });
  if (gzip) headers.set("Content-Encoding", "gzip");
  return headers;
}

async function getAssetObject(env, key) {
  const direct = await env.ASSETS.get(key);
  if (direct !== null) return { body: direct.body, etag: direct.httpEtag || null, direct: true };
  const manifest = await env.ASSETS.get(`${key}.chunks`);
  if (manifest === null) return null;
  const count = Number(await manifest.text());
  if (!Number.isInteger(count) || count < 1 || count > 64) return null;
  let index = 0;
  const body = new ReadableStream({
    async pull(controller) {
      if (index >= count) {
        controller.close();
        return;
      }
      const part = await env.ASSETS.get(`${key}.part${index}`);
      if (part === null) {
        controller.error(new Error("Missing asset chunk"));
        return;
      }
      controller.enqueue(new Uint8Array(await part.arrayBuffer()));
      index += 1;
    }
  });
  return { body, etag: null, direct: false };
}

async function serveAsset(request, env) {
  const url = new URL(request.url);
  let pathname = url.pathname === "/" ? "/index.html" : url.pathname;
  if (pathname.includes("..")) return new Response("Bad path", { status: 400 });

  let object = await getAssetObject(env, `web${pathname}`);
  if (object === null && !pathname.includes(".")) {
    pathname = "/index.html";
    object = await getAssetObject(env, "web/index.html");
  }
  if (object === null) return new Response("Not found", { status: 404 });
  if (object.etag && request.headers.get("If-None-Match") === object.etag) {
    return new Response(null, { status: 304, headers: assetHeaders(pathname, false) });
  }
  const headers = assetHeaders(pathname, false);
  if (object.etag) {
    headers.set("ETag", object.etag);
    if (!pathname.endsWith(".html")) headers.set("Cache-Control", "no-cache");
  }
  return new Response(object.body, { headers });
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (url.pathname === "/health") {
      return Response.json({ ok: true });
    }
    if (url.pathname === "/ws") {
      if (request.headers.get("Upgrade") !== "websocket") {
        return new Response("Expected WebSocket upgrade", { status: 426 });
      }
      const room = cleanRoom(url.searchParams.get("room"));
      const stub = env.ROOMS.getByName(room);
      return stub.fetch(request);
    }
    return serveAsset(request, env);
  }
};
