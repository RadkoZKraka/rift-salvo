# Rift Salvo: Game Context Handover

> **Update (ruleset v1, after `b7dbcac`):** deterministic seeds, logical enemies and the
> constant-height battlefield are implemented. Section 0 describes them and wins over
> any older statement below. Sections 5 and 8 keep their old text only as history.

This handover covers game design, balance and architecture. It describes the repository at commit `b7dbcac` (2026-12-14). All numbers are taken from the code. Where the code and the design discussions disagree, this document says so. In tables and labels:

- **[IMPL]**: implemented
- **[PARTIAL]**: partially implemented
- **[PLANNED]**: planned
- **[PROPOSED]**: proposed
- **[UNKNOWN]**: not known

Formulas are written in GDScript or close to it.

- `d` = `Game.difficulty()` = `clamp((wave - 1) / 99, 0, 1)`. It is 0.0 at wave 1, 1.0 at wave 100 and resets to 0 at each NG+ loop.
- `loop` = NG+ counter. It is 0 on the first playthrough.
- `lerp(a, b, d)` = `a + (b - a) * d`.

---

## 0. Ruleset v1: seeds, logical enemies, dynamic battlefield

The owner's task "Deterministic Seeds and Dynamic Battlefield Scaling" was carried out in five stages. Player stats, perk values, artifact caps, the difficulty curve, shop prices, boss progression, NG+ rules and the opening squad design did **not** change.

### 0.1 Seeds and keyed RNG (`scripts/det_rng.gd`, `class_name DetRng`)
- `DetRng.roll(seed, domain, event_id, index) -> [0, 1)`. It is a pure function with no stream and no state, so call order cannot change any result.
- **Hash:**
  - Key string: `"%d/%s/%s/%d" % [seed, domain, event_id, index]`, encoded as UTF-8.
  - FNV-1a 32-bit (offset 2166136261, prime 16777619), then the murmur3 `fmix32` finalizer.
  - Result: `h / 2^32`.
  - `tests/det_rng_reference.py` holds a Python copy and the test vectors. `tests/test_rng.gd` checks the GDScript version against them.
- `DetRng.shuffled(items, seed, domain, event)` is Fisher–Yates driven by `roll`. Callers sort the input first: canonical order.
- **Event ids:**
  - Wave-scoped ids start with `Game.wave_key()` = `L<loop>_W<wave>`, so NG+ never repeats an id.
  - Enemies: `L0_W3_E12`. Squads: `_S#`. Minions: `_M#`. Dives: `_D#`. Formation shots: `_F#`. Boss rings: `_R#`.
  - Run counters in `Game.counters` (saved): crits use `A<attack>_P<projectile>`, plating uses `H<incoming hit>`.
- **Domains:**
  - Drafts and offers: `perk_draft` (event `<wave>_R<reroll>`), `artifact_offer`, `artifact_loot`, `auto_pick`.
  - Drops: `pickup_drop`, `pickup_kind`.
  - Combat: `critical_hit`, `plating`.
  - Waves and formation: `formation_pattern`, `squad_pattern`, `dive_pick`, `dive_unit`, `dive_aim`, `dive_shot`, `fire_pick`, `boss_ring`.
  - `anim`: the pre-dive shake phase. It moves the hitbox, so it is keyed.
- **Cosmetic randomness is isolated** and never touches gameplay:
  - `Game.fx` covers explosions, sparks, camera shake, starfield, coin burst velocity and phase, and the boss dying jitter.
  - `Sfx` has its own pitch RNG.
  - `test_rng.gd` lint-checks that no script calls the global `randf/randi/randomize/seed/shuffle/pick_random`.
- **Seed per run:**
  - Random by default (`DetRng.random_seed()`, 1..999 999 999).
  - SLOTS screen: the "SEED" row takes a number, or text (hashed), for the next new run.
  - The seed is shown in the pause menu ("(daily)" / "(migrated)") and on the game-over screen.
- **Daily:** fixed seed `Game.DAILY_SEED = 20261214`. Date-based seeds were not approved. The menu text no longer claims identical runs.
- **Saves:** each slot stores `seed`, `ruleset` (`Game.RULESET_VERSION = 1`), `seed_migrated` and `counters`.
  - Migration policy: a save with no seed or another ruleset keeps its progression and is marked `seed_migrated`. It keeps its seed if it has one, otherwise it gets a new random seed.
  - Its future rolls are deterministic from that point. Its past is not replayable.
- **Fixed timestep:** all gameplay (player, enemies, boss, bullets, missiles, coins, pickups, waves) runs in `_physics_process` at 60 Hz. Hits are resolved in a stable order (see 0.2). Same seed + same inputs + same resize schedule gives the same run (test: `test_transform.gd`, "same seed + same rotation schedule").
- Formation sway time now restarts each wave, so a resumed save plays the same as a live run.

### 0.2 Logical enemies (`scripts/logical_enemy.gd`, `scripts/enemy.gd`, `scripts/wave_manager.gd`)
- A **LogicalEnemy** is the unit of game rules: kind, `max_hp`, `remaining_hp`, points, coins, squad, formation cell. It is drawn by 1..k **physical units** (`Enemy` nodes). Each unit holds a float share of the hp.
  - Invariant: Σ unit hp = `remaining_hp`.
- Base hp: Grunt 1, Shooter 2, Tank 4. Hp formula: `round(base · (1+6d+13d²)(1+loop))`, unchanged from before.
- **WaveManager is the combat authority.**
  - Bullet overlaps are queued during the physics flush. They are resolved at the start of the next WaveManager physics tick, sorted by (attack id, projectile index, target id).
  - Each bullet hits a logical enemy at most once.
- **Damage:**
  - It goes into the unit that was hit. What that unit can't absorb flows to its siblings (same logical enemy only, unit_index order), with a link flash (`LinkFx`).
  - Overkill beyond the logical enemy is wasted (`stats.damage_wasted`). It never spills to other enemies.
- **Death is idempotent.** Signals:
  - `physical_enemy_destroyed(unit, reason)` with `Reason {KILL, TRANSFORM, DESPAWN}`;
  - `logical_damage_applied`, `logical_enemy_defeated`, `logical_reward_granted`;
  - `Game.battlefield_transformed`.
- **Rewards** come once per logical enemy:
  - Grunt 100 pts / 5 cr, Shooter 150 / 7, Tank 300 / 15. Both are ×(1+loop). Score ×2 if it died diving.
  - One `pickup_drop` roll and one `pickup_kind` roll, keyed by the logical id. They give the same result at any population.
  - Minions give score but no coins or drops.
- **Perks, normalized:**
  - Pierce counts logical targets.
  - Volatile Hulls: one blast per logical kill, through a queue. Each blast hits every other logical enemy in range once (its nearest unit) and never the boss. Chains are allowed, and an enemy can't die twice.
  - Seeker missiles keep chasing the same logical enemy through a sibling when their unit vanishes.
  - Crit is one keyed roll per projectile.
- Ramming a unit kills its whole logical enemy (`Enemy.rammed()`, applies exactly the remaining hp).
- **Clean sweep** counts logical squad members. It can't be gained by rotating.

### 0.3 Battlefield (`Game._apply_layout`, `project.godot`)
- **Constant logical height** `Game.FIELD_H = 1044`.
  - Reference: iPhone 16 Pro portrait, 1206×2622 px → 480 × 1043.6, the size the game already used on that phone.
  - Verified by computation and by the desktop `--phone`-style runs. **Not yet confirmed from the device's own log**: the iOS build prints a `[layout]` line at startup to check this.
- **Width** follows the aspect ratio: `W = clamp(round(1044 · win_w / win_h), 360, 2400)`.
  - `S = W / 480`.
  - Beyond the clamp the view is letterboxed (aspect `keep`), so S ≤ 5 caps the population.
  - iPhone 16 Pro landscape gives W 2270 (S 4.73).
- `project.godot`: viewport 480×1044, stretch `canvas_items` / `keep`, handheld orientation **sensor** (6).
  - On resize `content_scale_size` is set to W×1044.
  - Resizes are debounced (0.25 s) and applied at the start of a physics tick (`Game` has process priority −200).
- **UI is separate from combat scaling:**
  - Menus stay 480×640 layouts, scaled by `ui_scale = min(W/480, H/640)` and centred (`Game.fit_menu_layer`, `Game.to_menu` for touches).
  - The HUD is rebuilt on `layout_changed` and respects all four safe-area insets.
- **Population:** `N_physical ≈ round(N_logical · S)` through Bresenham allocation (`WaveManager.population_for(seq, S)`, at least 1 unit). Kind composition is preserved.
  - Integer allocation means one logical enemy may have 3 units and the next 4 at S = 3.85. The **per-unit** hp therefore differs; the logical hp does not.
- **Formation:** a cell's units sit side by side. Spacing and sway scale with S, so the formation spans the same fraction of the screen. Entry and dive paths store x as a fraction of W.
- Desktop opens at the reference portrait shape (S = 1). `--phone` and `--landscape` preview phone shapes, and the window can be resized freely.

### 0.4 Mid-wave transform (`WaveManager.transform_battlefield`)
- Runs when W changes. It is atomic: one call between physics ticks.
- Every gameplay node's x is scaled by `new_W / old_W`: player, bullets, coins, pickups and boss. y, velocities, timers and path progress are untouched.
- Each living logical enemy gets `desired = clamp(ceil(full · remaining / max), 1, full)` units:
  - surplus units leave with reason TRANSFORM (no score, coins, drops, blasts, squad progress or sweep);
  - new units copy a sibling's motion state;
  - hp is re-split evenly from the logical value.
- Completed enemies never come back. The boss is never split; its hp, state and timers are kept.
- An enemy bullet that the remap would put on the ship is moved back along its own path to just outside contact. It is not deleted.
- Tests: S = 1.0, 1.5, 2.0, 3.85, 4.69, 5.0 and narrow widths 360 / 400, the seed 666 portrait → landscape → portrait scenario, the boss, and a 90-resize stress test while fighting.

### 0.5 Tooling
- **Tests:** `./tests/run_tests.sh [godot] [filter]` runs `test_rng.gd`, `test_combat.gd` and `test_transform.gd` headless with `--test-saves` (the user's saves are never touched).
- **Balance mode:**
  ```
  $G --headless --path . --fixed-fps 60 -s res://tools/balance.gd -- --test-saves \
     --seeds=666,1234 --widths=480,1848,2270 --waves=1-12 [--csv]
  ```
  - The ship is autopiloted and can't die (`Player.god_mode`: hits are counted, not applied).
  - The shop is skipped and boss loot is auto-picked (keyed).
  - One row per wave: seed, width, S, logical/physical counts, logical hp, applied/wasted damage, clear time, kills, enemy attacks, hits taken, credits, score, pickup opportunities/drops/collections, blasts, pierce uses, crits, rams, sweeps, transforms.
- **Debug overlay:** F3, tapping SEED in the pause menu, or `--debug-overlay`. It shows seed, ruleset, battlefield, S, UI scale, logical/physical counts, remaining hp and FPS.
- `--field-width=N` forces a width; `--print-layout` logs the layout.

### 0.6 Findings and open decisions (not hidden behind multipliers)
- **The attack schedule does not scale with S** (`WaveManager.THREAT_FIRE_SCALE = 0`). Formation fire and dives are per logical enemy, as before. Balance run, seed 666, waves 1–9, no upgrades:

  | | Clear time | Enemy attacks |
  |---|---|---|
  | S = 1 | 15–41 s | baseline |
  | S = 4.73 | 19–98 s | about 2× |

  - Attacks double because waves last longer.
  - Damage, score and logical hp per wave match.
  - Credits differ only through which coins the autopilot reaches.
  - Whether a wide screen should hit harder or clear faster is an **owner decision**. It is not tuned yet.
- The autopilot chases the lowest enemy. On a wide field it travels far, so clear-time numbers overstate what a human would see.
- Enemy aim stays clamped (`AIM_CLAMP 0.6`). In a formation, the unit nearest the player in x takes the shot, so the player can't hide at the sides.
- The upgrade HUD now shows **SHOTS** as bullet streams (1, 2, 3, 4, 6). The fire-rate and Salvage Lens descriptions now state their real effect.
- Physics interpolation is not enabled. Visual movement runs at the 60 Hz tick.

---

## 1. Game Overview

### Concept and genre
- **Genre:** a vertical, fixed-screen arcade shooter with formations, run on a roguelite structure.
  - Enemies fly in on Bézier entry paths, settle into a swaying grid, and dive at the player. This is the classic formation/dive shooter pattern.
  - The run adds perk drafts, a shop, artifacts, bosses every 10 waves and NG+ loops after wave 100.
- **Inspirations:** none are recorded explicitly. The formation, dive and entry mechanics follow the classic formation-shooter genre.
- **Design philosophy (from code and repeated decisions):**
  - Everything is procedural. There are no image or audio assets: all visuals come from `_draw()` and all sounds are synthesized at startup.
  - The game is mobile-first and portrait, with touch controls via relative drag.
  - Runs are short-session friendly: autosave at every wave start and 3 save slots.
  - Readability fixes were applied on request: bright enemy bullets, dive warnings, damage tint and descriptions on tap.
- **Owner language:** the owner discusses in casual Polish. Code, comments and commits are in English.

### Core loop
```
Main menu (CONTINUE / PLAY: 3 slots / DAILY RUN)
 -> starting perk draft (pick 1 of 3)
 -> wave N:
      4 s break with a countdown (2.5 s before wave 1; +2 s on the NG+ transition)
      formation wave, or a boss every 10th wave
 -> if N % 5 == 0 (checkpoint):
      [boss wave only] pick 1 of 3 MAJOR artifacts
      perk draft (pick 1 of 3, paid rerolls)
      shop (upgrades + 2 MINOR artifacts)
 -> after wave 100: NG+ (loop += 1, wave = 1, harder scaling; everything kept)
 -> death (0 lives) = run over; the slot is deleted; only the high score persists
```

### Current gameplay experience
- **Controls:** the ship moves anywhere on screen. Touch: dragging anywhere moves the ship (relative), and holding a finger fires.
- **Enemies:** they arrive in squadrons and form a grid at the top. Some dive with a 0.6 s warning, and some shoot aimed bullets.
- **Credits:** coins fly out of killed ships and must be collected. The magnet ability, a vacuum on clean sweeps, and CREDITS pickups also give credits.
- **Pickups:** P (damage +5%), S (+1 weapon spread level), R (rapid fire), $ (credits), 1UP.
- **Checkpoints and pause:** every 5 waves there is a perk draft and then a shop. Bosses add an artifact pick. The pause menu shows icon tiles for stats, perks and artifacts, with a description on tap.

### Platforms and orientation
- **Primary platform:** iOS, iPhone, portrait.
  - Export preset "iOS": bundle `com.radkozkraka.riftsalvo`, min iOS 15.0, `targeted_device_family=2`.
  - `display/window/handheld/orientation=1` (portrait).
  - Tested device: iPhone 16 Pro.
- **Desktop (macOS)** is used for development: a 3:4 window, keyboard and gamepad.
  - The `--phone` flag previews a 390×844-shaped window.
- **Not exported:** Android and Web. No presets exist for them.

### Development status
- 7 commits:
  - `8ab4faa`: initial game.
  - `1aa3128`: iOS, save slots, daily, polish.
  - `b7dbcac`: artifacts, sounds, pause menu, balance changes.
- The game is playable end to end on desktop and on the iPhone, using debug builds with a free Personal Team signing that expires after 7 days.
- There is no release, no store build, no analytics and no telemetry.
- Balance has not been measured by systematic playtests. All "balance" values are hand-picked.

---

## 2. Player and Combat

### Player constants (`scripts/player.gd`, `class_name Player`)
| Constant | Value | Meaning |
|---|---|---|
| hitbox | circle r = 9 | `CollisionShape2D` |
| base speed | 250 px/s | via `Game.ship_speed()` |
| `TOUCH_SENSITIVITY` | 1.4 | finger drag delta × 1.4 = queued ship movement |
| `TOUCH_SPEED_FACTOR` | 1.6 | touch movement capped at `ship_speed × 1.6` px/s |
| touch drag buffer cap | 160 px | pending drag is clamped (prevents drift) |
| `BASE_FIRE_DELAY` | 0.24 s | 4.17 shots/s |
| `FIRE_RATE_STEP` | 0.88 | delay × 0.88 per fire-rate level |
| `RAPID_MULTIPLIER` | 0.5 | Rapid halves the delay |
| `RAPID_DURATION` | 10 s | base Rapid duration |
| `INVULN_TIME` | 2.5 s | invulnerability at spawn (run start) |
| `RESPAWN_BARRIER` | 5.0 s | invulnerability after losing a ship (respawn in place) |
| `BULLET_SPEED` | 640 px/s | player bullets |
| `DRONE_DAMAGE` | 0.25 | drone bullet = 25% of `bullet_damage()` |
| movement bounds | x ∈ [18, W−18], y ∈ [safe_top+70, H−40−safe_bottom] | full screen |

### Global run state defaults (`scripts/game.gd`, autoload `Game`)
| Variable | Start | Max | Notes |
|---|---|---|---|
| lives | 3 (`START_LIVES`) | 9 (`MAX_LIVES`) | +1 every 30000 score (`EXTRA_LIFE_EVERY`) |
| weapon_level | 1 | 5 (`MAX_WEAPON`) | bullet streams [1, 2, 3, 4, 6] |
| damage_level | 1 | 5 (`MAX_DAMAGE`) | base damage per bullet |
| fire_rate_level | 0 | 5 | |
| speed_level | 0 | 4 | Thrusters |
| magnet_level | 0 | 3 | |
| shield | 0 | 3 | consumable charges |
| power_bonus | 0.0 | 0.20 | +0.05 per P pickup |
| perks | {} | per-perk max | `Perks.DEFS` |
| artifacts | {} | unbounded | id -> [minor_count, major_count] |
| credits | 0 | — | |

### Movement
```
speed = 250 * (1 + 0.12*speed_level + 0.10*perk("afterburner") + artifact("ion_coil"))   # additive
keyboard/gamepad: position += input_vector * speed * delta
touch: _touch_drag += drag.relative * 1.4
       step = _touch_drag.limit_length(speed * 1.6 * delta); position += step; _touch_drag -= step
       _touch_drag limited to 160 px; hitting a wall zeroes the pending drag on that axis
```
- Example: Thrusters 4 + Afterburner 2 + one major Ion Coil gives 250 × (1 + 0.48 + 0.20 + 0.15) = 457.5 px/s.
- Movement runs in `_process` with a variable delta. It is not a fixed timestep.
- Input map (set in code, `Game._setup_input`):
  - Move: arrows / WASD / D-pad / left stick.
  - Shoot: Space / J / Z / A button.
  - Pause: P / Esc / Back.
  - Fullscreen: F11 / Alt+Enter.
- Touch:
  - Any touch outside `Game.pause_rect` (Rect2(0, 30+safe_top, 64, 44)) counts as "firing" while held, and its drag moves the ship.
- Debug autopilot (`--autoplay`): the ship steers toward the lowest visible enemy, fires constantly and is invulnerable.

### Weapons and firing
```
fire_delay = 0.24 * 0.88^fire_rate_level * (0.5 if rapid_timer > 0 else 1) / (1 + artifact("reactor"))
```
| fire_rate_level | 0 | 1 | 2 | 3 | 4 | 5 |
|---|---|---|---|---|---|---|
| delay (s) | 0.240 | 0.211 | 0.186 | 0.164 | 0.144 | 0.127 |
| shots/s | 4.17 | 4.73 | 5.38 | 6.11 | 6.95 | 7.90 |

The shop text says "12% faster". The real per-level speedup is 1/0.88 = +13.6% shots/s.

Weapon spread patterns (offset from ship + (0, −16), angle in degrees from vertical):

| weapon_level | streams | layout |
|---|---|---|
| 1 | 1 | (0,0) 0° |
| 2 | 2 | (±6,0) 0° |
| 3 | 3 | (0,0) 0°, (±8,4) ±8° |
| 4 | 4 | (±5,0) 0°, (±10,4) ±10° |
| 5 | 6 | (±5,0) 0°, (±9,4) ±8°, (±12,6) ±18° |

- **Drones (perk `drone`, max 2):**
  - Each drone fires one straight bullet per main-gun shot.
  - Positions: ship ± (30, 6 + 3·sin(3t + i)).
  - Damage: `bullet_damage() × 0.25`.
- **Seeker missiles (perk `homing`, max 3):**
  - Fired only while firing, every `1.5 / stacks` s, alternating sides (±12 px).
  - Speed 380, turn rate 5; they home on the nearest visible node in the `enemies` group (bosses included).
  - Damage = `bullet_damage() × 2`. Missiles never crit and never pierce. They are drawn and collide like bullets (`Missile extends Bullet`).
- **Rapid:**
  - An R pickup sets `rapid_timer = rapid_duration()`.
  - `rapid_duration = 10 + 5*perk("overdrive") + artifact("capacitor")`.
  - The timer only counts down while firing. On touch, firing = any finger down.
  - Losing a ship resets Rapid to 0.

### Damage formulas
```
bullet_damage() = (damage_level + 2*perk("glass")) * (1 + power_bonus) * (1 + artifact("overcharger"))   # float
per bullet: dmg = bullet_damage() * damage_scale   # damage_scale: 1.0 main gun, 0.25 drones
crit: if randf() < 0.1*perk("crit"): dmg *= 3      # rolled per bullet incl. drone bullets
missile: dmg = bullet_damage() * 2                  # no crit roll
```
- Damage is a float. Enemy HP is a float, rounded to an integer at spawn.
- Pierce: `bullet.pierce = perk("pierce")`. Each hit decrements it; the bullet is freed when it is 0. Damage does not fall off per pierce. Pierce applies to drone bullets too.
- Example, max build without artifacts or glass: (5) × 1.20 = 6.0 per bullet.
  - 6 streams × 7.9 shots/s = 284 dmg/s across the spread.
  - Single-target DPS is lower. Only the 2 center streams (±5 px, 0°) reliably hit one 11–15 px enemy, so about 95 dmg/s, plus angled streams at close range.
- Starting DPS: 1 × 4.17 = 4.17 dmg/s.

### Collisions and hitboxes
| Entity | Shape | Layer | Mask |
|---|---|---|---|
| Player | circle 9 | 1 | 2 (enemies) \| 8 (enemy bullets) \| 16 (pickups/coins) |
| Grunt / Shooter | circle 11 | 2 | 4 |
| Tank | circle 15 | 2 | 4 |
| Boss | circle 36 | 2 | 4 |
| Player bullet / missile | rect 4×14 | 4 | 0 (`monitoring=false`) |
| Enemy bullet | circle 4 | 8 | 0 |
| PowerUp | circle 12 | 16 | 0 |
| Coin | circle 10 | 16 | 0 |

- Godot `Area2D` overlap signals are used. Entities move in `_process`, and overlaps are evaluated at physics ticks (60 Hz default).
- Bullets are freed 30 px outside the view.
- Ramming:
  - Touching a visible enemy deals `take_damage(999)` to it, so it dies with full score, coins and drops.
  - The player takes a hit.
  - Touching the boss: the player takes a hit and the boss takes no damage.
- `_check_contact()` re-checks overlaps every frame while the player is not invulnerable. This catches the case where the player was already overlapping when invulnerability ended.

### Defense: hit resolution order (`Player._take_hit`)
```
if invulnerable: ignore (enemy bullets pass through, not consumed)
1. Ablative Plating: if randf() < min(artifact("plating"), 0.5): no damage, invuln 0.6 s (+phase)
2. Shield: if shield > 0: shield -= 1, invuln 1.0 s (+phase)
3. lose_life(); rapid_timer = 0
   if lives == 0 and use_perk("second_wind"): add_life()   # consumes one stack
   if lives == 0: player destroyed -> GAME OVER
   else: invuln RESPAWN_BARRIER 5.0 s (+phase), respawn in place
_set_invuln(t): t += artifact("phase")
```
- There are no HP or armor values. Every enemy bullet, contact or boss touch is exactly one hit.
- Healing sources:
  - lives: 1UP pickup, shop, every 30000 score, Second Wind;
  - shields: shop, or the Shield Recharger perk (+1 shield after every cleared wave if shield < 3).
- Glass Cannon: when picked, it immediately removes a life (`max(1, lives−1)`).

---

## 3. Enemies and Waves

### Enemy types (`scripts/enemy.gd`, `class_name Enemy`, `enum Kind {GRUNT, SHOOTER, TANK}`)
`m = (1 + 6d + 13d²) * (1 + loop)`; `hp = roundi(base * m)`; `points = base_points * (1 + loop)`.

| Kind | Color (RGB) | Meaning | HP base | Points | Radius | Shape | Dive shots |
|---|---|---|---|---|---|---|---|
| GRUNT | green (0.4, 1.0, 0.5) | weakest; formation-fires only from wave 15 or NG+ | 1 | 100 | 11 | winged bug | 1 if wave ≥ 8 or loop > 0, else 0 |
| SHOOTER | pink/magenta (1.0, 0.4, 0.9) | always shoots | 2 | 150 | 11 | glowing | 2 |
| TANK | orange (1.0, 0.65, 0.2) | heavy, big blast | 4 | 300 | 15 | hexagon | 3 |
| Boss minion | green (GRUNT) | kamikaze, `kamikaze=true` | 1 × m | 100 | 11 | grunt | per grunt rule |

- **Visual states:**
  - Hit flash: white for 0.08 s.
  - Damage tint: lerp toward dark red by `0.45·(1−hp/max_hp) + 0.15`, with crack marks.
  - WARNING: blinking marker for 0.6 s before a dive (kamikaze 0.36 s), plus a "dive" sound.
  - DIVING: a trail.
- **States:** WAITING (invisible, delay) → ENTERING (Bézier to slot) → FORMATION → WARNING → DIVING → RETURNING (from y = −30 at 240 px/s to slot) → FORMATION.
- **Dying in a dive** gives double score. Coins are not doubled.

HP by wave (loop 0). Values for NG+ k are multiplied by (1+k).

| wave | d | m | Grunt | Shooter | Tank |
|---|---|---|---|---|---|
| 1 | 0 | 1.00 | 1 | 2 | 4 |
| 10 | 0.091 | 1.65 | 2 | 3 | 7 |
| 20 | 0.192 | 2.63 | 3 | 5 | 11 |
| 30 | 0.293 | 3.87 | 4 | 8 | 15 |
| 50 | 0.495 | 7.15 | 7 | 14 | 29 |
| 75 | 0.747 | 12.75 | 13 | 25 | 51 |
| 99 | 0.990 | 19.68 | 20 | 39 | 79 |

### Enemy attacks
- **Bullet speed** (all enemies and the boss): `min(lerp(160, 290, d) + 10*loop, 340)` px/s. Cryo Field multiplies the velocity by `0.85^stacks` at spawn.
- **Aimed shot** (`Enemy.fire_at_player`):
  - Aimed at the player, but the angle from straight down is clamped to ±0.6 rad (±34.4°).
  - Spawns at enemy + (0, 10).
- **Formation fire** (`WaveManager._process`):
  - Every `fire_interval() = lerp(2.2, 0.55, d) / (1 + 0.1*loop)` s, one random formation enemy fires.
  - Eligible: Shooters and Tanks always; Grunts only if wave ≥ 15 or loop > 0.
  - Fire rate is **per wave, not per enemy**, so more enemies do not mean more formation bullets.
- **Dives:**
  - Every `dive_interval() = lerp(3.0, 0.8, d) / (1 + 0.1*loop)` s.
  - `divers_per_wave() = 1 + int(d*2.99)` (1–3) random formation enemies dive at `player_x + rand(−40, 40)`.
  - Duration `lerp(2.9, 1.6, d)` s.
  - Path: cubic Bézier `p0 = pos`, `p1 = pos + (−side·90, −80)`, `p2 = (tx − side·60, H·0.7)`, `p3 = (clamp(tx + side·100, 20, W−20), H+40)`.
  - Dive shots fire at path parameter t starting at rand(0.25, 0.4), every +0.12.
- **First timers in a wave:** dive at `rows*1.1 + 2.5` s, fire at `rows*1.1 + 1.0` s.

Example intervals:

| wave | dive interval | dive duration | divers | fire interval | bullet speed |
|---|---|---|---|---|---|
| 1 | 3.00 | 2.90 | 1 | 2.20 | 160 |
| 25 | 2.47 | 2.58 | 1 | 1.80 | 192 |
| 50 | 1.91 | 2.26 | 2 | 1.38 | 224 |
| 75 | 1.36 | 1.94 | 3 | 0.97 | 257 |
| 99 | 0.82 | 1.61 | 3 | 0.57 | 289 |

### Wave generation (`scripts/wave_manager.gd`, `class_name WaveManager`)
```
_spawn_wave():
  rows = 3 + int(d*2.99)          # 3..5   (4 from wave 35, 5 from wave 68)
  cols = 6 + int(d*3.99)          # 6..9   (7 from wave 26, 8 from wave 51, 9 from wave 76)
  _reserve = wave_budget() = int(lerp(26, 110, d)) + 30*loop     # total enemies this wave
  _pattern_offset = randi() % 4
  opening squadron: ALL rows*cols cells in ONE _send_squadron(by_row=true) call
     delay = row*1.1 + col*0.13; entry pattern = patterns[(row + offset) % 6]
  reinforcements (while _reserve > 0):
     _reinforce_timer counts down from REINFORCE_COOLDOWN = 3.5
     trigger if (no enemies alive) or (free_cells >= cols and timer <= 0)
     free cells shuffled; up to `cols` sent as ONE squadron on one random pattern, delay i*0.16
  entry_time = lerp(2.5, 1.7, d) s (Bézier p0 -> p1 -> p2 -> live slot position)
  wave clear = no node in group "enemies" (and reserve 0) and a player exists
```
Kind by grid row (`_kind_for_row`, `veteran = loop > 0`):
```
row 0 and (wave >= 12 or veteran)   -> TANK
row <= 1 and (wave >= 4 or veteran) -> SHOOTER
row 2 and wave >= 60                -> SHOOTER
else                                -> GRUNT    (rows 3-4 always GRUNT)
```
Reinforcements take the kind of the cell they fill. In practice the player kills the lower rows first, so reinforcements skew toward bottom rows, which hold grunts. This has not been measured.

Formation geometry:
```
slot offset = ((col - (cols-1)/2) * 40, (row - (rows-1)/2) * 34)       # SPACING (40, 34)
slot_position = (W*0.5 + sin(0.7t)*36, 150) + offset * (1 + 0.07*sin(1.9t))
```
Width at 9 columns: 320 × 1.07 + 2 × 36 sway ≈ ±207 px around the center, so x ≈ 33…447 on W = 480.

Entry patterns (`_entry_patterns`, W = view width; absolute px otherwise):
```
0: (-30,420) -> (300,540) -> (400,170)
1: (W+30,420) -> (W-300,540) -> (W-400,170)
2: (0.3W,-30) -> (0.3W,400) -> (0.85W,300)
3: (0.7W,-30) -> (0.7W,400) -> (0.15W,300)
4: (-30,120) -> (0.8W,600) -> (0.2W,500)
5: (W+30,120) -> (0.2W,600) -> (0.8W,500)
```

Per-wave population (loop 0). Est. credits assume a uniform row mix and all coins collected.

| wave | rows×cols (grid) | budget | row kinds (row 0 first) | est. coin credits | total wave HP (est.) |
|---|---|---|---|---|---|
| 1 | 3×6 (18) | 26 | G G G | 130 | 26 |
| 4 | 3×6 | 28 | S S G | 177 | 47 |
| 12 | 3×6 | 35 | T S G | 315 | 152 |
| 25 | 3×6 | 46 | T S G | 414 | 337 |
| 30 | 3×7 (21) | 50 | T S G | 450 | 450 |
| 50 | 4×7 (28) | 67 | T S G G | 536 | 955 |
| 60 | 4×8 (32) | 76 | T S S G | 646 | 1558 |
| 75 | 5×8 (40) | 88 | T S S G G | 686 | 2235 |
| 99 | 5×9 (45) | 109 | T S S G G | 850 | 4295 |

### Wave timing
- `WAVE_BREAK = 4.0` s before each wave (2.5 s before the first). +2.0 s when NG+ starts.
- The HUD shows a countdown bar.
- Every 10th wave is a boss (`BOSS_EVERY = 10`).
- Every 5th wave cleared triggers a checkpoint (`SHOP_EVERY = 5`).
- After wave 100 (`MAX_WAVE`), `Game.start_next_loop()` runs: loop += 1, wave = 0, then the next wave is 1.
- Enemy bullets are removed at checkpoints and when a boss starts dying.

### Bosses (`scripts/boss.gd`, `class_name Boss`)
```
tier = int(wave/10) + loop*10          # wave 10 -> 1 ... wave 100 -> 10; NG+1 wave 10 -> 11
max_hp = 300 + 700*(tier-1)
color hue = [0.0,0.08,0.15,0.3,0.5,0.6,0.75,0.85,0.92,0.97][(tier-1)%10]
enters to y=115 at 80 px/s (invulnerable while entering; bullets pass through)
movement: x = W/2 + sin(t*s)*150, y = 115 + sin(t*s*1.7)*25, s = 0.55 + 0.04*tier (x1.4 enraged)
enraged when hp < 50%: all attack timers x0.7
fan:    every max(0.5, 1.7-0.1*tier)*rage s, count 3 + min(int((tier-1)/2), 4), 12° apart, aimed
ring:   tier>=2, every max(1.6, 4.5-0.25*tier)*rage s, count min(10+2*tier, 30), speed x0.8, random start angle
minions: tier>=3, every max(3.0, 8.0-0.4*tier)*rage s, count 2 + int(tier/4), kamikaze grunts diving at player_x ± 50
spiral: tier>=4, every max(0.06, 0.16-0.008*tier) s, arms 1 + int(tier/7), +0.42 rad per shot, speed x0.7
death: 2 s dying animation, then score 5000*tier, Coin.burst(150*tier credits, max 16 coins),
       guaranteed SPREAD pickup + CREDITS pickup
```
| tier | HP | fan (s, n) | ring (s, n) | minions (s, n) | spiral (s, arms) | coins |
|---|---|---|---|---|---|---|
| 1 | 300 | 1.6, 3 | – | – | – | 150 |
| 2 | 1000 | 1.5, 3 | 4.0, 14 | – | – | 300 |
| 3 | 1700 | 1.4, 4 | 3.75, 16 | 6.8, 2 | – | 450 |
| 5 | 3100 | 1.2, 5 | 3.25, 20 | 6.0, 3 | 0.12, 1 | 750 |
| 7 | 4500 | 1.0, 6 | 2.75, 24 | 5.2, 3 | 0.104, 2 | 1050 |
| 10 | 6600 | 0.7, 7 | 2.0, 30 | 4.0, 4 | 0.08, 2 | 1500 |
| 11 (NG+1) | 7300 | 0.6, 7 | 1.75, 30 | 3.6, 4 | 0.072, 2 | 1650 |
| 20 | 13600 | 0.5, 7 | 1.6, 30 | 3.0, 7 | 0.06, 3 | 3000 |

Minions:
- Created via `Enemy.setup_minion`. They have no manager and no squad.
- They give no coins and no drops (`drop_chance = 0`), but they do give score.
- They are freed at the end of their dive.
- Boss HP does not scale with d inside a loop. It scales only with tier.

---

## 4. Items and Artifacts

There are three item systems plus pickups. No rarity tiers exist beyond artifact MINOR/MAJOR.

### 4.1 Shop upgrades (`scripts/shop.gd`, `class_name Shop`), permanent for the run
| Item | Effect | Displayed level | Price formula | Full cost |
|---|---|---|---|---|
| Weapon spread | weapon_level +1 (streams 1→2→3→4→6) | weapon_level−1 / 4 | 1500 × weapon_level | 1500+3000+4500+6000 = 15000 |
| Bullet damage | damage_level +1 | damage_level−1 / 4 | 2000 × damage_level | 2000+4000+6000+8000 = 20000 |
| Fire rate | fire_rate_level +1 | lvl / 5 | 1200 × (lvl+1) | 18000 |
| Thrusters | speed_level +1 (+12% speed) | lvl / 4 | 900 × (lvl+1) | 9000 |
| Shield charge | shield +1 (consumable) | shield / 3 | 1000 flat | — |
| Coin magnet | magnet_level +1 | lvl / 3 | 800 × (lvl+1) | 4800 |
| Extra ship | +1 life | lives / 9 | 1500 flat | — |
| Minor artifact ×2 | see 4.3 | SOLD or not | 1800 + 600 × (total minor artifacts owned) | — |

- Total to max all leveled upgrades: **66,800 credits**, excluding shields, lives and artifacts.
- Shop navigation: on touch, the first tap selects and shows a description; a second tap buys. CONTINUE closes the shop on one tap.

### 4.2 Perks (`scripts/perks.gd`, `class_name Perks`), drafted, last the run
A draft offers 3 distinct perks drawn uniformly from the perks that are not maxed (`Game.roll_perks`).

| id | Name | Effect (exact) | Max | Implemented in |
|---|---|---|---|---|
| pierce | Piercing Rounds | bullets pass through +1 enemy per stack (main + drone; not missiles) | 3 | Player._shot / Bullet |
| homing | Seeker Missiles | missile every 1.5/stacks s while firing, dmg = 2×bullet_damage | 3 | Player, Missile |
| drone | Wingman Drone | +1 drone, fires with the main gun, 25% damage | 2 | Player |
| explosive | Volatile Hulls | killed Enemy blasts radius 45+12·stacks, flat damage = stacks (int) to visible Enemies (not the boss), deferred, can chain | 3 | Enemy._blast |
| crit | Critical Shots | +10% crit chance per stack, crit = ×3 (drones too) | 3 | Player._shot |
| greed | Salvage Rights | add_credits multiplier +0.5 per stack (all credit sources) | 3 | Game.add_credits |
| lucky | Lucky Star | drop chance ×(1+0.5·stacks) | 3 | Enemy._die |
| regen | Shield Recharger | +1 shield after every cleared wave (if < 3) | 1 | WaveManager._on_wave_cleared |
| overdrive | Overdrive | Rapid +5 s per stack | 3 | Player.rapid_duration |
| chill | Cryo Field | enemy bullet speed ×0.85^stacks (3 → ×0.614) | 3 | Bullet._ready |
| second_wind | Second Wind | on the last life lost: +1 life, consumes a stack (can be re-drafted afterwards) | 2 | Player._take_hit |
| afterburner | Afterburner | +10% ship speed (additive) | 2 | Game.ship_speed |
| glass | Glass Cannon | +2 base damage (before multipliers), lose a ship immediately (min 1 life left) | 1 | Game.add_perk / bullet_damage |

- Total perk stacks: 32.
- Drafts happen once at the start of a new run and at every checkpoint (waves 5, 10, …, 100), so 21 drafts per first loop.
- A draft is skipped if every perk is maxed.
- Reroll costs `150 × (rerolls_this_draft + 1)` credits. Reroll is not available on the artifact pick.
- Magnet was a perk earlier. It was removed from perks and became a shop ability.

### 4.3 Artifacts (`scripts/artifacts.gd`, `class_name Artifacts`)
```
artifact(id) = minor_count * DEFS[id].minor + major_count * DEFS[id].major    # additive, unbounded stacking
```
| id | Name | Stat | MINOR (shop) | MAJOR (boss) | Major/minor ratio | Where applied | How it combines |
|---|---|---|---|---|---|---|---|
| reactor | Reactor Core | fire rate | +6% | +18% | 3.0 | `fire_delay / (1 + reactor)` | multiplicative with fire-rate levels and Rapid |
| overcharger | Overcharger | bullet damage | +7% | +20% | 2.86 | `bullet_damage × (1 + overcharger)` | multiplicative with damage level and power_bonus |
| plating | Ablative Plating | chance to ignore a hit | 5% | 15% | 3.0 | `_take_hit`, capped `PLATING_CAP = 0.5` | rolled before shield |
| ion_coil | Ion Coil | ship speed | +5% | +15% | 3.0 | `ship_speed` | additive with Thrusters and Afterburner |
| salvage | Salvage Lens | credits | +12% | +35% | 2.92 | `add_credits × (1 + 0.5·greed + salvage)` | additive with greed |
| capacitor | Capacitor | Rapid duration | +2 s | +6 s | 3.0 | `rapid_duration` | additive |
| lodestone | Lodestone | magnet reach | +15 px | +40 px | 2.67 | `magnet_radius` | additive; works even with magnet_level 0 (pull speed 150) |
| phase | Phase Emitter | invulnerability after any hit | +0.4 s | +1.2 s | 3.0 | `_set_invuln(t + phase)` | adds to every invulnerability: 0.6 plating, 1.0 shield, 5.0 respawn, 2.5 spawn |

- **Shop:** 2 distinct random ids per visit (`Artifacts.roll(2)`, uniform out of 8). Each can be bought once per visit. Price 1800 + 600 × (all minors owned).
- **Boss loot:** after each boss wave, pick 1 of 3 distinct random MAJORs (uniform out of 8). This happens before the perk draft. There is no reroll and no skip, and it is free.
- **Per loop:** at most 10 majors (10 bosses) and up to 40 minor offers (20 shop visits × 2).
- There are no rarity weights, no luck influence and no duplicate protection. The same artifact can be offered and stacked repeatedly.

### 4.4 Pickups (`scripts/powerup.gd`, `class_name PowerUp`)
- Pickups fall at 85 px/s with a sine x-wobble (30·sin(3t)). They are lost below the screen.
- The magnet pulls them within `magnet_radius()` at `magnet_pull_speed()`.
- Every pickup gives +50 score.

| Kind | Label/color | P(kind \| drop) | Effect | Overflow |
|---|---|---|---|---|
| POWER | "P" red | 0.18 | power_bonus += 0.05 (max 0.20) | +150 credits |
| SPREAD | "S" orange | 0.07 | weapon_level +1 (max 5) | +250 credits |
| RAPID | "R" blue | 0.37 | rapid_timer = rapid_duration() | refreshes the timer, does not add to it |
| CREDITS | "$" yellow | 0.32 | +(40 + 5·wave) credits | — |
| LIFE | "1UP" green | 0.06 | +1 life (max 9) | wasted at 9 |

- Overflow and CREDITS amounts go through `add_credits`, so the greed and salvage multipliers apply.
- The SPREAD pickup raises `weapon_level`, which also raises the shop price of the next Weapon spread level, because the price is based on the level.

### 4.5 Coins (`scripts/coin.gd`, `class_name Coin`)
```
Coin.burst(pos, total, max_coins=3, squad=-1):
  n = clamp(ceil(total/6), 1, max_coins); values split evenly (remainder to first coins)
  initial velocity = (rand(-(60+20n), 60+20n), rand(-140,-60)), eases to (0, 70) at 260 px/s²
enemy coin total = max(1, int(points/20)) -> Grunt 5, Shooter 7, Tank 15  (x(1+loop) via points)
boss coin total = 150*tier in up to 16 coins
magnet: if within magnet_radius -> pulled at magnet_pull_speed forever after (latched)
vacuum (clean sweep): flies to player at 650 px/s, already credited
lost if y > H + 16
```

### 4.6 Interactions, synergies and potentially overpowered combinations
- **Damage stack:**
  - `(damage_level + 2·glass) × (1 + power_bonus) × (1 + overcharger)`, with crit ×3 at up to 30%. Expected crit factor = 1 + 2·0.1·crit = 1.6 at 3 stacks.
  - Overcharger is unbounded. With 5 majors, (5+2) × 1.2 × 2.0 = 16.8 per bullet.
- **Fire rate:** Reactor is unbounded. Combined with fire level 5 and Rapid: delay = 0.1267 × 0.5 / (1 + R). With R = 0.9 (5 majors), that is 0.033 s, about 30 shots/s, times 6 streams plus drones.
  - The shot sound is throttled to a 0.06 s gap, but bullets are not throttled. This is a performance risk on mobile: many `Area2D`s.
- **Piercing + 6 streams + dense 5×9 grid:** effective damage multiplies against formations.
- **Explosive:** flat damage (1–3) does not scale with `bullet_damage`. It is strong early (grunt HP 1–3) and negligible late (HP 20–79). Chains can clear early formations.
- **Defensive loop:** Phase stacks with every invulnerability window. Example: plating 50% (cap) plus phase 3.6 s (3 majors) means a hit is ignored half of the time and every hit grants ≥ 4.2 s of invulnerability. Shield + Shield Recharger + phase yields long immunity windows.
- **Economy:** greed 3 (+150%) + salvage majors gives credit multipliers of ×3–4. Reroll and minor-artifact costs grow only linearly.
- **Lodestone without Magnet:** a 15 px minor already enables a pull. That is cheaper than the shop magnet (800).
- **Second Wind:** consumable, but it becomes draftable again once used, so it is effectively renewable.
- **Glass Cannon:** relative value is +200% at damage level 1, but +40% at level 5.
- **Caps that exist:** plating 0.5, power_bonus 0.20, shields 3, lives 9, weapon 5, damage 5, fire 5, speed 4, magnet 3, perk maxes.
- **No caps:** reactor, overcharger, ion_coil, salvage, capacitor, lodestone, phase. There are no diminishing returns anywhere.

---

## 5. Loot and Randomness

> **Historical (before ruleset v1).** Current rules: sections 0.1 and 0.2.

### Drop chance (`Enemy._die`)
```
base = {GRUNT: 0.03, SHOOTER: 0.05, TANK: 0.12}
chance = base * (1 + 0.5*perk("lucky"))        # lucky 3 -> x2.5 (Tank 0.30)
kamikaze minions: 0
if randf() < chance: spawn PowerUp.random_kind()  (table in 4.4)
boss: guaranteed SPREAD + CREDITS (no roll)
```
- Example, wave 1: 26 grunts × 0.03 = 0.78 expected pickups, of which 0.055 are SPREAD.
- Example, wave 50: about 67 × (0.25·0.12 + 0.25·0.05 + 0.5·0.03) = 3.9 drops.

### Selection mechanics
- **Perk draft:** builds the pool of non-maxed perk ids, then `shuffle()` and takes the first 3. Uniform, without replacement.
- **Artifacts:** all 8 ids, `shuffle()`, take 2 (shop) or 3 (boss). Uniform, and they do not depend on what you own.
- **Luck:** only `lucky`, and it only affects pickup drop chance. Nothing affects perk or artifact selection, and there are no rarity weights.

### All RNG sources (all use Godot's global RNG unless noted)
- **Gameplay:**
  - `_pattern_offset = randi()%4`, the reinforcement pattern via `pick_random`, the free-cell shuffle;
  - the diver shuffle, dive target jitter `rand(−40, 40)`, the formation shooter `pick_random`;
  - dive shot timing `rand(0.25, 0.4)`, drop roll, drop kind, crit roll, plating roll;
  - perk roll, artifact rolls, boss ring start angle, `_player_x()` fallback when no player.
- **Cosmetic, but on the same global stream:**
  - `Enemy._anim` (`randf()` at spawn), coin burst velocity and phase, explosion particles (16·size particles × 4 randf each);
  - camera shake offsets (every frame while shaking), boss dying jitter;
  - **Sfx pitch jitter** (`randf_range` in `Sfx.play`, skipped when sound is off or throttled).
- **Separate RNG:** `Sfx` waveform noise (`RandomNumberGenerator`, seed 1234, startup only). `Starfield` runs before any seeding.

### Determinism and seeds
- A normal run calls `randomize()`. The seed is not stored, and save slots do not store RNG state.
- Daily run: `seed(Game.DAILY_SEED)` with `DAILY_SEED = 20261214`, a fixed constant. It is not date-based. The decision was "one hardcoded seed for now".
- **The daily run is NOT reproducible beyond the first perk draft.** Reasons:
  1. Gameplay and cosmetics share one global stream. Explosions, camera shake and coins consume randoms in counts that depend on kills and frames.
  2. Sfx pitch jitter consumes randoms only when sound is on and not throttled (wall-clock `Time.get_ticks_msec()`). Sound settings therefore change the gameplay RNG sequence.
  3. Simulation uses variable `delta` in `_process`, so timers and Bézier progress differ by frame rate and device.
  4. Player input changes which enemies die, and when.
  5. Shuffles over `get_nodes_in_group` arrays depend on node order.
- Consequences:
  - Random outcomes depend on execution order and frame timing.
  - The main-menu text "Same run every time - beat your best" and the `DAILY_SEED` comment claim determinism that does not exist.
  - The opening perk-draft offers are deterministic: nothing consumes randoms between `seed()` and the first `roll_perks` call.

---

## 6. Progression and Economy

### In-run (temporary) progression
- Shop upgrades, perks, artifacts, power_bonus, shields and lives all persist for the whole run, including across NG+ loops.
- They are only cleared by `Game.reset()` (new run).
- Nothing is lost on losing a ship except the Rapid timer. A shield is spent first.

### Currencies and rewards
- **Credits** (single currency). Sources:
  - coins (collected, magnet or vacuum), CREDITS pickups (40+5·wave), P/S overflow (150/250), boss coins (150·tier).
  - All of them go through `add_credits(x) = int(x × (1 + 0.5·greed + salvage))`. The clean-sweep vacuum credits immediately.
- **Score:**
  - enemy points (×2 when killed diving), pickups +50, boss 5000·tier;
  - extra life every 30000;
  - the high score is persisted.
- **No XP or player levels.**

### Estimated coin income
These figures assume loop 0, all coins collected, no multipliers, and pickups and overflow excluded.

| by wave | 5 | 10 | 20 | 30 | 50 | 75 | 100 |
|---|---|---|---|---|---|---|---|
| cumulative credits | 756 | 1,691 | 4,934 | 9,092 | 19,092 | 35,543 | 56,597 |

- Compare: 66,800 to max all leveled upgrades. Without greed or salvage, a full first loop cannot max the shop.
- With greed 3, income is ×2.5.
- In NG+ all coin values double (×(1+loop)) through points.

### Clean sweep (`WaveManager._squads`)
```
each _send_squadron call = one squad id; _squads[id] = {alive, formed=false}
Enemy reaches its slot (ENTERING -> FORMATION) -> note_formed(id) -> formed = true
Enemy._die -> Coin.burst(..., squad) then enemy_died(squad): alive -= 1
if alive == 0 and not formed -> deferred _sweep(id): all coins of that squad (not yet vacuumed)
   are credited now and fly to the player at 650 px/s; HUD "CLEAN SWEEP!" + sound
```
- The opening squadron is **one squad containing the whole grid** (18–45 enemies). A sweep on it requires killing the entire grid before any single enemy reaches its slot, which is nearly impossible.
- In practice sweeps come from reinforcement squads (≤ `cols` enemies).
- This matches the decision "kill a formation before it arrives → collect all; killing just the last one before arrival must not collect everything". Whether the opening wave should be split into per-row squads is **[UNKNOWN / open]**.

### Permanent progression between runs
- **None.** There are no unlocks, no meta currency and no persistent upgrades.
- Persisted between runs: `high`, `daily_best`, the sfx level and screen shake.
- On death, the run's slot file is deleted. The player keeps nothing except the score records.

### Save system
- Godot `ConfigFile`.
- `user://save.cfg`:
  - `[scores] high, daily_best`
  - `[options] sfx_level (0-3), shake (bool)`
- `user://slot_{0,1,2}.cfg [run]`:
  - wave, loop, score, lives, credits;
  - weapon_level, magnet_level, speed_level, damage_level, fire_rate_level, shield;
  - perks (Dictionary), artifacts (Dictionary id -> [minor, major]), power_bonus, next_extra_life, saved_at (unix time).
- **When it saves:** autosave on `intermission_started`, i.e. at the start of each wave's break, after the checkpoint draft and shop. Daily runs never save.
- **On resume:** the saved wave restarts from its beginning. Progress inside a wave is lost. The RNG is re-randomized.
- **Menu:** CONTINUE loads the slot with the newest `saved_at`. PLAY shows 3 slots: empty = new run, saved = resume, DEL then SURE? deletes.
- **Quit to menu** keeps the slot, which holds the autosave from the start of the current wave.

---

## 7. Mathematical Balance

### Every formula and constant in one place
```
d = clamp((wave-1)/99, 0, 1)
loop_speedup = 1 + 0.1*loop

ENEMY
hp_mult m = (1 + 6d + 13d^2) * (1+loop);  hp = roundi(base*m), base G1 S2 T4
points = {100,150,300} * (1+loop);  coins = max(1, int(points/20))
wave_budget = int(26 + 84d) + 30*loop
rows = 3 + int(2.99d); cols = 6 + int(3.99d)
entry_time = 2.5 - 0.8d
dive_interval = (3.0 - 2.2d)/loop_speedup; dive_duration = 2.9 - 1.3d; divers = 1 + int(2.99d)
fire_interval = (2.2 - 1.65d)/loop_speedup
enemy_bullet_speed = min(160 + 130d + 10*loop, 340) * 0.85^chill
REINFORCE_COOLDOWN 3.5; WAVE_BREAK 4.0 (2.5 first, +2 NG+)
kind thresholds: Shooter rows 0-1 from wave 4; Tank row 0 from wave 12; grunt formation fire from wave 15;
                 grunt dive shot from wave 8; Shooter row 2 from wave 60; all of these on from wave 1 in NG+

BOSS
tier = int(wave/10) + 10*loop; hp = 300 + 700(tier-1); score 5000*tier; coins 150*tier
fan max(0.5,1.7-0.1t) n=3+min(int((t-1)/2),4); ring t>=2 max(1.6,4.5-0.25t) n=min(10+2t,30)
minions t>=3 max(3,8-0.4t) n=2+int(t/4); spiral t>=4 max(0.06,0.16-0.008t) arms 1+int(t/7)
enrage <50% hp: timers x0.7, move x1.4

PLAYER
speed = 250(1 + 0.12 thr + 0.10 afterburner + ion_coil)
fire_delay = 0.24 * 0.88^fr * (0.5 if rapid) / (1 + reactor)
damage = (dmg_lvl + 2 glass)(1 + power_bonus)(1 + overcharger); drone x0.25; crit x3 @ 0.1*crit; missile x2
rapid_duration = 10 + 5 overdrive + capacitor
invuln: spawn 2.5, respawn 5.0, shield 1.0, plating 0.6, all + phase
plating chance = min(plating, 0.5)
magnet_radius = [0,55,85,120][lvl] + lodestone; magnet_pull = 150 + 40 lvl

ECONOMY
add_credits(x) = int(x*(1 + 0.5 greed + salvage))
drop = {0.03,0.05,0.12} * (1 + 0.5 lucky); kinds P .18 S .07 R .37 $ .32 1UP .06
CREDITS pickup = 40 + 5 wave; P overflow 150; S overflow 250
prices: weapon 1500*lvl, damage 2000*lvl, fire 1200(lvl+1), thrusters 900(lvl+1), magnet 800(lvl+1),
        shield 1000, life 1500, minor artifact 1800 + 600*minors_owned, perk reroll 150*(n+1)
extra life every 30000 score
```

### Difficulty curve, worked numbers
- Enemy HP grows ×19.7 from wave 1 to wave 99 (quadratic), ×2 per NG+ loop on top of that.
- Player base damage grows at most ×5 (levels), ×7 with glass, × 1.2 (power) × overcharger (unbounded). Fire rate grows ×1.9 from levels.
- Max leveled player without artifacts or perks: 6.0 dmg × 7.9/s = 47.4 dmg/s per stream. Wave 99 grunts (20 HP) need 4 bullets each; tanks (79 HP) need 14.
- Wave 99 total HP ≈ 4,295 against a max of about 284 dmg/s across 6 streams.
- Boss tier 10 (6,600 HP) at 95 dmg/s single-target (2 center streams): about 70 s.
- The first boss (300 HP) at starting DPS (4.17) takes about 72 s. With damage 2 and fire 2, it is 2 × 5.38 = 10.8 dmg/s, about 28 s.
- In NG+1 every enemy HP and coin value doubles at the same wave, but the player keeps everything. Loop-2+ balance is **[UNKNOWN]**, never tested.

### Reward scaling
- Coin value per enemy is fixed by kind; it does not scale with d. Per-wave credits grow through enemy count (26 → 109) and the kind mix (tanks from wave 12).
- Upgrade prices grow linearly per level. Late-wave income (850/wave at wave 99) is roughly one fire-rate level per wave.

### Probability distributions
- Drop rolls are independent Bernoulli trials per kill. The pickup kind is categorical, as tabulated in 4.4.
- Crit is Bernoulli per bullet. Plating is Bernoulli per hit.
- Perk and artifact selection is uniform without replacement.
- Shuffles use Godot's `Array.shuffle()` with the global RNG.

### Known or likely balance problems
None of these have been measured.

1. **Enemy HP is quadratic but player damage is mostly linear and capped.** The late game depends on unbounded artifacts (overcharger, reactor) and on perks.
2. **Unbounded additive artifacts.** Reactor, Overcharger and Phase have no cap or diminishing returns, so many majors produce extreme fire rates or immunity windows.
3. **Explosive deals flat 1–3 damage**, which does not scale. It is overpowered early and useless late.
4. **Economy vs costs:** about 56.6k coin credits per first loop against 66.8k to max the leveled upgrades, before artifacts, shields and lives. Greed and salvage are therefore near-mandatory economy picks.
5. **Formation fire and divers do not scale with enemy count.** A larger grid adds HP and score, not bullet density.
6. **Clean sweep** is practically unreachable for the opening squadron.
7. **Shop display:** "Fire rate 12% faster" is really +13.6% shots/s. HUD "SHOTS n" shows `weapon_level`, not the number of streams (level 5 = 6 streams).
8. **Second Wind** becomes re-draftable after use.
9. **Lodestone** gives magnet functionality without buying the magnet.

### Hardcoded or arbitrarily chosen parameters
Every constant above was hand-picked without simulation:
- difficulty polynomial coefficients 6 and 13; budget 26 → 110 and +30/loop;
- boss HP 300 + 700(t−1); drop rates; pickup weights; price bases;
- artifact minor/major values and the ~3× ratio; POWER_STEP 0.05 and cap 0.20; DRONE_DAMAGE 0.25;
- the 30000 extra-life threshold; formation spacing 40×34; entry paths;
- player bounds (+70 / −40); touch factors 1.4 / 1.6 / 160.

---

## 8. Screen Dimensions and Cross-Platform Behavior

> **Historical (before ruleset v1).** Current rules: sections 0.3 and 0.4.

### Coordinate system
- `BASE_SIZE = (480, 640)`, defined in `project.godot` as viewport 480×640 with `stretch/mode = canvas_items` and `stretch/aspect = keep_width`.
- The logical width is **always 480**. The logical height adapts:
  `VIEW_SIZE = (480, max(640, round(window_h * 480 / window_w)))`.
  It is computed once at startup in `Game._update_view_size()` and **not updated on resize**.
- Example, iPhone 16 Pro: 1206×2622 physical px gives VIEW_SIZE ≈ 480×1044 game units (2.51 px per unit). The exact height depends on the window size reported at startup, **[UNKNOWN exact]**.
- Desktop: the window opens at 3:4 (480×640 logical). `--phone` opens a 390×844 shape, which gives VIEW_SIZE 480×1039.
- Safe area (mobile only): `safe_top` and `safe_bottom` come from `DisplayServer.get_display_safe_area()` scaled to game units. `pause_rect` is moved down by `safe_top`.
- Menus (shop, draft, pause, main menu) are 640-tall layouts centered with `menu_offset = (VIEW_SIZE.y − 640)/2`.
- Origin is the top-left; y points down.

### Battlefield on each platform
| | Desktop 3:4 | iPhone portrait (~19.5:9) |
|---|---|---|
| width | 480 | 480 |
| height | 640 | ≈1044 |
| formation center y | 150 | 150 (fixed) |
| player y range | 70 … 600 | safe_top+70 … ≈1004−safe_bottom |

- **Landscape:** not supported. iOS is locked to portrait. On a wider-than-3:4 desktop window, `keep_width` adds side bars. Height stays 640 because of `max(640, …)`.

### How screen height currently affects gameplay
Width is constant, so all effects come from the height difference:
- **Enemy bullets** fly up to ~1044 units instead of 640. Players far from the formation get more reaction time.
  - Example: from the formation (y≈150) to the player's default y (H−60), 984 vs 580 units at 160 px/s takes 6.2 s vs 3.6 s.
- **Dive paths scale with H** (`p2.y = 0.7H`, `p3.y = H+40`) while the dive duration is fixed. Divers are ~63% faster on phones.
- **Coins and pickups** fall a longer distance, so there is more time to collect them and more credits on phones. From y=150 at 70 px/s, about 12.8 s vs 7.0 s before they are lost.
- **Entry paths** use absolute y values ≤ 600 (designed for 640). On phones, entries happen in the upper ~58% of the screen.
- **HUD** is anchored to the actual height and the safe areas.
- **Conclusion:** the same seed and wave are not equally difficult on desktop and on phone. Desktop is a different, harder-to-dodge and lower-income layout.

### Problems if the battlefield expands horizontally
- `VIEW_SIZE.x` is hard-coded to `BASE_SIZE.x` (480). Expanding it would require changing `_update_view_size` and the stretch aspect.
- Formation width is fixed by `SPACING` (40) and `cols` (≤9), centered at W/2 with ±36 sway. A wider field leaves empty sides. Nothing scales cols with width.
- Entry patterns 0/1 use absolute x offsets (300, 400 from the edge). Patterns 2–5 use fractions of W. Mixed scaling would distort the paths.
- Enemy aim is clamped to ±34° from vertical, so a player far to the side becomes un-hittable by formation fire.
- Boss sway amplitude is a fixed 150 px. Player clamp margins are fixed px. The explosive radius, magnet radius and dive lateral offsets (90/60/100 px) are absolute.
- `Starfield` is generated for VIEW_SIZE at startup.
- Reinforcement trigger: `free_cells ≥ cols`. Budget and drop math are count-based, not area-based.

### Mechanics that depend on the number of physical enemies
- Wave budget (enemy count), credits per wave, drops per wave, score per wave and extra-life pacing.
- Clean sweep (per squad count). Explosive chains and pierce value depend on density.
- Homing missiles target the nearest enemy.
- Formation fire and the diver count do **not** depend on enemy count: one shooter per interval, 1–3 divers per interval.
- The reinforcement cadence depends on free cells, so it depends on the player's kill speed.

---

## 9. Technical Architecture

- **Engine:** Godot 4.8 stable, GDScript (typed), renderer `gl_compatibility` on all platforms, MSAA 2D ×2 (not supported on GLES3, harmless warning).
- **Scene and assets:** one scene, `scenes/main.tscn`, a single Node2D with `scripts/main.gd`. Everything else is built in code. There are no image, audio or font assets; the theme fallback font is used.
- **Physics:** Area2D overlaps only, no rigid bodies. `physics/3d/physics_engine="Jolt Physics"` is irrelevant.

### Directory layout
```
project.godot            # config, autoloads Game + Sfx, iOS audio session Playback + mix
export_presets.cfg       # iOS preset (export project only -> build/ios, gitignored)
CLAUDE.md                # agent instructions: run commands, iOS deploy, architecture notes
GAME_CONTEXT.md          # this document
.claude/settings.json    # SessionStart hook -> .claude/hooks/sync-check.sh (git sync check)
scenes/main.tscn
scripts/
  game.gd        (autoload Game, 505 lines)  global run state, formulas, saves, options, input map, window
  sfx.gd         (autoload Sfx)              synthesized sounds from DEFS segment lists; 12 voices; per-sound gap
  main.gd        (Main)                      builds tree, mode flow, checkpoints, pause, game over, CLI flags
  wave_manager.gd (WaveManager)              waves, squads, reinforcements, dives, formation fire, boss spawn, NG+
  enemy.gd       (Enemy)                     kinds, states, dives, damage, death rewards, explosive blast
  boss.gd        (Boss)                      tiers, attacks, enrage, death rewards
  player.gd      (Player)                    movement, touch, firing, drones, missiles, pickups, hit resolution
  bullet.gd      (Bullet), missile.gd (Missile extends Bullet)
  powerup.gd     (PowerUp), coin.gd (Coin), explosion.gd (Explosion), starfield.gd (Starfield)
  perks.gd       (Perks.DEFS), artifacts.gd (Artifacts.DEFS + describe/badge/roll)
  shop.gd        (Shop), perk_draft.gd (PerkDraft), pause_menu.gd (PauseMenu), main_menu.gd (MainMenu),
  hud.gd         (Hud), icons.gd (Icons: procedural icon drawing for tiles)
```

### Runtime tree (built by `Main._ready`)
`Main (ALWAYS)` → `Starfield`, `World (PAUSABLE; Game.world)`, `WaveManager (PAUSABLE)`, `Camera2D`, `Hud`, `Shop (layer 10)`, `PerkDraft (layer 11)`, `MainMenu`, `PauseMenu`. All gameplay entities are children of `World`. `Game.spawn(node)` adds them deferred.

### State management
- `Main.mode: enum Mode {TITLE, PLAYING, DRAFT, SHOP, GAME_OVER}` plus `get_tree().paused`.
- Draft, shop and pause run while the tree is paused; their UI uses `PROCESS_MODE_ALWAYS`.
- The run state lives in the `Game` autoload. `Game.reset()` starts a new run.
- Flow: `_start_game` → (draft) → `WaveManager.start` → `shop_requested` → `_on_checkpoint` → [artifact pick] → draft → shop → `continue_after_shop` → `_next_wave`.

### Events (Godot signals)
- `Game`: score_changed, high_score_changed, lives_changed, wave_changed, loop_changed, credits_changed, upgrades_changed, perks_changed, shake_requested.
- `WaveManager`: wave_started(wave, is_boss), intermission_started(next_wave, is_boss, duration, cleared), loop_started, shop_requested, sweep.
- `Player.destroyed`, `Shop.closed`, `PerkDraft.picked(id)`, `MainMenu.slot_chosen(i)` / `daily_chosen`, `PauseMenu.resume_requested` / `quit_requested`.
- Direct calls are also used, for example `Enemy` → `manager.note_formed` / `enemy_died`.

### Data-driven parts
- `Perks.DEFS`, `Artifacts.DEFS`, `Sfx.DEFS`, `Shop.ITEMS` / `SECTIONS`, the icon ids in `Icons`.
- All balance numbers are code constants or inline literals. There are no resource or JSON configs.

### Rendering vs gameplay
- They are not separated. Each entity draws itself in `_draw()` and updates in `_process`.
- Visual randomness shares the gameplay RNG (see 5).
- Screen shake is a `Camera2D` offset (optional in Options).

### Input and UI conventions
- Touch through `InputEventScreenTouch/Drag` in `_input` / `_unhandled_input`.
- UI `Control`s must use `MOUSE_FILTER_IGNORE`, or they swallow touches.
- `emulate_touch_from_mouse=true`, so the mouse acts as touch on desktop.

### Audio
- Sounds are synthesized at startup into `AudioStreamWAV`: square, triangle, sine, saw and noise segments with frequency sweeps.
- Volume levels: SFX_DB [−80, −12, −6, 0] plus BOOST 6 dB.
- iOS session category Playback with mix_with_others, so sound plays with the silent switch on.

### Testing
- **None in the repository.**
- Verification during development:
  - headless import (`--headless --import`) for parse errors;
  - `--autoplay` smoke runs, plus `--wave=N`, `--shop --credits=N`;
  - ad-hoc headless SceneTree test scripts kept in a temporary folder, not committed. They covered mechanics, flow, touch, shop and the squad sweep, and all passed at `b7dbcac`.
- CLI flags (after `--`): `--autoplay`, `--wave=N`, `--skip-title`, `--daily`, `--shop`, `--credits=N`, `--phone`, `--touch-ui`.

### Architectural decisions
- Procedural everything, with no assets.
- Code-built UI.
- Single global autoload for state.
- Deferred spawning.
- Portrait with fixed width 480 and variable height.
- Save at wave start only.
- Daily run on a fixed seed with the global RNG.
- English code, Polish discussion.
- Commit and push only on the owner's explicit approval.
- `icon.svg` has local changes that are never committed.

---

## 10. Design Decisions and Roadmap

### Agreed decisions (implemented)
- **Readability:** bright, pulsing enemy bullets; a dive warning (0.6 s) plus a trail; damage tint on multi-HP enemies.
- **Pacing:** a break with a countdown between waves (4 s).
- **Menu and saves:** CONTINUE (newest slot), PLAY with 3 autosave slots, DAILY run on one hardcoded seed ("don't overthink it for now").
- **Coins:**
  - Coins drop from ships and must be collected; the magnet is a shop ability, deliberately weakened (55/85/120 px).
  - Auto-collect only for a squadron wiped out before any member formed up. It must not trigger when you just kill the last enemy before arrival.
- **Shop:** split into sections (WEAPONS / SHIP & ABILITIES / ARTIFACTS); descriptions before buying (tap to inspect, tap again to buy); levels shown from 0 (no "1/2" for unowned).
- **Ship rules:**
  - Ramming deals damage (it kills the enemy) and costs the player a hit.
  - Rapid drains only while firing.
  - Respawn in place with a 5 s barrier.
  - The ship can fly over the full screen.
- **Ship speed** is a stat: Thrusters in the shop plus the Afterburner perk.
- **Drone** bullet damage = 25% of the ship's bullet damage.
- **P pickup** no longer scales damage sharply. It gives +5% per pickup, capped at ×1.20. Bullet count moved to a separate S pickup.
- **Artifacts:** weak MINOR in the shop, ~3× MAJOR only from bosses.
- **Sound:** synthesized sound effects. The pause menu has icon tiles with a description on tap, plus Options (sound level, screen shake). iOS sound plays with the silent switch on.

### Rejected or replaced ideas
- **Magnet as a perk:** replaced by a shop ability. The perk version was too strong.
- **Wave-level clean sweep** (clearing a wave before it formed vacuumed everything): replaced by per-squad tracking. Killing the last enemy of a wave before its arrival collected all coins even after others had formed.
- **Power pickup doubling bullet damage:** replaced. The owner said it scaled too fast. Power and spread were split into P and S.
- **Date-based daily seeds:** deferred, not rejected. A fixed seed was chosen for now.

### Open design questions [UNKNOWN / to decide]
- Should the opening grid be split into per-row squads so a clean sweep is achievable on wave starts?
- Should the daily run be truly deterministic? Required for that:
  - a dedicated gameplay `RandomNumberGenerator` separate from cosmetic and sound randomness;
  - a fixed-timestep simulation;
  - a date-based seed.
- Cross-platform fairness: the battlefield height differs (640 vs ~1044). Should gameplay use a fixed logical height, or should timings and values scale with H?
- Caps or diminishing returns for unbounded artifacts.
- Explosive damage scaling.
- Economy vs the 66.8k upgrade total.
- NG+ ×(1+loop) HP scaling vs the kept player power.
- Permanent meta-progression between runs does not exist. Is it wanted?
- Landscape or iPad layouts.

### Planned or proposed
- **[PLANNED]** None formally recorded beyond the open questions above.
- **[PROPOSED]** The owner's stated next collaboration areas: game design, mathematical balancing, procedural generation, architecture, cross-platform balance, deterministic seeds.

### Known bugs and technical debt
- Daily run claims "same run every time" but is not deterministic (see 5).
- `Sfx.play` consumes the global RNG, so sound settings change gameplay randomness.
- Variable-delta simulation, with no fixed timestep for gameplay.
- `VIEW_SIZE` is computed once. A desktop window resize does not update gameplay bounds.
- HUD "SHOTS" shows the weapon level, not the stream count. The shop says "12% faster", but the real gain is 13.6%.
- Salvage Lens description says "credits from coins", but it multiplies all credit sources (pickups, overflow).
- `CLAUDE.md` says "Credits only come from coins", but CREDITS pickups and overflow also give credits. It also says the "Shop is split into WEAPONS and ABILITIES", but there are now 3 sections.
- `Coin.vacuum` doc comment says "a wave is wiped"; it is now per squad.
- No automated tests in the repo. Tests live outside it.
- Bullet count is unbounded at extreme fire rates: a performance risk on mobile.
- Free iOS signing expires after 7 days.

---

## 11. Current State Summary

### IMPLEMENTED
- Formation shooter core:
  - entry paths, sway, dives with warnings, formation fire;
  - 3 enemy kinds with HP scaling; reinforcement squadrons; wave budget.
- 10 boss tiers per loop with fan, ring, minion and spiral attacks and enrage. NG+ loops with scaling.
- Player: 5 weapon spread levels, damage, fire rate, Rapid, drones, missiles, crit, pierce, shields, lives, invulnerability windows, ramming.
- 13 perks (drafts with reroll); 8 artifacts in MINOR (shop) and MAJOR (boss) versions; 5 pickup kinds; coins, magnet, clean sweep per squad.
- Shop with 7 upgrade lines plus 2 artifact offers, with descriptions.
- Saves: 3 autosave slots, CONTINUE, delete; high score; daily best; options.
- Daily run with a fixed seed (but see PARTIAL).
- Touch controls, safe areas, portrait iPhone build; keyboard and gamepad on desktop.
- Synthesized audio, pause menu with icons and options, HUD with an intermission countdown and boss HP bar.

### PARTIALLY IMPLEMENTED
- Daily run determinism: the seed is set, but runs diverge after the first draft.
- Clean sweep: works for reinforcement squads; effectively unreachable for opening grids.
- Cross-platform layout: the UI adapts to height and safe areas, but gameplay balance differs between 640 and ~1044 height.
- Documentation: CLAUDE.md is partly stale (see 10).

### PLANNED
- No formal roadmap is recorded.

### PROPOSED
These come from the owner's collaboration goals and from this analysis. None are decided.
- Deterministic seeded runs.
- Cross-platform balance normalization.
- Artifact caps or diminishing returns.
- Procedural wave generation.
- Meta-progression.
- Per-row opening squads.
- Date-based daily seeds.

### UNKNOWN
- Actual playtest balance data (clear rates, average wave reached, credits earned).
- Exact phone VIEW_SIZE height on each device.
- Performance limits on device.
- Intended long-term scope (store release, monetization, platforms beyond iOS).
- Desired NG+ length and end state.
