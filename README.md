# castle-rumble

Open-source mobile multiplayer obstacle-course party game prototype built with Godot.

## Current state

The repository currently contains the first playable web-alpha vertical slice:

- one colorful obstacle-course race level;
- capsule player movement with jump and dive;
- keyboard controls plus mobile-oriented joystick/buttons;
- rotating sweepers, collapsing tiles, bounce pad, moving platforms, checkpoints, water reset, finish results, and rematch;
- simple bot racers in offline practice;
- browser multiplayer rooms for up to 12 players, synchronized through a lightweight WebSocket relay;
- Nano Banana 3 concept references in `art/references/`.

The hosted web alpha is intentionally simple: player collision, authoritative physics, moderation, Nakama accounts, Android export validation, deeper avatar customization, and creator tooling are not implemented yet.

## Run locally

Use Godot 4.4.1 or a compatible Godot 4.x editor:

```bash
godot --path .
```

Desktop controls: WASD or arrow keys, Space to jump, Shift/Ctrl to dive. On touch layouts, use the joystick and buttons.

## Headless validation

```bash
godot --headless --path . --quit
timeout 20 godot --headless --path . --script res://tests/smoke.gd
```

CI runs the same smoke test with Godot 4.4.1.

## Hosted web alpha

The current public alpha is deployed at `https://castle-rumble.dailystarapp.workers.dev/`. Open the link in a browser, enter a name, keep the same room code as your friends, and press **Play with friends**. The default room is `castle`.

The production alpha uses a Cloudflare Worker: static exported game files are served from R2, and room realtime state is coordinated by a Durable Object at `/ws`.

## Web alpha server

The `server/` Node service is the local/Docker fallback for serving the exported Godot web build in `web-build/` and relaying room state at `/ws`:

```bash
cd server
npm ci
PORT=8080 npm start
```

Open `http://localhost:8080`, enter a name, keep the same room code as your friends, and press **Play with friends**.
