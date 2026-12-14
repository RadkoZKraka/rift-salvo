class_name LinkFx
extends Node2D
## Short flash connecting two units of the same logical enemy when overkill
## damage flows from the hit unit to a sibling (purely visual).

const DURATION := 0.18

var to := Vector2.ZERO
var color := Color.WHITE
var _t := 0.0


static func create(from_pos: Vector2, to_pos: Vector2, col: Color) -> LinkFx:
	var l := LinkFx.new()
	l.position = from_pos
	l.to = to_pos - from_pos
	l.color = col
	return l


func _process(delta: float) -> void:
	_t += delta
	if _t >= DURATION:
		queue_free()
	queue_redraw()


func _draw() -> void:
	var a := 1.0 - _t / DURATION
	draw_line(Vector2.ZERO, to, Color(color.lightened(0.5), 0.8 * a), 2.0)
	draw_circle(to, 4.0 * a + 1.0, Color(1, 1, 1, 0.7 * a))
