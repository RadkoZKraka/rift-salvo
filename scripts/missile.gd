class_name Missile
extends Bullet
## Homing missile from the Seeker Missiles perk. Steers toward the nearest visible enemy.

const SPEED := 380.0
const TURN_RATE := 5.0

var _target: Node2D
var _target_group: LogicalEnemy
var _t := 0.0


static func create_missile(pos: Vector2, side: float, dmg: float) -> Missile:
	var m := Missile.new()
	m.attack_id = Game.next_count("attack")
	m.position = pos
	m.velocity = Vector2(side * 0.6, -1.0).normalized() * SPEED
	m.from_player = true
	m.damage = dmg
	return m


func _physics_process(delta: float) -> void:
	_t += delta
	if not _target_ok(_target):
		# Lost its unit (killed or removed by a resize): keep chasing the same
		# logical enemy through a sibling unit if it has one, else the nearest enemy.
		var sibling: Node2D = null
		if _target_group and not _target_group.completed:
			sibling = _nearest(_target_group.living())
		_target = sibling if sibling else _find_target()
		_target_group = (_target as Enemy).logical if _target is Enemy else null
	if _target:
		var desired := (_target.position - position).normalized() * SPEED
		velocity = velocity.lerp(desired, minf(1.0, TURN_RATE * delta)).normalized() * SPEED
	rotation = velocity.angle() + PI / 2.0
	super._physics_process(delta)
	queue_redraw()


static func _target_ok(n: Variant) -> bool:  # untyped: may be a freed object
	if not is_instance_valid(n):
		return false
	var node := n as Node2D
	return node != null and not node.is_queued_for_deletion() and node.visible \
			and not (node is Enemy and (node as Enemy).dead)


func _find_target() -> Node2D:
	return _nearest(get_tree().get_nodes_in_group("enemies"))


func _nearest(nodes: Array) -> Node2D:
	var best: Node2D = null
	var best_d := INF
	for node in nodes:
		var n := node as Node2D
		if _target_ok(n):
			var d := n.position.distance_squared_to(position)
			if d < best_d - 0.001:
				best_d = d
				best = n
	return best


func _draw() -> void:
	var flame := 4.0 + sin(_t * 50.0) * 2.0
	draw_colored_polygon(PackedVector2Array([Vector2(-2, 6), Vector2(2, 6), Vector2(0, 6 + flame)]), Color(1.0, 0.6, 0.2))
	draw_rect(Rect2(-2, -6, 4, 12), Color(1.0, 0.45, 0.3))
	draw_colored_polygon(PackedVector2Array([Vector2(-2, -6), Vector2(2, -6), Vector2(0, -10)]), Color(1, 0.9, 0.8))
