class_name MainMenu
extends CanvasLayer
## Title menu: CONTINUE (newest save), PLAY (pick one of Game.SLOT_COUNT slots:
## saved = resume; empty = NEW RUN screen with SEED / START / BACK) and DAILY RUN
## (fixed seed, no saving). The SEED row (slot and new-run screens) sets the seed
## of the next new run.
## Keyboard/gamepad: up/down + start/fire, ESC = back. Touch: tap a row.

signal slot_chosen(slot: int)  # resume if the slot has a save, else a new run
signal daily_chosen

enum Screen { ROOT, SLOTS, NEW_RUN }

const ROW_Y := 222.0
const ROW_H := 58.0
const ROW_X := 60.0
const ROW_W := 360.0

var _screen := Screen.ROOT
var _items: Array[Dictionary] = []  # {id, text, sub, enabled}
var _sel := 0
var _rows: Array[Panel] = []
var _row_styles: Array[StyleBoxFlat] = []
var _row_text: Array[Label] = []
var _row_sub: Array[Label] = []
## "DEL" button at the right end of a saved slot's row.
var _row_del: Array[Label] = []
## Slot waiting for a second DEL tap to be erased (-1 = none).
var _confirm_delete := -1
const DEL_W := 64.0
var _subtitle: Label
var _hint: Label
var _lock := 0.0
var _open := false
## "< BACK" button in the top-left corner of the slot screen (layer coordinates).
var _back_btn: Panel
var _seed_edit: LineEdit
## Slot the NEW RUN screen will start in.
var _new_slot := -1


func _ready() -> void:
	layer = 12
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	var title := _label(Vector2(0, 110), Vector2(Game.BASE_SIZE.x, 50), 40, HORIZONTAL_ALIGNMENT_CENTER)
	title.text = "R I F T   S A L V O"
	title.modulate = Color(0.45, 0.9, 1.0)
	_subtitle = _label(Vector2(0, 170), Vector2(Game.BASE_SIZE.x, 26), 16, HORIZONTAL_ALIGNMENT_CENTER)
	_subtitle.modulate = Color(1.0, 0.85, 0.4)

	for i in 5:
		var row := Panel.new()
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.position = Vector2(ROW_X, ROW_Y + i * ROW_H)
		row.size = Vector2(ROW_W, ROW_H - 10.0)
		var sb := StyleBoxFlat.new()
		sb.set_border_width_all(2)
		sb.set_corner_radius_all(6)
		row.add_theme_stylebox_override("panel", sb)
		add_child(row)
		_rows.append(row)
		_row_styles.append(sb)
		_row_text.append(_label(row.position + Vector2(16, 4), Vector2(ROW_W - 32, 24), 20, HORIZONTAL_ALIGNMENT_LEFT))
		_row_sub.append(_label(row.position + Vector2(16, 26), Vector2(ROW_W - 32, 18), 13, HORIZONTAL_ALIGNMENT_LEFT))
		var del := _label(row.position + Vector2(ROW_W - DEL_W, 0), Vector2(DEL_W - 8, ROW_H - 10.0), 15, HORIZONTAL_ALIGNMENT_CENTER)
		del.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		del.text = "DEL"
		_row_del.append(del)

	_back_btn = Panel.new()
	_back_btn.mouse_filter = Control.MOUSE_FILTER_IGNORE

	_back_btn.size = Vector2(110, 44)
	var bsb := StyleBoxFlat.new()
	bsb.bg_color = Color(0.04, 0.06, 0.13, 0.85)
	bsb.border_color = Color(0.45, 0.85, 1.0)
	bsb.set_border_width_all(2)
	bsb.set_corner_radius_all(6)
	_back_btn.add_theme_stylebox_override("panel", bsb)
	add_child(_back_btn)
	var bl := _label(Vector2.ZERO, _back_btn.size, 18, HORIZONTAL_ALIGNMENT_CENTER)
	bl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	bl.text = "<  BACK"
	bl.modulate = Color(0.7, 0.92, 1.0)
	bl.reparent(_back_btn, false)
	_back_btn.visible = false

	_hint = _label(Vector2(0, 522), Vector2(Game.BASE_SIZE.x, 80), 13, HORIZONTAL_ALIGNMENT_CENTER)
	_hint.modulate = Color(0.65, 0.65, 0.72)

	# Seed entry (slot screen): a LineEdit over the SEED row; numbers or words.
	_seed_edit = LineEdit.new()
	_seed_edit.position = Vector2(ROW_X + 4, ROW_Y + 4)
	_seed_edit.size = Vector2(ROW_W - 8, ROW_H - 18)
	_seed_edit.placeholder_text = "number or word (empty = random)"
	var edit_bg := StyleBoxFlat.new()  # opaque: covers the row's own text while typing
	edit_bg.bg_color = Color(0.05, 0.06, 0.12)
	edit_bg.border_color = Color(1.0, 0.85, 0.4)
	edit_bg.set_border_width_all(2)
	edit_bg.set_corner_radius_all(6)
	edit_bg.content_margin_left = 12
	_seed_edit.add_theme_stylebox_override("normal", edit_bg)
	_seed_edit.add_theme_stylebox_override("focus", edit_bg)
	_seed_edit.max_length = 24
	_seed_edit.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_DEFAULT
	_seed_edit.add_theme_font_size_override("font_size", 18)
	_seed_edit.visible = false
	_seed_edit.text_submitted.connect(func(_t: String) -> void: _finish_seed_edit())
	add_child(_seed_edit)
	_relayout()
	Game.layout_changed.connect(_relayout)


## Scales/centres the 480x640 layout; BACK sits in the screen's top-left corner.
func _relayout() -> void:
	Game.fit_menu_layer(self)
	var corner := Game.to_menu(Vector2(Game.safe_left, Game.safe_top))
	_back_btn.position = Vector2(maxf(14.0, corner.x + 14.0), corner.y + 14.0)


func open() -> void:
	_open = true
	visible = true
	_lock = 0.3
	_show_root()


func close() -> void:
	_open = false
	visible = false


func _process(delta: float) -> void:
	_lock -= delta


func _show_root() -> void:
	_screen = Screen.ROOT
	_back_btn.visible = false
	_items.clear()
	var recent := Game.most_recent_slot()
	if recent >= 0:
		_items.append({"id": "continue", "text": "CONTINUE", "sub": _slot_summary(recent), "slot": recent})
	_items.append({"id": "play", "text": "PLAY", "sub": "Choose a save slot and a seed"})
	var best := ("Seed %d for everyone" % Game.DAILY_SEED + ("  -  best %d" % Game.daily_best if Game.daily_best > 0 else ""))
	_items.append({"id": "daily", "text": "DAILY RUN", "sub": best})
	_subtitle.text = "HI %07d" % Game.high_score
	_hint.text = ("TAP to choose" if Game.touch_ui
			else "UP / DOWN - select    ENTER - choose\n\nArrows / WASD - move    SPACE - fire\nP / ESC - pause    F11 - fullscreen")
	_sel = 0
	_refresh()


func _show_slots() -> void:
	_screen = Screen.SLOTS
	_back_btn.visible = true
	_confirm_delete = -1
	_items.clear()
	_items.append(_seed_item())
	for i in Game.SLOT_COUNT:
		var info := Game.slot_info(i)
		var sub := "Empty - start a new run" if info.is_empty() else _slot_summary(i)
		_items.append({"id": "slot", "slot": i, "text": "SLOT %d" % (i + 1), "sub": sub, "saved": not info.is_empty()})
	_items.append({"id": "back", "text": "<  BACK", "sub": "Return to the main menu"})
	_subtitle.text = "CHOOSE A SLOT"
	_hint.text = ("Saved runs resume at the start of their wave.\nA run's save is erased when it ends."
			+ ("\nDEL erases a save." if Game.touch_ui else "\n\nESC - back    DEL / X - erase save"))
	_sel = 0
	_refresh()


func _seed_item() -> Dictionary:
	return {"id": "seed", "text": "SEED:  " + (str(Game.pending_seed) if Game.pending_seed >= 0 else "RANDOM"),
		"sub": "Tap to type a number or a word (empty = random)"}


## An empty slot was chosen: confirm the seed, then START (or go BACK).
func _show_new_run(slot: int) -> void:
	_screen = Screen.NEW_RUN
	_new_slot = slot
	_back_btn.visible = true
	_confirm_delete = -1
	_items.clear()
	_items.append(_seed_item())
	_items.append({"id": "start", "text": "START", "sub": "New run in slot %d" % (slot + 1)})
	_items.append({"id": "back_slots", "text": "<  BACK", "sub": "Choose another slot"})
	_subtitle.text = "NEW RUN  -  SLOT %d" % (slot + 1)
	_hint.text = "The seed decides drafts, drops and waves." + ("" if Game.touch_ui else "\n\nESC - back")
	_sel = 1
	_refresh()


func _slot_summary(i: int) -> String:
	var info := Game.slot_info(i)
	if info.is_empty():
		return ""
	var t := "Slot %d  -  Wave %d" % [i + 1, info.wave]
	if info.loop > 0:
		t += " NG+%d" % info.loop
	t += "  -  %d pts" % info.score
	if info.seed >= 0:
		t += "  -  seed %d" % info.seed
	return t


func _activate(i: int) -> void:
	var item := _items[i]
	Sfx.play("select", 0.0)
	match item.id:
		"continue":
			close()
			slot_chosen.emit(item.slot)
		"slot":
			if item.get("saved", false):
				close()
				slot_chosen.emit(item.slot)
			else:
				_show_new_run(item.slot)
		"start":
			close()
			slot_chosen.emit(_new_slot)
		"back_slots":
			_show_slots()
		"play":
			_show_slots()
		"seed":
			_seed_edit.text = str(Game.pending_seed) if Game.pending_seed >= 0 else ""
			_seed_edit.visible = true
			_seed_edit.grab_focus()
			_seed_edit.edit()
		"daily":
			close()
			daily_chosen.emit()
		"back":
			_show_root()


func _unhandled_input(event: InputEvent) -> void:
	if not _open or _lock > 0.0:
		return
	if _seed_edit.visible:
		# Typing goes to the LineEdit; a tap anywhere else confirms it.
		if event is InputEventScreenTouch and (event as InputEventScreenTouch).pressed:
			_finish_seed_edit()
			get_viewport().set_input_as_handled()
		return
	if event is InputEventScreenTouch:
		var t := event as InputEventScreenTouch
		if t.pressed:
			var p := Game.to_menu(t.position)
			if _back_btn.visible and _back_btn.get_rect().grow(8.0).has_point(p):
				_go_back()
				get_viewport().set_input_as_handled()
				return
			for i in _items.size():
				if _rows[i].get_rect().has_point(p) and _can_delete(i) and p.x >= _rows[i].position.x + ROW_W - DEL_W:
					_sel = i
					_delete_pressed(i)
					break
				if _rows[i].get_rect().has_point(p):
					_confirm_delete = -1
					_sel = i
					_refresh()
					_activate(i)
					break
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("move_up"):
		_sel = wrapi(_sel - 1, 0, _items.size())
		Sfx.play("click")
		_refresh()
	elif event.is_action_pressed("move_down"):
		_sel = wrapi(_sel + 1, 0, _items.size())
		Sfx.play("click")
		_refresh()
	elif event.is_action_pressed("start") or event.is_action_pressed("shoot"):
		_activate(_sel)
	elif event is InputEventKey and (event as InputEventKey).pressed and not (event as InputEventKey).echo \
			and (event as InputEventKey).physical_keycode in [KEY_DELETE, KEY_BACKSPACE, KEY_X] and _can_delete(_sel):
		_delete_pressed(_sel)
	elif (event.is_action_pressed("pause") or event.is_action_pressed("ui_cancel")) and _screen != Screen.ROOT:
		_go_back()
	else:
		return
	get_viewport().set_input_as_handled()


func _finish_seed_edit() -> void:
	if not _seed_edit.visible:
		return
	var t := _seed_edit.text.strip_edges()
	Game.pending_seed = DetRng.seed_from_text(t) if t != "" else -1
	_seed_edit.release_focus()
	_seed_edit.visible = false
	Sfx.play("select", 0.0)
	if _screen == Screen.NEW_RUN:
		_show_new_run(_new_slot)
	else:
		_show_slots()


func _go_back() -> void:
	Sfx.play("select", 0.0)
	if _screen == Screen.NEW_RUN:
		_show_slots()
	else:
		_show_root()


func _can_delete(i: int) -> bool:
	return _screen == Screen.SLOTS and i < _items.size() and _items[i].get("saved", false)


## First press asks for confirmation, the second erases the slot.
func _delete_pressed(i: int) -> void:
	var slot: int = _items[i].slot
	if _confirm_delete == slot:
		Game.delete_slot(slot)
		Sfx.play("explode", 0.0)
		_show_slots()
		_sel = i
		_refresh()
	else:
		_confirm_delete = slot
		Sfx.play("error", 0.0)
		_refresh()


func _refresh() -> void:
	for i in _rows.size():
		var has := i < _items.size()
		_rows[i].visible = has
		_row_text[i].visible = has
		_row_sub[i].visible = has
		_row_del[i].visible = has and _can_delete(i)
		if not has:
			continue
		var confirming: bool = _items[i].get("slot", -2) == _confirm_delete and _can_delete(i)
		_row_del[i].text = "SURE?" if confirming else "DEL"
		_row_del[i].modulate = Color(1.0, 0.3, 0.3) if confirming else Color(1.0, 0.5, 0.5, 0.85)
		var selected := i == _sel
		_row_text[i].text = _items[i].text
		_row_sub[i].text = _items[i].sub
		_row_styles[i].bg_color = Color(0.12, 0.1, 0.04, 0.9) if selected else Color(0.04, 0.06, 0.13, 0.85)
		_row_styles[i].border_color = Color(1.0, 0.85, 0.3) if selected else Color(0.3, 0.45, 0.7)
		_row_text[i].modulate = Color(1.0, 0.95, 0.6) if selected else Color(0.88, 0.92, 1.0)
		_row_sub[i].modulate = Color(0.75, 0.78, 0.85)
		if confirming:
			_row_sub[i].text = "Tap SURE? to erase this save" if Game.touch_ui else "Press DEL / X again to erase"
			_row_sub[i].modulate = Color(1.0, 0.45, 0.45)


func _label(pos: Vector2, size: Vector2, font_size: int, align: HorizontalAlignment) -> Label:
	var l := Label.new()
	l.position = pos
	l.size = size
	l.horizontal_alignment = align
	l.add_theme_font_size_override("font_size", font_size)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(l)
	return l
