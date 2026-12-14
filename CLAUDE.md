# Rift Salvo

Vertical space shooter in Godot 4.8 (GDScript), with roguelike perks, an upgrade shop,
bosses and NG+ loops. The owner talks to Claude in Polish — keep it casual and
loose (an "XD" now and then is welcome, no stiff formal tone); code, comments and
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
$GODOT --path . -- --skip-title            # skip the menu: new run, no save slot
$GODOT --path . -- --daily                 # start the daily run (fixed seed)
$GODOT --path . -- --phone --touch-ui      # iPhone-shaped window, mouse acts as touch
$GODOT --path . -- --shop --credits=20000  # open the shop straight away
```

Custom flags go after `--` and are parsed in `scripts/main.gd` (`OS.get_cmdline_user_args()`).
There are no automated tests in the repo; verify changes with a headless import (script errors show up
there) and an `--autoplay` run. The only warning expected at startup is
"2D MSAA is not yet supported for GLES3" (harmless, renderer is GL Compatibility).

## iOS

`export_presets.cfg` has an "iOS" preset (team `29PBAGAK6W`, bundle
`com.radkozkraka.riftsalvo`, export project only) that writes an Xcode project to
`build/ios/` (gitignored, has a `.gdignore`). The official 4.8 simulator slice is
x86_64-only, so test on a real device:

```bash
$GODOT --headless --path . --export-debug "iOS" build/ios/RiftSalvo.ipa
cd build/ios && xcodebuild -project RiftSalvo.xcodeproj -scheme RiftSalvo -configuration Debug \
  -destination 'id=<device udid>' -derivedDataPath DerivedData -allowProvisioningUpdates build
xcrun devicectl device install app --device <udid> DerivedData/Build/Products/Debug-iphoneos/RiftSalvo.app
xcrun devicectl device process launch --device <udid> com.radkozkraka.riftsalvo
```

Free Personal Team builds expire after 7 days. Touch: drag anywhere moves the ship
(relative), a held finger fires, `Game.pause_rect` is the pause button. The battlefield is
always 1044 tall and as wide as the screen's aspect needs (360..2400, `Game.VIEW_SIZE`,
S = width / 480; portrait and landscape, resized live). Menus are 480x640 layouts scaled
with `Game.fit_menu_layer` (touches: `Game.to_menu`); the HUD rebuilds on
`Game.layout_changed`; respect `Game.safe_top/bottom/left/right`. UI `Control`s must use `MOUSE_FILTER_IGNORE`, or
they swallow touches before `_unhandled_input`.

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
  upgrade levels incl. `magnet_level`, `perks` dict), save slots (`user://slot_N.cfg`,
  autosaved at each wave start, deleted on game over), daily seed, signals the HUD listens to, input map (set up in code,
  not in project.godot), high score save (`user://save.cfg`), window sizing, `Game.spawn()`
  (deferred add to the world — use it instead of `add_child` from physics callbacks),
  `Game.shake()`.
- `main.gd` — builds the tree (Starfield, World, WaveManager, Camera2D, Hud, Shop,
  PerkDraft, MainMenu) and runs the mode flow `TITLE (menu) → (DRAFT) → PLAYING → DRAFT → SHOP → … → GAME_OVER`.
  Draft and shop run while `get_tree().paused`; World/WaveManager are `PAUSABLE`, UI is `ALWAYS`.
- `sfx.gd` — autoload **`Sfx`**: all sounds are synthesised at startup from the
  segment lists in `Sfx.DEFS` (no audio files). Play with `Sfx.play("coin")`; add a
  sound by adding an entry there.
- `pause_menu.gd` — pause screen: icon tiles for upgrades/perks (tap for a description,
  icons drawn by `icons.gd` — add one there for a new perk), RESUME / OPTIONS (sound level,
  screen shake; stored in `save.cfg`) / QUIT. iOS audio session is `Playback` so sound
  plays with the silent switch on.
- `main_menu.gd` — CONTINUE (newest slot) / PLAY (3 slots) / DAILY RUN.
- `wave_manager.gd` — builds waves (formations or a boss), dives, formation fire, a
  countdown break between waves (`intermission_started`, shown as a HUD banner);
  requests the checkpoint every `SHOP_EVERY` waves and loops to NG+ after `MAX_WAVE`.
- `player.gd`, `enemy.gd`, `boss.gd`, `bullet.gd`, `missile.gd` (extends Bullet),
  `powerup.gd`, `coin.gd`, `explosion.gd`, `starfield.gd` — gameplay entities. Credits
  only come from coins the player flies over (`Coin.burst`), pulled in by the magnet.
- `hud.gd`, `shop.gd`, `perk_draft.gd` — `CanvasLayer` UIs built from code.
- `artifacts.gd` — `Artifacts.DEFS`: passive items with a MINOR (shop, 2 random per visit)
  and a ~3x MAJOR version (pick 1 of 3 after each boss, via `PerkDraft.open_artifacts()`);
  read via `Game.artifact(id)`. Damage is a float: `Game.bullet_damage()` = damage level
  x Power pickups (+5% each, max x1.20) x Overcharger; drone bullets do 25% of it. Spread
  (bullet streams) comes from the separate "S" pickup or the shop. Coins are auto-collected
  only when a whole squadron dies before any of it reaches its slot (`WaveManager._squads`).
- `perks.gd` — `Perks.DEFS`: perk id → name/desc/max. The comment on each line names the
  script that implements its effect; read via `Game.perk(id)`.

### Key tuning constants (`game.gd`)

`MAX_WAVE = 100` (then NG+), `SHOP_EVERY = 5`, `BOSS_EVERY = 10`, `START_LIVES = 3`,
`MAX_LIVES = 9`, extra life every 30000 points, upgrade caps (weapon/damage/fire rate 5,
shield 3, magnet 3, thrusters 4; ship speed is `Game.ship_speed()`, also used to cap touch movement). Shop is split into WEAPONS and ABILITIES (`Shop.SECTIONS`). Difficulty is `Game.difficulty()` (0.0 at wave 1 → 1.0 at wave 100) plus a
per-loop bonus in WaveManager. Boss `tier` grows each boss fight and unlocks attacks
(see header of `boss.gd`). Shop prices are in `shop.gd`.

### Conventions

- Upgrades survive death and NG+; perks last for the run; `Game.reset()` clears both.
- Collision layers: 1 player, 2 enemies/boss, 4 player bullets, 8 enemy bullets,
  16 pickups. Player masks 2|8|16, enemies mask 4.
- Groups: `player`, `enemies` (bosses too), `boss`, `bullets`, `powerups`, `coins`.
- Viewport 480×1044, stretch `canvas_items`/`keep`, width set at runtime by `Game._apply_layout`.
- Gameplay randomness only through `Game.roll/pick` (`DetRng`, keyed by `Game.run_seed`);
  cosmetics only through `Game.fx`. Gameplay code runs in `_physics_process`.
- Rules (hp, damage, rewards, drops) belong to `LogicalEnemy`; `Enemy` nodes are its
  physical units. Damage goes through `WaveManager.apply_damage`.
- Tests: `./tests/run_tests.sh <godot>`; balance: `tools/balance.gd`. See GAME_CONTEXT.md §0.
- Typed GDScript, `class_name` on every entity script, `##` doc comments at the top of files.
- Adding a perk: add it to `Perks.DEFS` with a comment naming where it is implemented,
  then implement the effect via `Game.perk("id")` in that script.
