const http = require('http');
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const { WebSocketServer } = require('ws');

const PORT = Number(process.env.PORT || 8080);
const ROOT = path.resolve(process.env.WEB_ROOT || path.join(__dirname, '..', 'web-build'));
const MAX_PLAYERS_PER_ROOM = 12;
const COUNTDOWN_MS = 3000;
const RESULTS_MS = 15000;
const RESULTS_RESET_MS = 8000;
const MIN_RACE_MS = 8000;
const MAX_RACE_MS = 180000;

const mimeTypes = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.wasm': 'application/wasm',
  '.pck': 'application/octet-stream',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.svg': 'image/svg+xml',
  '.json': 'application/json; charset=utf-8',
  '.ico': 'image/x-icon',
  '.woff': 'font/woff',
  '.woff2': 'font/woff2'
};

function safeStaticPath(urlPath) {
  let clean;
  try {
    clean = decodeURIComponent(urlPath.split('?')[0]).replace(/\\/g, '/');
  } catch (_) {
    return null;
  }
  const requested = clean === '/' ? '/index.html' : clean;
  const resolved = path.resolve(ROOT, `.${requested}`);
  return resolved.startsWith(ROOT) ? resolved : null;
}

function staticHeaders(extension, filePath) {
  let etag = '';
  try {
    const stat = fs.statSync(filePath);
    etag = `W/"${stat.size}-${Math.floor(stat.mtimeMs)}"`;
  } catch (_) {
    // Missing files fall through to the caller's 404 path.
  }
  return {
    'Content-Type': mimeTypes[extension] || 'application/octet-stream',
    'Cache-Control': extension === '.html' ? 'no-store' : 'no-cache',
    ETag: etag,
    'Cross-Origin-Opener-Policy': 'same-origin',
    'Cross-Origin-Embedder-Policy': 'require-corp',
    'Cross-Origin-Resource-Policy': 'same-origin'
  };
}

function sendStatic(req, res) {
  const filePath = safeStaticPath(req.url || '/');
  if (!filePath) {
    res.writeHead(403);
    res.end('Forbidden');
    return;
  }
  fs.readFile(filePath, (error, contents) => {
    if (error) {
      const fallback = path.join(ROOT, 'index.html');
      if ((req.url || '').indexOf('.') === -1 && fs.existsSync(fallback)) {
        res.writeHead(200, staticHeaders(path.extname(fallback), fallback));
        fs.createReadStream(fallback).pipe(res);
        return;
      }
      res.writeHead(404);
      res.end('Not found');
      return;
    }
    const headers = staticHeaders(path.extname(filePath), filePath);
    if (headers.ETag && req.headers['if-none-match'] === headers.ETag) {
      res.writeHead(304, headers);
      res.end();
      return;
    }
    res.writeHead(200, headers);
    res.end(contents);
  });
}

const server = http.createServer((req, res) => {
  if ((req.url || '') === '/health') {
    res.writeHead(200, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify({ ok: true, rooms: rooms.size }));
    return;
  }
  sendStatic(req, res);
});

const wss = new WebSocketServer({ server, path: '/ws' });
const rooms = new Map();
const colors = [
  [1.0, 0.36, 0.45], [0.36, 0.85, 0.54], [1.0, 0.84, 0.18], [0.24, 0.72, 0.95],
  [0.55, 0.42, 1.0], [1.0, 0.55, 0.25], [0.95, 0.35, 0.75], [0.3, 0.9, 0.78],
  [0.65, 0.82, 0.25], [0.95, 0.62, 0.52], [0.5, 0.58, 0.95], [0.9, 0.82, 0.42]
];

function defaultRoomState() {
  return { phase: 'lobby', countdownEndAt: 0, roundStartAt: 0, firstFinishAt: 0, resultsResetAt: 0, placements: [], timers: [] };
}

function roomFor(name) {
  if (!rooms.has(name)) rooms.set(name, { players: new Map(), state: defaultRoomState() });
  return rooms.get(name);
}

function cleanText(value, fallback, maxLength) {
  const text = String(value || '').replace(/[^\p{L}\p{N}_ .-]/gu, '').trim().slice(0, maxLength);
  return text || fallback;
}

function fallbackRoomName(value) {
  const raw = String(value || '').trim().toLowerCase();
  if (!raw) return 'castle';
  let hash = 0;
  for (const char of raw) hash = (hash * 31 + char.codePointAt(0)) >>> 0;
  return `room-${hash.toString(36)}`;
}

function cleanRoom(value) {
  const cleaned = cleanText(value, '', 24).toLowerCase().replace(/\s+/g, '-').replace(/[^a-z0-9_-]/g, '');
  return cleaned || fallbackRoomName(value);
}

function send(ws, payload) {
  if (ws.readyState === ws.OPEN) ws.send(JSON.stringify(payload));
}

function broadcast(room, payload, except) {
  for (const player of room.players.values()) {
    if (player.ws !== except) send(player.ws, payload);
  }
}

function broadcastAll(room, payload) {
  broadcast(room, payload, null);
}

function publicPlayer(player) {
  return {
    id: player.id,
    name: player.name,
    color: player.color,
    spawn: player.spawn,
    slot: player.slot,
    checkpoint: player.checkpoint,
    finished: player.finished,
    finishTime: player.finishTime,
    pos: player.pos
  };
}

function roomPayload(room) {
  return {
    phase: room.state.phase,
    countdownEndAt: room.state.countdownEndAt,
    roundStartAt: room.state.roundStartAt,
    serverNow: Date.now(),
    placements: room.state.placements
  };
}

function playersPayload(room) {
  return Array.from(room.players.values()).map(publicPlayer);
}

function clearRoomTimers(room) {
  for (const timer of room.state.timers) clearTimeout(timer);
  room.state.timers = [];
}

function resetRaceProgress(room) {
  for (const player of room.players.values()) {
    player.checkpoint = 0;
    player.finished = false;
    player.finishTime = null;
    player.finishMs = null;
  }
}

function enterCountdown(room) {
  if (room.state.phase === 'countdown' || room.state.phase === 'racing') return;
  clearRoomTimers(room);
  room.state.phase = 'countdown';
  room.state.countdownEndAt = Date.now() + COUNTDOWN_MS;
  room.state.roundStartAt = 0;
  room.state.firstFinishAt = 0;
  room.state.resultsResetAt = 0;
  room.state.placements = [];
  resetRaceProgress(room);
  broadcastAll(room, { type: 'race_countdown', ...roomPayload(room), players: playersPayload(room) });
  room.state.timers.push(setTimeout(() => enterRace(room), COUNTDOWN_MS));
}

function enterRace(room) {
  room.state.phase = 'racing';
  room.state.roundStartAt = room.state.countdownEndAt || Date.now();
  room.state.firstFinishAt = 0;
  room.state.resultsResetAt = 0;
  room.state.placements = [];
  resetRaceProgress(room);
  broadcastAll(room, { type: 'race_started', ...roomPayload(room), players: playersPayload(room) });
  room.state.timers.push(setTimeout(() => enterResults(room), MAX_RACE_MS));
}

function enterResults(room) {
  if (room.state.phase !== 'racing') return;
  clearRoomTimers(room);
  room.state.phase = 'results';
  room.state.resultsResetAt = Date.now() + RESULTS_RESET_MS;
  broadcastAll(room, { type: 'race_results', ...roomPayload(room), players: playersPayload(room) });
  room.state.timers.push(setTimeout(() => enterLobby(room), RESULTS_RESET_MS));
}

function enterLobby(room) {
  clearRoomTimers(room);
  room.state.phase = 'lobby';
  room.state.countdownEndAt = 0;
  room.state.roundStartAt = 0;
  room.state.firstFinishAt = 0;
  room.state.resultsResetAt = 0;
  room.state.placements = [];
  resetRaceProgress(room);
  broadcastAll(room, { type: 'race_reset', ...roomPayload(room), players: playersPayload(room) });
}

function allPlayersFinished(room) {
  return room.players.size > 0 && Array.from(room.players.values()).every((player) => player.finished);
}

function formatMs(ms) {
  const totalSeconds = Math.max(0, Math.floor(ms / 1000));
  return `${String(Math.floor(totalSeconds / 60)).padStart(2, '0')}:${String(totalSeconds % 60).padStart(2, '0')}`;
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

function nextFreeSlot(room) {
  const used = new Set(Array.from(room.players.values()).map((player) => player.slot));
  for (let slot = 0; slot < MAX_PLAYERS_PER_ROOM; slot += 1) if (!used.has(slot)) return slot;
  return 0;
}

function leave(ws) {
  if (!ws.roomName || !ws.playerId) return;
  const room = rooms.get(ws.roomName);
  if (!room) return;
  room.players.delete(ws.playerId);
  broadcast(room, { type: 'player_left', id: ws.playerId });
  if (room.players.size === 0) {
    clearRoomTimers(room);
    rooms.delete(ws.roomName);
  }
  ws.roomName = null;
  ws.playerId = null;
}

wss.on('connection', (ws) => {
  ws.isAlive = true;
  ws.on('pong', () => { ws.isAlive = true; });

  ws.on('message', (raw) => {
    if (raw.length > 1024) return;
    let message;
    try {
      message = JSON.parse(raw.toString());
    } catch (_) {
      return;
    }
    if (!message || typeof message !== 'object') return;

    if (message.type === 'join') {
      if (ws.playerId) return;
      const roomName = cleanRoom(message.room);
      const room = roomFor(roomName);
      if (room.players.size >= MAX_PLAYERS_PER_ROOM) {
        send(ws, { type: 'error', message: 'Room is full (12 players).' });
        return;
      }
      const id = crypto.randomUUID().slice(0, 8);
      const slot = nextFreeSlot(room);
      const angle = (slot / MAX_PLAYERS_PER_ROOM) * Math.PI * 2;
      const player = {
        id,
        ws,
        slot,
        name: cleanText(message.name, `Rumbler ${slot + 1}`, 18),
        color: colors[slot % colors.length],
        spawn: [Math.sin(angle) * 2.2, 0.8, 8.7 + Math.cos(angle) * 1.1],
        checkpoint: 0,
        finished: false,
        finishTime: null,
        finishMs: null,
        pos: null,
        vel: null,
        anim: 'idle',
        lastStateAt: 0,
        lastPosAt: 0
      };
      ws.playerId = id;
      ws.roomName = roomName;
      room.players.set(id, player);
      send(ws, { type: 'welcome', id, room: roomName, color: player.color, spawn: player.spawn, slot, players: playersPayload(room).filter((other) => other.id !== id), ...roomPayload(room) });
      broadcast(room, { type: 'player_joined', player: publicPlayer(player), ...roomPayload(room) }, ws);
      return;
    }

    if (!ws.playerId || !ws.roomName) return;
    const room = rooms.get(ws.roomName);
    const player = room && room.players.get(ws.playerId);
    if (!player) return;

    if (message.type === 'ping') {
      send(ws, { type: 'pong', serverNow: Date.now() });
      return;
    }

    if (message.type === 'start_race') {
      enterCountdown(room);
      return;
    }

    if (message.type === 'state') {
      const now = Date.now();
      if (now - player.lastStateAt < 35) return;
      player.lastStateAt = now;
      if (validVec3(message.pos || [])) {
        const nextPos = clampedVec3(message.pos, 200);
        let allowPosition = true;
        if (validVec3(player.pos || []) && player.lastPosAt) {
          const elapsed = Math.max(0.001, (now - player.lastPosAt) / 1000);
          const dx = nextPos[0] - player.pos[0];
          const dy = nextPos[1] - player.pos[1];
          const dz = nextPos[2] - player.pos[2];
          const speed = Math.sqrt(dx * dx + dy * dy + dz * dz) / elapsed;
          const respawnLike = nextPos[1] < 3 && nextPos[2] > 4 && Math.abs(nextPos[0]) < 5;
          if (speed > 45 && !respawnLike) allowPosition = false;
        }
        if (allowPosition) {
          player.pos = nextPos;
          player.lastPosAt = now;
        }
      }
      if (validVec3(message.vel || [])) player.vel = clampedVec3(message.vel, 30);
      const anim = cleanText(message.anim, 'run', 12);
      player.anim = ['idle', 'run', 'jump', 'dive', 'fall', 'finish'].includes(anim) ? anim : 'run';
      const requestedCheckpoint = Math.floor(Number(message.checkpoint) || 0);
      if (requestedCheckpoint === player.checkpoint + 1 && checkpointIsValid(requestedCheckpoint, player.pos)) player.checkpoint = requestedCheckpoint;
      broadcast(room, {
        type: 'player_state',
        id: player.id,
        pos: player.pos,
        vel: player.vel,
        anim: player.anim,
        rot: Number.isFinite(message.rot) ? message.rot : 0,
        checkpoint: player.checkpoint,
        finished: player.finished
      }, ws);
      return;
    }

    if (message.type === 'checkpoint') {
      const requestedCheckpoint = Math.floor(Number(message.checkpoint) || 0);
      if (requestedCheckpoint === player.checkpoint + 1 && checkpointIsValid(requestedCheckpoint, player.pos)) player.checkpoint = requestedCheckpoint;
      return;
    }

    if (message.type === 'finish') {
      const elapsed = room.state.roundStartAt ? Date.now() - room.state.roundStartAt : 0;
      const validFinish = room.state.phase === 'racing' && !player.finished && player.checkpoint >= 3 && validVec3(player.pos || []) && player.pos[2] <= -90 && elapsed >= MIN_RACE_MS;
      if (!validFinish) return;
      player.finished = true;
      player.finishMs = elapsed;
      player.finishTime = formatMs(elapsed);
      room.state.placements.push({ id: player.id, name: player.name, time: player.finishTime, finishMs: elapsed, placement: room.state.placements.length + 1 });
      if (!room.state.firstFinishAt) {
        room.state.firstFinishAt = Date.now();
        room.state.timers.push(setTimeout(() => enterResults(room), RESULTS_MS));
      }
      broadcastAll(room, { type: 'player_finished', id: player.id, name: player.name, time: player.finishTime, finishMs: elapsed, placement: room.state.placements.length, ...roomPayload(room) });
      if (allPlayersFinished(room)) enterResults(room);
    }
  });

  ws.on('close', () => leave(ws));
  ws.on('error', () => leave(ws));
});

setInterval(() => {
  for (const ws of wss.clients) {
    if (!ws.isAlive) {
      leave(ws);
      ws.terminate();
      continue;
    }
    ws.isAlive = false;
    ws.ping();
  }
}, 30000);

server.listen(PORT, () => {
  console.log(`Castle Rumble server listening on ${PORT}; web root ${ROOT}`);
});
