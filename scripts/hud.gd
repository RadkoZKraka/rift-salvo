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

var _rapid_root: Control
var _rapid_fill: ColorRect
var _boss_root: Control
var _boss_fill: ColorRect
var _boss_label: Label

var _message_id := 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	var w := Game.VIEW_SIZE.x
	var h := Game.VIEW_SIZE.y
	_score = _make_label(Vector2(10, 6), Vector2(200, 24), 18, HORIZONTAL_ALIGNMENT_LEFT)
	_high = _make_label(Vector2(0, 6), Vector2(w, 24), 14, HORIZONTAL_ALIGNMENT_CENTER)
	_lives = _make_label(Vector2(w - 210, 6), Vector2(200, 24), 18, HORIZONTAL_ALIGNMENT_RIGHT)
	_credits = _make_label(Vector2(w - 210, 28), Vector2(200, 20), 14, HORIZONTAL_ALIGNMENT_RIGHT)
	_wave = _make_label(Vector2(10, h - 26), Vector2(150, 22), 14, HORIZONTAL_ALIGNMENT_LEFT)
	_upgrades = _make_label(Vector2(w - 190, h - 26), Vector2(180, 22), 13, HORIZONTAL_ALIGNMENT_RIGHT)
	_center = _make_label(Vector2(0, 180), Vector2(w, 280), 22, HORIZONTAL_ALIGNMENT_CENTER)
	_center.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_high.modulate = Color(1, 0.85, 0.4)
	_credits.modulate = Color(1, 0.85, 0.3)

	# Rapid timer bar (bottom centre)
	_rapid_root = Control.new()
	_rapid_root.position = Vector2((w - BAR_WIDTH) / 2.0, h - 40)
	add_child(_rapid_root)
	var rapid_bg := ColorRect.new()
	rapid_bg.color = Color(0.1, 0.15, 0.25, 0.8)
	rapid_bg.size = Vector2(BAR_WIDTH, 8)
	_rapid_root.add_child(rapid_bg)
	_rapid_fill = ColorRect.new()
	_rapid_fill.color = Color(0.3, 0.7, 1.0)
	_rapid_fill.size = Vector2(BAR_WIDTH, 8)
	_rapid_root.add_child(_rapid_fill)
	var rapid_label := _make_label(Vector2(0, -16), Vector2(BAR_WIDTH, 16), 11, HORIZONTAL_ALIGNMENT_CENTER)
	rapid_label.text = "RAPID"
	rapid_label.modulate = Color(0.6, 0.85, 1.0)
	rapid_label.reparent(_rapid_root, false)

	# Boss HP bar (top)
	_boss_root = Control.new()
	_boss_root.position = Vector2(40, 52)
	add_child(_boss_root)
	var boss_bg := ColorRect.new()
	boss_bg.color = Color(0.25, 0.05, 0.05, 0.85)
	boss_bg.size = Vector2(w - 80, 10)
	_boss_root.add_child(boss_bg)
	_boss_fill = ColorRect.new()
	_boss_fill.color = Color(1.0, 0.3, 0.25)
	_boss_fill.size = Vector2(w - 80, 10)
	_boss_root.add_child(_boss_fill)
	_boss_label = _make_label(Vector2(0, 10), Vector2(w - 80, 18), 12, HORIZONTAL_ALIGNMENT_CENTER)
	_boss_label.reparent(_boss_root, false)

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

	var boss := get_tree().get_first_node_in_group("boss") as Boss
	_boss_root.visible = boss != null and not boss.is_queued_for_deletion()
	if _boss_root.visible:
		_boss_fill.size.x = (Game.VIEW_SIZE.x - 80) * boss.hp_ratio()
		_boss_label.text = "BOSS  TIER %d" % boss.tier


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
	for l in [_lives, _credits, _wave, _upgrades]:
		l.visible = on


func _update_wave() -> void:
	_wave.text = "WAVE %d/%d" % [Game.wave, Game.MAX_WAVE]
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
