class_name Enemy
extends Area2D
## A physical enemy unit: rendering, collision and movement for part (or all) of a
## LogicalEnemy. Its `hp` is its share of the logical health budget. It never
## grants rewards itself: hits go to WaveManager (queue_hit / apply_damage), which
## owns logical damage, deaths and rewards.
##
## Positions are stored battlefield-relative where they must survive a resize:
## entry and dive paths keep x as a fraction of the field width (Game.VIEW_SIZE.x);
## formation slots come from WaveManager.slot_position(self).

enum Kind { GRUNT, SHOOTER, TANK }  # same values as LogicalEnemy.Kind
enum State { WAITING, ENTERING, FORMATION, WARNING, DIVING, RETURNING }

const WARN_TIME := 0.6
const COLORS := {Kind.GRUNT: Color(0.4, 1.0, 0.5), Kind.SHOOTER: Color(1.0, 0.4, 0.9), Kind.TANK: Color(1.0, 0.65, 0.2)}
const RADII := {Kind.GRUNT: 11.0, Kind.SHOOTER: 11.0, Kind.TANK: 15.0}

var logical: LogicalEnemy
var manager: WaveManager
## Stable index within its logical enemy (0..), for deterministic ordering.
var unit_index := 0
## Formation sub-slot: this unit's place among `subs` units sharing the cell.
var sub := 0
var subs := 1
var kind: int = Kind.GRUNT
var state: State = State.WAITING
## This unit's share of the logical health (float, never rounded).
var hp := 1.0
## Set once the unit is removed (killed or transformed away); it is then inert.
var dead := false
var color := Color.WHITE
var radius := 11.0

var _delay := 0.0
var _t := 0.0
var _duration := 1.0
## Path control points; x is a fraction of the field width, y is absolute.
var _p0 := Vector2.ZERO
var _p1 := Vector2.ZERO
var _p2 := Vector2.ZERO
var _p3 := Vector2.ZERO
var _flash := 0.0
var _anim := 0.0
var _shots_left := 0
var _next_shot_t := 0.0
var _bullet_speed := 200.0
var _warn := 0.0
var _dive_target_nx := 0.5
var _dive_duration := 1.0


## A formation unit. entry = 3 path points with x as width fractions.
func setup(group: LogicalEnemy, mgr: WaveManager, index: int, delay: float,
		entry: Array, entry_time: float, bullet_speed: float) -> void:
	logical = group
	manager = mgr
	unit_index = index
	_apply_kind(group.kind)
	_delay = delay
	_bullet_speed = bullet_speed
	_p0 = entry[0]
	_p1 = entry[1]
	_p2 = entry[2]
	_duration = entry_time
	_t = 0.0
	position = _world(_p0)
	visible = false


## A boss minion: dives at once and leaves the screen.
func setup_minion(group: LogicalEnemy, mgr: WaveManager, pos: Vector2, target_x: float, bullet_speed: float) -> void:
	logical = group
	manager = mgr
	unit_index = 0
	_apply_kind(Kind.GRUNT)
	_bullet_speed = bullet_speed
	position = pos
	visible = true
	start_dive(target_x, 2.0)


func _apply_kind(k: int) -> void:
	kind = k
	# The phase also drives the pre-dive shake (moves the hitbox), so it is keyed,
	# not cosmetic-random: same seed, same battle.
	_anim = DetRng.roll(0, "anim", logical.id if logical else "", unit_index) * TAU
	color = COLORS[k]
	radius = RADII[k]


## Copies the movement state of another unit of the same logical enemy (used when
## a resize adds units: the new one continues exactly where its sibling is).
func copy_motion_from(other: Enemy) -> void:
	state = other.state
	_delay = other._delay
	_t = other._t
	_duration = other._duration
	_p0 = other._p0
	_p1 = other._p1
	_p2 = other._p2
	_p3 = other._p3
	_shots_left = other._shots_left
	_next_shot_t = other._next_shot_t
	_bullet_speed = other._bullet_speed
	_warn = other._warn
	_dive_target_nx = other._dive_target_nx
	_dive_duration = other._dive_duration
	visible = other.visible
	rotation = other.rotation
	position = other.position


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


static func _world(p: Vector2) -> Vector2:
	return Vector2(p.x * Game.VIEW_SIZE.x, p.y)


static func _norm(p: Vector2) -> Vector2:
	return Vector2(p.x / Game.VIEW_SIZE.x, p.y)


func is_kamikaze() -> bool:
	return logical != null and logical.kamikaze


func _physics_process(delta: float) -> void:
	if dead:
		return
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
			_advance_path(delta, manager.slot_position(self))
			if _t >= 1.0:
				state = State.FORMATION
				manager.note_formed(logical.squad_id)
		State.FORMATION:
			position = manager.slot_position(self)
		State.WARNING:
			var home := manager.slot_position(self) if not is_kamikaze() else position
			_warn -= delta
			position = home + Vector2(sin(_anim * 60.0) * 2.5, 0.0)
			if _warn <= 0.0:
				position = home
				_begin_dive()
		State.DIVING:
			_advance_path(delta, _world(_p3))
			if _shots_left > 0 and _t >= _next_shot_t:
				_shots_left -= 1
				_next_shot_t += 0.12
				fire_at_player()
			if _t >= 1.0 and is_kamikaze():
				manager.despawn(self)
				return
			elif _t >= 1.0:
				position = Vector2(manager.slot_position(self).x, -30.0)
				state = State.RETURNING
		State.RETURNING:
			var target := manager.slot_position(self)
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
	return state == State.FORMATION and not dead


func is_diving() -> bool:
	return state == State.DIVING


func start_dive(target_x: float, duration: float) -> void:
	_dive_target_nx = target_x / Game.VIEW_SIZE.x
	_dive_duration = duration
	_warn = WARN_TIME * (0.6 if is_kamikaze() else 1.0)
	state = State.WARNING
	Sfx.play("dive")


func _begin_dive() -> void:
	var w := Game.VIEW_SIZE.x
	var h := Game.VIEW_SIZE.y
	var target_x := _dive_target_nx * w
	var side := 1.0 if position.x < w / 2.0 else -1.0
	_p0 = _norm(position)
	_p1 = _norm(position + Vector2(-side * 90.0, -80.0))
	_p2 = _norm(Vector2(target_x - side * 60.0, h * 0.7))
	_p3 = _norm(Vector2(clampf(target_x + side * 100.0, 20.0, w - 20.0), h + 40.0))
	_t = 0.0
	_duration = _dive_duration
	state = State.DIVING
	match kind:
		Kind.SHOOTER:
			_shots_left = 2
		Kind.TANK:
			_shots_left = 3
		_:
			_shots_left = 1 if (Game.wave >= 8 or Game.loop > 0) else 0
	logical.dives += 1
	_next_shot_t = lerpf(0.25, 0.4, Game.roll("dive_shot", "%s_D%d" % [logical.id, logical.dives]))


func fire_at_player() -> void:
	var dir := Vector2.DOWN
	var player := get_tree().get_first_node_in_group("player") as Node2D
	if player:
		dir = (player.position - position).normalized()
	var ang := clampf(Vector2.DOWN.angle_to(dir), -WaveManager.AIM_CLAMP, WaveManager.AIM_CLAMP)
	Game.stats_add("enemy_attacks")
	Game.spawn(Bullet.create(position + Vector2(0, 10), Vector2.DOWN.rotated(ang) * _bullet_speed, false))


## Hits from anything (bullets are queued by WaveManager; ramming and blasts call
## this). Damage goes to the logical enemy; overkill flows to sibling units.
func take_damage(amount: float) -> void:
	if not dead and manager:
		manager.apply_damage(logical, self, amount)


## The ship rammed this unit: the whole logical enemy dies (its exact remaining
## hp is applied, so nothing counts as wasted damage).
func rammed() -> void:
	if not dead and manager and not logical.completed:
		Game.stats_add("rams")
		manager.apply_damage(logical, self, logical.remaining_hp)


func flash() -> void:
	_flash = 0.08


func _advance_path(delta: float, end: Vector2) -> void:
	_t = minf(_t + delta / _duration, 1.0)
	position = _world(_p0).bezier_interpolate(_world(_p1), _world(_p2), end, _t)


func _on_area_entered(area: Area2D) -> void:
	if dead or area.is_queued_for_deletion():
		return
	if area is Bullet and (area as Bullet).from_player:
		manager.queue_hit(area as Bullet, self)


func _draw() -> void:
	if dead:
		return
	var dmg := 1.0 - (logical.ratio() if logical else 1.0)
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
	if logical and logical.full_population > 1:
		# Fragment of a split enemy: a thin ring in its colour ties the group together.
		draw_arc(Vector2.ZERO, radius + 2.0, 0.0, TAU, 16, Color(color, 0.35), 1.0)
	if dmg > 0.0:
		# Hit marks: cracks, a spark and the logical hp bar under the ship.
		var crack := Color(0.1, 0.0, 0.0, 0.9)
		draw_polyline(PackedVector2Array([Vector2(-6, -5), Vector2(-1, -1), Vector2(-3, 4), Vector2(2, 8)]), crack, 1.5)
		draw_polyline(PackedVector2Array([Vector2(7, -3), Vector2(2, 1), Vector2(5, 5)]), crack, 1.2)
		if fmod(_anim, 0.5) < 0.12:
			draw_circle(Vector2(Game.fx.randf_range(-6, 6), Game.fx.randf_range(-6, 6)), 1.8, Color(1.0, 0.8, 0.3))
		draw_set_transform(Vector2.ZERO, -rotation)
		var bw := radius * 2.0
		draw_rect(Rect2(-bw / 2.0, radius + 4.0, bw, 3.0), Color(0.15, 0.0, 0.0, 0.8))
		draw_rect(Rect2(-bw / 2.0, radius + 4.0, bw * (1.0 - dmg), 3.0), Color(1.0, 0.35, 0.3))
		draw_set_transform(Vector2.ZERO, 0.0)
