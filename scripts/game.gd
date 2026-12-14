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

const VIEW_SIZE := Vector2(480, 640)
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

var score := 0
var high_score := 0
var lives := START_LIVES
var wave := 0
var loop := 0  # NG+ counter, 0 = first playthrough
var credits := 0

# Upgrades: survive death and NG+ loops, reset on a new game.
var weapon_level := 1
var damage_level := 1
var fire_rate_level := 0
var shield := 0
## Roguelike perks picked this run: id -> stacks. See Perks.DEFS.
var perks := {}

## Container for all gameplay objects; set by Main.
var world: Node2D

var _next_extra_life := EXTRA_LIFE_EVERY


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_setup_input()
	_load_high_score()
	_fit_window_to_screen()


func reset() -> void:
	score = 0
	lives = START_LIVES
	wave = 0
	loop = 0
	credits = 0
	weapon_level = 1
	damage_level = 1
	fire_rate_level = 0
	shield = 0
	perks.clear()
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
		add_life()
	if score > high_score:
		high_score = score
		high_score_changed.emit(high_score)


## Gains are boosted by the "greed" perk.
func add_credits(amount: int) -> void:
	credits += int(amount * (1.0 + 0.5 * perk("greed")))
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


func bullet_damage() -> int:
	return damage_level + 2 * perk("glass")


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
		if perks[id] > 0:
			lines.append("%s x%d" % [Perks.DEFS[id]["name"], perks[id]])
	return "\n".join(lines) if not lines.is_empty() else "no perks yet"


# --- window ----------------------------------------------------------------

func toggle_fullscreen() -> void:
	if DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		_fit_window_to_screen()
	else:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)


## Opens the window as large as the screen allows, keeping the 3:4 shape.
func _fit_window_to_screen() -> void:
	if DisplayServer.get_name() == "headless" or "--write-movie" in OS.get_cmdline_args():
		return
	var screen := DisplayServer.screen_get_usable_rect()
	var h := int(screen.size.y * 0.92)
	var size := Vector2i(int(h * VIEW_SIZE.x / VIEW_SIZE.y), h)
	DisplayServer.window_set_size(size)
	DisplayServer.window_set_position(screen.position + (screen.size - size) / 2)


## Adds a node to the gameplay world. Deferred, so it is safe inside physics callbacks.
func spawn(node: Node) -> void:
	if is_instance_valid(world):
		world.add_child.call_deferred(node)
	else:
		node.queue_free()


func shake(strength: float) -> void:
	shake_requested.emit(strength)


func save_high_score() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("scores", "high", high_score)
	cfg.save(SAVE_PATH)


func _load_high_score() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SAVE_PATH) == OK:
		high_score = int(cfg.get_value("scores", "high", 0))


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
