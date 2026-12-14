class_name PowerUp
extends Area2D
## Falling pickup dropped by destroyed enemies.

enum Kind { POWER, RAPID, CREDITS, LIFE, SPREAD }

const FALL_SPEED := 85.0

var kind: Kind = Kind.POWER
var _t := 0.0


static func create(pos: Vector2, k: Kind) -> PowerUp:
	var p := PowerUp.new()
	p.position = pos
	p.kind = k
	return p


## Pickup kind for a roll in [0, 1) (the caller supplies a keyed DetRng roll).
static func random_kind(r: float) -> Kind:
	if r < 0.18:
		return Kind.POWER
	if r < 0.25:
		return Kind.SPREAD  # rare: each one is a whole extra bullet stream
	if r < 0.62:
		return Kind.RAPID
	if r < 0.94:
		return Kind.CREDITS
	return Kind.LIFE


func _ready() -> void:
	add_to_group("powerups")
	collision_layer = 16
	collision_mask = 0
	monitoring = false
	var shape := CollisionShape2D.new()
	var circle := CircleShape2D.new()
	circle.radius = 12.0
	shape.shape = circle
	add_child(shape)


func _physics_process(delta: float) -> void:
	_t += delta
	queue_redraw()
	var reach := Game.magnet_radius()
	if reach > 0.0:
		var player := get_tree().get_first_node_in_group("player") as Node2D
		if player and position.distance_to(player.position) < reach:
			position = position.move_toward(player.position, Game.magnet_pull_speed() * delta)
			return
	position.y += FALL_SPEED * delta
	position.x += sin(_t * 3.0) * 30.0 * delta
	if position.y > Game.VIEW_SIZE.y + 20.0:
		queue_free()
	queue_redraw()


func color() -> Color:
	match kind:
		Kind.POWER:
			return Color(1.0, 0.35, 0.3)
		Kind.RAPID:
			return Color(0.3, 0.7, 1.0)
		Kind.CREDITS:
			return Color(1.0, 0.85, 0.2)
		Kind.SPREAD:
			return Color(1.0, 0.55, 0.15)
		_:
			return Color(0.4, 1.0, 0.5)


func _draw() -> void:
	var c := color()
	var pulse := 1.0 + 0.12 * sin(_t * 8.0)
	draw_circle(Vector2.ZERO, 12.0 * pulse, Color(c, 0.3))
	draw_arc(Vector2.ZERO, 12.0 * pulse, 0.0, TAU, 24, c, 2.0)
	var label := "P"
	var size := 15
	if kind == Kind.RAPID:
		label = "R"
	elif kind == Kind.CREDITS:
		label = "$"
	elif kind == Kind.SPREAD:
		label = "S"
	elif kind == Kind.LIFE:
		label = "1UP"
		size = 9
	var font := ThemeDB.fallback_font
	var w := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	draw_string(font, Vector2(-w / 2.0, size * 0.35), label, HORIZONTAL_ALIGNMENT_LEFT, -1, size, Color.WHITE)
