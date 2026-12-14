class_name PauseMenu
extends CanvasLayer
## Pause screen: icon tiles for the ship's upgrades and the run's perks (tap one to
## see what it does), RESUME / OPTIONS / QUIT TO MENU, and an options page
## (sound volume, screen shake). Runs while the tree is paused.

signal resume_requested
signal quit_requested
## RESTART (confirmed with a second tap): a new run with a new random seed.
signal restart_requested

var _restart_armed := false

const STATS := ["weapon", "damage", "fire_rate", "speed", "shield", "magnet"]
const TILE := 50.0
const GAP := 6.0
const PER_ROW := 8
const STAT_Y := 94.0
const PERK_Y := 172.0
const ART_Y := 302.0
const DESC_Y := 364.0
const DESC_H := 76.0
const BTN_Y := 452.0
const BTN_H := 42.0
const BTN_GAP := 6.0
const BTN_W := 260.0

enum Page { MAIN, OPTIONS }

var shop: Shop
var _page := Page.MAIN
var _open := false
var _lock := 0.0
## Tiles on screen: {id, kind ("stat"/"perk"/"artifact"), rect}.
var _tiles: Array[Dictionary] = []
var _sel := -1
var _canvas: Control
var _desc_title: Label
var _desc: Label
var _buttons: Array[Dictionary] = []  # {id, rect, label}
var _labels: Array[Label] = []


func _ready() -> void:
	layer = 11
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	var bg := ColorRect.new()
	bg.color = Color(0, 0, 0, 0.72)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)
	var relayout := func() -> void:
		Game.fit_menu_layer(self)
		Game.fit_backdrop(bg)
	relayout.call()
	Game.layout_changed.connect(relayout)
	_canvas = Control.new()
	_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_canvas.size = Vector2(Game.BASE_SIZE.x, Game.BASE_SIZE.y)
	_canvas.draw.connect(_draw_canvas)
	add_child(_canvas)


func open() -> void:
	_open = true
	visible = true
	_lock = 0.25
	_sel = -1
	_show_main()


func close() -> void:
	_open = false
	visible = false


func _process(delta: float) -> void:
	_lock -= delta
	if visible:
		_canvas.queue_redraw()


# --- pages ---------------------------------------------------------------------

func _clear() -> void:
	for l in _labels:
		l.queue_free()
	_labels.clear()
	_tiles.clear()
	_buttons.clear()


func _show_main() -> void:
	_page = Page.MAIN
	_clear()
	_title("PAUSED", 50)
	var seed_label := _text(Vector2(240, 60), Vector2(200, 18), "SEED %d%s" % [Game.run_seed,
			"  (daily)" if Game.daily else ("  (migrated)" if Game.seed_migrated else "")], 13)
	seed_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	seed_label.modulate = Color(1.0, 0.85, 0.4)
	_section("SHIP", STAT_Y - 19)
	for i in STATS.size():
		_tiles.append({"id": STATS[i], "kind": "stat", "rect": _tile_rect(i, STAT_Y)})
	_section("PERKS", PERK_Y - 19)
	var owned: Array[String] = []
	for id: String in Game.perks:
		if Game.perks[id] > 0 and Perks.DEFS.has(id):
			owned.append(id)
	if owned.is_empty():
		var none := _text(Vector2(40, PERK_Y + 16), Vector2(400, 22), "no perks yet", 14)
		none.modulate = Color(0.6, 0.6, 0.65)
	for i in mini(owned.size(), PER_ROW * 2):
		_tiles.append({"id": owned[i], "kind": "perk", "rect": _tile_rect(i % PER_ROW, PERK_Y + (i / PER_ROW) * (TILE + GAP))})
	_section("ARTIFACTS", ART_Y - 19)
	var arts: Array = Game.artifacts.keys()
	if arts.is_empty():
		var none_a := _text(Vector2(40, ART_Y + 14), Vector2(400, 22), "none yet - buy minor ones in the shop, bosses drop major ones", 13)
		none_a.modulate = Color(0.6, 0.6, 0.65)
	for i in mini(arts.size(), PER_ROW):
		_tiles.append({"id": arts[i], "kind": "artifact", "rect": _tile_rect(i, ART_Y)})
	_desc_title = _text(Vector2(40, DESC_Y + 8), Vector2(400, 24), "", 17)
	_desc = _text(Vector2(40, DESC_Y + 32), Vector2(400, 42), "", 14)
	_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_button("resume", "RESUME", 0)
	_button("options", "OPTIONS", 1)
	_button("restart", "RESTART", 2, BTN_Y, true, 0)
	_button("quit", "MENU", 2, BTN_Y, true, 1)
	_restart_armed = false
	if not Game.touch_ui:
		var keys := _text(Vector2(0, 594), Vector2(480, 20), "ARROWS - icon   P / ESC - resume   O - options   R - restart   Q - quit", 12)
		keys.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		keys.modulate = Color(0.6, 0.6, 0.65)
	_update_desc()


func _show_options() -> void:
	_page = Page.OPTIONS
	_clear()
	_title("OPTIONS", 110)
	_button("sound", "SOUND:  %s" % ["OFF", "LOW", "MEDIUM", "HIGH"][Game.sfx_level], 0, 220.0)
	_button("shake", "SCREEN SHAKE:  %s" % ("ON" if Game.shake_on else "OFF"), 1, 220.0)
	_button("back", "<  BACK", 2, 220.0)
	var hint := _text(Vector2(0, 420), Vector2(480, 40), "No sound on iPhone? Check the volume buttons." if Game.touch_ui else "ESC - back", 13)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.modulate = Color(0.6, 0.6, 0.65)


# --- input ---------------------------------------------------------------------

func _unhandled_input(event: InputEvent) -> void:
	if not _open:
		return
	if event is InputEventScreenTouch:
		var t := event as InputEventScreenTouch
		if t.pressed and _lock <= 0.0:
			_tap(Game.to_menu(t.position))
		get_viewport().set_input_as_handled()
		return
	if _lock > 0.0:
		return
	if _page == Page.OPTIONS:
		if event.is_action_pressed("pause") or event.is_action_pressed("ui_cancel"):
			_show_main()
			get_viewport().set_input_as_handled()
		return
	if event is InputEventKey and (event as InputEventKey).pressed and (event as InputEventKey).physical_keycode == KEY_O:
		_press("options")
		get_viewport().set_input_as_handled()
	elif event is InputEventKey and (event as InputEventKey).pressed and not (event as InputEventKey).echo \
			and (event as InputEventKey).physical_keycode == KEY_R:
		_press("restart")
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("move_left") or event.is_action_pressed("move_right"):
		var d := -1 if event.is_action_pressed("move_left") else 1
		_sel = wrapi(_sel + d, 0, _tiles.size()) if _sel >= 0 else 0
		Sfx.play("click")
		_update_desc()
		get_viewport().set_input_as_handled()


func _tap(p: Vector2) -> void:
	if Rect2(240, 50, 220, 36).has_point(p):  # tapping SEED toggles the debug overlay
		Game.debug_overlay = not Game.debug_overlay
		Sfx.play("click")
		return
	for i in _tiles.size():
		if (_tiles[i].rect as Rect2).grow(GAP / 2.0).has_point(p):
			_sel = i
			Sfx.play("click")
			_update_desc()
			return
	for b in _buttons:
		if (b.rect as Rect2).has_point(p):
			_press(b.id)
			return


func _press(id: String) -> void:
	Sfx.play("select", 0.0)
	match id:
		"resume":
			resume_requested.emit()
		"quit":
			quit_requested.emit()
		"restart":
			if _restart_armed:
				restart_requested.emit()
			else:
				_restart_armed = true  # first tap asks, second restarts
				for b in _buttons:
					if b.id == "restart":
						(b.label as Label).text = "SURE?"
				_desc_title.text = "RESTART"
				_desc.text = ("Tap SURE? to start the daily run again." if Game.daily
						else "Tap SURE? to start over with a new random seed. This run is lost.")
		"options":
			_show_options()
		"back":
			_show_main()
		"sound":
			Game.set_sfx_level((Game.sfx_level + 1) % 4)
			Sfx.play("coin", 0.0)  # preview the new volume
			_show_options()
		"shake":
			Game.shake_on = not Game.shake_on
			Game.save_options()
			if Game.shake_on:
				Game.shake(6.0)
			_show_options()


# --- descriptions --------------------------------------------------------------

func _update_desc() -> void:
	if _sel < 0 or _sel >= _tiles.size():
		_desc_title.text = ""
		_desc.text = "Tap an icon to see what it does." if Game.touch_ui else "Use LEFT / RIGHT to see what each icon does."
		_desc.modulate = Color(0.65, 0.7, 0.8)
		return
	var tile := _tiles[_sel]
	_desc.modulate = Color(0.85, 0.9, 1.0)
	if tile.kind == "artifact":
		var adef: Dictionary = Artifacts.DEFS[tile.id]
		var c: Array = Game.artifacts[tile.id]
		_desc_title.text = "%s   minor x%d  major x%d" % [adef.name, c[0], c[1]]
		_desc_title.modulate = Color(0.85, 0.6, 1.0)
		_desc.text = "Total: %s." % Artifacts.describe(tile.id, Game.artifact(tile.id))
	elif tile.kind == "stat":
		var info := shop.item_info(tile.id)
		_desc_title.text = "%s  %d/%d" % [info.name, info.level, info.max]
		_desc_title.modulate = Color(0.5, 0.9, 1.0)
		_desc.text = info.desc if info.level < info.max else "Maxed out."
	else:
		var def: Dictionary = Perks.DEFS[tile.id]
		_desc_title.text = "%s  x%d" % [def.name, Game.perk(tile.id)]
		_desc_title.modulate = Color(1.0, 0.85, 0.4)
		_desc.text = def.desc


# --- drawing -------------------------------------------------------------------

func _draw_canvas() -> void:
	for i in _tiles.size():
		var tile := _tiles[i]
		var r: Rect2 = tile.rect
		var perk: bool = tile.kind == "perk"
		var art: bool = tile.kind == "artifact"
		var accent := Color(1.0, 0.8, 0.35) if perk else Color(0.4, 0.85, 1.0)
		if art:
			accent = Color(0.85, 0.6, 1.0)
		var selected := i == _sel
		_canvas.draw_rect(r, Color(0.06, 0.08, 0.16, 0.95))
		_canvas.draw_rect(r, accent if selected else Color(accent, 0.45), false, 3.0 if selected else 1.5)
		var level := 0
		var max_level := 1
		if art:
			level = 1
		elif perk:
			level = Game.perk(tile.id)
			max_level = Perks.DEFS[tile.id].max
		else:
			var info := shop.item_info(tile.id)
			level = info.level
			max_level = info.max
		var dim: bool = not perk and not art and level == 0
		var icon: String = Artifacts.DEFS[tile.id].icon if art else tile.id
		Icons.draw(_canvas, icon, r.get_center() + Vector2(0, -5), 13.0, Color(accent, 0.35) if dim else accent)
		var badge := "x%d" % level if perk else "%d/%d" % [level, max_level]
		if art:
			badge = Artifacts.badge(tile.id, Game.artifact(tile.id))
		var font := ThemeDB.fallback_font
		var w := font.get_string_size(badge, HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x
		_canvas.draw_string(font, Vector2(r.end.x - w - 4, r.end.y - 4), badge, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.85, 0.88, 0.95))
	for b in _buttons:
		var r: Rect2 = b.rect
		_canvas.draw_rect(r, Color(0.05, 0.07, 0.15, 0.95))
		var border := Color(1.0, 0.45, 0.45) if b.id in ["quit", "restart"] else Color(0.4, 0.85, 1.0)
		_canvas.draw_rect(r, border, false, 2.0)
	if _page == Page.MAIN:
		_canvas.draw_rect(Rect2(30, DESC_Y, 420, DESC_H), Color(0.04, 0.05, 0.11, 0.95))
		_canvas.draw_rect(Rect2(30, DESC_Y, 420, DESC_H), Color(0.4, 0.5, 0.7, 0.6), false, 1.0)


# --- helpers -------------------------------------------------------------------

func _tile_rect(col: int, y: float) -> Rect2:
	var row_w := PER_ROW * TILE + (PER_ROW - 1) * GAP
	return Rect2((Game.BASE_SIZE.x - row_w) / 2.0 + col * (TILE + GAP), y, TILE, TILE)


## half: two buttons share the row (column 0 = left, 1 = right).
func _button(id: String, text: String, index: int, top: float = BTN_Y, half: bool = false, column: int = 0) -> void:
	var r := Rect2((Game.BASE_SIZE.x - BTN_W) / 2.0, top + index * (BTN_H + BTN_GAP), BTN_W, BTN_H)
	if half:
		r.size.x = (BTN_W - BTN_GAP) / 2.0
		r.position.x += column * (r.size.x + BTN_GAP)
	var l := _text(r.position, r.size, text, 18)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.modulate = Color(1.0, 0.75, 0.75) if id in ["quit", "restart"] else Color(0.85, 0.95, 1.0)
	_buttons.append({"id": id, "rect": r, "label": l})


func _title(text: String, y: float) -> void:
	var l := _text(Vector2(0, y - 20), Vector2(Game.BASE_SIZE.x, 40), text, 30)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.modulate = Color(0.5, 0.9, 1.0)


func _section(text: String, y: float) -> void:
	var l := _text(Vector2(_tile_rect(0, 0).position.x, y), Vector2(300, 20), text, 13)
	l.modulate = Color(0.6, 0.7, 0.85)


func _text(pos: Vector2, size: Vector2, text: String, font_size: int) -> Label:
	var l := Label.new()
	l.position = pos
	l.size = size
	l.text = text
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_size_override("font_size", font_size)
	add_child(l)
	_labels.append(l)
	return l
