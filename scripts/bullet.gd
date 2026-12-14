class_name Bullet
extends Area2D
## A projectile fired by the player or by an enemy.

var velocity := Vector2.ZERO
var from_player := true
var damage := 1.0
## Extra enemies this bullet can pass through (Piercing Rounds perk).
var pierce := 0
var crit := false
## Volley id (Game counter "attack") and index within it: stable hit ordering.
var attack_id := 0
var proj_index := 0
## Logical enemy ids (and "boss") this bullet already damaged: one hit each.
var hit_ids := {}
## Used up: ignore any further overlaps this tick.
var spent := false


static func create(pos: Vector2, vel: Vector2, player_owned: bool, dmg: float = 1.0) -> Bullet:
	var b := Bullet.new()
	b.damage = dmg
	b.position = pos
	b.velocity = vel
	b.from_player = player_owned
	return b


func _ready() -> void:
	add_to_group("bullets")
	collision_layer = 4 if from_player else 8
	collision_mask = 0
	monitoring = false
	var shape := CollisionShape2D.new()
	if from_player:
		var rect := RectangleShape2D.new()
		rect.size = Vector2(4, 14)
		shape.shape = rect
	else:
		var circle := CircleShape2D.new()
		circle.radius = 4.0
		shape.shape = circle
	add_child(shape)
	if not from_player:
		velocity *= pow(0.85, Game.perk("chill"))
		Sfx.play("enemy_shot")
	rotation = velocity.angle() + PI / 2.0


## Called by whatever this bullet hits. Returns damage; frees the bullet unless it pierces.
func consume_hit() -> float:
	if pierce > 0:
		pierce -= 1
		Game.stats_add("pierce_uses")
	else:
		spent = true
		visible = false
		queue_free()
	return damage


func _physics_process(delta: float) -> void:
	if not from_player:
		queue_redraw()  # animate the pulse
	position += velocity * delta
	if position.y < -30.0 or position.y > Game.VIEW_SIZE.y + 30.0 \
			or position.x < -30.0 or position.x > Game.VIEW_SIZE.x + 30.0:
		queue_free()


func _draw() -> void:
	if from_player:
		# Bullets get hotter (more orange/red glow) with damage upgrades.
		var glow := Color(1.0, 0.85, 0.3, 0.6).lerp(Color(1.0, 0.3, 0.2, 0.8), clampf((damage - 1.0) / 4.0, 0.0, 1.0))
		var wide := 1.5 + minf(damage, 6.0) * 0.5
		draw_rect(Rect2(-wide, -9, wide * 2.0, 18), glow)
		draw_rect(Rect2(-1.5, -8, 3, 16), Color(1.0, 1.0, 0.8))
		if crit:
			draw_rect(Rect2(-wide - 1.5, -11, wide * 2.0 + 3.0, 22), Color(1, 1, 1, 0.5))
		if pierce > 0:
			draw_rect(Rect2(-0.75, -14, 1.5, 6), Color(0.6, 1.0, 1.0))
	else:
		# Enemy shots: big pulsing red/magenta halo, dark ring and a hot core, so they
		# stand out against the starfield and the player's yellow bullets.
		var pulse := 0.5 + 0.5 * sin(Time.get_ticks_msec() * 0.02 + position.x)
		draw_circle(Vector2.ZERO, 9.5 + pulse * 1.5, Color(1.0, 0.1, 0.3, 0.28))
		draw_circle(Vector2.ZERO, 6.5, Color(1.0, 0.2, 0.35, 0.9))
		draw_arc(Vector2.ZERO, 6.5, 0.0, TAU, 20, Color(0.15, 0.0, 0.05, 0.9), 1.5)
		draw_circle(Vector2.ZERO, 3.5, Color(1.0, 0.95, 0.75))

