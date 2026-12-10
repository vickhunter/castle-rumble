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

function cleanText(value, fallback, maxLength) {
  const text = String(value || "").replace(/[^\p{L}\p{N}_ .-]/gu, "").trim().slice(0, maxLength);
  return text || fallback;
}

function cleanRoom(value) {
  return cleanText(value, "castle", 24).toLowerCase().replace(/\s+/g, "-").replace(/[^a-z0-9_-]/g, "") || "castle";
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
    for (const ws of this.ctx.getWebSockets()) {
      if (ws !== except) send(ws, payload);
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
        lastStateAt: 0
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
    return Response.redirect(gameUrl(), 302);
  }
};
