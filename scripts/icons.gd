class_name Icons
extends RefCounted
## Procedural icons for upgrades and perks (pause screen). Icons.draw(ci, id, centre, s, colour)
## draws into any CanvasItem; s is roughly the icon's half-size in pixels.


static func draw(ci: CanvasItem, id: String, c: Vector2, s: float, col: Color) -> void:
	var w := maxf(1.5, s * 0.14)
	match id:
		"weapon":  # three bullets fanning out
			for a in [-0.45, 0.0, 0.45]:
				var d := Vector2.UP.rotated(a)
				ci.draw_line(c + d * s * 0.1 + Vector2(0, s * 0.6), c + d * s + Vector2(0, s * 0.2), col, w * 1.3)
		"damage":  # fat bullet with an impact star
			ci.draw_rect(Rect2(c + Vector2(-s * 0.2, -s * 0.2), Vector2(s * 0.4, s)), col)
			_star(ci, c + Vector2(0, -s * 0.5), s * 0.5, s * 0.22, 6, col)
		"fire_rate":  # stacked chevrons
			for i in 3:
				var y := c.y + s * 0.6 - i * s * 0.55
				ci.draw_polyline(PackedVector2Array([Vector2(c.x - s * 0.6, y + s * 0.3), Vector2(c.x, y - s * 0.1), Vector2(c.x + s * 0.6, y + s * 0.3)]), col, w * 1.3)
		"speed", "afterburner":  # ship with speed lines / flame
			ci.draw_colored_polygon(PackedVector2Array([c + Vector2(s * 0.7, 0), c + Vector2(-s * 0.3, -s * 0.5), c + Vector2(-s * 0.1, 0), c + Vector2(-s * 0.3, s * 0.5)]), col)
			if id == "speed":
				for i in 3:
					var y := c.y - s * 0.45 + i * s * 0.45
					ci.draw_line(Vector2(c.x - s, y), Vector2(c.x - s * 0.45, y), col, w)
			else:
				ci.draw_colored_polygon(PackedVector2Array([c + Vector2(-s * 0.25, -s * 0.25), c + Vector2(-s, 0), c + Vector2(-s * 0.25, s * 0.25)]), Color(1.0, 0.5, 0.2))
		"shield", "regen":  # shield crest
			ci.draw_colored_polygon(PackedVector2Array([c + Vector2(0, -s), c + Vector2(s * 0.8, -s * 0.6), c + Vector2(s * 0.6, s * 0.3), c + Vector2(0, s), c + Vector2(-s * 0.6, s * 0.3), c + Vector2(-s * 0.8, -s * 0.6)]), Color(col, 0.35))
			ci.draw_polyline(PackedVector2Array([c + Vector2(0, -s), c + Vector2(s * 0.8, -s * 0.6), c + Vector2(s * 0.6, s * 0.3), c + Vector2(0, s), c + Vector2(-s * 0.6, s * 0.3), c + Vector2(-s * 0.8, -s * 0.6), c + Vector2(0, -s)]), col, w)
			if id == "regen":
				ci.draw_line(c + Vector2(-s * 0.35, 0), c + Vector2(s * 0.35, 0), col, w * 1.4)
				ci.draw_line(c + Vector2(0, -s * 0.35), c + Vector2(0, s * 0.35), col, w * 1.4)
		"magnet":  # horseshoe magnet
			ci.draw_arc(c + Vector2(0, s * 0.1), s * 0.6, 0.0, PI, 16, col, w * 2.2)
			ci.draw_line(c + Vector2(-s * 0.6, s * 0.1), c + Vector2(-s * 0.6, -s * 0.8), col, w * 2.2)
			ci.draw_line(c + Vector2(s * 0.6, s * 0.1), c + Vector2(s * 0.6, -s * 0.8), col, w * 2.2)
			ci.draw_line(c + Vector2(-s * 0.6, -s * 0.55), c + Vector2(-s * 0.6, -s * 0.85), Color(1, 0.35, 0.35), w * 2.4)
			ci.draw_line(c + Vector2(s * 0.6, -s * 0.55), c + Vector2(s * 0.6, -s * 0.85), Color(1, 0.35, 0.35), w * 2.4)
		"pierce":  # arrow through a ring
			ci.draw_arc(c, s * 0.5, 0.0, TAU, 20, col, w)
			ci.draw_line(c + Vector2(-s, s * 0.6), c + Vector2(s * 0.8, -s * 0.5), col, w * 1.3)
			ci.draw_colored_polygon(PackedVector2Array([c + Vector2(s, -s * 0.65), c + Vector2(s * 0.45, -s * 0.55), c + Vector2(s * 0.75, -s * 0.15)]), col)
		"homing":  # curved arrow
			ci.draw_arc(c + Vector2(s * 0.3, s * 0.3), s * 0.8, PI, PI * 1.6, 14, col, w * 1.3)
			var tip := c + Vector2(s * 0.3, s * 0.3) + Vector2.from_angle(PI * 1.6) * s * 0.8
			ci.draw_colored_polygon(PackedVector2Array([tip + Vector2(s * 0.35, 0), tip + Vector2(-s * 0.15, -s * 0.3), tip + Vector2(-s * 0.1, s * 0.25)]), col)
		"drone":  # two small ships
			for x in [-0.45, 0.45]:
				var p := c + Vector2(x * s, x * s * 0.3)
				ci.draw_colored_polygon(PackedVector2Array([p + Vector2(0, -s * 0.5), p + Vector2(s * 0.35, s * 0.35), p + Vector2(-s * 0.35, s * 0.35)]), col)
		"explosive":
			_star(ci, c, s, s * 0.45, 8, col)
			ci.draw_circle(c, s * 0.3, Color(1.0, 0.95, 0.6))
		"crit":  # crosshair
			ci.draw_arc(c, s * 0.7, 0.0, TAU, 24, col, w)
			ci.draw_circle(c, s * 0.15, col)
			for d in [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]:
				ci.draw_line(c + d * s * 0.4, c + d * s, col, w)
		"greed":  # coin
			ci.draw_circle(c, s * 0.75, Color(1.0, 0.8, 0.15))
			ci.draw_arc(c, s * 0.55, 0.0, TAU, 20, Color(1.0, 0.95, 0.6), w)
			ci.draw_line(c + Vector2(0, -s * 0.35), c + Vector2(0, s * 0.35), Color(1.0, 0.95, 0.6), w)
		"lucky":
			_star(ci, c, s * 0.9, s * 0.38, 5, col)
		"overdrive":  # lightning bolt
			ci.draw_colored_polygon(PackedVector2Array([c + Vector2(s * 0.2, -s), c + Vector2(-s * 0.5, s * 0.1), c + Vector2(-s * 0.05, s * 0.1), c + Vector2(-s * 0.2, s), c + Vector2(s * 0.5, -s * 0.15), c + Vector2(s * 0.05, -s * 0.15)]), col)
		"chill":  # snowflake
			for i in 3:
				var d := Vector2.from_angle(PI / 2.0 + i * PI / 3.0) * s * 0.9
				ci.draw_line(c - d, c + d, Color(0.6, 0.9, 1.0), w * 1.2)
		"second_wind":  # heart
			ci.draw_circle(c + Vector2(-s * 0.35, -s * 0.2), s * 0.4, Color(1.0, 0.4, 0.5))
			ci.draw_circle(c + Vector2(s * 0.35, -s * 0.2), s * 0.4, Color(1.0, 0.4, 0.5))
			ci.draw_colored_polygon(PackedVector2Array([c + Vector2(-s * 0.74, -s * 0.05), c + Vector2(s * 0.74, -s * 0.05), c + Vector2(0, s * 0.85)]), Color(1.0, 0.4, 0.5))
		"glass":  # cracked crystal
			ci.draw_colored_polygon(PackedVector2Array([c + Vector2(0, -s), c + Vector2(s * 0.6, 0), c + Vector2(0, s), c + Vector2(-s * 0.6, 0)]), Color(0.7, 0.95, 1.0, 0.5))
			ci.draw_polyline(PackedVector2Array([c + Vector2(-s * 0.2, -s * 0.5), c + Vector2(s * 0.1, -s * 0.05), c + Vector2(-s * 0.1, s * 0.4)]), Color.WHITE, w)
		_:
			ci.draw_circle(c, s * 0.6, col)


static func _star(ci: CanvasItem, c: Vector2, r_out: float, r_in: float, points: int, col: Color) -> void:
	var pts := PackedVector2Array()
	for i in points * 2:
		var r := r_out if i % 2 == 0 else r_in
		pts.append(c + Vector2.from_angle(-PI / 2.0 + i * PI / points) * r)
	ci.draw_colored_polygon(pts, col)
