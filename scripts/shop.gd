class_name Shop
extends CanvasLayer
## Upgrade shop shown every Game.SHOP_EVERY waves. Runs while the game is paused.

signal closed

const ITEMS := ["weapon", "damage", "fire_rate", "shield", "magnet", "life", "continue"]
## Section header drawn above the item with this index.
const SECTIONS := {0: "WEAPONS", 3: "ABILITIES"}
const ROW_H := 34.0
const HEADER_H := 30.0
const FIRST_Y := 210.0

var _sel := 0
var _names: Array[Label] = []
var _prices: Array[Label] = []
var _credits: Label
var _info: Label
var _lock := 0.0
var _open := false


func _ready() -> void:
	layer = 10
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	offset.y = Game.menu_offset  # centre the 640-tall layout on taller screens

	var bg := ColorRect.new()
	bg.color = Color(0, 0, 0, 0.7)
	bg.size = Game.VIEW_SIZE
	bg.position.y = -Game.menu_offset  # layer is offset; keep the backdrop full-screen
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)

	var panel := Panel.new()
	panel.position = Vector2(25, 100)
	panel.size = Vector2(430, 440)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.04, 0.06, 0.14)
	sb.border_color = Color(0.35, 0.85, 1.0)
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(6)
	panel.add_theme_stylebox_override("panel", sb)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE  # else the GUI swallows taps before _unhandled_input
	add_child(panel)

	var title := _label(Vector2(25, 115), Vector2(430, 34), 26, HORIZONTAL_ALIGNMENT_CENTER)
	title.text = "SUPPLY DEPOT"
	title.modulate = Color(0.5, 0.9, 1.0)
	_credits = _label(Vector2(25, 155), Vector2(430, 26), 18, HORIZONTAL_ALIGNMENT_CENTER)
	_credits.modulate = Color(1.0, 0.85, 0.3)

	for i in ITEMS.size():
		if SECTIONS.has(i):
			var head := _label(Vector2(45, _row_y(i) - HEADER_H + 4.0), Vector2(390, 24), 14, HORIZONTAL_ALIGNMENT_LEFT)
			head.text = SECTIONS[i]
			head.modulate = Color(0.45, 0.85, 1.0) if i == 0 else Color(0.6, 1.0, 0.65)
			var line := ColorRect.new()
			line.mouse_filter = Control.MOUSE_FILTER_IGNORE
			line.color = Color(head.modulate, 0.35)
			line.position = Vector2(45, _row_y(i) - 6.0)
			line.size = Vector2(390, 1)
			add_child(line)
		var y := _row_y(i)
		_names.append(_label(Vector2(45, y), Vector2(260, 30), 17, HORIZONTAL_ALIGNMENT_LEFT))
		_prices.append(_label(Vector2(235, y), Vector2(200, 30), 17, HORIZONTAL_ALIGNMENT_RIGHT))

	_info = _label(Vector2(25, 488), Vector2(430, 44), 13, HORIZONTAL_ALIGNMENT_CENTER)


## Top of item row i (layer coordinates); section headers push rows down.
func _row_y(i: int) -> float:
	var y := FIRST_Y + i * ROW_H
	for s: int in SECTIONS:
		if i >= s:
			y += HEADER_H
	return y - HEADER_H  # the first header sits above FIRST_Y


func open() -> void:
	_open = true
	visible = true
	_sel = 0
	_lock = 0.4
	_info.text = "TAP an item to buy" if Game.touch_ui else "UP / DOWN - select    SPACE / ENTER - buy"
	_info.modulate = Color(0.75, 0.75, 0.8)
	_refresh()


func _process(delta: float) -> void:
	_lock -= delta


func _unhandled_input(event: InputEvent) -> void:
	if not _open or _lock > 0.0:
		return
	if event is InputEventScreenTouch:
		var t := event as InputEventScreenTouch
		if t.pressed:
			var y := t.position.y - Game.menu_offset
			if t.position.x >= 25.0 and t.position.x <= 455.0:
				for row in ITEMS.size():
					if y >= _row_y(row) - 6.0 and y < _row_y(row) - 6.0 + ROW_H:
						_sel = row
						_activate(ITEMS[row])
						break
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("move_up"):
		_sel = wrapi(_sel - 1, 0, ITEMS.size())
		_refresh()
	elif event.is_action_pressed("move_down"):
		_sel = wrapi(_sel + 1, 0, ITEMS.size())
		_refresh()
	elif event.is_action_pressed("shoot") or event.is_action_pressed("start"):
		_activate(ITEMS[_sel])
	elif event.is_action_pressed("pause"):
		_close()
	else:
		return
	get_viewport().set_input_as_handled()


## Testing helper (--autoplay): buy the cheapest affordable upgrades, then leave.
func auto_buy_and_close() -> void:
	var bought := true
	while bought:
		bought = false
		var best := ""
		var best_price := 1 << 30
		for id in ITEMS:
			var info := item_info(id)
			if id != "continue" and info.level < info.max and info.price <= Game.credits and info.price < best_price:
				best = id
				best_price = info.price
		if best != "":
			_buy(best)
			bought = true
	_close()


func item_info(id: String) -> Dictionary:
	match id:
		"weapon":
			return {"name": "Weapon spread", "level": Game.weapon_level, "max": Game.MAX_WEAPON,
				"price": 1500 * Game.weapon_level}
		"damage":
			return {"name": "Bullet damage", "level": Game.damage_level, "max": Game.MAX_DAMAGE,
				"price": 2000 * Game.damage_level}
		"fire_rate":
			return {"name": "Fire rate", "level": Game.fire_rate_level, "max": Game.MAX_FIRE_RATE,
				"price": 1200 * (Game.fire_rate_level + 1)}
		"magnet":
			return {"name": "Coin magnet", "level": Game.magnet_level, "max": Game.MAX_MAGNET,
				"price": 800 * (Game.magnet_level + 1)}
		"shield":
			return {"name": "Shield charge", "level": Game.shield, "max": Game.MAX_SHIELD,
				"price": 1000}
		"life":
			return {"name": "Extra ship", "level": Game.lives, "max": Game.MAX_LIVES,
				"price": 1500}
	return {"name": "CONTINUE", "level": 0, "max": 0, "price": 0}


func _activate(id: String) -> void:
	if id == "continue":
		_close()
		return
	var info := item_info(id)
	if info.level >= info.max:
		_message("Already at max level", Color(1.0, 0.6, 0.3))
	elif Game.credits < info.price:
		_message("Not enough credits", Color(1.0, 0.35, 0.35))
	else:
		_buy(id)
		_message("Purchased: %s" % info.name, Color(0.5, 1.0, 0.6))
	_refresh()


func _buy(id: String) -> void:
	var info := item_info(id)
	if not Game.spend_credits(info.price):
		return
	match id:
		"weapon":
			Game.weapon_level += 1
		"damage":
			Game.damage_level += 1
		"fire_rate":
			Game.fire_rate_level += 1
		"shield":
			Game.shield += 1
		"magnet":
			Game.magnet_level += 1
		"life":
			Game.add_life()
	Game.notify_upgrades()


func _close() -> void:
	_open = false
	visible = false
	closed.emit()


func _message(text: String, color: Color) -> void:
	_info.text = text
	_info.modulate = color


func _refresh() -> void:
	_credits.text = "CREDITS  %d" % Game.credits
	for i in ITEMS.size():
		var id: String = ITEMS[i]
		var info := item_info(id)
		var selected := i == _sel
		var prefix := "> " if selected else "   "
		if id == "continue":
			_names[i].text = prefix + "CONTINUE"
			_prices[i].text = ""
		else:
			_names[i].text = "%s%s  %d/%d" % [prefix, info.name, info.level, info.max]
			if info.level >= info.max:
				_prices[i].text = "MAX"
			else:
				_prices[i].text = "%d CR" % info.price
		var col := Color(0.85, 0.85, 0.9)
		if id != "continue" and info.level < info.max and info.price > Game.credits:
			col = Color(0.5, 0.5, 0.55)
		if selected:
			col = Color(1.0, 0.95, 0.4)
		_names[i].modulate = col
		_prices[i].modulate = col


func _label(pos: Vector2, size: Vector2, font_size: int, align: HorizontalAlignment) -> Label:
	var l := Label.new()
	l.position = pos
	l.size = size
	l.horizontal_alignment = align
	l.add_theme_font_size_override("font_size", font_size)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(l)
	return l
