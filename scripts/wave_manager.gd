class_name WaveManager
extends Node
## Builds each wave (formation or boss), schedules dives and formation fire,
## asks for the shop every Game.SHOP_EVERY waves and loops after Game.MAX_WAVE.
##
## Difficulty is a smooth curve over Game.difficulty() (0.0 at wave 1 -> 1.0 at
## wave 100) plus a small bonus per NG+ loop.

signal wave_started(wave: int, is_boss: bool)
## A break before `next_wave` begins (shown as a countdown bar by the HUD).
## cleared: the wave just finished (0 at the start of a run).
signal intermission_started(next_wave: int, is_boss: bool, duration: float, cleared: int)
signal loop_started(loop: int)
signal shop_requested
## A whole squadron was wiped out before any of it reached its formation slot:
## that squadron's coins are collected automatically.
signal sweep

const SPACING := Vector2(40, 34)
const FORMATION_CENTER_Y := 150.0
const WAVE_BREAK := 4.0
const REINFORCE_COOLDOWN := 3.5

var active := false
var _time := 0.0
var _dive_timer := 0.0
var _fire_timer := 0.0
var _between_waves := false
## Countdown of the current break before the next wave spawns (0 = no break running).
var _break_left := 0.0
var _break_total := 0.0
var _gen := 0  # bumped on reset so stale awaits do nothing

# A wave is a budget of enemies sent in squadrons. The formation grid is
# filled first; when a row's worth of slots is free again, reinforcements fly in.
var _reserve := 0
var _rows := 3
var _cols := 6
var _cells := {}  # Vector2i(row, col) -> Enemy
var _pattern_offset := 0
var _reinforce_timer := 0.0
## Squadron id -> {"alive": enemies left, "formed": someone reached its slot}.
var _squads := {}
var _squad_seq := 0


func reset() -> void:
	active = false
	_between_waves = false
	_break_left = 0.0
	_reserve = 0
	_cells.clear()
	_squads.clear()
	_gen += 1


func start() -> void:
	reset()
	active = true
	_next_wave()


## Called by Main when the player leaves the shop.
func continue_after_shop() -> void:
	if active:
		_next_wave()


## World position of a formation slot. The formation sways and "breathes".
func slot_position(slot: Vector2) -> Vector2:
	var center := Vector2(Game.VIEW_SIZE.x * 0.5 + sin(_time * 0.7) * 36.0, FORMATION_CENTER_Y)
	var breathe := 1.0 + 0.07 * sin(_time * 1.9)
	return center + slot * breathe


# --- difficulty curve -------------------------------------------------------

func _d() -> float:
	return Game.difficulty()


func _loop_speedup() -> float:
	return 1.0 + 0.1 * Game.loop


func dive_interval() -> float:
	return lerpf(3.0, 0.8, _d()) / _loop_speedup()


func dive_duration() -> float:
	return lerpf(2.9, 1.6, _d())


func divers_per_wave() -> int:
	return 1 + int(_d() * 2.99)


func fire_interval() -> float:
	return lerpf(2.2, 0.55, _d()) / _loop_speedup()


func bullet_speed() -> float:
	return minf(lerpf(160.0, 290.0, _d()) + 10.0 * Game.loop, 340.0)


# ---------------------------------------------------------------------------

func _process(delta: float) -> void:
	_time += delta
	if active and _break_left > 0.0:
		_break_left -= delta
		if _break_left <= 0.0:
			_begin_wave()
		return
	if not active or _between_waves:
		return
	var enemies := _alive_enemies()
	if _reserve > 0:
		_reinforce_timer -= delta
		var free := _free_cells()
		if enemies.is_empty() or (free.size() >= _cols and _reinforce_timer <= 0.0):
			_reinforce_timer = REINFORCE_COOLDOWN
			free.shuffle()
			_send_squadron(free.slice(0, _cols), false)
		if enemies.is_empty():
			return
	if enemies.is_empty():
		if get_tree().get_first_node_in_group("player"):
			_on_wave_cleared()
		return

	var formation := enemies.filter(func(e: Node) -> bool: return e is Enemy and e.is_in_formation())
	if formation.is_empty():
		return

	_dive_timer -= delta
	if _dive_timer <= 0.0:
		_dive_timer = dive_interval()
		var target_x := _player_x()
		formation.shuffle()
		for i in mini(divers_per_wave(), formation.size()):
			var e: Enemy = formation[i]
			e.start_dive(target_x + randf_range(-40.0, 40.0), dive_duration())

	_fire_timer -= delta
	if _fire_timer <= 0.0:
		_fire_timer = fire_interval()
		var grunts_shoot := Game.wave >= 15 or Game.loop > 0
		var shooters := formation.filter(func(e: Enemy) -> bool:
			return e.kind != Enemy.Kind.GRUNT or grunts_shoot)
		if not shooters.is_empty():
			(shooters.pick_random() as Enemy).fire_at_player()


func note_formed(squad: int) -> void:
	if _squads.has(squad):
		_squads[squad].formed = true


## Called by Enemy._die (after it dropped its coins).
func enemy_died(squad: int) -> void:
	if not _squads.has(squad):
		return
	var s: Dictionary = _squads[squad]
	s.alive -= 1
	if s.alive <= 0:
		_squads.erase(squad)
		if not s.formed:
			_sweep.call_deferred(squad)  # deferred: the last coins are spawned deferred too


func _sweep(squad: int) -> void:
	# Credit now (the shop may pause the game next); the coins still fly to the ship.
	for c in get_tree().get_nodes_in_group("coins"):
		var coin := c as Coin
		if coin.squad == squad and not coin.vacuum:
			coin.vacuum = true
			Game.add_credits(coin.value)
	sweep.emit()


func _on_wave_cleared() -> void:
	_between_waves = true
	if Game.perk("regen") > 0 and Game.shield < Game.MAX_SHIELD:
		Game.shield += 1
		Game.notify_upgrades()
	if Game.wave % Game.SHOP_EVERY == 0:
		shop_requested.emit()
	else:
		_next_wave()


## 0..1 of the running break left (0 when no break), for the HUD countdown bar.
func intermission_ratio() -> float:
	return _break_left / _break_total if _break_total > 0.0 else 0.0


func intermission_seconds_left() -> float:
	return maxf(_break_left, 0.0)


## Starts the break before the next wave; the wave itself spawns in _begin_wave().
func _next_wave() -> void:
	_between_waves = true
	var cleared := Game.wave
	_break_total = WAVE_BREAK if cleared > 0 else 2.5
	if Game.wave >= Game.MAX_WAVE:
		Game.start_next_loop()
		loop_started.emit(Game.loop)
		_break_total += 2.0
	Game.set_wave(Game.wave + 1)
	_break_left = _break_total
	intermission_started.emit(Game.wave, Game.is_boss_wave(Game.wave), _break_total, cleared)


func _begin_wave() -> void:
	_break_left = 0.0
	var boss := Game.is_boss_wave(Game.wave)
	wave_started.emit(Game.wave, boss)
	if boss:
		_spawn_boss()
	else:
		_spawn_wave()
	_between_waves = false


func _spawn_boss() -> void:
	var boss := Boss.new()
	var bosses_per_loop := int(Game.MAX_WAVE / float(Game.BOSS_EVERY))
	var tier := int(Game.wave / float(Game.BOSS_EVERY)) + Game.loop * bosses_per_loop
	boss.setup(tier, bullet_speed())
	Game.world.add_child(boss)


## Enemies in a whole wave (sent in squadrons).
func wave_budget() -> int:
	return int(lerpf(26.0, 110.0, _d())) + 30 * Game.loop


func _spawn_wave() -> void:
	var d := _d()
	_rows = 3 + int(d * 2.99)
	_cols = 6 + int(d * 3.99)
	_reserve = wave_budget()
	_cells.clear()
	_pattern_offset = randi() % 4
	_reinforce_timer = REINFORCE_COOLDOWN
	var all_cells := []
	for r in _rows:
		for c in _cols:
			all_cells.append(Vector2i(r, c))
	_send_squadron(all_cells, true)
	_dive_timer = _rows * 1.1 + 2.5
	_fire_timer = _rows * 1.1 + 1.0


func _entry_patterns() -> Array:
	var w := Game.VIEW_SIZE.x
	return [
		[Vector2(-30, 420), Vector2(300, 540), Vector2(400, 170)],
		[Vector2(w + 30, 420), Vector2(w - 300, 540), Vector2(w - 400, 170)],
		[Vector2(w * 0.3, -30), Vector2(w * 0.3, 400), Vector2(w * 0.85, 300)],
		[Vector2(w * 0.7, -30), Vector2(w * 0.7, 400), Vector2(w * 0.15, 300)],
		[Vector2(-30, 120), Vector2(w * 0.8, 600), Vector2(w * 0.2, 500)],
		[Vector2(w + 30, 120), Vector2(w * 0.2, 600), Vector2(w * 0.8, 500)],
	]


## Sends enemies into the given free cells. by_row: the opening wave, one
## stream per row; otherwise one reinforcement stream on a random path.
func _send_squadron(cells: Array, by_row: bool) -> void:
	_squad_seq += 1
	var squad := _squad_seq
	var count := 0
	var patterns := _entry_patterns()
	var entry_time := lerpf(2.5, 1.7, _d())
	var stream_pattern: Array = patterns.pick_random()
	var i := 0
	for cell: Vector2i in cells:
		if _reserve <= 0:
			break
		_reserve -= 1
		var slot := Vector2((cell.y - (_cols - 1) / 2.0) * SPACING.x, (cell.x - (_rows - 1) / 2.0) * SPACING.y)
		var pattern: Array = patterns[(cell.x + _pattern_offset) % patterns.size()] if by_row else stream_pattern
		var delay := cell.x * 1.1 + cell.y * 0.13 if by_row else i * 0.16
		var e := Enemy.new()
		e.setup(_kind_for_row(cell.x), slot, self, delay, pattern, entry_time, bullet_speed())
		e.squad = squad
		count += 1
		Game.world.add_child(e)
		_cells[cell] = e
		i += 1
	if count > 0:
		_squads[squad] = {"alive": count, "formed": false}


func _free_cells() -> Array:
	var free := []
	for r in _rows:
		for c in _cols:
			var cell := Vector2i(r, c)
			var e: Variant = _cells.get(cell)
			if not is_instance_valid(e) or (e as Node).is_queued_for_deletion():
				free.append(cell)
	return free


func _kind_for_row(row: int) -> Enemy.Kind:
	var n := Game.wave
	var veteran := Game.loop > 0
	if row == 0 and (n >= 12 or veteran):
		return Enemy.Kind.TANK
	if row <= 1 and (n >= 4 or veteran):
		return Enemy.Kind.SHOOTER
	if row == 2 and n >= 60:
		return Enemy.Kind.SHOOTER
	return Enemy.Kind.GRUNT


func _alive_enemies() -> Array:
	var result := []
	for node in get_tree().get_nodes_in_group("enemies"):
		if not node.is_queued_for_deletion():
			result.append(node)
	return result


func _player_x() -> float:
	var player := get_tree().get_first_node_in_group("player") as Node2D
	if player:
		return player.position.x
	return randf_range(60.0, Game.VIEW_SIZE.x - 60.0)
