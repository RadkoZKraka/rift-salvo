class_name Boss
extends Area2D
## Boss that appears every Game.BOSS_EVERY waves. `tier` grows with each boss
## (1 at wave 10, 10 at wave 100, 11+ in NG+) and unlocks more attacks:
##   tier 1+  aimed fan of bullets
##   tier 2+  radial ring
##   tier 3+  spawns diving minions
##   tier 4+  rotating spiral stream
## Below 50% HP the boss enrages and attacks faster.

enum State { ENTERING, FIGHTING, DYING }

const ENTER_Y := 115.0
const RADIUS := 36.0

var tier := 1
var max_hp := 150.0
var hp := 150.0
var state: State = State.ENTERING

var _bullet_speed := 180.0
var _time := 0.0
var _flash := 0.0
var _fan_timer := 2.0
var _ring_timer := 3.5
var _minion_timer := 5.0
var _spiral_timer := 0.0
var _spiral_angle := 0.0
var _dying_timer := 0.0
var _boom_timer := 0.0
var _color := Color(0.9, 0.3, 0.3)
var _rings := 0
## Set by WaveManager: spawns minions and resolves hits.
var manager: WaveManager  # ring volleys fired (keys the ring's start angle)


func setup(boss_tier: int, bullet_speed: float) -> void:
	tier = maxi(1, boss_tier)
	max_hp = 300.0 + 700.0 * (tier - 1)
	hp = max_hp
	_bullet_speed = bullet_speed
	position = Vector2(Game.VIEW_SIZE.x / 2.0, -80.0)
	var hues := [0.0, 0.08, 0.15, 0.3, 0.5, 0.6, 0.75, 0.85, 0.92, 0.97]
	_color = Color.from_hsv(hues[(tier - 1) % hues.size()], 0.75, 0.95)


func _ready() -> void:
	add_to_group("enemies")
	add_to_group("boss")
	collision_layer = 2
	collision_mask = 4
	var shape := CollisionShape2D.new()
	var circle := CircleShape2D.new()
	circle.radius = RADIUS
	shape.shape = circle
	add_child(shape)
	area_entered.connect(_on_area_entered)


func hp_ratio() -> float:
	return hp / max_hp


func _enraged() -> bool:
	return hp_ratio() < 0.5


func _physics_process(delta: float) -> void:
	_time += delta
	if _flash > 0.0:
		_flash -= delta
	match state:
		State.ENTERING:
			position.y = move_toward(position.y, ENTER_Y, 80.0 * delta)
			if is_equal_approx(position.y, ENTER_Y):
				state = State.FIGHTING
				_time = 0.0
		State.FIGHTING:
			_move(delta)
			_attack(delta)
		State.DYING:
			_dying(delta)
	queue_redraw()


func _move(delta: float) -> void:
	var speed := 0.55 + tier * 0.04
	if _enraged():
		speed *= 1.4
	var target := Vector2(
		Game.VIEW_SIZE.x / 2.0 + sin(_time * speed) * (Game.VIEW_SIZE.x / 2.0 - 90.0),
		ENTER_Y + sin(_time * speed * 1.7) * 25.0)
	position = position.lerp(target, minf(1.0, 4.0 * delta))


func _attack(delta: float) -> void:
	var rage := 0.7 if _enraged() else 1.0

	_fan_timer -= delta
	if _fan_timer <= 0.0:
		_fan_timer = maxf(0.5, 1.7 - tier * 0.1) * rage
		_fire_fan(3 + mini(int((tier - 1) / 2.0), 4))

	if tier >= 2:
		_ring_timer -= delta
		if _ring_timer <= 0.0:
			_ring_timer = maxf(1.6, 4.5 - tier * 0.25) * rage
			_fire_ring(mini(10 + tier * 2, 30))

	if tier >= 3:
		_minion_timer -= delta
		if _minion_timer <= 0.0:
			_minion_timer = maxf(3.0, 8.0 - tier * 0.4) * rage
			_spawn_minions(2 + int(tier / 4.0))

	if tier >= 4:
		_spiral_timer -= delta
		if _spiral_timer <= 0.0:
			_spiral_timer = maxf(0.06, 0.16 - tier * 0.008)
			_spiral_angle += 0.42
			for arm in 1 + int(tier / 7.0):
				var a := _spiral_angle + TAU * arm / (1 + int(tier / 7.0))
				_bullet(Vector2.from_angle(a) * _bullet_speed * 0.7)


func _fire_fan(count: int) -> void:
	var dir := Vector2.DOWN
	var player := get_tree().get_first_node_in_group("player") as Node2D
	if player:
		dir = (player.position - position).normalized()
	var spread := deg_to_rad(12.0)
	for i in count:
		var off := (i - (count - 1) / 2.0) * spread
		_bullet(dir.rotated(off) * _bullet_speed)


func _fire_ring(count: int) -> void:
	_rings += 1
	var start := Game.roll("boss_ring", "%s_R%d" % [Game.wave_key(), _rings]) * TAU
	for i in count:
		_bullet(Vector2.from_angle(start + TAU * i / count) * _bullet_speed * 0.8)


func _spawn_minions(count: int) -> void:
	var player := get_tree().get_first_node_in_group("player") as Node2D
	var target_x := player.position.x if player else Game.VIEW_SIZE.x / 2.0
	for i in count:
		var side := -1.0 if i % 2 == 0 else 1.0
		if manager:
			manager.spawn_minion(position + Vector2(side * 30.0, 10.0), target_x + side * 50.0, _bullet_speed)


func _bullet(vel: Vector2) -> void:
	Game.spawn(Bullet.create(position + vel.normalized() * 30.0, vel, false))


func _on_area_entered(area: Area2D) -> void:
	if state != State.FIGHTING or area.is_queued_for_deletion():
		return
	if area is Bullet and (area as Bullet).from_player:
		if manager:
			manager.queue_hit(area as Bullet, self)
		else:
			apply_hit((area as Bullet).consume_hit())


## Bullets only hurt the boss while it fights (not while entering or dying).
func can_take_hits() -> bool:
	return state == State.FIGHTING


## A resolved player hit (WaveManager._resolve_hits).
func apply_hit(dmg: float) -> void:
	if state != State.FIGHTING:
		return
	hp -= dmg
	Game.stats_add("damage_applied", minf(dmg, hp + dmg))
	_flash = 0.05
	Sfx.play("hit")
	if hp <= 0:
		Game.stats_add("damage_wasted", -hp)
		hp = 0.0
		_start_dying()


func _start_dying() -> void:
	state = State.DYING
	_dying_timer = 2.0
	# Clear enemy bullets so the victory moment is fair.
	for b in get_tree().get_nodes_in_group("bullets"):
		if not (b as Bullet).from_player:
			b.queue_free()


func _dying(delta: float) -> void:
	_dying_timer -= delta
	_boom_timer -= delta
	position += Vector2(Game.fx.randf_range(-1, 1), Game.fx.randf_range(-1, 1)) * 1.5
	if _boom_timer <= 0.0:
		_boom_timer = 0.12
		Sfx.play("explode")
		var off := Vector2(Game.fx.randf_range(-RADIUS, RADIUS), Game.fx.randf_range(-RADIUS * 0.6, RADIUS * 0.6))
		Game.spawn(Explosion.create(position + off, _color, 1.2))
		Game.shake(4.0)
	if _dying_timer <= 0.0:
		Game.spawn(Explosion.create(position, Color.WHITE, 4.0))
		Game.shake(18.0)
		Sfx.play("big_explode")
		Game.add_score(5000 * tier)
		Coin.burst(position, 150 * tier, 16)
		Game.spawn(PowerUp.create(position, PowerUp.Kind.SPREAD))
		Game.spawn(PowerUp.create(position + Vector2(30, 0), PowerUp.Kind.CREDITS))
		queue_free()


func _draw() -> void:
	var c := Color.WHITE if _flash > 0.0 else _color
	var dark := c.darkened(0.45)
	var pulse := 0.5 + 0.5 * sin(_time * (8.0 if _enraged() else 4.0))
	# Wings
	draw_colored_polygon(PackedVector2Array([
		Vector2(-18, -14), Vector2(-62, -4), Vector2(-56, 18), Vector2(-20, 12)]), dark)
	draw_colored_polygon(PackedVector2Array([
		Vector2(18, -14), Vector2(20, 12), Vector2(56, 18), Vector2(62, -4)]), dark)
	# Cannons
	draw_rect(Rect2(-46, 10, 6, 16), c.lightened(0.2))
	draw_rect(Rect2(40, 10, 6, 16), c.lightened(0.2))
	# Hull
	var hull := PackedVector2Array()
	for i in 8:
		var a := TAU * i / 8.0 + PI / 8.0
		hull.append(Vector2.from_angle(a) * Vector2(34, 28))
	draw_colored_polygon(hull, c)
	hull.append(hull[0])
	draw_polyline(hull, c.lightened(0.4), 2.0)
	# Core
	var core := Color(1.0, 0.2, 0.2).lerp(Color(1, 1, 0.6), pulse)
	draw_circle(Vector2(0, 4), 10.0, Color(0.1, 0.0, 0.0))
	draw_circle(Vector2(0, 4), 6.0 + pulse * 2.0, core)
	# Tier pips
	for i in mini(tier, 10):
		draw_circle(Vector2(-18 + i * 4, -18), 1.5, Color(1, 1, 1, 0.8))
