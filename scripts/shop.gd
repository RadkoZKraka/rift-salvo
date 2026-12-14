class_name Shop
extends CanvasLayer
## Upgrade shop shown every Game.SHOP_EVERY waves. Runs while the game is paused.

signal closed

const ITEMS := ["weapon", "damage", "fire_rate", "shield", "life", "continue"]
const ROW_Y := 205.0
const ROW_H := 42.0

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

	var bg := ColorRect.new()
	bg.color = Color(0, 0, 0, 0.7)
	bg.size = Game.VIEW_SIZE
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
	add_child(panel)

	var title := _label(Vector2(25, 115), Vector2(430, 34), 26, HORIZONTAL_ALIGNMENT_CENTER)
	title.text = "SUPPLY DEPOT"
	title.modulate = Color(0.5, 0.9, 1.0)
	_credits = _label(Vector2(25, 155), Vector2(430, 26), 18, HORIZONTAL_ALIGNMENT_CENTER)
	_credits.modulate = Color(1.0, 0.85, 0.3)

	for i in ITEMS.size():
		var y := ROW_Y + i * ROW_H
		_names.append(_label(Vector2(45, y), Vector2(260, 30), 17, HORIZONTAL_ALIGNMENT_LEFT))
		_prices.append(_label(Vector2(235, y), Vector2(200, 30), 17, HORIZONTAL_ALIGNMENT_RIGHT))

	_info = _label(Vector2(25, 470), Vector2(430, 60), 13, HORIZONTAL_ALIGNMENT_CENTER)


func open() -> void:
	_open = true
	visible = true
	_sel = 0
	_lock = 0.4
	_info.text = "UP / DOWN - select    SPACE / ENTER - buy"
	_info.modulate = Color(0.75, 0.75, 0.8)
	_refresh()


func _process(delta: float) -> void:
	_lock -= delta


func _unhandled_input(event: InputEvent) -> void:
	if not _open or _lock > 0.0:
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
