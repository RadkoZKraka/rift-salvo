class_name PerkDraft
extends CanvasLayer
## Roguelike draft: pick 1 of 3 random perks (or pay to reroll). Runs while paused.

signal picked(id: String)

const CARD_Y := 170.0
const CARD_H := 78.0
const CARD_GAP := 12.0
const REROLL_BASE := 150

var _offers: Array[String] = []
var _sel := 0
var _rerolls := 0
var _cards: Array[Panel] = []
var _card_styles: Array[StyleBoxFlat] = []
var _names: Array[Label] = []
var _descs: Array[Label] = []
var _reroll: Label
var _info: Label
var _lock := 0.0
var _open := false


func _ready() -> void:
	layer = 11
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	offset.y = Game.menu_offset  # centre the 640-tall layout on taller screens

	var bg := ColorRect.new()
	bg.color = Color(0, 0, 0, 0.75)
	bg.size = Game.VIEW_SIZE
	bg.position.y = -Game.menu_offset  # layer is offset; keep the backdrop full-screen
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)

	var title := _label(Vector2(0, 95), Vector2(Game.VIEW_SIZE.x, 34), 24, HORIZONTAL_ALIGNMENT_CENTER)
	title.text = "CHOOSE A PERK"
	title.modulate = Color(1.0, 0.8, 0.4)
	_info = _label(Vector2(0, 130), Vector2(Game.VIEW_SIZE.x, 22), 13, HORIZONTAL_ALIGNMENT_CENTER)

	for i in 3:
		var card := Panel.new()
		card.position = Vector2(40, CARD_Y + i * (CARD_H + CARD_GAP))
		card.size = Vector2(400, CARD_H)
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0.05, 0.06, 0.13)
		sb.set_border_width_all(2)
		sb.set_corner_radius_all(6)
		card.add_theme_stylebox_override("panel", sb)
		card.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(card)
		_cards.append(card)
		_card_styles.append(sb)
		_names.append(_label(card.position + Vector2(16, 10), Vector2(370, 26), 19, HORIZONTAL_ALIGNMENT_LEFT))
		_descs.append(_label(card.position + Vector2(16, 42), Vector2(370, 22), 14, HORIZONTAL_ALIGNMENT_LEFT))

	_reroll = _label(Vector2(0, CARD_Y + 3 * (CARD_H + CARD_GAP) + 6), Vector2(Game.VIEW_SIZE.x, 26), 17, HORIZONTAL_ALIGNMENT_CENTER)
	var help := _label(Vector2(0, 560), Vector2(Game.VIEW_SIZE.x, 22), 13, HORIZONTAL_ALIGNMENT_CENTER)
	help.text = "TAP a perk to take it" if Game.touch_ui else "UP / DOWN - select    SPACE / ENTER - take"
	help.modulate = Color(0.7, 0.7, 0.75)


func open() -> void:
	_open = true
	visible = true
	_sel = 0
	_rerolls = 0
	_lock = 0.4
	_offers = Game.roll_perks(3)
	if _offers.is_empty():
		# Every perk is maxed: nothing to draft.
		_finish("")
		return
	_info.text = "Credits: %d" % Game.credits
	_info.modulate = Color(1.0, 0.85, 0.3)
	_refresh()


## Testing helper (--autoplay): take a random offer.
func auto_pick() -> void:
	var offers := Game.roll_perks(3)
	_finish(offers.pick_random() if not offers.is_empty() else "")


func _reroll_price() -> int:
	return REROLL_BASE * (_rerolls + 1)


func _option_count() -> int:
	return _offers.size() + 1  # + reroll


func _process(delta: float) -> void:
	_lock -= delta


func _unhandled_input(event: InputEvent) -> void:
	if not _open or _lock > 0.0:
		return
	if event is InputEventScreenTouch:
		var t := event as InputEventScreenTouch
		if t.pressed:
			_tap(t.position)
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("move_up"):
		_sel = wrapi(_sel - 1, 0, _option_count())
		_refresh()
	elif event.is_action_pressed("move_down"):
		_sel = wrapi(_sel + 1, 0, _option_count())
		_refresh()
	elif event.is_action_pressed("shoot") or event.is_action_pressed("start"):
		if _sel < _offers.size():
			_finish(_offers[_sel])
		else:
			_try_reroll()
	else:
		return
	get_viewport().set_input_as_handled()


## Touch: tapping a card takes it, tapping the reroll line rerolls.
func _tap(pos: Vector2) -> void:
	pos.y -= Game.menu_offset  # screen -> layout coordinates
	for i in _offers.size():
		if _cards[i].get_rect().has_point(pos):
			_sel = i
			_finish(_offers[i])
			return
	if absf(pos.y - (_reroll.position.y + 13.0)) < 24.0:
		_sel = _offers.size()
		_refresh()
		_try_reroll()


func _try_reroll() -> void:
	if not Game.spend_credits(_reroll_price()):
		_info.text = "Not enough credits to reroll"
		_info.modulate = Color(1.0, 0.35, 0.35)
		return
	_rerolls += 1
	_offers = Game.roll_perks(3)
	_info.text = "Credits: %d" % Game.credits
	_info.modulate = Color(1.0, 0.85, 0.3)
	_refresh()


func _finish(id: String) -> void:
	if id != "":
		Game.add_perk(id)
	_open = false
	visible = false
	picked.emit(id)


func _refresh() -> void:
	for i in 3:
		var has := i < _offers.size()
		_cards[i].visible = has
		_names[i].visible = has
		_descs[i].visible = has
		if not has:
			continue
		var id := _offers[i]
		var def: Dictionary = Perks.DEFS[id]
		var owned := Game.perk(id)
		_names[i].text = def["name"] + ("   [%d/%d]" % [owned + 1, def["max"]] if def["max"] > 1 else "")
		_descs[i].text = def["desc"]
		var selected := i == _sel
		_card_styles[i].border_color = Color(1.0, 0.85, 0.3) if selected else Color(0.3, 0.45, 0.7)
		_card_styles[i].bg_color = Color(0.12, 0.1, 0.05) if selected else Color(0.05, 0.06, 0.13)
		_names[i].modulate = Color(1.0, 0.95, 0.6) if selected else Color(0.85, 0.9, 1.0)
		_descs[i].modulate = Color(0.85, 0.85, 0.85)
	var reroll_sel := _sel == _offers.size()
	_reroll.text = ("> " if reroll_sel else "") + "REROLL   %d CR" % _reroll_price()
	_reroll.modulate = Color(1.0, 0.95, 0.4) if reroll_sel else Color(0.6, 0.6, 0.65)


func _label(pos: Vector2, size: Vector2, font_size: int, align: HorizontalAlignment) -> Label:
	var l := Label.new()
	l.position = pos
	l.size = size
	l.horizontal_alignment = align
	l.add_theme_font_size_override("font_size", font_size)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(l)
	return l
