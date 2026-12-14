class_name Explosion
extends Node2D
## Short-lived particle burst drawn procedurally.

const DURATION := 0.8

var color := Color.WHITE
var size_mul := 1.0
var _time := 0.0
var _particles: Array[Dictionary] = []


static func create(pos: Vector2, col: Color, size: float = 1.0) -> Explosion:
	var e := Explosion.new()
	e.position = pos
	e.color = col
	e.size_mul = size
	return e


func _ready() -> void:
	for i in int(16 * size_mul):
		var dir := Vector2.from_angle(Game.fx.randf() * TAU)
		_particles.append({
			"pos": Vector2.ZERO,
			"vel": dir * Game.fx.randf_range(40.0, 190.0) * size_mul,
			"life": Game.fx.randf_range(0.3, DURATION),
			"r": Game.fx.randf_range(1.5, 3.5) * sqrt(size_mul),
		})


func _process(delta: float) -> void:
	_time += delta
	var drag := pow(0.04, delta)
	for p in _particles:
		p["pos"] += p["vel"] * delta
		p["vel"] *= drag
	if _time >= DURATION:
		queue_free()
	queue_redraw()


func _draw() -> void:
	if _time < 0.25:
		var k := _time / 0.25
		draw_arc(Vector2.ZERO, 6.0 + k * 34.0 * size_mul, 0.0, TAU, 28, Color(1, 1, 1, 1.0 - k), 2.0)
	if _time < 0.08:
		draw_circle(Vector2.ZERO, 14.0 * size_mul, Color(1, 1, 0.9, 0.8))
	for p in _particles:
		var life: float = p["life"]
		var k := 1.0 - _time / life
		if k <= 0.0:
			continue
		var c := color.lerp(Color.WHITE, k * 0.6)
		c.a = k
		draw_circle(p["pos"], p["r"] * (0.5 + k * 0.5), c)
