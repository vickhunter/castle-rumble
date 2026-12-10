import { DurableObject } from "cloudflare:workers";

const MAX_PLAYERS_PER_ROOM = 12;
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

function publicPlayer(meta) {
  return {
    id: meta.id,
    name: meta.name,
    color: meta.color,
    spawn: meta.spawn,
    checkpoint: meta.checkpoint || 0,
    finished: Boolean(meta.finished),
    pos: meta.pos || null
  };
}

export class RumbleRoom extends DurableObject {
  async fetch(request) {
    if (request.headers.get("Upgrade") !== "websocket") {
      return new Response("Expected WebSocket upgrade", { status: 426 });
    }
    const pair = new WebSocketPair();
    const [client, server] = Object.values(pair);
    server.serializeAttachment({ joined: false, lastStateAt: 0 });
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

  async webSocketMessage(ws, message) {
    if (typeof message !== "string") return;
    let data;
    try {
      data = JSON.parse(message);
    } catch (_) {
      return;
    }
    if (!data || typeof data !== "object") return;
    let meta = ws.deserializeAttachment() || { joined: false, lastStateAt: 0 };

    if (data.type === "join") {
      if (meta.joined) return;
      const players = this.playerSockets();
      if (players.length >= MAX_PLAYERS_PER_ROOM) {
        send(ws, { type: "error", message: "Room is full (12 players)." });
        return;
      }
      const index = players.length;
      const id = crypto.randomUUID().slice(0, 8);
      const angle = (index / MAX_PLAYERS_PER_ROOM) * Math.PI * 2;
      meta = {
        joined: true,
        id,
        name: cleanText(data.name, `Rumbler ${index + 1}`, 18),
        color: COLORS[index % COLORS.length],
        spawn: [Math.sin(angle) * 2.2, 0.8, 8.7 + Math.cos(angle) * 1.1],
        checkpoint: 0,
        finished: false,
        finishTime: null,
        pos: null,
        joinedAt: Date.now(),
        lastStateAt: Date.now()
      };
      ws.serializeAttachment(meta);
      send(ws, {
        type: "welcome",
        id,
        color: meta.color,
        spawn: meta.spawn,
        players: players.map((entry) => publicPlayer(entry.meta))
      });
      this.broadcast({ type: "player_joined", player: publicPlayer(meta) }, ws);
      if ((await this.ctx.storage.getAlarm()) === null) {
        await this.ctx.storage.setAlarm(Date.now() + 10000);
      }
      return;
    }

    if (!meta.joined) return;

    if (data.type === "state") {
      const now = Date.now();
      if (now - (meta.lastStateAt || 0) < 35) return;
      meta.lastStateAt = now;
      if (Array.isArray(data.pos) && data.pos.length === 3 && data.pos.every((n) => Number.isFinite(n))) {
        meta.pos = data.pos.map((n) => Math.max(-200, Math.min(200, n)));
      }
      meta.checkpoint = Math.max(meta.checkpoint || 0, Math.min(3, Number(data.checkpoint) || 0));
      meta.finished = Boolean(data.finished);
      ws.serializeAttachment(meta);
      this.broadcast({
        type: "player_state",
        id: meta.id,
        pos: meta.pos,
        rot: Number.isFinite(data.rot) ? data.rot : 0,
        checkpoint: meta.checkpoint,
        finished: meta.finished
      }, ws);
      return;
    }

    if (data.type === "checkpoint") {
      meta.checkpoint = Math.max(meta.checkpoint || 0, Math.min(3, Number(data.checkpoint) || 0));
      ws.serializeAttachment(meta);
      return;
    }

    if (data.type === "finish") {
      if (meta.finished) return;
      meta.finished = true;
      meta.finishTime = cleanText(data.time, "finished", 12);
      ws.serializeAttachment(meta);
      this.broadcast({
        type: "player_finished",
        id: meta.id,
        name: meta.name,
        time: meta.finishTime
      });
    }
  }


  async alarm() {
    const now = Date.now();
    let hasActivePlayer = false;
    for (const ws of this.ctx.getWebSockets()) {
      const meta = ws.deserializeAttachment() || {};
      if (!meta.joined || !meta.id) continue;
      const lastSeen = meta.lastStateAt || meta.joinedAt || 0;
      if (now - lastSeen <= 15000) {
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
    if (hasActivePlayer) {
      await this.ctx.storage.setAlarm(now + 10000);
    }
  }

  async webSocketClose(ws, code, reason, wasClean) {
    const meta = ws.deserializeAttachment() || {};
    if (meta.joined && meta.id) {
      this.broadcast({ type: "player_left", id: meta.id }, ws);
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
    "Cache-Control": extension === ".html" ? "no-store" : "public, max-age=300",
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
  if (direct !== null) return direct;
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
  return { body };
}

async function serveAsset(request, env) {
  const url = new URL(request.url);
  let pathname = url.pathname === "/" ? "/index.html" : url.pathname;
  if (pathname.includes("..")) return new Response("Bad path", { status: 400 });

  const object = await getAssetObject(env, `web${pathname}`);
  if (object === null && !pathname.includes(".")) {
    pathname = "/index.html";
    object = await env.ASSETS.get("web/index.html");
  }
  if (object === null) return new Response("Not found", { status: 404 });
  return new Response(object.body, { headers: assetHeaders(pathname, false) });
}

function gameUrl() {
  return "https://vickhunter.github.io/castle-rumble/";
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
