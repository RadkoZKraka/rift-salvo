class_name Starfield
extends Node2D
## Parallax scrolling star background.

## Stars per 480x640 of screen (the count follows the battlefield area).
const STAR_DENSITY := 110

var _stars: Array[Dictionary] = []


func _ready() -> void:
	_build()
	Game.layout_changed.connect(_build)


func _build() -> void:
	_stars.clear()
	var count := int(STAR_DENSITY * Game.VIEW_SIZE.x * Game.VIEW_SIZE.y / (480.0 * 640.0))
	for i in count:
		var layer := Game.fx.randi_range(0, 2)
		_stars.append({
			"pos": Vector2(Game.fx.randf() * Game.VIEW_SIZE.x, Game.fx.randf() * Game.VIEW_SIZE.y),
			"speed": [25.0, 60.0, 130.0][layer],
			"size": [1.0, 1.5, 2.0][layer],
			"bright": [0.35, 0.6, 0.95][layer],
		})


func _process(delta: float) -> void:
	for s in _stars:
		var p: Vector2 = s["pos"]
		p.y += s["speed"] * delta
		if p.y > Game.VIEW_SIZE.y:
			p.y -= Game.VIEW_SIZE.y + 4.0
			p.x = Game.fx.randf() * Game.VIEW_SIZE.x
		s["pos"] = p
	queue_redraw()


func _draw() -> void:
	for s in _stars:
		var size: float = s["size"]
		var b: float = s["bright"]
		var speed: float = s["speed"]
		draw_rect(Rect2(s["pos"], Vector2(size, size * (1.0 + speed / 120.0))), Color(b, b, minf(b + 0.15, 1.0)))
