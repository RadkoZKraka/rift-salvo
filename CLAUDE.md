# Rift Salvo

Vertical space shooter in Godot 4.8 (GDScript), with roguelike perks, an upgrade shop,
bosses and NG+ loops. The owner talks to Claude in Polish; code, comments and
commit messages are in English.

## Running

Godot is not on PATH. On both Macs the editor binary is
`/Applications/Godot.app/Contents/MacOS/Godot` (4.8 stable). The `godot` MCP server
(`@coding-solo/godot-mcp`, configured in the Claude app) uses the same path via `GODOT_PATH`;
when it is connected, prefer its `run_project` / `get_debug_output` tools for running the game.

```bash
GODOT=/Applications/Godot.app/Contents/MacOS/Godot
$GODOT --headless --path . --import        # (re)import + script check; run after a fresh clone
$GODOT --path .                            # play
$GODOT --path . -- --autoplay              # self-playing ship, auto perk picks / shop buys
$GODOT --path . -- --wave=10               # start at a given wave (10 = first boss)
$GODOT --path . -- --skip-title
$GODOT --path . -- --shop --credits=20000  # open the shop straight away
```

Custom flags go after `--` and are parsed in `scripts/main.gd` (`OS.get_cmdline_user_args()`).
There are no automated tests; verify changes with a headless import (script errors show up
there) and an `--autoplay` run. The only warning expected at startup is
"2D MSAA is not yet supported for GLES3" (harmless, renderer is GL Compatibility).

## Working across two computers

The owner works on this repo from a Mac mini and a MacBook; Claude's memory is not shared
between them, so GitHub is the hand-off point.

- `.claude/settings.json` runs `.claude/hooks/sync-check.sh` at every session start: it
  fetches and reports if `main` is behind/ahead of `origin/main` or has uncommitted changes.
  When it reports something, mention it to the user at the start of the reply and offer to fix it.
- At the end of a work session, when the user is done, offer to commit and push, so the
  other computer can pull it. Commit messages are the hand-off notes — make them descriptive.

## Architecture

Everything is built in code: `scenes/main.tscn` is a single `Node2D` with `scripts/main.gd`.
There are no `.tscn` per entity and no image/audio assets — all visuals are drawn
procedurally in `_draw()` (player, enemy, boss, bullet, missile, powerup, explosion,
starfield). Keep it that way unless asked otherwise.

- `game.gd` — autoload **`Game`**: global state (score, lives, wave, NG+ `loop`, credits,
  upgrade levels, `perks` dict), signals the HUD listens to, input map (set up in code,
  not in project.godot), high score save (`user://save.cfg`), window sizing, `Game.spawn()`
  (deferred add to the world — use it instead of `add_child` from physics callbacks),
  `Game.shake()`.
- `main.gd` — builds the tree (Starfield, World, WaveManager, Camera2D, Hud, Shop,
  PerkDraft) and runs the mode flow `TITLE → (DRAFT) → PLAYING → DRAFT → SHOP → … → GAME_OVER`.
  Draft and shop run while `get_tree().paused`; World/WaveManager are `PAUSABLE`, UI is `ALWAYS`.
- `wave_manager.gd` — builds waves (formations or a boss), dives, formation fire;
  requests the checkpoint every `SHOP_EVERY` waves and loops to NG+ after `MAX_WAVE`.
- `player.gd`, `enemy.gd`, `boss.gd`, `bullet.gd`, `missile.gd` (extends Bullet),
  `powerup.gd`, `explosion.gd`, `starfield.gd` — gameplay entities.
- `hud.gd`, `shop.gd`, `perk_draft.gd` — `CanvasLayer` UIs built from code.
- `perks.gd` — `Perks.DEFS`: perk id → name/desc/max. The comment on each line names the
  script that implements its effect; read via `Game.perk(id)`.

### Key tuning constants (`game.gd`)

`MAX_WAVE = 100` (then NG+), `SHOP_EVERY = 5`, `BOSS_EVERY = 10`, `START_LIVES = 3`,
`MAX_LIVES = 9`, extra life every 30000 points, upgrade caps (weapon/damage/fire rate 5,
shield 3). Difficulty is `Game.difficulty()` (0.0 at wave 1 → 1.0 at wave 100) plus a
per-loop bonus in WaveManager. Boss `tier` grows each boss fight and unlocks attacks
(see header of `boss.gd`). Shop prices are in `shop.gd`.

### Conventions

- Upgrades survive death and NG+; perks last for the run; `Game.reset()` clears both.
- Collision layers: 1 player, 2 enemies/boss, 4 player bullets, 8 enemy bullets,
  16 pickups. Player masks 2|8|16, enemies mask 4.
- Groups: `player`, `enemies` (bosses too), `boss`, `bullets`, `powerups`.
- Viewport 480×640 (3:4), stretch `canvas_items`/`keep`; `Game.VIEW_SIZE` mirrors it.
- Typed GDScript, `class_name` on every entity script, `##` doc comments at the top of files.
- Adding a perk: add it to `Perks.DEFS` with a comment naming where it is implemented,
  then implement the effect via `Game.perk("id")` in that script.
