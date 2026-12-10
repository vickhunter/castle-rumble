const http = require('http');
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const { WebSocketServer } = require('ws');

const PORT = Number(process.env.PORT || 8080);
const ROOT = path.resolve(process.env.WEB_ROOT || path.join(__dirname, '..', 'web-build'));
const MAX_PLAYERS_PER_ROOM = 12;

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

function sendStatic(req, res) {
  const filePath = safeStaticPath(req.url || '/');
  if (!filePath) {
    res.writeHead(403);
    res.end('Forbidden');
    return;
  }
  const acceptsGzip = String(req.headers['accept-encoding'] || '').includes('gzip');
  const gzipPath = acceptsGzip && fs.existsSync(`${filePath}.gz`) ? `${filePath}.gz` : null;
  const servedPath = gzipPath || filePath;
  fs.readFile(servedPath, (error, contents) => {
    if (error) {
      const fallback = path.join(ROOT, 'index.html');
      if ((req.url || '').indexOf('.') === -1 && fs.existsSync(fallback)) {
        res.writeHead(200, staticHeaders(path.extname(fallback)));
        fs.createReadStream(fallback).pipe(res);
        return;
      }
      res.writeHead(404);
      res.end('Not found');
      return;
    }
    const headers = staticHeaders(path.extname(filePath));
    if (gzipPath) headers['Content-Encoding'] = 'gzip';
    headers['Vary'] = 'Accept-Encoding';
    res.writeHead(200, headers);
    res.end(contents);
  });
}

function staticHeaders(extension) {
  return {
    'Content-Type': mimeTypes[extension] || 'application/octet-stream',
    'Cache-Control': extension === '.html' ? 'no-store' : 'public, max-age=300',
    'Cross-Origin-Opener-Policy': 'same-origin',
    'Cross-Origin-Embedder-Policy': 'require-corp',
    'Cross-Origin-Resource-Policy': 'same-origin'
  };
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

function roomFor(name) {
  if (!rooms.has(name)) rooms.set(name, new Map());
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
  for (const player of room.values()) {
    if (player.ws !== except) send(player.ws, payload);
  }
}

function publicPlayer(player) {
  return {
    id: player.id,
    name: player.name,
    color: player.color,
    spawn: player.spawn,
    checkpoint: player.checkpoint,
    finished: player.finished,
    pos: player.pos
  };
}

function leave(ws) {
  if (!ws.roomName || !ws.playerId) return;
  const room = rooms.get(ws.roomName);
  if (!room) return;
  room.delete(ws.playerId);
  broadcast(room, { type: 'player_left', id: ws.playerId });
  if (room.size === 0) rooms.delete(ws.roomName);
  ws.roomName = null;
  ws.playerId = null;
}

wss.on('connection', (ws) => {
  ws.isAlive = true;
  ws.on('pong', () => { ws.isAlive = true; });

  ws.on('message', (raw) => {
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
      if (room.size >= MAX_PLAYERS_PER_ROOM) {
        send(ws, { type: 'error', message: 'Room is full (12 players).' });
        return;
      }
      const id = crypto.randomUUID().slice(0, 8);
      const index = room.size;
      const angle = (index / MAX_PLAYERS_PER_ROOM) * Math.PI * 2;
      const player = {
        id,
        ws,
        name: cleanText(message.name, `Rumbler ${index + 1}`, 18),
        color: colors[index % colors.length],
        spawn: [Math.sin(angle) * 2.2, 0.8, 8.7 + Math.cos(angle) * 1.1],
        checkpoint: 0,
        finished: false,
        finishTime: null,
        pos: null,
        lastStateAt: 0
      };
      ws.playerId = id;
      ws.roomName = roomName;
      room.set(id, player);
      send(ws, {
        type: 'welcome',
        id,
        room: roomName,
        color: player.color,
        spawn: player.spawn,
        players: Array.from(room.values()).filter((other) => other.id !== id).map(publicPlayer)
      });
      broadcast(room, { type: 'player_joined', player: publicPlayer(player) }, ws);
      return;
    }

    if (!ws.playerId || !ws.roomName) return;
    const room = rooms.get(ws.roomName);
    const player = room && room.get(ws.playerId);
    if (!player) return;

    if (message.type === 'state') {
      const now = Date.now();
      if (now - player.lastStateAt < 35) return;
      player.lastStateAt = now;
      if (Array.isArray(message.pos) && message.pos.length === 3 && message.pos.every(Number.isFinite)) {
        player.pos = message.pos.map((n) => Math.max(-200, Math.min(200, n)));
      }
      player.checkpoint = Math.max(player.checkpoint, Math.min(3, Number(message.checkpoint) || 0));
      player.finished = Boolean(message.finished);
      broadcast(room, {
        type: 'player_state',
        id: player.id,
        pos: player.pos,
        rot: Number.isFinite(message.rot) ? message.rot : 0,
        checkpoint: player.checkpoint,
        finished: player.finished
      }, ws);
      return;
    }

    if (message.type === 'checkpoint') {
      player.checkpoint = Math.max(player.checkpoint, Math.min(3, Number(message.checkpoint) || 0));
      return;
    }

    if (message.type === 'finish') {
      if (player.finished) return;
      player.finished = true;
      player.finishTime = cleanText(message.time, 'finished', 12);
      broadcast(room, {
        type: 'player_finished',
        id: player.id,
        name: player.name,
        time: player.finishTime
      });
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
