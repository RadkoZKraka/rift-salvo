class_name Enemy
extends Area2D
## An alien: flies in along a curve, holds a formation slot, dives at the player.

enum Kind { GRUNT, SHOOTER, TANK }
enum State { WAITING, ENTERING, FORMATION, WARNING, DIVING, RETURNING }

var kind: Kind = Kind.GRUNT
var state: State = State.WAITING
var hp := 1.0
var points := 100
var color := Color.WHITE
var radius := 12.0
## Offset from the formation centre (see WaveManager.slot_position).
var slot := Vector2.ZERO
var manager: WaveManager
## Boss minions dive once and vanish instead of returning to formation.
var kamikaze := false
var max_hp := 1.0
## Squadron this enemy flew in with (-1 = none, e.g. boss minions).
var squad := -1

var _delay := 0.0
var _t := 0.0
var _duration := 1.0
var _p0 := Vector2.ZERO
var _p1 := Vector2.ZERO
var _p2 := Vector2.ZERO
var _p3 := Vector2.ZERO
var _flash := 0.0
var _anim := 0.0
var _shots_left := 0
var _next_shot_t := 0.0
var _bullet_speed := 200.0
## Dive telegraph: the enemy shakes with a red "!" for this long before diving.
const WARN_TIME := 0.6
var _warn := 0.0
var _dive_target_x := 0.0
var _dive_duration := 1.0


func setup(k: Kind, slot_offset: Vector2, mgr: WaveManager, delay: float,
		entry: Array, entry_time: float, bullet_speed: float) -> void:
	_apply_kind(k)
	slot = slot_offset
	manager = mgr
	_delay = delay
	_bullet_speed = bullet_speed
	_p0 = entry[0]
	_p1 = entry[1]
	_p2 = entry[2]
	_duration = entry_time
	_t = 0.0
	position = _p0
	visible = false


## A boss minion: spawns at pos, dives once at the player and disappears.
func setup_minion(pos: Vector2, target_x: float, bullet_speed: float) -> void:
	_apply_kind(Kind.GRUNT)
	kamikaze = true
	_bullet_speed = bullet_speed
	position = pos
	visible = true
	start_dive(target_x, 2.0)


func _apply_kind(k: Kind) -> void:
	kind = k
	_anim = randf() * TAU
	# HP grows ~20x over 100 waves (back-loaded) to keep up with the player's upgrades,
	# and multiplies again with every NG+ loop.
	var d := Game.difficulty()
	var m := (1.0 + 6.0 * d + 13.0 * d * d) * (1 + Game.loop)
	var l := Game.loop
	match kind:
		Kind.GRUNT:
			hp = float(roundi(1.0 * m))
			points = 100
			color = Color(0.4, 1.0, 0.5)
			radius = 11.0
		Kind.SHOOTER:
			hp = float(roundi(2.0 * m))
			points = 150
			color = Color(1.0, 0.4, 0.9)
			radius = 11.0
		Kind.TANK:
			hp = float(roundi(4.0 * m))
			points = 300
			color = Color(1.0, 0.65, 0.2)
			radius = 15.0
	max_hp = hp
	points *= 1 + l


func _ready() -> void:
	add_to_group("enemies")
	collision_layer = 2
	collision_mask = 4
	var shape := CollisionShape2D.new()
	var circle := CircleShape2D.new()
	circle.radius = radius
	shape.shape = circle
	add_child(shape)
	area_entered.connect(_on_area_entered)


func _process(delta: float) -> void:
	_anim += delta
	if _flash > 0.0:
		_flash -= delta
	var prev := position

	match state:
		State.WAITING:
			_delay -= delta
			if _delay <= 0.0:
				state = State.ENTERING
				visible = true
		State.ENTERING:
			_advance_path(delta, manager.slot_position(slot))
			if _t >= 1.0:
				state = State.FORMATION
				if manager:
					manager.note_formed(squad)
		State.FORMATION:
			position = manager.slot_position(slot)
		State.WARNING:
			var home := manager.slot_position(slot) if manager and not kamikaze else position
			_warn -= delta
			position = home + Vector2(sin(_anim * 60.0) * 2.5, 0.0)
			if _warn <= 0.0:
				position = home
				_begin_dive()
		State.DIVING:
			_advance_path(delta, _p3)
			if _shots_left > 0 and _t >= _next_shot_t:
				_shots_left -= 1
				_next_shot_t += 0.12
				fire_at_player()
			if _t >= 1.0 and kamikaze:
				queue_free()
			elif _t >= 1.0:
				position = Vector2(manager.slot_position(slot).x, -30.0)
				state = State.RETURNING
		State.RETURNING:
			var target := manager.slot_position(slot)
			position = position.move_toward(target, 240.0 * delta)
			if position.distance_to(target) < 2.0:
				state = State.FORMATION

	var target_rot := 0.0
	var moved := position - prev
	if (state == State.ENTERING or state == State.DIVING) and moved.length() > 0.3:
		target_rot = moved.angle() - PI / 2.0
	rotation = lerp_angle(rotation, target_rot, minf(1.0, 10.0 * delta))
	queue_redraw()


func is_in_formation() -> bool:
	return state == State.FORMATION


## Telegraphs, then dives at target_x (see _begin_dive).
func start_dive(target_x: float, duration: float) -> void:
	_dive_target_x = target_x
	_dive_duration = duration
	_warn = WARN_TIME * (0.6 if kamikaze else 1.0)
	state = State.WARNING
	Sfx.play("dive")


func is_diving() -> bool:
	return state == State.DIVING


func _begin_dive() -> void:
	var target_x := _dive_target_x
	var duration := _dive_duration
	var w := Game.VIEW_SIZE.x
	var h := Game.VIEW_SIZE.y
	var side := 1.0 if position.x < w / 2.0 else -1.0
	_p0 = position
	_p1 = position + Vector2(-side * 90.0, -80.0)
	_p2 = Vector2(target_x - side * 60.0, h * 0.7)
	_p3 = Vector2(clampf(target_x + side * 100.0, 20.0, w - 20.0), h + 40.0)
	_t = 0.0
	_duration = duration
	state = State.DIVING
	match kind:
		Kind.SHOOTER:
			_shots_left = 2
		Kind.TANK:
			_shots_left = 3
		_:
			_shots_left = 1 if (Game.wave >= 8 or Game.loop > 0) else 0
	_next_shot_t = randf_range(0.25, 0.4)


func fire_at_player() -> void:
	var dir := Vector2.DOWN
	var player := get_tree().get_first_node_in_group("player") as Node2D
	if player:
		dir = (player.position - position).normalized()
	var ang := clampf(Vector2.DOWN.angle_to(dir), -0.6, 0.6)
	Game.spawn(Bullet.create(position + Vector2(0, 10), Vector2.DOWN.rotated(ang) * _bullet_speed, false))


func take_damage(amount: float) -> void:
	if hp <= 0:
		return
	hp -= amount
	_flash = 0.08
	if hp <= 0:
		_die()
	else:
		Sfx.play("hit")


func _advance_path(delta: float, end: Vector2) -> void:
	_t = minf(_t + delta / _duration, 1.0)
	position = _p0.bezier_interpolate(_p1, _p2, end, _t)


func _die() -> void:
	var diving := state == State.DIVING
	Game.add_score(points * (2 if diving else 1))
	Game.spawn(Explosion.create(position, color, 1.6 if kind == Kind.TANK else 1.0))
	Sfx.play("explode")
	Game.shake(6.0 if kind == Kind.TANK else 2.5)
	if not kamikaze:
		Coin.burst(position, maxi(1, int(points / 20.0)), 3, squad)
	if manager and squad >= 0:
		manager.enemy_died(squad)
	var drop_chance := 0.03
	match kind:
		Kind.SHOOTER:
			drop_chance = 0.05
		Kind.TANK:
			drop_chance = 0.12
	drop_chance *= 1.0 + 0.5 * Game.perk("lucky")
	if kamikaze:
		drop_chance = 0.0
	var blast := Game.perk("explosive")
	if blast > 0:
		_blast(blast)
	if randf() < drop_chance:
		Game.spawn(PowerUp.create(position, PowerUp.random_kind()))
	queue_free()


## Volatile Hulls perk: damage enemies around this one.
func _blast(stacks: int) -> void:
	var r := 45.0 + 12.0 * stacks
	Game.spawn(Explosion.create(position, Color(1.0, 0.55, 0.2), 0.8 + 0.3 * stacks))
	for node in get_tree().get_nodes_in_group("enemies"):
		if node != self and node is Enemy and node.visible and not node.is_queued_for_deletion() \
				and (node as Enemy).position.distance_to(position) < r:
			(node as Enemy).take_damage.call_deferred(stacks)


func _on_area_entered(area: Area2D) -> void:
	if hp <= 0 or area.is_queued_for_deletion():
		return
	if area is Bullet and (area as Bullet).from_player:
		take_damage((area as Bullet).consume_hit())


func _draw() -> void:
	var dmg := 1.0 - hp / max_hp
	if state == State.WARNING:
		# Red warning ring and "!" before a dive.
		var blink := 0.5 + 0.5 * sin(_anim * 30.0)
		draw_arc(Vector2.ZERO, radius + 6.0, 0.0, TAU, 24, Color(1.0, 0.15, 0.15, 0.5 + 0.5 * blink), 2.5)
		var font := ThemeDB.fallback_font
		draw_set_transform(Vector2.ZERO, -rotation)
		draw_string(font, Vector2(-4, -radius - 8), "!", HORIZONTAL_ALIGNMENT_LEFT, -1, 20, Color(1.0, 0.3, 0.25, 0.6 + 0.4 * blink))
		draw_set_transform(Vector2.ZERO, 0.0)
	elif state == State.DIVING:
		# Red streak behind a diving enemy (local -y is behind while it flies).
		draw_colored_polygon(PackedVector2Array([Vector2(-radius * 0.7, -4), Vector2(radius * 0.7, -4), Vector2(0, -radius * 3.2)]), Color(1.0, 0.2, 0.15, 0.45))
		draw_arc(Vector2.ZERO, radius + 4.0, 0.0, TAU, 20, Color(1.0, 0.25, 0.2, 0.7), 1.5)
	var c := Color.WHITE if _flash > 0.0 else color
	if dmg > 0.0 and _flash <= 0.0:
		c = c.lerp(Color(0.45, 0.2, 0.25), 0.45 * dmg + 0.15)
	var dark := c.darkened(0.35)
	match kind:
		Kind.GRUNT:
			var flap := 0.5 + 0.5 * sin(_anim * 12.0)
			draw_colored_polygon(PackedVector2Array([Vector2(-3, -3), Vector2(-15, -6 - 6 * flap), Vector2(-11, 6)]), dark)
			draw_colored_polygon(PackedVector2Array([Vector2(3, -3), Vector2(11, 6), Vector2(15, -6 - 6 * flap)]), dark)
			draw_circle(Vector2.ZERO, 7.0, c)
			draw_circle(Vector2(-3, 3), 1.8, Color.BLACK)
			draw_circle(Vector2(3, 3), 1.8, Color.BLACK)
		Kind.SHOOTER:
			draw_rect(Rect2(-9, 2, 3, 11), dark)
			draw_rect(Rect2(6, 2, 3, 11), dark)
			draw_colored_polygon(PackedVector2Array([Vector2(0, -11), Vector2(11, 0), Vector2(0, 11), Vector2(-11, 0)]), c)
			var glow := 2.5 + sin(_anim * 6.0)
			draw_circle(Vector2(0, 2), glow + 1.0, Color(1, 0.2, 0.3))
		Kind.TANK:
			var outer := PackedVector2Array()
			var inner := PackedVector2Array()
			for i in 6:
				var a := TAU * i / 6.0 + PI / 6.0
				outer.append(Vector2.from_angle(a) * 15.0)
				inner.append(Vector2.from_angle(a) * 9.0)
			draw_colored_polygon(outer, dark)
			draw_colored_polygon(inner, c)
			draw_rect(Rect2(-2.5, 8, 5, 9), c.lightened(0.2))
			# Damage cracks: darker core as hp drops.
			if dmg > 0.0:
				draw_circle(Vector2.ZERO, 5.0, Color(0.2, 0.05, 0.0, 0.8 * dmg))
	if dmg > 0.0:
		# Hit marks: cracks, a spark and a small hp bar under the ship.
		var crack := Color(0.1, 0.0, 0.0, 0.9)
		draw_polyline(PackedVector2Array([Vector2(-6, -5), Vector2(-1, -1), Vector2(-3, 4), Vector2(2, 8)]), crack, 1.5)
		draw_polyline(PackedVector2Array([Vector2(7, -3), Vector2(2, 1), Vector2(5, 5)]), crack, 1.2)
		if fmod(_anim, 0.5) < 0.12:
			draw_circle(Vector2(randf_range(-6, 6), randf_range(-6, 6)), 1.8, Color(1.0, 0.8, 0.3))
		draw_set_transform(Vector2.ZERO, -rotation)
		var bw := radius * 2.0
		draw_rect(Rect2(-bw / 2.0, radius + 4.0, bw, 3.0), Color(0.15, 0.0, 0.0, 0.8))
		draw_rect(Rect2(-bw / 2.0, radius + 4.0, bw * (1.0 - dmg), 3.0), Color(1.0, 0.35, 0.3))
		draw_set_transform(Vector2.ZERO, 0.0)
