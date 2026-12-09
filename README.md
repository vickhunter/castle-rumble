# castle-rumble

Open-source mobile multiplayer obstacle-course party game prototype built with Godot and Nakama.

## Current state

The repository currently contains the first playable offline vertical slice:

- one colorful obstacle-course race level;
- capsule player movement with jump and dive;
- keyboard controls plus mobile-oriented joystick/buttons;
- rotating sweepers, collapsing tiles, bounce pad, moving platforms, checkpoints, water reset, finish results, and rematch;
- simple bot racers;
- Nano Banana 3 concept references in `art/references/`.

Multiplayer, Nakama, Android export validation, avatar customization, and creator tooling are not implemented yet.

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
