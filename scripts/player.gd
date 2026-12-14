class_name Player
extends Area2D
## The player's ship: movement, shooting, pickups and taking hits.
## Weapon/damage/fire-rate/shield levels live in Game so they survive deaths and NG+.

signal destroyed

const SPEED := 270.0
const BASE_FIRE_DELAY := 0.24
const FIRE_RATE_STEP := 0.88  # each fire-rate level multiplies the delay by this
const RAPID_MULTIPLIER := 0.5
const RAPID_DURATION := 10.0
const INVULN_TIME := 2.5
const BULLET_SPEED := 640.0
const HULL_COLOR := Color(0.35, 0.85, 1.0)

var alive := true
## When true the ship moves, fires by itself and cannot die (used by --autoplay for testing).
var autopilot := false

var rapid_timer := 0.0
var _fire_timer := 0.0
var _missile_timer := 0.0
var _missile_side := 1.0
var _invuln_timer := 0.0
var _tilt := 0.0
var _time := 0.0


func _ready() -> void:
	add_to_group("player")
	collision_layer = 1
	collision_mask = 2 | 8 | 16
	var shape := CollisionShape2D.new()
	var circle := CircleShape2D.new()
	circle.radius = 9.0
	shape.shape = circle
	add_child(shape)
	area_entered.connect(_on_area_entered)
	_invuln_timer = INVULN_TIME


func _process(delta: float) -> void:
	_time += delta
	var dir := Input.get_vector("move_left", "move_right", "move_up", "move_down")
	var firing := Input.is_action_pressed("shoot")
	if autopilot:
		dir = Vector2(_autopilot_steer(), 0.0)
		firing = true

	position += dir * SPEED * delta
	position.x = clampf(position.x, 18.0, Game.VIEW_SIZE.x - 18.0)
	position.y = clampf(position.y, Game.VIEW_SIZE.y * 0.5, Game.VIEW_SIZE.y - 40.0)
	_tilt = lerpf(_tilt, dir.x, 10.0 * delta)

	_fire_timer -= delta
	if rapid_timer > 0.0:
		rapid_timer = maxf(0.0, rapid_timer - delta)
	if firing and _fire_timer <= 0.0:
		_fire()
	var homing := Game.perk("homing")
	if homing > 0:
		_missile_timer -= delta
		if firing and _missile_timer <= 0.0:
			_missile_timer = 1.5 / homing
			_missile_side = -_missile_side
			Game.spawn(Missile.create_missile(position + Vector2(_missile_side * 12.0, 0), _missile_side, Game.bullet_damage() * 2))

	if _invuln_timer > 0.0:
		_invuln_timer -= delta
		modulate.a = 0.3 if fmod(_time, 0.16) < 0.08 else 1.0
	else:
		modulate.a = 1.0
	queue_redraw()


## Testing autopilot: chase the x of the lowest visible enemy, roughly like a human would.
func _autopilot_steer() -> float:
	var best: Node2D = null
	for node in get_tree().get_nodes_in_group("enemies"):
		var n := node as Node2D
		if n.visible and n.position.y > 0.0 and (best == null or n.position.y > best.position.y):
			best = n
	if best == null:
		return 0.0
	return clampf((best.position.x - position.x) / 40.0, -1.0, 1.0)


func is_invulnerable() -> bool:
	return _invuln_timer > 0.0 or autopilot


func rapid_duration() -> float:
	return RAPID_DURATION + 5.0 * Game.perk("overdrive")


## 0..1, how much of the Rapid power-up is left (for the HUD bar).
func rapid_ratio() -> float:
	return rapid_timer / rapid_duration()


func fire_delay() -> float:
	var d := BASE_FIRE_DELAY * pow(FIRE_RATE_STEP, Game.fire_rate_level)
	if rapid_timer > 0.0:
		d *= RAPID_MULTIPLIER
	return d


func _fire() -> void:
	_fire_timer = fire_delay()
	var o := position + Vector2(0, -16)
	match Game.weapon_level:
		1:
			_shot(o, 0.0)
		2:
			_shot(o + Vector2(-6, 0), 0.0)
			_shot(o + Vector2(6, 0), 0.0)
		3:
			_shot(o, 0.0)
			_shot(o + Vector2(-8, 4), -8.0)
			_shot(o + Vector2(8, 4), 8.0)
		4:
			_shot(o + Vector2(-5, 0), 0.0)
			_shot(o + Vector2(5, 0), 0.0)
			_shot(o + Vector2(-10, 4), -10.0)
			_shot(o + Vector2(10, 4), 10.0)
		_:
			_shot(o + Vector2(-5, 0), 0.0)
			_shot(o + Vector2(5, 0), 0.0)
			_shot(o + Vector2(-9, 4), -8.0)
			_shot(o + Vector2(9, 4), 8.0)
			_shot(o + Vector2(-12, 6), -18.0)
			_shot(o + Vector2(12, 6), 18.0)
	for i in Game.perk("drone"):
		_shot(_drone_position(i) + Vector2(0, -8), 0.0)


func _drone_position(i: int) -> Vector2:
	var side := -1.0 if i == 0 else 1.0
	return position + Vector2(side * 30.0, 6.0 + sin(_time * 3.0 + i) * 3.0)


func _shot(pos: Vector2, angle_deg: float) -> void:
	var vel := Vector2.UP.rotated(deg_to_rad(angle_deg)) * BULLET_SPEED
	var dmg := Game.bullet_damage()
	var crit := randf() < 0.1 * Game.perk("crit")
	if crit:
		dmg *= 3
	var b := Bullet.create(pos, vel, true, dmg)
	b.crit = crit
	b.pierce = Game.perk("pierce")
	Game.spawn(b)


func _on_area_entered(area: Area2D) -> void:
	if not alive or area.is_queued_for_deletion():
		return
	if area is PowerUp:
		_collect(area as PowerUp)
		return
	if is_invulnerable():
		return
	if area is Bullet and not (area as Bullet).from_player:
		area.queue_free()
		_take_hit()
	elif area is Enemy:
		(area as Enemy).take_damage(999)
		_take_hit()
	elif area is Boss:
		_take_hit()


func _collect(pickup: PowerUp) -> void:
	match pickup.kind:
		PowerUp.Kind.POWER:
			if Game.weapon_level < Game.MAX_WEAPON:
				Game.weapon_level += 1
				Game.notify_upgrades()
			else:
				Game.add_credits(150)
		PowerUp.Kind.RAPID:
			rapid_timer = rapid_duration()
		PowerUp.Kind.CREDITS:
			Game.add_credits(40 + 5 * Game.wave)
		PowerUp.Kind.LIFE:
			Game.add_life()
	Game.add_score(50)
	Game.spawn(Explosion.create(pickup.position, pickup.color(), 0.5))
	pickup.queue_free()


func _take_hit() -> void:
	if Game.shield > 0:
		Game.shield -= 1
		Game.notify_upgrades()
		Game.shake(5.0)
		Game.spawn(Explosion.create(position, Color(0.5, 0.8, 1.0), 1.0))
		_invuln_timer = 1.0
		return
	Game.lose_life()
	Game.shake(10.0)
	Game.spawn(Explosion.create(position, HULL_COLOR, 2.0))
	rapid_timer = 0.0
	if Game.lives <= 0 and Game.use_perk("second_wind"):
		Game.add_life()
		Game.spawn(Explosion.create(position, Color(1.0, 0.9, 0.4), 2.5))
	if Game.lives <= 0:
		alive = false
		destroyed.emit()
		queue_free()
	else:
		_invuln_timer = INVULN_TIME
		position = Vector2(Game.VIEW_SIZE.x / 2.0, Game.VIEW_SIZE.y - 60.0)


func _draw() -> void:
	var w := 1.0 - absf(_tilt) * 0.3
	var hull := PackedVector2Array([
		Vector2(0, -18), Vector2(6, -4), Vector2(16 * w, 8), Vector2(16 * w, 13),
		Vector2(5, 8), Vector2(0, 12), Vector2(-5, 8), Vector2(-16 * w, 13),
		Vector2(-16 * w, 8), Vector2(-6, -4),
	])
	var flame := 6.0 + sin(_time * 40.0) * 2.5
	draw_colored_polygon(PackedVector2Array([Vector2(-4, 9), Vector2(4, 9), Vector2(0, 9 + flame)]), Color(1.0, 0.6, 0.2))
	draw_colored_polygon(hull, HULL_COLOR)
	hull.append(hull[0])
	draw_polyline(hull, HULL_COLOR.lightened(0.5), 1.0)
	draw_circle(Vector2(0, -3), 3.0, Color(0.9, 1.0, 1.0))
	for i in Game.perk("drone"):
		var dp := _drone_position(i) - position
		draw_colored_polygon(PackedVector2Array([dp + Vector2(0, -7), dp + Vector2(5, 4), dp + Vector2(-5, 4)]), Color(0.6, 1.0, 0.8))
		draw_circle(dp, 2.0, Color.WHITE)
	if Game.shield > 0:
		var a := 0.35 + 0.15 * sin(_time * 4.0)
		for i in Game.shield:
			draw_arc(Vector2.ZERO, 22.0 + i * 4.0, 0.0, TAU, 32, Color(0.5, 0.8, 1.0, a), 1.5)
	if rapid_timer > 0.0:
		draw_arc(Vector2.ZERO, 18.0, -PI / 2.0, -PI / 2.0 + TAU * rapid_ratio(), 32, Color(0.3, 0.7, 1.0, 0.8), 2.0)
