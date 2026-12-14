class_name Shop
extends CanvasLayer
## Upgrade shop shown every Game.SHOP_EVERY waves. Runs while the game is paused.

signal closed

## "art0"/"art1" are this visit's two random MINOR artifacts (see Artifacts).
const ITEMS := ["weapon", "damage", "fire_rate", "speed", "shield", "magnet", "life", "art0", "art1", "continue"]
## Section header drawn above the item with this index.
const SECTIONS := {0: "WEAPONS", 3: "SHIP & ABILITIES", 7: "ARTIFACTS  (minor - bosses drop major ones)"}
const ROW_H := 27.0
const HEADER_H := 24.0
const FIRST_Y := 196.0

## Artifact ids on offer this visit and whether each was bought.
var _art_offers: Array[String] = []
var _art_sold := [false, false]

var _sel := 0
var _names: Array[Label] = []
var _prices: Array[Label] = []
var _credits: Label
var _info: Label
## Description of the selected item (what it does, current -> next level).
var _desc: Label
var _lock := 0.0
var _open := false


func _ready() -> void:
	layer = 10
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	var bg := ColorRect.new()
	bg.color = Color(0, 0, 0, 0.7)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)
	# 480x640 layout, scaled and centred on any screen; backdrop covers it all.
	var relayout := func() -> void:
		Game.fit_menu_layer(self)
		Game.fit_backdrop(bg)
	relayout.call()
	Game.layout_changed.connect(relayout)

	var panel := Panel.new()
	panel.position = Vector2(25, 100)
	panel.size = Vector2(430, 482)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.04, 0.06, 0.14)
	sb.border_color = Color(0.35, 0.85, 1.0)
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(6)
	panel.add_theme_stylebox_override("panel", sb)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE  # else the GUI swallows taps before _unhandled_input
	add_child(panel)

	var title := _label(Vector2(25, 108), Vector2(430, 34), 26, HORIZONTAL_ALIGNMENT_CENTER)
	title.text = "SUPPLY DEPOT"
	title.modulate = Color(0.5, 0.9, 1.0)
	_credits = _label(Vector2(25, 142), Vector2(430, 26), 18, HORIZONTAL_ALIGNMENT_CENTER)
	_credits.modulate = Color(1.0, 0.85, 0.3)

	for i in ITEMS.size():
		if SECTIONS.has(i):
			var head := _label(Vector2(45, _row_y(i) - HEADER_H + 4.0), Vector2(390, 24), 14, HORIZONTAL_ALIGNMENT_LEFT)
			head.text = SECTIONS[i]
			head.modulate = [Color(0.45, 0.85, 1.0), Color(0.6, 1.0, 0.65), Color(0.85, 0.6, 1.0)][SECTIONS.keys().find(i)]
			var line := ColorRect.new()
			line.mouse_filter = Control.MOUSE_FILTER_IGNORE
			line.color = Color(head.modulate, 0.35)
			line.position = Vector2(45, _row_y(i) - 6.0)
			line.size = Vector2(390, 1)
			add_child(line)
		var y := _row_y(i)
		_names.append(_label(Vector2(45, y), Vector2(280, 26), 16, HORIZONTAL_ALIGNMENT_LEFT))
		_prices.append(_label(Vector2(235, y), Vector2(200, 26), 16, HORIZONTAL_ALIGNMENT_RIGHT))

	_desc = _label(Vector2(45, 518), Vector2(390, 36), 13, HORIZONTAL_ALIGNMENT_CENTER)
	_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_desc.modulate = Color(0.75, 0.95, 1.0)
	_info = _label(Vector2(25, 556), Vector2(430, 20), 13, HORIZONTAL_ALIGNMENT_CENTER)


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
	_art_offers = Artifacts.roll(2, "artifact_offer", Game.wave_key())
	_art_sold = [false, false]
	_info.text = "TAP an item to see it, TAP again to buy" if Game.touch_ui else "UP / DOWN - select    SPACE / ENTER - buy"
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
			var p := Game.to_menu(t.position)
			var y := p.y
			if p.x >= 25.0 and p.x <= 455.0:
				for row in ITEMS.size():
					if y >= _row_y(row) - 6.0 and y < _row_y(row) - 6.0 + ROW_H:
						# First tap selects and explains; a second tap on the same row buys.
						if row == _sel or ITEMS[row] == "continue":
							_activate(ITEMS[row])
						else:
							_sel = row
							Sfx.play("click")
							_refresh()
						break
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("move_up"):
		_sel = wrapi(_sel - 1, 0, ITEMS.size())
		Sfx.play("click")
		_refresh()
	elif event.is_action_pressed("move_down"):
		_sel = wrapi(_sel + 1, 0, ITEMS.size())
		Sfx.play("click")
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
	if id.begins_with("art"):
		var i := id.trim_prefix("art").to_int()
		if i >= _art_offers.size():
			return {"name": "-", "level": 1, "max": 1, "price": 0, "desc": ""}
		var aid := _art_offers[i]
		var def: Dictionary = Artifacts.DEFS[aid]
		var have := Game.artifact(aid)
		var desc := "Minor artifact: %s." % Artifacts.describe(aid, def.minor)
		if have > 0.0:
			desc += " You have %s." % Artifacts.badge(aid, have)
		return {"name": "Minor " + def.name, "level": 1 if _art_sold[i] else 0, "max": 1,
			"price": 1800 + 600 * _minor_count(), "desc": desc, "sold": _art_sold[i]}
	match id:
		"weapon":
			# Levels count upgrades bought (the base gun is level 0).
			return {"name": "Weapon spread", "level": Game.weapon_level - 1, "max": Game.MAX_WEAPON - 1,
				"price": 1500 * Game.weapon_level,
				"desc": "More bullets per shot: %d -> %d streams." % [streams(Game.weapon_level), streams(Game.weapon_level + 1)]}
		"damage":
			return {"name": "Bullet damage", "level": Game.damage_level - 1, "max": Game.MAX_DAMAGE - 1,
				"price": 2000 * Game.damage_level,
				"desc": "+1 base damage per bullet (now %.1f with bonuses)." % Game.bullet_damage()}
		"fire_rate":
			return {"name": "Fire rate", "level": Game.fire_rate_level, "max": Game.MAX_FIRE_RATE,
				"price": 1200 * (Game.fire_rate_level + 1),
				"desc": "Shot delay x0.88 per level (%.1f -> %.1f shots/s)." % [_shots_per_s(Game.fire_rate_level), _shots_per_s(Game.fire_rate_level + 1)]}
		"speed":
			return {"name": "Thrusters", "level": Game.speed_level, "max": Game.MAX_SPEED,
				"price": 900 * (Game.speed_level + 1),
				"desc": "Faster ship: +12%% speed per level (now +%d%%)." % (12 * Game.speed_level)}
		"magnet":
			return {"name": "Coin magnet", "level": Game.magnet_level, "max": Game.MAX_MAGNET,
				"price": 800 * (Game.magnet_level + 1),
				"desc": "Pulls coins and pickups that come close. Reach %d -> %d px." % [Game.magnet_radius(), [0, 55, 85, 120][mini(Game.magnet_level + 1, Game.MAX_MAGNET)]]}
		"shield":
			return {"name": "Shield charge", "level": Game.shield, "max": Game.MAX_SHIELD,
				"price": 1000,
				"desc": "Absorbs one hit instead of losing a ship. Stacks up to 3."}
		"life":
			return {"name": "Extra ship", "level": Game.lives, "max": Game.MAX_LIVES,
				"price": 1500,
				"desc": "One more ship in reserve."}
	return {"name": "CONTINUE", "level": 0, "max": 0, "price": 0, "desc": "Leave the depot and start the next wave."}


func _minor_count() -> int:
	var n := 0
	for c: Array in Game.artifacts.values():
		n += c[0]
	return n


static func streams(level: int) -> int:
	return [1, 2, 3, 4, 6][clampi(level, 1, 5) - 1]


func _shots_per_s(level: int) -> float:
	return 1.0 / (Player.BASE_FIRE_DELAY * pow(Player.FIRE_RATE_STEP, level))


func _activate(id: String) -> void:
	if id == "continue":
		_close()
		return
	var info := item_info(id)
	if info.level >= info.max:
		Sfx.play("error")
		_message("Sold out" if id.begins_with("art") else "Already at max level", Color(1.0, 0.6, 0.3))
	elif Game.credits < info.price:
		Sfx.play("error")
		_message("Not enough credits", Color(1.0, 0.35, 0.35))
	else:
		_buy(id)
		Sfx.play("buy")
		_message("Purchased: %s" % info.name, Color(0.5, 1.0, 0.6))
	_refresh()


func _buy(id: String) -> void:
	var info := item_info(id)
	if not Game.spend_credits(info.price):
		return
	if id.begins_with("art"):
		var i := id.trim_prefix("art").to_int()
		Game.add_artifact(_art_offers[i], false)
		_art_sold[i] = true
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
		"speed":
			Game.speed_level += 1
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
	var sel_info := item_info(ITEMS[_sel])
	if ITEMS[_sel].begins_with("art"):
		_desc.text = sel_info.desc + (" (bought)" if sel_info.get("sold", false) else "")
	else:
		_desc.text = sel_info.desc if sel_info.level < sel_info.max or ITEMS[_sel] == "continue" else "Maxed out."
	for i in ITEMS.size():
		var id: String = ITEMS[i]
		var info := item_info(id)
		var selected := i == _sel
		var prefix := "> " if selected else "   "
		if id == "continue":
			_names[i].text = prefix + "CONTINUE"
			_prices[i].text = ""
		elif id.begins_with("art"):
			_names[i].text = prefix + info.name
			_prices[i].text = "SOLD" if info.level >= info.max else "%d CR" % info.price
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
