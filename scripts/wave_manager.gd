class_name WaveManager
extends Node
## Builds each wave (formation or boss), schedules dives and formation fire,
## asks for the shop every Game.SHOP_EVERY waves and loops after Game.MAX_WAVE.
## It is also the combat authority for enemies: logical enemies, their physical
## units, damage, deaths, rewards and Volatile Hulls chains all go through here.
##
## Difficulty is a smooth curve over Game.difficulty() (0.0 at wave 1 -> 1.0 at
## wave 100) plus a small bonus per NG+ loop. A wave is generated as LOGICAL
## enemies, independent of the screen; each one is shown as one or more physical
## Enemy units (population_for), so a wider battlefield shows more, weaker units
## with the same total health, rewards and loot rolls.

signal wave_started(wave: int, is_boss: bool)
## A break before `next_wave` begins (shown as a countdown bar by the HUD).
## cleared: the wave just finished (0 at the start of a run).
signal intermission_started(next_wave: int, is_boss: bool, duration: float, cleared: int)
signal loop_started(loop: int)
signal shop_requested
## A whole squadron was wiped out before any of it reached its formation slot:
## that squadron's coins are collected automatically.
signal sweep

# Combat event semantics (see GAME_CONTEXT.md "Combat events"):
## A physical unit left play. reason: KILL (destroyed by damage), TRANSFORM
## (removed by a battlefield resize - no gameplay meaning), DESPAWN (minion left).
signal physical_enemy_destroyed(unit: Enemy, reason: int)
signal logical_damage_applied(group: LogicalEnemy, amount: float)
## Exactly once per logical enemy killed by the player (not for DESPAWN).
signal logical_enemy_defeated(group: LogicalEnemy)
signal logical_reward_granted(group: LogicalEnemy, score: int, coins: int)

enum Reason { KILL, TRANSFORM, DESPAWN }

const SPACING := Vector2(40, 34)
const FORMATION_CENTER_Y := 150.0
const WAVE_BREAK := 4.0
const REINFORCE_COOLDOWN := 3.5
## Most an aimed enemy shot turns away from straight down (radians).
const AIM_CLAMP := 0.6
## Extra formation fire per unit of extra width: interval / (1 + k * (S - 1)).
## 0 = the attack schedule is the same on every battlefield (current choice;
## raise it only after measuring survival pressure with --balance).
const THREAT_FIRE_SCALE := 0.0
## Hp below this counts as dead (float shares of a logical health budget).
const EPSILON := 1e-6

var active := false
var _time := 0.0
var _dive_timer := 0.0
var _fire_timer := 0.0
var _between_waves := false
## Countdown of the current break before the next wave spawns (0 = no break running).
var _break_left := 0.0
var _break_total := 0.0
var _gen := 0  # bumped on reset so stale awaits do nothing

# A wave is a budget of logical enemies sent in squadrons. The formation grid is
# filled first; when a row's worth of cells is free again, reinforcements fly in.
var _reserve := 0
var _rows := 3
var _cols := 6
var _cells := {}  # Vector2i(row, col) -> LogicalEnemy
var _pattern_offset := 0
var _reinforce_timer := 0.0
## Logical enemies of this wave (incl. boss minions), creation order.
var _groups: Array[LogicalEnemy] = []
## Squadron id -> {"alive": logical enemies left, "formed": someone reached its slot}.
var _squads := {}
## Per-wave event counters (reset in _spawn_wave): key squad / dive / fire rolls.
var _enemy_seq := 0
var _dive_seq := 0
var _fire_seq := 0
var _wave_squad := 0
var _minion_seq := 0
## Player bullet hits collected during the physics flush, resolved in a stable order.
var _hits: Array = []
## Pending Volatile Hulls blasts: {pos, stacks, source}.
var _blast_queue: Array = []
var _draining := false


func _ready() -> void:
	process_priority = -100  # resolve hits before anything moves this tick
	Game.battlefield_hook = transform_battlefield


func reset() -> void:
	active = false
	_between_waves = false
	_break_left = 0.0
	_reserve = 0
	_cells.clear()
	_squads.clear()
	_groups.clear()
	_hits.clear()
	_blast_queue.clear()
	_time = 0.0
	_gen += 1


func start() -> void:
	reset()
	active = true
	_next_wave()


## Called by Main when the player leaves the shop.
func continue_after_shop() -> void:
	if active:
		_next_wave()


## World position of a unit's formation slot. The formation sways and "breathes".
## x scales with the battlefield (S); units sharing a cell sit side by side.
func slot_position(unit: Enemy) -> Vector2:
	var s := Game.spatial_factor()
	var cell := unit.logical.cell
	var u := (cell.y - (_cols - 1) / 2.0) + ((unit.sub + 0.5) / unit.subs - 0.5)
	var breathe := 1.0 + 0.07 * sin(_time * 1.9)
	return Vector2(Game.VIEW_SIZE.x * 0.5 + s * (sin(_time * 0.7) * 36.0 + u * SPACING.x * breathe),
		FORMATION_CENTER_Y + (cell.x - (_rows - 1) / 2.0) * SPACING.y * breathe)


## Physical units for the logical enemy number `seq` of a wave at spatial factor s:
## Bresenham split, so any run of consecutive enemies gets round(n * s) units in
## total and the kinds keep their proportions. Never below 1 (narrow screens keep
## one unit per logical enemy).
static func population_for(seq: int, s: float) -> int:
	if s <= 1.0:
		return 1
	return maxi(1, int(floor((seq + 1) * s + 1e-9)) - int(floor(seq * s + 1e-9)))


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
	return lerpf(2.2, 0.55, _d()) / _loop_speedup() / (1.0 + THREAT_FIRE_SCALE * (Game.spatial_factor() - 1.0))


func bullet_speed() -> float:
	return minf(lerpf(160.0, 290.0, _d()) + 10.0 * Game.loop, 340.0)


# ---------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	_resolve_hits()
	_time += delta
	if active and _break_left > 0.0:
		_break_left -= delta
		if _break_left <= 0.0:
			_begin_wave()
		return
	if not active or _between_waves:
		return
	var living := living_groups()
	if _reserve > 0:
		_reinforce_timer -= delta
		var free := _free_cells()
		if living.is_empty() or (free.size() >= _cols and _reinforce_timer <= 0.0):
			_reinforce_timer = REINFORCE_COOLDOWN
			_wave_squad += 1
			free = DetRng.shuffled(free, Game.run_seed, "squad_cells", "%s_S%d" % [Game.wave_key(), _wave_squad])
			_send_squadron(free.slice(0, _cols), false)
		if living.is_empty():
			return
	if living.is_empty() and get_tree().get_first_node_in_group("boss") == null:
		if get_tree().get_first_node_in_group("player"):
			_on_wave_cleared()
		return

	# Logical enemies with a unit sitting in formation (they can dive / fire).
	var formation: Array = []
	for g in living:
		if not g.kamikaze and _formation_units(g).size() > 0:
			formation.append(g)
	if formation.is_empty():
		return

	_dive_timer -= delta
	if _dive_timer <= 0.0:
		_dive_timer = dive_interval()
		var target_x := _player_x()
		_dive_seq += 1
		var dive_key := "%s_D%d" % [Game.wave_key(), _dive_seq]
		var order := DetRng.shuffled(formation, Game.run_seed, "dive_pick", dive_key)
		for i in mini(divers_per_wave(), order.size()):
			var units := _formation_units(order[i])
			var u: Enemy = units[Game.pick("dive_unit", dive_key, i, units.size())]
			u.start_dive(target_x + lerpf(-40.0, 40.0, Game.roll("dive_aim", dive_key, i)), dive_duration())

	_fire_timer -= delta
	if _fire_timer <= 0.0:
		_fire_timer = fire_interval()
		var grunts_shoot := Game.wave >= 15 or Game.loop > 0
		var shooters := formation.filter(func(g: LogicalEnemy) -> bool:
			return g.kind != LogicalEnemy.Kind.GRUNT or grunts_shoot)
		if not shooters.is_empty():
			_fire_seq += 1
			var g: LogicalEnemy = shooters[Game.pick("fire_pick", "%s_F%d" % [Game.wave_key(), _fire_seq], 0, shooters.size())]
			# Its unit closest (in x) to the player takes the shot.
			var px := _player_x()
			var best: Enemy = null
			for u: Enemy in _formation_units(g):
				if best == null or absf(u.position.x - px) < absf(best.position.x - px) - 0.001:
					best = u
			if best:  # its formation units may all have just started a dive
				best.fire_at_player()


## Living logical enemies (not completed), creation order.
func living_groups() -> Array[LogicalEnemy]:
	var out: Array[LogicalEnemy] = []
	for g in _groups:
		if not g.completed:
			out.append(g)
	return out


func _formation_units(g: LogicalEnemy) -> Array:
	return g.living().filter(func(u: Enemy) -> bool: return u.is_in_formation())


func note_formed(squad: String) -> void:
	if _squads.has(squad):
		_squads[squad].formed = true


## One logical enemy of a squad is gone for good (killed or flew off).
func _squad_member_gone(squad: String) -> void:
	if not _squads.has(squad):
		return
	var s: Dictionary = _squads[squad]
	s.alive -= 1
	if s.alive <= 0:
		_squads.erase(squad)
		if not s.formed:
			_sweep.call_deferred(squad)  # deferred: the last coins are spawned deferred too


func _sweep(squad: String) -> void:
	# Credit now (the shop may pause the game next); the coins still fly to the ship.
	for c in get_tree().get_nodes_in_group("coins"):
		var coin := c as Coin
		if coin.squad == squad and not coin.vacuum:
			coin.vacuum = true
			Game.add_credits(coin.value)
			Game.stats_add("credits_swept", coin.value)
	Game.stats_add("sweeps")
	sweep.emit()


# --- combat: hits, logical damage, deaths, rewards ------------------------------

## Player bullet touched an enemy unit or the boss (called during the physics
## flush). Resolved at the start of the next tick, sorted by (attack, projectile,
## target), so the outcome never depends on the engine's signal order.
func queue_hit(bullet: Bullet, target: Node) -> void:
	_hits.append([bullet, target])


static func _hit_key(h: Array) -> String:
	var b: Bullet = h[0]
	var t: Node = h[1]
	var tk := "boss" if t is Boss else ("%s#%03d" % [(t as Enemy).logical.id, (t as Enemy).unit_index])
	return "%012d|%03d|%s" % [b.attack_id, b.proj_index, tk]


func _resolve_hits() -> void:
	if _hits.is_empty():
		return
	var hits := _hits
	_hits = []
	hits.sort_custom(func(a: Array, b: Array) -> bool: return _hit_key(a) < _hit_key(b))
	for h: Array in hits:
		var b: Bullet = h[0]
		if not is_instance_valid(b) or b.spent:
			continue
		var t: Node = h[1]
		if not is_instance_valid(t):
			continue
		if t is Boss:
			var boss := t as Boss
			if boss.can_take_hits() and not b.hit_ids.has("boss"):
				b.hit_ids["boss"] = true
				boss.apply_hit(b.consume_hit())
			continue
		var u := t as Enemy
		if u.dead or u.logical.completed or b.hit_ids.has(u.logical.id):
			continue  # one hit per logical enemy per bullet: pierce counts logical targets
		b.hit_ids[u.logical.id] = true
		apply_damage(u.logical, u, b.consume_hit())


## Damages a logical enemy through one of its units. Damage the target unit can't
## absorb flows to its sibling units (same logical enemy only), in unit_index
## order; nothing is multiplied and nothing spills to other enemies.
## Returns the damage actually applied. Safe to call on a completed enemy (no-op).
func apply_damage(g: LogicalEnemy, target: Enemy, damage: float) -> float:
	if g.completed or damage <= 0.0:
		return 0.0
	var order: Array = []
	if is_instance_valid(target) and not target.dead:
		order.append(target)
	for u in g.living():
		if u != target:
			order.append(u)
	var rem := damage
	var applied := 0.0
	var last: Enemy = target
	for u: Enemy in order:
		var a := minf(u.hp, rem)
		if a <= 0.0:
			continue
		u.hp -= a
		g.remaining_hp -= a
		rem -= a
		applied += a
		last = u
		u.flash()
		if u != target and is_instance_valid(target):
			Game.spawn(LinkFx.create(target.position, u.position, u.color))
		if u.hp <= EPSILON * maxf(1.0, g.max_hp):
			u.hp = 0.0
			_destroy_unit(u, Reason.KILL)
		if rem <= EPSILON:
			break
	Game.stats_add("damage_applied", applied)
	logical_damage_applied.emit(g, applied)
	if g.remaining_hp <= EPSILON * maxf(1.0, g.max_hp) or g.living().is_empty():
		Game.stats_add("damage_wasted", maxf(rem, 0.0))
		g.remaining_hp = 0.0
		_complete(g, last, Reason.KILL)
	elif applied > 0.0:
		Sfx.play("hit")
	_drain_blasts()
	return applied


## Removes a physical unit. KILL shows a small explosion (the logical death shows
## its own); TRANSFORM and DESPAWN are silent and have no gameplay effect.
func _destroy_unit(u: Enemy, reason: int) -> void:
	if u.dead:
		return
	u.dead = true
	u.visible = false
	u.set_deferred("monitorable", false)
	u.set_deferred("monitoring", false)
	if reason == Reason.KILL:
		Game.stats_add("physical_kills")
		Game.spawn(Explosion.create(u.position, u.color, 0.6))
	physical_enemy_destroyed.emit(u, reason)
	u.queue_free()


## A logical enemy is done. Runs once (completed flag); rewards once (reward_claimed).
func _complete(g: LogicalEnemy, last: Enemy, reason: int) -> void:
	if g.completed:
		return
	g.completed = true
	var pos := last.position if is_instance_valid(last) else Vector2(Game.VIEW_SIZE.x / 2.0, FORMATION_CENTER_Y)
	var diving := is_instance_valid(last) and last.is_diving()
	for u: Enemy in g.living():
		_destroy_unit(u, Reason.KILL if reason == Reason.KILL else reason)
	if reason == Reason.DESPAWN:
		g.reward_claimed = true  # minions that fly off give nothing
		_squad_member_gone(g.squad_id)
		return
	logical_enemy_defeated.emit(g)
	Game.stats_add("logical_kills")
	if not g.reward_claimed:
		g.reward_claimed = true
		var score := g.points * (2 if diving else 1)
		Game.add_score(score)
		Game.spawn(Explosion.create(pos, Enemy.COLORS[g.kind], 1.6 if g.kind == LogicalEnemy.Kind.TANK else 1.0))
		Sfx.play("explode")
		Game.shake(6.0 if g.kind == LogicalEnemy.Kind.TANK else 2.5)
		var coins := 0
		if not g.kamikaze:
			coins = g.coins
			Coin.burst(pos, coins, 3, g.squad_id)
			Game.stats_add("credits_dropped", coins)
			# Exactly one keyed drop roll (and one kind roll) per logical enemy.
			var chance: float = LogicalEnemy.DROP_CHANCE[g.kind] * (1.0 + 0.5 * Game.perk("lucky"))
			Game.stats_add("pickup_opportunities")
			if Game.roll("pickup_drop", g.id) < chance:
				Game.stats_add("pickups_dropped")
				Game.spawn(PowerUp.create(pos, PowerUp.random_kind(Game.roll("pickup_kind", g.id))))
		logical_reward_granted.emit(g, score, coins)
	_squad_member_gone(g.squad_id)
	var blast := Game.perk("explosive")
	if blast > 0:
		_blast_queue.append({"pos": pos, "stacks": blast, "source": g.id})


## A kamikaze minion finished its dive and left the screen.
func despawn(u: Enemy) -> void:
	_complete(u.logical, u, Reason.DESPAWN)


## Volatile Hulls: one blast per logical kill; each blast hits every other living
## logical enemy with a unit in range once (its nearest unit), in id order. Kills
## queue further blasts (legitimate chains); a logical enemy can't die twice.
func _drain_blasts() -> void:
	if _draining:
		return
	_draining = true
	while not _blast_queue.is_empty():
		var b: Dictionary = _blast_queue.pop_front()
		var r: float = 45.0 + 12.0 * b.stacks
		Game.spawn(Explosion.create(b.pos, Color(1.0, 0.55, 0.2), 0.8 + 0.3 * b.stacks))
		Game.stats_add("blasts")
		var targets: Array = []
		for g in _groups:
			if g.completed or g.id == b.source:
				continue
			var best: Enemy = null
			var best_d := INF
			for u: Enemy in g.living():
				var dist := u.position.distance_to(b.pos)
				if u.visible and dist < r and dist < best_d:
					best = u
					best_d = dist
			if best:
				targets.append([g, best])
		targets.sort_custom(func(x: Array, y: Array) -> bool: return x[0].id < y[0].id)
		for t: Array in targets:
			apply_damage(t[0], t[1], float(b.stacks))
	_draining = false


# --- battlefield transformation (rotation / resize) -------------------------------

## Clearance kept between an enemy bullet and the ship after a resize remap.
const TRANSFORM_CLEARANCE := 6.0

## The battlefield width changed from old_w to new_w (Game._apply_layout, at the
## start of a physics tick). Re-represents the SAME logical battle:
## - every gameplay node's x is remapped proportionally (height is constant, so
##   y, velocities, timers and path progress are untouched);
## - each living logical enemy gets desired_units(new full population, remaining
##   hp) units, its remaining hp split evenly between them (no healing, no damage);
## - removed units leave with reason TRANSFORM: no score, coins, drops, blasts,
##   squad progress or clean sweep; completed enemies never come back;
## - an enemy bullet the remap would drop onto the ship is pulled back along its
##   own path to just outside contact (it keeps coming, nothing is deleted).
func transform_battlefield(old_w: float, new_w: float) -> void:
	if old_w <= 0.0 or not is_instance_valid(Game.world):
		return
	var r := new_w / old_w
	var player: Player = null
	for n in Game.world.get_children():
		if n is Node2D and not (n is Enemy and (n as Enemy).dead):
			(n as Node2D).position.x *= r
			if n is Player:
				player = n
	var s := new_w / Game.REF_W
	for g in _groups:
		if g.completed or g.kamikaze:
			continue
		_repopulate(g, population_for(g.seq, s), new_w)
	if player:
		player.position.x = clampf(player.position.x, 18.0 + Game.safe_left, new_w - 18.0 - Game.safe_right)
		if not player.is_invulnerable():
			for b in get_tree().get_nodes_in_group("bullets"):
				var bullet := b as Bullet
				if bullet.from_player or bullet.velocity == Vector2.ZERO:
					continue
				var need := 9.0 + 4.0 + TRANSFORM_CLEARANCE
				if bullet.position.distance_to(player.position) < need:
					var back := -bullet.velocity.normalized()
					for i in 200:
						if bullet.position.distance_to(player.position) >= need:
							break
						bullet.position += back * 1.0
	Game.stats_add("transforms")


## Gives a living logical enemy the right number of units for a new full
## population, keeping its remaining hp exactly (re-split from the logical value).
func _repopulate(g: LogicalEnemy, new_full: int, new_w: float) -> void:
	g.full_population = new_full
	g.units = g.units.filter(func(u: Variant) -> bool: return is_instance_valid(u) and not (u as Enemy).dead)
	var living := g.living()
	if living.is_empty():
		return
	var want := LogicalEnemy.desired_units(new_full, g.remaining_hp, g.max_hp)
	while living.size() > want:
		_destroy_unit(living.pop_back(), Reason.TRANSFORM)  # highest unit_index first
	if living.size() < want:
		var template: Enemy = living[0]
		var next_index := 0
		for u: Enemy in g.units:
			next_index = maxi(next_index, u.unit_index + 1)
		var spread := 0
		while living.size() < want:
			var e := Enemy.new()
			e.setup(g, self, next_index, 0.0, ENTRY_PATTERNS[0], 1.0, bullet_speed())
			e.copy_motion_from(template)
			spread += 1
			if template.state != Enemy.State.FORMATION:
				# Not in a slot: fan the new unit out sideways along the same path.
				var dx := (12.0 * spread * (1 if spread % 2 == 1 else -1)) / new_w
				e._p0.x += dx
				e._p1.x += dx
				e._p2.x += dx
				e._p3.x += dx
				e.position.x += dx * new_w
			next_index += 1
			g.units.append(e)
			Game.world.add_child(e)
			living.append(e)
	living.sort_custom(func(a: Enemy, b: Enemy) -> bool: return a.unit_index < b.unit_index)
	for i in living.size():
		var u: Enemy = living[i]
		u.hp = g.remaining_hp / living.size()
		u.sub = i
		u.subs = living.size()


# --- waves -------------------------------------------------------------------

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
	# Formation sway phase restarts every wave, so a wave plays the same whether
	# the run got here live or resumed from a save.
	_time = 0.0
	_groups.clear()
	_squads.clear()
	_cells.clear()
	_enemy_seq = 0
	_dive_seq = 0
	_fire_seq = 0
	_wave_squad = 0
	_minion_seq = 0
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
	boss.manager = self
	Game.world.add_child(boss)


## A boss minion: one logical kamikaze grunt with a single unit (never split).
func spawn_minion(pos: Vector2, target_x: float, speed: float) -> void:
	_minion_seq += 1
	var g := LogicalEnemy.create("%s_M%d" % [Game.wave_key(), _minion_seq], LogicalEnemy.Kind.GRUNT, _d(), Game.loop)
	g.kamikaze = true
	_groups.append(g)
	Game.stats_add("logical_spawned")
	Game.stats_add("logical_hp", g.max_hp)
	Game.stats_add("physical_spawned")
	var m := Enemy.new()
	m.setup_minion(g, self, pos, target_x, speed)
	m.hp = g.remaining_hp
	g.units.append(m)
	Game.spawn(m)


## Logical enemies in a whole wave (sent in squadrons).
func wave_budget() -> int:
	return int(lerpf(26.0, 110.0, _d())) + 30 * Game.loop


func _spawn_wave() -> void:
	var d := _d()
	_rows = 3 + int(d * 2.99)
	_cols = 6 + int(d * 3.99)
	_reserve = wave_budget()
	_pattern_offset = Game.pick("formation_pattern", Game.wave_key(), 0, 4)
	_reinforce_timer = REINFORCE_COOLDOWN
	var all_cells := []
	for r in _rows:
		for c in _cols:
			all_cells.append(Vector2i(r, c))
	_send_squadron(all_cells, true)
	_dive_timer = _rows * 1.1 + 2.5
	_fire_timer = _rows * 1.1 + 1.0


## Entry paths; x as a fraction of the battlefield width, y absolute.
const ENTRY_PATTERNS := [
	[Vector2(-0.0625, 420), Vector2(0.625, 540), Vector2(0.8333, 170)],
	[Vector2(1.0625, 420), Vector2(0.375, 540), Vector2(0.1667, 170)],
	[Vector2(0.3, -30), Vector2(0.3, 400), Vector2(0.85, 300)],
	[Vector2(0.7, -30), Vector2(0.7, 400), Vector2(0.15, 300)],
	[Vector2(-0.0625, 120), Vector2(0.8, 600), Vector2(0.2, 500)],
	[Vector2(1.0625, 120), Vector2(0.2, 600), Vector2(0.8, 500)],
]


## Sends logical enemies into the given free cells. by_row: the opening wave, one
## stream per row; otherwise one reinforcement stream on a keyed random path.
func _send_squadron(cells: Array, by_row: bool) -> void:
	var squad := "%s_S%d" % [Game.wave_key(), _wave_squad]
	var count := 0
	var entry_time := lerpf(2.5, 1.7, _d())
	var stream_pattern: Array = ENTRY_PATTERNS[Game.pick("squad_pattern", squad, 0, ENTRY_PATTERNS.size())]
	var i := 0
	for cell: Vector2i in cells:
		if _reserve <= 0:
			break
		_reserve -= 1
		var g := LogicalEnemy.create("%s_E%d" % [Game.wave_key(), _enemy_seq], _kind_for_row(cell.x), _d(), Game.loop)
		g.seq = _enemy_seq
		_enemy_seq += 1
		g.cell = cell
		g.squad_id = squad
		g.full_population = population_for(g.seq, Game.spatial_factor())
		_groups.append(g)
		_cells[cell] = g
		var pattern: Array = ENTRY_PATTERNS[(cell.x + _pattern_offset) % ENTRY_PATTERNS.size()] if by_row else stream_pattern
		var delay := cell.x * 1.1 + cell.y * 0.13 if by_row else i * 0.16
		_spawn_units(g, g.full_population, delay, pattern, entry_time)
		count += 1
		i += 1
	if count > 0:
		_squads[squad] = {"alive": count, "formed": false}


func _spawn_units(g: LogicalEnemy, k: int, delay: float, pattern: Array, entry_time: float) -> void:
	Game.stats_add("logical_spawned")
	Game.stats_add("logical_hp", g.max_hp)
	Game.stats_add("physical_spawned", k)
	for j in k:
		var e := Enemy.new()
		e.setup(g, self, j, delay + j * 0.06, pattern, entry_time, bullet_speed())
		e.hp = g.remaining_hp / k
		e.sub = j
		e.subs = k
		g.units.append(e)
		Game.world.add_child(e)


func _free_cells() -> Array:
	var free := []
	for r in _rows:
		for c in _cols:
			var cell := Vector2i(r, c)
			var g: LogicalEnemy = _cells.get(cell)
			if g == null or g.completed:
				free.append(cell)
	return free


func _kind_for_row(row: int) -> int:
	var n := Game.wave
	var veteran := Game.loop > 0
	if row == 0 and (n >= 12 or veteran):
		return LogicalEnemy.Kind.TANK
	if row <= 1 and (n >= 4 or veteran):
		return LogicalEnemy.Kind.SHOOTER
	if row == 2 and n >= 60:
		return LogicalEnemy.Kind.SHOOTER
	return LogicalEnemy.Kind.GRUNT


func _player_x() -> float:
	var player := get_tree().get_first_node_in_group("player") as Node2D
	if player:
		return player.position.x
	return Game.VIEW_SIZE.x / 2.0
