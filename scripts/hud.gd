class_name Hud
extends CanvasLayer
## Score, lives, credits, wave/NG+, upgrades, Rapid timer bar, boss HP bar
## and centred messages (title, wave banner, game over).

const BAR_WIDTH := 160.0

var _score: Label
var _high: Label
var _lives: Label
var _credits: Label
var _wave: Label
var _upgrades: Label
var _center: Label
var _pause_button: Label
## Touch: "QUIT TO MENU" button shown while paused (Main checks quit_rect()).
var _quit_button: Panel

var _rapid_root: Control
var _rapid_fill: ColorRect
var _boss_root: Control
var _boss_fill: ColorRect
var _boss_label: Label

var _message_id := 0

## Set by Main; the intermission banner reads its countdown.
var wave_manager: WaveManager
const INTER_SIZE := Vector2(320, 78)
var _inter_root: Panel
var _inter_title: Label
var _inter_next: Label
var _inter_count: Label
var _inter_fill: ColorRect
var _inter_y := 0.0
var _inter_tween: Tween


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	var w := Game.VIEW_SIZE.x
	var h := Game.VIEW_SIZE.y - Game.safe_bottom  # bottom edge of the usable area
	var top := Game.safe_top
	_score = _make_label(Vector2(10, top + 6), Vector2(200, 24), 18, HORIZONTAL_ALIGNMENT_LEFT)
	_high = _make_label(Vector2(0, top + 6), Vector2(w, 24), 14, HORIZONTAL_ALIGNMENT_CENTER)
	_lives = _make_label(Vector2(w - 210, top + 6), Vector2(200, 24), 18, HORIZONTAL_ALIGNMENT_RIGHT)
	_credits = _make_label(Vector2(w - 210, top + 28), Vector2(200, 20), 14, HORIZONTAL_ALIGNMENT_RIGHT)
	_wave = _make_label(Vector2(10, h - 26), Vector2(150, 22), 14, HORIZONTAL_ALIGNMENT_LEFT)
	_upgrades = _make_label(Vector2(w - 190, h - 26), Vector2(180, 22), 13, HORIZONTAL_ALIGNMENT_RIGHT)
	_center = _make_label(Vector2(0, (Game.VIEW_SIZE.y - 280.0) / 2.0), Vector2(w, 280), 22, HORIZONTAL_ALIGNMENT_CENTER)
	_center.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	# Touch pause button (Game.pause_rect); main.gd handles the tap.
	_pause_button = _make_label(Game.pause_rect.position + Vector2(10, 4), Vector2(36, 32), 22, HORIZONTAL_ALIGNMENT_CENTER)
	_pause_button.text = "II"
	_pause_button.modulate = Color(0.6, 0.85, 1.0, 0.7)
	_pause_button.visible = false
	_high.modulate = Color(1, 0.85, 0.4)
	_credits.modulate = Color(1, 0.85, 0.3)

	# Rapid timer bar (bottom centre)
	_rapid_root = Control.new()
	_rapid_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rapid_root.position = Vector2((w - BAR_WIDTH) / 2.0, h - 40)
	add_child(_rapid_root)
	var rapid_bg := ColorRect.new()
	rapid_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rapid_bg.color = Color(0.1, 0.15, 0.25, 0.8)
	rapid_bg.size = Vector2(BAR_WIDTH, 8)
	_rapid_root.add_child(rapid_bg)
	_rapid_fill = ColorRect.new()
	_rapid_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rapid_fill.color = Color(0.3, 0.7, 1.0)
	_rapid_fill.size = Vector2(BAR_WIDTH, 8)
	_rapid_root.add_child(_rapid_fill)
	var rapid_label := _make_label(Vector2(0, -16), Vector2(BAR_WIDTH, 16), 11, HORIZONTAL_ALIGNMENT_CENTER)
	rapid_label.text = "RAPID"
	rapid_label.modulate = Color(0.6, 0.85, 1.0)
	rapid_label.reparent(_rapid_root, false)

	# Boss HP bar (top)
	_boss_root = Control.new()
	_boss_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_boss_root.position = Vector2(40, top + 52)
	add_child(_boss_root)
	var boss_bg := ColorRect.new()
	boss_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	boss_bg.color = Color(0.25, 0.05, 0.05, 0.85)
	boss_bg.size = Vector2(w - 80, 10)
	_boss_root.add_child(boss_bg)
	_boss_fill = ColorRect.new()
	_boss_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_boss_fill.color = Color(1.0, 0.3, 0.25)
	_boss_fill.size = Vector2(w - 80, 10)
	_boss_root.add_child(_boss_fill)
	_boss_label = _make_label(Vector2(0, 10), Vector2(w - 80, 18), 12, HORIZONTAL_ALIGNMENT_CENTER)
	_boss_label.reparent(_boss_root, false)

	_build_intermission(w)
	_build_quit_button(w, h)

	Game.score_changed.connect(func(v: int) -> void: _score.text = "%07d" % v)
	Game.high_score_changed.connect(func(v: int) -> void: _high.text = "HI %07d" % v)
	Game.lives_changed.connect(func(v: int) -> void: _lives.text = "SHIPS %d" % v)
	Game.credits_changed.connect(func(v: int) -> void: _credits.text = "CR %d" % v)
	Game.wave_changed.connect(func(_v: int) -> void: _update_wave())
	Game.loop_changed.connect(func(_v: int) -> void: _update_wave())
	Game.upgrades_changed.connect(_update_upgrades)
	_score.text = "%07d" % Game.score
	_high.text = "HI %07d" % Game.high_score
	_rapid_root.visible = false
	_boss_root.visible = false


func _process(_delta: float) -> void:
	var player := get_tree().get_first_node_in_group("player") as Player
	var rapid := player.rapid_ratio() if player else 0.0
	_rapid_root.visible = rapid > 0.0
	if rapid > 0.0:
		_rapid_fill.size.x = BAR_WIDTH * rapid
		# Blink during the last 2 seconds.
		_rapid_fill.modulate.a = 0.35 if rapid < 0.2 and fmod(Time.get_ticks_msec() / 1000.0, 0.25) < 0.12 else 1.0

	if _inter_root.visible and wave_manager:
		var r := wave_manager.intermission_ratio()
		if r <= 0.0:
			_hide_intermission()
		else:
			_inter_fill.size.x = (INTER_SIZE.x - 24.0) * r
			_inter_count.text = str(ceili(wave_manager.intermission_seconds_left()))

	var boss := get_tree().get_first_node_in_group("boss") as Boss
	_boss_root.visible = boss != null and not boss.is_queued_for_deletion()
	if _boss_root.visible:
		_boss_fill.size.x = (Game.VIEW_SIZE.x - 80) * boss.hp_ratio()
		_boss_label.text = "BOSS  TIER %d" % boss.tier


## Banner under the top HUD row: "WAVE 5 CLEARED / NEXT WAVE 6" with a countdown bar.
func show_intermission(next_wave: int, is_boss: bool, _duration: float, cleared: int) -> void:
	_inter_title.text = "WAVE %d CLEARED" % cleared if cleared > 0 else "GET READY"
	_inter_next.text = "NEXT:  WAVE %d" % next_wave + ("   -   BOSS!" if is_boss else "")
	var accent := Color(1.0, 0.35, 0.3) if is_boss else Color(0.4, 0.85, 1.0)
	_inter_next.modulate = accent
	_inter_fill.color = accent
	_inter_root.visible = true
	_slide_intermission(_inter_y)


func _hide_intermission() -> void:
	_slide_intermission(-INTER_SIZE.y - 10.0, true)


func _slide_intermission(y: float, hide_after: bool = false) -> void:
	if _inter_tween:
		_inter_tween.kill()
	_inter_tween = create_tween().set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_inter_tween.tween_property(_inter_root, "position:y", y, 0.35)
	if hide_after:
		_inter_tween.tween_callback(func() -> void: _inter_root.visible = false)


func _build_intermission(w: float) -> void:
	_inter_y = Game.safe_top + 54.0
	_inter_root = Panel.new()
	_inter_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_inter_root.size = INTER_SIZE
	_inter_root.position = Vector2((w - INTER_SIZE.x) / 2.0, -INTER_SIZE.y - 10.0)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.03, 0.05, 0.12, 0.85)
	sb.border_color = Color(0.35, 0.85, 1.0, 0.8)
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(8)
	_inter_root.add_theme_stylebox_override("panel", sb)
	_inter_root.visible = false
	add_child(_inter_root)
	_inter_title = _make_label(Vector2(14, 8), Vector2(240, 22), 16, HORIZONTAL_ALIGNMENT_LEFT)
	_inter_title.modulate = Color(0.6, 1.0, 0.65)
	_inter_title.reparent(_inter_root, false)
	_inter_next = _make_label(Vector2(14, 32), Vector2(240, 22), 18, HORIZONTAL_ALIGNMENT_LEFT)
	_inter_next.reparent(_inter_root, false)
	_inter_count = _make_label(Vector2(INTER_SIZE.x - 70, 6), Vector2(56, 48), 38, HORIZONTAL_ALIGNMENT_RIGHT)
	_inter_count.modulate = Color(1.0, 0.95, 0.6)
	_inter_count.reparent(_inter_root, false)
	var bar_bg := ColorRect.new()
	bar_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar_bg.color = Color(0.1, 0.15, 0.25)
	bar_bg.position = Vector2(12, INTER_SIZE.y - 16)
	bar_bg.size = Vector2(INTER_SIZE.x - 24.0, 6)
	_inter_root.add_child(bar_bg)
	_inter_fill = ColorRect.new()
	_inter_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_inter_fill.position = bar_bg.position
	_inter_fill.size = bar_bg.size
	_inter_root.add_child(_inter_fill)


func _build_quit_button(w: float, bottom: float) -> void:
	_quit_button = Panel.new()
	_quit_button.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_quit_button.size = Vector2(220, 50)
	_quit_button.position = Vector2((w - 220.0) / 2.0, bottom - 130.0)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.15, 0.04, 0.06, 0.9)
	sb.border_color = Color(1.0, 0.4, 0.4)
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(6)
	_quit_button.add_theme_stylebox_override("panel", sb)
	_quit_button.visible = false
	add_child(_quit_button)
	var l := _make_label(Vector2.ZERO, _quit_button.size, 18, HORIZONTAL_ALIGNMENT_CENTER)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.text = "QUIT TO MENU"
	l.modulate = Color(1.0, 0.75, 0.75)
	l.reparent(_quit_button, false)


func set_quit_button_visible(on: bool) -> void:
	_quit_button.visible = on and Game.touch_ui


func quit_rect() -> Rect2:
	return _quit_button.get_rect() if _quit_button.visible else Rect2()


func hide_intermission_now() -> void:
	if _inter_tween:
		_inter_tween.kill()
	_inter_root.visible = false
	_inter_root.position.y = -INTER_SIZE.y - 10.0


func show_message(text: String, duration: float = 0.0, font_size: int = 22) -> void:
	_message_id += 1
	var id := _message_id
	_center.text = text
	_center.add_theme_font_size_override("font_size", font_size)
	if duration > 0.0:
		await get_tree().create_timer(duration).timeout
		if id == _message_id:
			_center.text = ""


func set_gameplay_labels_visible(on: bool) -> void:
	for l in [_score, _high, _lives, _credits, _wave, _upgrades]:
		l.visible = on
	_pause_button.visible = on and Game.touch_ui


func _update_wave() -> void:
	_wave.text = ("DAILY  " if Game.daily else "") + "WAVE %d/%d" % [Game.wave, Game.MAX_WAVE]
	if Game.loop > 0:
		_wave.text += "  NG+%d" % Game.loop


func _update_upgrades() -> void:
	var t := "PWR %d  DMG %d  ROF %d" % [Game.weapon_level, Game.damage_level, Game.fire_rate_level]
	if Game.shield > 0:
		t += "  SH %d" % Game.shield
	_upgrades.text = t


func _make_label(pos: Vector2, size: Vector2, font_size: int, align: HorizontalAlignment) -> Label:
	var l := Label.new()
	l.position = pos
	l.size = size
	l.horizontal_alignment = align
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	l.add_theme_constant_override("outline_size", 5)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(l)
	return l
