class_name Player
extends Area2D
## The player's ship: movement, shooting, pickups and taking hits.
## Weapon/damage/fire-rate/shield levels live in Game so they survive deaths and NG+.

signal destroyed

## Touch: the ship chases the finger's drag at up to this multiple of Game.ship_speed().
const TOUCH_SPEED_FACTOR := 1.6
const BASE_FIRE_DELAY := 0.24
const FIRE_RATE_STEP := 0.88  # each fire-rate level multiplies the delay by this
const RAPID_MULTIPLIER := 0.5
const RAPID_DURATION := 10.0
const INVULN_TIME := 2.5
## After losing a ship you respawn where you died, inside a barrier for this long.
const RESPAWN_BARRIER := 5.0
const BULLET_SPEED := 640.0
## Wingman drone bullets hit for this share of the ship's bullet damage.
const DRONE_DAMAGE := 0.25
const HULL_COLOR := Color(0.35, 0.85, 1.0)
## Touch: ship moves this many px per px of finger drag (relative, so the finger never covers it).
const TOUCH_SENSITIVITY := 1.4

var alive := true
## When true the ship moves, fires by itself and cannot die (used by --autoplay for testing).
var autopilot := false
## Balance runs (--balance): hits are counted in Game.stats but cost nothing, so
## survival pressure can be measured without the run ending.
var god_mode := false

var rapid_timer := 0.0
var _fire_timer := 0.0
var _missile_timer := 0.0
var _missile_side := 1.0
var _invuln_timer := 0.0
## Length of the running invulnerability (for the barrier's countdown ring).
var _invuln_total := INVULN_TIME
var _tilt := 0.0
var _time := 0.0
## Touch: fingers currently down (index -> true) and drag accumulated since last frame.
var _touches := {}
var _touch_drag := Vector2.ZERO
## Current volley (Game counter "attack") and projectile index within it: key crit rolls.
var _attack_id := 0
var _proj_index := 0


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
	_set_invuln(INVULN_TIME)


func _physics_process(delta: float) -> void:
	_time += delta
	var dir := Input.get_vector("move_left", "move_right", "move_up", "move_down")
	var firing := Input.is_action_pressed("shoot") or not _touches.is_empty()
	if autopilot:
		dir = Vector2(_autopilot_steer(), 0.0)
		firing = true

	var speed := Game.ship_speed()
	position += dir * speed * delta
	# Touch: follow the accumulated drag, but no faster than the ship's speed stat allows.
	if _touch_drag != Vector2.ZERO and delta > 0.0:
		var step := _touch_drag.limit_length(speed * TOUCH_SPEED_FACTOR * delta)
		position += step
		_touch_drag -= step
		_touch_drag = _touch_drag.limit_length(160.0)  # don't drift on long after a big swipe
		dir.x = clampf(step.x / (speed * delta), -1.0, 1.0)  # for the bank animation
	var unclamped := position
	position.x = clampf(position.x, 18.0 + Game.safe_left, Game.VIEW_SIZE.x - 18.0 - Game.safe_right)
	# The whole screen is yours, minus the HUD strip at the top.
	position.y = clampf(position.y, Game.safe_top + 70.0, Game.VIEW_SIZE.y - 40.0 - Game.safe_bottom)
	# Pushing into a wall must not bank up drag that later feels sticky.
	if unclamped.x != position.x:
		_touch_drag.x = 0.0
	if unclamped.y != position.y:
		_touch_drag.y = 0.0
	_tilt = lerpf(_tilt, dir.x, 10.0 * delta)

	_fire_timer -= delta
	if rapid_timer > 0.0 and firing:  # Rapid only burns while you are shooting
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
		# Blink only in the last second, the barrier bubble shows the rest.
		modulate.a = 0.4 if _invuln_timer < 1.0 and fmod(_time, 0.16) < 0.08 else 1.0
	else:
		modulate.a = 1.0
		_check_contact()
	queue_redraw()


## Ramming: an enemy or boss still overlapping when invulnerability ends hurts too
## (area_entered only fires on the first touch).
func _check_contact() -> void:
	if not alive or (autopilot and not god_mode):
		return
	for area in get_overlapping_areas():
		if area.is_queued_for_deletion():
			continue
		if area is Enemy and area.visible:
			(area as Enemy).rammed()
			_take_hit()
			return
		if area is Boss:
			_take_hit()
			return


## Touch: any finger held down fires; dragging moves the ship by the finger's motion.
func _input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		var t := event as InputEventScreenTouch
		if t.pressed and not Game.pause_rect.has_point(t.position):
			_touches[t.index] = true
		elif not t.pressed:
			_touches.erase(t.index)
	elif event is InputEventScreenDrag:
		var d := event as InputEventScreenDrag
		if _touches.has(d.index):
			_touch_drag += d.relative * TOUCH_SENSITIVITY


func _notification(what: int) -> void:
	# Releases that happen while paused never reach _input, so forget held fingers.
	if what == NOTIFICATION_UNPAUSED:
		_touches.clear()
		_touch_drag = Vector2.ZERO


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
	return _invuln_timer > 0.0 or (autopilot and not god_mode)


func rapid_duration() -> float:
	return RAPID_DURATION + 5.0 * Game.perk("overdrive") + Game.artifact("capacitor")


## 0..1, how much of the Rapid power-up is left (for the HUD bar).
func rapid_ratio() -> float:
	return rapid_timer / rapid_duration()


func fire_delay() -> float:
	var d := BASE_FIRE_DELAY * pow(FIRE_RATE_STEP, Game.fire_rate_level)
	if rapid_timer > 0.0:
		d *= RAPID_MULTIPLIER
	return d / (1.0 + Game.artifact("reactor"))


func _fire() -> void:
	_fire_timer = fire_delay()
	_attack_id = Game.next_count("attack")
	_proj_index = 0
	Sfx.play("shoot", 0.08)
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
		_shot(_drone_position(i) + Vector2(0, -8), 0.0, DRONE_DAMAGE)


func _drone_position(i: int) -> Vector2:
	var side := -1.0 if i == 0 else 1.0
	return position + Vector2(side * 30.0, 6.0 + sin(_time * 3.0 + i) * 3.0)


func _shot(pos: Vector2, angle_deg: float, damage_scale: float = 1.0) -> void:
	var vel := Vector2.UP.rotated(deg_to_rad(angle_deg)) * BULLET_SPEED
	var dmg := Game.bullet_damage() * damage_scale
	# One keyed roll per real projectile: attack (volley) id + projectile index.
	var crit := Game.roll("critical_hit", "A%d_P%d" % [_attack_id, _proj_index]) < 0.1 * Game.perk("crit")
	if crit:
		dmg *= 3.0
		Game.stats_add("crits")
	var b := Bullet.create(pos, vel, true, dmg)
	b.attack_id = _attack_id
	b.proj_index = _proj_index
	_proj_index += 1
	b.crit = crit
	b.pierce = Game.perk("pierce")
	Game.spawn(b)


func _on_area_entered(area: Area2D) -> void:
	if not alive or area.is_queued_for_deletion():
		return
	if area is PowerUp:
		_collect(area as PowerUp)
		return
	if area is Coin:
		Sfx.play("coin")
		if not (area as Coin).vacuum:  # vacuumed coins were credited already
			Game.add_credits((area as Coin).value)
			Game.stats_add("credits_collected", (area as Coin).value)
		area.queue_free()
		return
	if is_invulnerable():
		return
	if area is Bullet and not (area as Bullet).from_player:
		area.queue_free()
		_take_hit()
	elif area is Enemy and area.visible:
		(area as Enemy).rammed()
		_take_hit()
	elif area is Boss:
		_take_hit()


func _collect(pickup: PowerUp) -> void:
	Game.stats_add("pickups_collected")
	match pickup.kind:
		PowerUp.Kind.POWER:
			# +5% bullet damage per pickup, capped at x1.20; extra ones become credits.
			if Game.power_bonus < Game.POWER_BONUS_MAX - 0.001:
				Game.power_bonus = minf(Game.power_bonus + Game.POWER_STEP, Game.POWER_BONUS_MAX)
				Game.notify_upgrades()
			else:
				Game.add_credits(150)
		PowerUp.Kind.SPREAD:
			# One more bullet stream.
			if Game.weapon_level < Game.MAX_WEAPON:
				Game.weapon_level += 1
				Game.notify_upgrades()
			else:
				Game.add_credits(250)
		PowerUp.Kind.RAPID:
			rapid_timer = rapid_duration()
		PowerUp.Kind.CREDITS:
			Game.add_credits(40 + 5 * Game.wave)
		PowerUp.Kind.LIFE:
			Game.add_life()
	Game.add_score(50)
	Sfx.play("powerup", 0.0)
	Game.spawn(Explosion.create(pickup.position, pickup.color(), 0.5))
	pickup.queue_free()


func _take_hit() -> void:
	# Ablative Plating: a chance to shrug the hit off entirely.
	var incoming := Game.next_count("incoming")
	Game.stats_add("incoming_hits")
	if god_mode:
		return  # balance runs: count the hit, change nothing
	if Game.roll("plating", "H%d" % incoming) < minf(Game.artifact("plating"), Artifacts.PLATING_CAP):
		Sfx.play("shield")
		Game.spawn(Explosion.create(position, Color(0.8, 0.8, 0.9), 0.7))
		_set_invuln(0.6)
		return
	if Game.shield > 0:
		Game.shield -= 1
		Game.notify_upgrades()
		Game.shake(5.0)
		Sfx.play("shield")
		Game.spawn(Explosion.create(position, Color(0.5, 0.8, 1.0), 1.0))
		_set_invuln(1.0)
		return
	Game.lose_life()
	Game.stats_add("lives_lost")
	Sfx.play("player_die", 0.0)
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
		# Respawn right where you died, protected by a barrier.
		_set_invuln(RESPAWN_BARRIER)
		_touch_drag = Vector2.ZERO


func _set_invuln(t: float) -> void:
	t += Game.artifact("phase")
	_invuln_timer = t
	_invuln_total = t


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
	if _invuln_timer > 0.0 and not autopilot:
		# Barrier bubble with a ring that runs down with the time left.
		var pulse := 0.5 + 0.5 * sin(_time * 6.0)
		draw_circle(Vector2.ZERO, 27.0, Color(0.4, 0.9, 1.0, 0.10 + 0.06 * pulse))
		draw_arc(Vector2.ZERO, 27.0, 0.0, TAU, 40, Color(0.5, 0.95, 1.0, 0.35 + 0.2 * pulse), 2.0)
		draw_arc(Vector2.ZERO, 31.0, -PI / 2.0, -PI / 2.0 + TAU * (_invuln_timer / _invuln_total), 40, Color(0.7, 1.0, 1.0, 0.8), 2.0)
	if rapid_timer > 0.0:
		draw_arc(Vector2.ZERO, 18.0, -PI / 2.0, -PI / 2.0 + TAU * rapid_ratio(), 32, Color(0.3, 0.7, 1.0, 0.8), 2.0)
