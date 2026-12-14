class_name Coin
extends Area2D
## Credit coin dropped by destroyed enemies and bosses. Pops out, then falls;
## the player has to fly over it (or pull it in with the Magnet ability).

const FALL_SPEED := 70.0
const PICKUP_RADIUS := 10.0

var value := 1
var velocity := Vector2.ZERO
var _t := 0.0
var _pulled := false
## Set when a wave is wiped before it formed up: fly to the player from anywhere.
var vacuum := false
## Squadron id of the enemy that dropped it (for the clean-sweep bonus), "" = none.
var squad := ""


## Spawns `total` credits around pos as up to `max_coins` coins that burst outwards.
static func burst(pos: Vector2, total: int, max_coins: int = 3, squad: String = "") -> void:
	var n := clampi(ceili(total / 6.0), 1, max_coins)
	for i in n:
		var c := Coin.new()
		c.value = total / n + (1 if i < total % n else 0)
		c.squad = squad
		c.position = pos
		var spread := 60.0 + 20.0 * n
		c.velocity = Vector2(Game.fx.randf_range(-spread, spread), Game.fx.randf_range(-140.0, -60.0))
		Game.spawn(c)


func _ready() -> void:
	add_to_group("coins")
	collision_layer = 16
	collision_mask = 0
	monitoring = false
	var shape := CollisionShape2D.new()
	var circle := CircleShape2D.new()
	circle.radius = PICKUP_RADIUS
	shape.shape = circle
	add_child(shape)
	_t = Game.fx.randf() * TAU


func _physics_process(delta: float) -> void:
	_t += delta
	var player := get_tree().get_first_node_in_group("player") as Node2D
	var reach := Game.magnet_radius()
	if player and vacuum:
		position = position.move_toward(player.position, 650.0 * delta)
	elif player and reach > 0.0 and (_pulled or position.distance_to(player.position) < reach):
		_pulled = true  # once caught by the beam, it never lets go
		position = position.move_toward(player.position, Game.magnet_pull_speed() * delta)
	else:
		# Pop out, then settle into a gentle fall.
		velocity = velocity.move_toward(Vector2(0, FALL_SPEED), 260.0 * delta)
		position += velocity * delta
		position.x = clampf(position.x, 8.0, Game.VIEW_SIZE.x - 8.0)
	if position.y > Game.VIEW_SIZE.y + 16.0:
		queue_free()
	queue_redraw()


func _draw() -> void:
	var r := 5.0 + minf(value, 20) * 0.15
	var squash := absf(cos(_t * 5.0))  # spinning coin
	var w := maxf(r * squash, 1.2)
	draw_circle(Vector2.ZERO, r + 3.0, Color(1.0, 0.85, 0.2, 0.22))
	var pts := PackedVector2Array()
	for i in 14:
		var a := TAU * i / 14.0
		pts.append(Vector2(cos(a) * w, sin(a) * r))
	draw_colored_polygon(pts, Color(1.0, 0.8, 0.15))
	if w > 2.5:
		draw_line(Vector2(0, -r * 0.5), Vector2(0, r * 0.5), Color(1.0, 0.95, 0.6), 1.5)
