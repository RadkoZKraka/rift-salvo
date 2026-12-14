class_name Missile
extends Bullet
## Homing missile from the Seeker Missiles perk. Steers toward the nearest visible enemy.

const SPEED := 380.0
const TURN_RATE := 5.0

var _target: Node2D
var _t := 0.0


static func create_missile(pos: Vector2, side: float, dmg: float) -> Missile:
	var m := Missile.new()
	m.position = pos
	m.velocity = Vector2(side * 0.6, -1.0).normalized() * SPEED
	m.from_player = true
	m.damage = dmg
	return m


func _process(delta: float) -> void:
	_t += delta
	if not is_instance_valid(_target) or _target.is_queued_for_deletion() or not _target.visible:
		_target = _find_target()
	if _target:
		var desired := (_target.position - position).normalized() * SPEED
		velocity = velocity.lerp(desired, minf(1.0, TURN_RATE * delta)).normalized() * SPEED
	rotation = velocity.angle() + PI / 2.0
	super._process(delta)
	queue_redraw()


func _find_target() -> Node2D:
	var best: Node2D = null
	var best_d := INF
	for node in get_tree().get_nodes_in_group("enemies"):
		var n := node as Node2D
		if n.visible and not n.is_queued_for_deletion():
			var d := n.position.distance_squared_to(position)
			if d < best_d:
				best_d = d
				best = n
	return best


func _draw() -> void:
	var flame := 4.0 + sin(_t * 50.0) * 2.0
	draw_colored_polygon(PackedVector2Array([Vector2(-2, 6), Vector2(2, 6), Vector2(0, 6 + flame)]), Color(1.0, 0.6, 0.2))
	draw_rect(Rect2(-2, -6, 4, 12), Color(1.0, 0.45, 0.3))
	draw_colored_polygon(PackedVector2Array([Vector2(-2, -6), Vector2(2, -6), Vector2(0, -10)]), Color(1, 0.9, 0.8))
