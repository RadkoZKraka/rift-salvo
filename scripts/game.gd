extends Node
## Global game state (autoload "Game"): score, lives, wave, NG+ loop, credits,
## upgrades, input map, high score.

signal score_changed(value: int)
signal high_score_changed(value: int)
signal lives_changed(value: int)
signal wave_changed(value: int)
signal loop_changed(value: int)
signal credits_changed(value: int)
signal upgrades_changed
signal perks_changed
signal shake_requested(strength: float)

## Menu / UI design size: shop, draft, pause and title screens are 480x640 layouts
## that Game scales and centres on any screen (fit_menu_layer, to_menu).
const BASE_SIZE := Vector2(480, 640)

# --- battlefield ------------------------------------------------------------------
# One battlefield model for every device: the logical HEIGHT is constant (so
# bullet travel times, dives and coin fall times are the same everywhere) and the
# WIDTH follows the screen's aspect ratio, clamped. S = width / REF_W scales enemy
# populations (WaveManager.population_for); nothing about the player changes.
## Reference battlefield: iPhone 16 Pro portrait (1206x2622 px -> 480 x 1043.6 units,
## the size the game used on that phone before this model).
const REF_W := 480.0
const FIELD_H := 1044.0
## Width limits (S = 0.75 .. 5.0). Beyond them the field is letterboxed, so no window
## shape can make populations unbounded; 5.0 is the population cap balance assumes.
const MIN_FIELD_W := 360.0
const MAX_FIELD_W := 2400.0
## Seconds a window size must stay put before the battlefield is transformed.
const RESIZE_DEBOUNCE := 0.25
## Current battlefield size in game units (width varies, height = FIELD_H).
var VIEW_SIZE := Vector2(REF_W, FIELD_H)
## Safe-area insets (notch, home indicator, rounded corners) in battlefield units.
var safe_top := 0.0
var safe_bottom := 0.0
var safe_left := 0.0
var safe_right := 0.0
## UI transform: menus/HUD are scaled by ui_scale; a 480x640 menu's top-left sits at
## menu_origin (battlefield/viewport coordinates).
var ui_scale := 1.0
var menu_origin := Vector2.ZERO
## Tests / --balance / --field-width=N: force a battlefield width (ignores the window).
var field_override_w := -1.0
var _resize_left := -1.0

## Emitted after the screen layout (UI scale, safe area, field size) changed.
signal layout_changed
## Emitted after the battlefield width changed mid-run (old and new width).
signal battlefield_transformed(old_w: float, new_w: float)
## Called (if set) with (old_w, new_w) after VIEW_SIZE changed and before
## layout_changed, at a physics-tick boundary: WaveManager transforms the battle.
var battlefield_hook: Callable
## Save files. Automated tests pass --test-saves so they never touch the player's saves.
var SAVE_PATH := "user://save.cfg"
const START_LIVES := 3
const MAX_LIVES := 9
const EXTRA_LIFE_EVERY := 30000

const MAX_WAVE := 100   # after this wave the game loops (NG+)
const SHOP_EVERY := 5   # shop after every Nth wave
const BOSS_EVERY := 10  # every Nth wave is a boss fight

const MAX_WEAPON := 5
const MAX_DAMAGE := 5
const MAX_FIRE_RATE := 5
const MAX_SHIELD := 3
const MAX_MAGNET := 3
const MAX_SPEED := 4

const SLOT_COUNT := 3
var SLOT_PATH := "user://slot_%d.cfg"
## Daily run: one fixed seed for now. It fixes the run's procedural opportunities
## (draft offers, drops, artifact offers, wave patterns); it is not a replay of the
## player's whole run, which also depends on how they play.
const DAILY_SEED := 20261214

## Version of the rules that turn a seed into a run (DetRng algorithm, event keys,
## wave generation). Bump it whenever the same seed would produce different
## opportunities; saves from another ruleset are loaded as "migrated" (see load_run).
const RULESET_VERSION := 1
## Seed of the current run: every gameplay decision is DetRng.roll(run_seed, ...).
var run_seed := 0
## Seed typed in the menu for the next new run (-1 = random).
var pending_seed := -1
## Set when the run was loaded from a save made without a seed or with another
## ruleset: progression is kept, but its opportunities are not the original run's.
var seed_migrated := false
## Run-scoped logical counters (persisted in saves): "attack" = player volleys,
## "incoming" = hits that reached the player. They key per-event rolls.
var counters := {}
## Cosmetic randomness only (particles, shake, starfield, coin spin). Never used for
## gameplay, so effects and options can't change a seed's outcomes.
var fx := RandomNumberGenerator.new()
## Measurements for tests and --balance (not saved): see stats_add().
var stats := {}
## Debug overlay (seed, battlefield, S, logical/physical counts, hp): F3, tapping
## SEED in the pause menu, or --debug-overlay.
var debug_overlay := false

## Touch: on-screen pause button (top-left, under the score). Touches that start here
## don't steer the ship. Moved down by safe_top at startup.
var pause_rect := Rect2(0, 30, 64, 44)
const PAUSE_RECT_BASE := Rect2(0, 30, 64, 44)

var score := 0
var high_score := 0
var lives := START_LIVES
var wave := 0
var loop := 0  # NG+ counter, 0 = first playthrough
var credits := 0

# Upgrades: survive death and NG+ loops, reset on a new game.
var weapon_level := 1
## Magnet ability (bought in the shop): pulls coins and pickups in. 0 = none.
var magnet_level := 0
## Thrusters upgrade (shop): ship speed. See ship_speed().
var speed_level := 0
var damage_level := 1
var fire_rate_level := 0
var shield := 0
## Roguelike perks picked this run: id -> stacks. See Perks.DEFS.
var perks := {}
## Artifacts owned this run: id -> [minor_count, major_count]. See Artifacts.DEFS.
var artifacts := {}
## Bonus damage from Power pickups: +5% each, up to POWER_BONUS_MAX.
var power_bonus := 0.0
const POWER_STEP := 0.05
const POWER_BONUS_MAX := 0.20

## Save slot of the current run (0..SLOT_COUNT-1), or -1 for daily / no saving.
var slot := -1
var daily := false
var daily_best := 0

## Options (pause menu), stored in save.cfg: sound 0 = off .. 3 = high, screen shake.
var sfx_level := 3
var shake_on := true
const SFX_DB := [-80.0, -12.0, -6.0, 0.0]

## Container for all gameplay objects; set by Main.
var world: Node2D

var _next_extra_life := EXTRA_LIFE_EVERY

## True on phones/tablets: show touch hints and the pause button instead of key hints.
var touch_ui := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_priority = -200  # resizes apply first in a tick, before hits or movement
	fx.randomize()
	if "--test-saves" in OS.get_cmdline_user_args():
		SAVE_PATH = "user://test_save.cfg"
		SLOT_PATH = "user://test_slot_%d.cfg"
	touch_ui = DisplayServer.is_touchscreen_available() or "--touch-ui" in OS.get_cmdline_user_args()
	_setup_input()
	_load_high_score()
	debug_overlay = "--debug-overlay" in OS.get_cmdline_user_args()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--field-width="):
			field_override_w = clampf(arg.trim_prefix("--field-width=").to_float(), MIN_FIELD_W, MAX_FIELD_W)
	_fit_window_to_screen()
	_apply_layout()
	get_tree().root.size_changed.connect(func() -> void: _resize_left = RESIZE_DEBOUNCE)
	if OS.has_feature("mobile") or "--print-layout" in OS.get_cmdline_user_args():
		print("[layout] window %s -> battlefield %s, S %.3f, safe t%.0f b%.0f l%.0f r%.0f" % [
			DisplayServer.window_get_size(), VIEW_SIZE, spatial_factor(), safe_top, safe_bottom, safe_left, safe_right])


func _physics_process(delta: float) -> void:
	# Window resizes are applied here: debounced, and at the start of a physics tick
	# (Game is the first node in the tree), never in the middle of combat resolution.
	if _resize_left > 0.0:
		_resize_left -= delta
		if _resize_left <= 0.0:
			_resize_left = -1.0
			_apply_layout()


func reset() -> void:
	slot = -1
	daily = false
	score = 0
	lives = START_LIVES
	wave = 0
	loop = 0
	credits = 0
	weapon_level = 1
	magnet_level = 0
	speed_level = 0
	damage_level = 1
	fire_rate_level = 0
	shield = 0
	perks.clear()
	artifacts.clear()
	power_bonus = 0.0
	counters.clear()
	stats.clear()
	seed_migrated = false
	_next_extra_life = EXTRA_LIFE_EVERY
	score_changed.emit(score)
	lives_changed.emit(lives)
	wave_changed.emit(wave)
	loop_changed.emit(loop)
	credits_changed.emit(credits)
	high_score_changed.emit(high_score)
	upgrades_changed.emit()
	perks_changed.emit()


# --- deterministic rolls ----------------------------------------------------

## Keyed gameplay roll in [0, 1) for the current run's seed. See DetRng.
func roll(domain: String, event_id: String, index: int = 0) -> float:
	return DetRng.roll(run_seed, domain, event_id, index)


func pick(domain: String, event_id: String, index: int, count: int) -> int:
	return DetRng.pick(run_seed, domain, event_id, index, count)


func stats_add(key: String, amount: float = 1.0) -> void:
	stats[key] = stats.get(key, 0.0) + amount


## "L<loop>_W<wave>": prefix of every wave-scoped event id (NG+ safe).
func wave_key() -> String:
	return "L%d_W%d" % [loop, wave]


## Next value of a run-scoped logical counter (0, 1, 2, ...).
func next_count(counter: String) -> int:
	var n: int = counters.get(counter, 0)
	counters[counter] = n + 1
	return n


## 0.0 at wave 1, 1.0 at wave MAX_WAVE. Drives the whole difficulty curve.
func difficulty() -> float:
	return clampf((wave - 1) / float(MAX_WAVE - 1), 0.0, 1.0)


func is_boss_wave(n: int) -> bool:
	return n % BOSS_EVERY == 0


func add_score(points: int) -> void:
	score += points
	score_changed.emit(score)
	while score >= _next_extra_life:
		_next_extra_life += EXTRA_LIFE_EVERY
		Sfx.play("extra_life")
		add_life()
	if score > high_score:
		high_score = score
		high_score_changed.emit(high_score)


## Gains are boosted by the "greed" perk.
func add_credits(amount: int) -> void:
	var gain := int(amount * (1.0 + 0.5 * perk("greed") + artifact("salvage")))
	stats_add("credits_earned", gain)
	credits += gain
	credits_changed.emit(credits)


func spend_credits(amount: int) -> bool:
	if credits < amount:
		return false
	credits -= amount
	credits_changed.emit(credits)
	return true


func add_life() -> void:
	lives = mini(lives + 1, MAX_LIVES)
	lives_changed.emit(lives)


func lose_life() -> void:
	lives = maxi(lives - 1, 0)
	lives_changed.emit(lives)


func set_wave(value: int) -> void:
	wave = value
	wave_changed.emit(wave)


func start_next_loop() -> void:
	loop += 1
	loop_changed.emit(loop)
	set_wave(0)


func notify_upgrades() -> void:
	upgrades_changed.emit()


## How far coins and pickups get pulled in from (0 = no magnet).
func magnet_radius() -> float:
	return [0.0, 55.0, 85.0, 120.0][clampi(magnet_level, 0, MAX_MAGNET)] + artifact("lodestone")


## Battlefield width / reference width (480). Enemy populations scale with it;
## player stats never do.
func spatial_factor() -> float:
	return VIEW_SIZE.x / BASE_SIZE.x


## Speed the magnet pulls things in at (px/s).
func magnet_pull_speed() -> float:
	return 150.0 + 40.0 * magnet_level


## Ship speed in px/s: +12% per Thrusters level, +10% per Afterburner perk.
func ship_speed() -> float:
	return 250.0 * (1.0 + 0.12 * speed_level + 0.10 * perk("afterburner") + artifact("ion_coil"))


## Damage of one main-gun bullet: Damage level (+2 Glass Cannon), x Power bonus, x Overcharger.
func bullet_damage() -> float:
	return (damage_level + 2 * perk("glass")) * (1.0 + power_bonus) * (1.0 + artifact("overcharger"))


# --- artifacts ---------------------------------------------------------------

## Total effect of an artifact id (0 if not owned).
func artifact(id: String) -> float:
	if not artifacts.has(id):
		return 0.0
	var c: Array = artifacts[id]
	return c[0] * Artifacts.DEFS[id].minor + c[1] * Artifacts.DEFS[id].major


func add_artifact(id: String, major: bool) -> void:
	var c: Array = artifacts.get(id, [0, 0])
	c[1 if major else 0] += 1
	artifacts[id] = c
	notify_upgrades()


# --- perks -----------------------------------------------------------------

func perk(id: String) -> int:
	return perks.get(id, 0)


func add_perk(id: String) -> void:
	perks[id] = perk(id) + 1
	if id == "glass":
		lives = maxi(1, lives - 1)
		lives_changed.emit(lives)
	perks_changed.emit()
	upgrades_changed.emit()


## Spends one stack of a consumable perk. Returns false if none left.
func use_perk(id: String) -> bool:
	if perk(id) <= 0:
		return false
	perks[id] = perk(id) - 1
	perks_changed.emit()
	return true


## Up to `count` perk ids that are not maxed yet, chosen by the seed for this
## draft (wave_key) and reroll number. The pool is sorted so the result never
## depends on dictionary order.
func roll_perks(count: int, reroll: int = 0) -> Array[String]:
	var pool: Array = []
	for id: String in Perks.DEFS:
		if perk(id) < Perks.DEFS[id]["max"]:
			pool.append(id)
	pool.sort()
	var out: Array[String] = []
	out.assign(DetRng.shuffled(pool, run_seed, "perk_draft", "%s_R%d" % [wave_key(), reroll]).slice(0, count))
	return out


func perk_summary() -> String:
	var lines: PackedStringArray = []
	for id: String in perks:
		if perks[id] > 0 and Perks.DEFS.has(id):
			lines.append("%s x%d - %s" % [Perks.DEFS[id]["name"], perks[id], Perks.DEFS[id]["desc"]])
	return "\n".join(lines) if not lines.is_empty() else "no perks yet"


# --- window ----------------------------------------------------------------

func toggle_fullscreen() -> void:
	if DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		_fit_window_to_screen()
	else:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)


## Battlefield width for a window of this pixel size: constant height, width from
## the aspect ratio, clamped to [MIN_FIELD_W, MAX_FIELD_W].
static func field_width_for(win: Vector2) -> float:
	if win.x <= 0.0 or win.y <= 0.0:
		return REF_W
	return clampf(roundf(FIELD_H * win.x / win.y), MIN_FIELD_W, MAX_FIELD_W)


## Forces a battlefield width (tests, --balance); <= 0 returns to the window's.
func set_field_width(w: float) -> void:
	field_override_w = clampf(w, MIN_FIELD_W, MAX_FIELD_W) if w > 0.0 else -1.0
	_apply_layout()


## Reads the window, sets the battlefield size, safe area and UI transform, and
## (if the width changed) transforms the running battle. Idempotent.
func _apply_layout() -> void:
	var root := get_tree().root
	var win := Vector2(DisplayServer.window_get_size()) if DisplayServer.get_name() != "headless" \
			else Vector2(REF_W, FIELD_H)
	var w := field_override_w if field_override_w > 0.0 else field_width_for(win)
	var old_w := VIEW_SIZE.x
	VIEW_SIZE = Vector2(w, FIELD_H)
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	root.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_KEEP
	root.content_scale_size = Vector2i(roundi(w), roundi(FIELD_H))
	# Safe area: screen pixels -> battlefield units (after the KEEP letterbox).
	safe_top = 0.0
	safe_bottom = 0.0
	safe_left = 0.0
	safe_right = 0.0
	if OS.has_feature("mobile"):
		var k := minf(win.x / w, win.y / FIELD_H)
		var box := (win - VIEW_SIZE * k) / 2.0
		var safe := Rect2(DisplayServer.get_display_safe_area())
		safe_top = maxf(0.0, safe.position.y - box.y) / k
		safe_bottom = maxf(0.0, win.y - safe.end.y - box.y) / k
		safe_left = maxf(0.0, safe.position.x - box.x) / k
		safe_right = maxf(0.0, win.x - safe.end.x - box.x) / k
	ui_scale = minf(VIEW_SIZE.x / BASE_SIZE.x, VIEW_SIZE.y / BASE_SIZE.y)
	menu_origin = (VIEW_SIZE - BASE_SIZE * ui_scale) / 2.0
	pause_rect = Rect2(Vector2(safe_left, safe_top) + PAUSE_RECT_BASE.position * ui_scale, PAUSE_RECT_BASE.size * ui_scale)
	if not is_equal_approx(old_w, w):
		if battlefield_hook.is_valid():
			battlefield_hook.call(old_w, w)
		battlefield_transformed.emit(old_w, w)
	layout_changed.emit()


## Puts a 480x640 menu layer at the UI scale, centred on the screen.
func fit_menu_layer(layer: CanvasLayer) -> void:
	layer.scale = Vector2.ONE * ui_scale
	layer.offset = menu_origin


## A full-screen backdrop inside a fitted menu layer.
func fit_backdrop(bg: Control) -> void:
	bg.position = -menu_origin / ui_scale
	bg.size = VIEW_SIZE / ui_scale


## Screen (viewport) position -> menu layout coordinates (480x640 space).
func to_menu(pos: Vector2) -> Vector2:
	return (pos - menu_origin) / ui_scale


## Desktop window: as tall as the screen allows, in the reference portrait shape
## (S = 1). --phone previews a 390x844 phone, --landscape an 844x390 one; the
## window can then be resized freely (the battlefield follows it).
func _fit_window_to_screen() -> void:
	if DisplayServer.get_name() == "headless" or "--write-movie" in OS.get_cmdline_args() \
			or OS.has_feature("mobile"):
		return
	var screen := DisplayServer.screen_get_usable_rect()
	var shape := Vector2(REF_W, FIELD_H)
	if "--phone" in OS.get_cmdline_user_args():
		shape = Vector2(390, 844)
	elif "--landscape" in OS.get_cmdline_user_args():
		shape = Vector2(844, 390)
	var h := int(screen.size.y * 0.92)
	var size := Vector2i(int(h * shape.x / shape.y), h)
	if size.x > screen.size.x * 0.95:
		size = Vector2i(int(screen.size.x * 0.95), int(screen.size.x * 0.95 * shape.y / shape.x))
	DisplayServer.window_set_size(size)
	DisplayServer.window_set_position(screen.position + (screen.size - size) / 2)


## Adds a node to the gameplay world. Deferred, so it is safe inside physics callbacks.
func spawn(node: Node) -> void:
	if is_instance_valid(world):
		world.add_child.call_deferred(node)
	else:
		node.queue_free()


func shake(strength: float) -> void:
	if shake_on:
		shake_requested.emit(strength)


func set_sfx_level(level: int) -> void:
	sfx_level = clampi(level, 0, 3)
	_apply_sfx()
	save_options()


func _apply_sfx() -> void:
	Sfx.enabled = sfx_level > 0
	Sfx.master_db = SFX_DB[sfx_level]


func save_options() -> void:
	var cfg := ConfigFile.new()
	cfg.load(SAVE_PATH)  # keep scores
	cfg.set_value("options", "sfx_level", sfx_level)
	cfg.set_value("options", "shake", shake_on)
	cfg.save(SAVE_PATH)


func save_high_score() -> void:
	if daily:
		daily_best = maxi(daily_best, score)
	var cfg := ConfigFile.new()
	cfg.load(SAVE_PATH)  # keep other keys
	cfg.set_value("scores", "high", high_score)
	cfg.set_value("scores", "daily_best", daily_best)
	cfg.save(SAVE_PATH)


func _load_high_score() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SAVE_PATH) == OK:
		high_score = int(cfg.get_value("scores", "high", 0))
		daily_best = int(cfg.get_value("scores", "daily_best", 0))
		sfx_level = int(cfg.get_value("options", "sfx_level", 3))
		shake_on = bool(cfg.get_value("options", "shake", true))
	_apply_sfx.call_deferred()  # Sfx autoload is created after Game


# --- save slots ----------------------------------------------------------------
# A slot holds a run in progress. It is written at the start of every wave
# (autosave), resumed at the start of that wave, and deleted when the run ends.

## Autosave the current run into its slot (no-op for daily runs).
func save_run() -> void:
	if slot < 0 or daily:
		return
	var cfg := ConfigFile.new()
	cfg.set_value("run", "wave", wave)
	cfg.set_value("run", "loop", loop)
	cfg.set_value("run", "score", score)
	cfg.set_value("run", "lives", lives)
	cfg.set_value("run", "credits", credits)
	cfg.set_value("run", "weapon_level", weapon_level)
	cfg.set_value("run", "magnet_level", magnet_level)
	cfg.set_value("run", "speed_level", speed_level)
	cfg.set_value("run", "damage_level", damage_level)
	cfg.set_value("run", "fire_rate_level", fire_rate_level)
	cfg.set_value("run", "shield", shield)
	cfg.set_value("run", "perks", perks)
	cfg.set_value("run", "artifacts", artifacts)
	cfg.set_value("run", "power_bonus", power_bonus)
	cfg.set_value("run", "next_extra_life", _next_extra_life)
	cfg.set_value("run", "seed", run_seed)
	cfg.set_value("run", "ruleset", RULESET_VERSION)
	cfg.set_value("run", "seed_migrated", seed_migrated)
	cfg.set_value("run", "counters", counters)
	cfg.set_value("run", "saved_at", Time.get_unix_time_from_system())
	cfg.save(SLOT_PATH % slot)


## Restores a saved run into the current state. The saved wave is replayed from
## its start, so `wave` is set one lower (WaveManager advances it).
##
## Seed migration policy: a save is only "the same seeded run" if it stores a seed
## AND was made with the current RULESET_VERSION. Otherwise its progression (wave,
## upgrades, perks, artifacts, credits...) is kept, it keeps its seed if it has one
## (a fresh random seed if not), and the run is flagged seed_migrated: the pause
## menu shows "(migrated)" and nothing claims the rest of the run matches the
## original. The flag is saved, so it stays on for the rest of that run.
func load_run(i: int) -> bool:
	var cfg := ConfigFile.new()
	if cfg.load(SLOT_PATH % i) != OK:
		return false
	slot = i
	wave = int(cfg.get_value("run", "wave", 1)) - 1
	loop = int(cfg.get_value("run", "loop", 0))
	score = int(cfg.get_value("run", "score", 0))
	lives = int(cfg.get_value("run", "lives", START_LIVES))
	credits = int(cfg.get_value("run", "credits", 0))
	weapon_level = int(cfg.get_value("run", "weapon_level", 1))
	magnet_level = int(cfg.get_value("run", "magnet_level", 0))
	speed_level = int(cfg.get_value("run", "speed_level", 0))
	damage_level = int(cfg.get_value("run", "damage_level", 1))
	fire_rate_level = int(cfg.get_value("run", "fire_rate_level", 0))
	shield = int(cfg.get_value("run", "shield", 0))
	perks = cfg.get_value("run", "perks", {})
	artifacts = cfg.get_value("run", "artifacts", {})
	power_bonus = float(cfg.get_value("run", "power_bonus", 0.0))
	_next_extra_life = int(cfg.get_value("run", "next_extra_life", EXTRA_LIFE_EVERY))
	counters = cfg.get_value("run", "counters", {})
	var saved_seed: Variant = cfg.get_value("run", "seed", null)
	run_seed = int(saved_seed) if saved_seed != null else DetRng.random_seed()
	seed_migrated = bool(cfg.get_value("run", "seed_migrated", false)) or saved_seed == null \
			or int(cfg.get_value("run", "ruleset", 0)) != RULESET_VERSION
	score_changed.emit(score)
	lives_changed.emit(lives)
	wave_changed.emit(wave)
	loop_changed.emit(loop)
	credits_changed.emit(credits)
	upgrades_changed.emit()
	perks_changed.emit()
	return true


## Summary of a slot for menus: {} if empty, else wave/loop/score/saved_at.
func slot_info(i: int) -> Dictionary:
	var cfg := ConfigFile.new()
	if cfg.load(SLOT_PATH % i) != OK:
		return {}
	return {
		"wave": int(cfg.get_value("run", "wave", 1)),
		"loop": int(cfg.get_value("run", "loop", 0)),
		"score": int(cfg.get_value("run", "score", 0)),
		"seed": int(cfg.get_value("run", "seed", -1)),
		"saved_at": float(cfg.get_value("run", "saved_at", 0.0)),
	}


func delete_slot(i: int) -> void:
	if i >= 0 and FileAccess.file_exists(SLOT_PATH % i):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SLOT_PATH % i))


## Slot with the newest save, or -1 if all are empty (for CONTINUE).
func most_recent_slot() -> int:
	var best := -1
	var best_time := -1.0
	for i in SLOT_COUNT:
		var info := slot_info(i)
		if not info.is_empty() and info.saved_at > best_time:
			best = i
			best_time = info.saved_at
	return best


func _setup_input() -> void:
	_add_keys("move_left", [KEY_LEFT, KEY_A])
	_add_keys("move_right", [KEY_RIGHT, KEY_D])
	_add_keys("move_up", [KEY_UP, KEY_W])
	_add_keys("move_down", [KEY_DOWN, KEY_S])
	_add_keys("shoot", [KEY_SPACE, KEY_J, KEY_Z])
	_add_keys("pause", [KEY_P, KEY_ESCAPE])
	_add_keys("start", [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE])
	_add_keys("fullscreen", [KEY_F11])
	var alt_enter := InputEventKey.new()
	alt_enter.physical_keycode = KEY_ENTER
	alt_enter.alt_pressed = true
	InputMap.action_add_event("fullscreen", alt_enter)

	_add_joy_button("move_left", JOY_BUTTON_DPAD_LEFT)
	_add_joy_button("move_right", JOY_BUTTON_DPAD_RIGHT)
	_add_joy_button("move_up", JOY_BUTTON_DPAD_UP)
	_add_joy_button("move_down", JOY_BUTTON_DPAD_DOWN)
	_add_joy_button("shoot", JOY_BUTTON_A)
	_add_joy_button("start", JOY_BUTTON_START)
	_add_joy_button("start", JOY_BUTTON_A)
	_add_joy_button("pause", JOY_BUTTON_BACK)
	_add_joy_axis("move_left", JOY_AXIS_LEFT_X, -1.0)
	_add_joy_axis("move_right", JOY_AXIS_LEFT_X, 1.0)
	_add_joy_axis("move_up", JOY_AXIS_LEFT_Y, -1.0)
	_add_joy_axis("move_down", JOY_AXIS_LEFT_Y, 1.0)


func _ensure_action(action: String) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action, 0.25)


func _add_keys(action: String, keys: Array) -> void:
	_ensure_action(action)
	for key in keys:
		var ev := InputEventKey.new()
		ev.physical_keycode = key
		InputMap.action_add_event(action, ev)


func _add_joy_button(action: String, button: JoyButton) -> void:
	_ensure_action(action)
	var ev := InputEventJoypadButton.new()
	ev.button_index = button
	InputMap.action_add_event(action, ev)


func _add_joy_axis(action: String, axis: JoyAxis, value: float) -> void:
	_ensure_action(action)
	var ev := InputEventJoypadMotion.new()
	ev.axis = axis
	ev.axis_value = value
	InputMap.action_add_event(action, ev)
