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

## Base design size. The playfield keeps this width; on taller screens (phones) the
## height grows to fill the screen (stretch aspect "expand"), so read VIEW_SIZE, not this.
const BASE_SIZE := Vector2(480, 640)
## Actual playfield size in game units, set at startup from the window shape.
var VIEW_SIZE := BASE_SIZE
## Notch / home-indicator insets in game units (0 on desktop).
var safe_top := 0.0
var safe_bottom := 0.0
## Vertical offset that centres a BASE_SIZE-tall menu on the current screen.
var menu_offset := 0.0
const SAVE_PATH := "user://save.cfg"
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
const SLOT_PATH := "user://slot_%d.cfg"
## Daily run: one fixed seed for now (same waves/perks/drops every time).
const DAILY_SEED := 20261214

## Touch: on-screen pause button (top-left, under the score). Touches that start here
## don't steer the ship. Moved down by safe_top at startup.
var pause_rect := Rect2(0, 30, 64, 44)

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
	touch_ui = DisplayServer.is_touchscreen_available() or "--touch-ui" in OS.get_cmdline_user_args()
	_setup_input()
	_load_high_score()
	_fit_window_to_screen()
	_update_view_size()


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
	_next_extra_life = EXTRA_LIFE_EVERY
	score_changed.emit(score)
	lives_changed.emit(lives)
	wave_changed.emit(wave)
	loop_changed.emit(loop)
	credits_changed.emit(credits)
	high_score_changed.emit(high_score)
	upgrades_changed.emit()
	perks_changed.emit()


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
	credits += int(amount * (1.0 + 0.5 * perk("greed") + artifact("salvage")))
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


## Up to `count` random perk ids that are not maxed yet.
func roll_perks(count: int) -> Array[String]:
	var pool: Array[String] = []
	for id: String in Perks.DEFS:
		if perk(id) < Perks.DEFS[id]["max"]:
			pool.append(id)
	pool.shuffle()
	return pool.slice(0, count)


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


## Reads the playfield size and safe-area insets from the window (call once at startup;
## nodes lay themselves out from these in _ready).
func _update_view_size() -> void:
	var size := get_viewport().get_visible_rect().size
	VIEW_SIZE = Vector2(BASE_SIZE.x, maxf(BASE_SIZE.y, roundf(size.y * BASE_SIZE.x / size.x)))
	menu_offset = (VIEW_SIZE.y - BASE_SIZE.y) / 2.0
	if OS.has_feature("mobile"):
		var win := Vector2(DisplayServer.window_get_size())
		var safe := Rect2(DisplayServer.get_display_safe_area())
		var scale := VIEW_SIZE.x / win.x
		safe_top = maxf(0.0, safe.position.y) * scale
		safe_bottom = maxf(0.0, win.y - safe.end.y) * scale
	pause_rect.position.y += safe_top


## Opens the window as large as the screen allows, keeping the 3:4 shape.
func _fit_window_to_screen() -> void:
	if DisplayServer.get_name() == "headless" or "--write-movie" in OS.get_cmdline_args() \
			or OS.has_feature("mobile"):
		return
	var screen := DisplayServer.screen_get_usable_rect()
	var h := int(screen.size.y * 0.92)
	var shape := BASE_SIZE
	if "--phone" in OS.get_cmdline_user_args():
		shape = Vector2(390, 844)  # preview an iPhone-shaped screen on desktop
	var size := Vector2i(int(h * shape.x / shape.y), h)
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
	cfg.set_value("run", "saved_at", Time.get_unix_time_from_system())
	cfg.save(SLOT_PATH % slot)


## Restores a saved run into the current state. The saved wave is replayed from
## its start, so `wave` is set one lower (WaveManager advances it).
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
