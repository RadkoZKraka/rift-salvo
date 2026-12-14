extends Node2D
## Root of the game: builds the scene tree, runs title / playing / shop / game-over flow.
##
## Command-line options (after `--`):
##   --autoplay       start at once with an auto-firing ship; shops auto-buy (for testing)
##   --wave=N         start at wave N (e.g. --wave=10 for the first boss)
##   --skip-title     skip the title screen
##   --shop           open the shop right after starting (with --credits=N to test buying)

enum Mode { TITLE, PLAYING, DRAFT, SHOP, GAME_OVER }

const TITLE_TEXT := "R I F T   S A L V O\n\n\nENTER - start\n\nArrows / WASD - move\nSPACE - fire\nP / ESC - pause\nF11 / Alt+Enter - fullscreen"

var mode: Mode = Mode.TITLE
var world: Node2D
var wave_manager: WaveManager
var hud: Hud
var shop: Shop
var draft: PerkDraft
var camera: Camera2D

var _shake := 0.0
var _input_lock := 0.0
var _autoplay := false
var _start_wave := 1
var _debug_shop := false
var _debug_credits := 0
var _after_draft: Callable


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	for arg in OS.get_cmdline_user_args():
		if arg == "--autoplay":
			_autoplay = true
		elif arg.begins_with("--wave="):
			_start_wave = clampi(arg.trim_prefix("--wave=").to_int(), 1, Game.MAX_WAVE)
		elif arg == "--shop":
			_debug_shop = true
		elif arg.begins_with("--credits="):
			_debug_credits = arg.trim_prefix("--credits=").to_int()

	add_child(Starfield.new())

	world = Node2D.new()
	world.name = "World"
	world.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(world)
	Game.world = world

	wave_manager = WaveManager.new()
	wave_manager.name = "WaveManager"
	wave_manager.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(wave_manager)

	camera = Camera2D.new()
	camera.anchor_mode = Camera2D.ANCHOR_MODE_FIXED_TOP_LEFT
	add_child(camera)
	camera.make_current()

	hud = Hud.new()
	add_child(hud)
	shop = Shop.new()
	add_child(shop)
	draft = PerkDraft.new()
	add_child(draft)

	wave_manager.wave_started.connect(_on_wave_started)
	wave_manager.shop_requested.connect(_on_checkpoint)
	shop.closed.connect(_on_shop_closed)
	draft.picked.connect(func(_id: String) -> void: _after_draft.call())
	Game.shake_requested.connect(func(s: float) -> void: _shake = maxf(_shake, s))

	if _debug_shop:
		_start_game(false)
		Game.add_credits(_debug_credits)
		_open_shop()
	elif _autoplay or "--skip-title" in OS.get_cmdline_user_args():
		_start_game()
	else:
		_show_title()


func _process(delta: float) -> void:
	_input_lock -= delta
	if _shake > 0.0:
		camera.offset = Vector2(randf_range(-1, 1), randf_range(-1, 1)) * _shake
		_shake = move_toward(_shake, 0.0, 40.0 * delta)
	else:
		camera.offset = Vector2.ZERO


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("fullscreen"):
		Game.toggle_fullscreen()
		get_viewport().set_input_as_handled()
	elif mode == Mode.PLAYING and event.is_action_pressed("pause"):
		_toggle_pause()
	elif (mode == Mode.TITLE or mode == Mode.GAME_OVER) and _input_lock <= 0.0 \
			and event.is_action_pressed("start"):
		_start_game()


func _show_title() -> void:
	mode = Mode.TITLE
	hud.set_gameplay_labels_visible(false)
	hud.show_message(TITLE_TEXT, 0.0, 20)


## with_draft: open the starting perk draft before wave 1 (normal runs).
func _start_game(with_draft: bool = true) -> void:
	get_tree().paused = false
	for child in world.get_children():
		child.queue_free()
	Game.reset()
	Game.set_wave(_start_wave - 1)
	hud.set_gameplay_labels_visible(true)
	hud.show_message("")

	var player := Player.new()
	player.position = Vector2(Game.VIEW_SIZE.x / 2.0, Game.VIEW_SIZE.y - 60.0)
	player.autopilot = _autoplay
	player.destroyed.connect(_on_player_destroyed)
	world.add_child(player)

	if with_draft:
		_open_draft(_begin_waves)
	else:
		wave_manager.reset()
		wave_manager.active = true
		mode = Mode.PLAYING


func _begin_waves() -> void:
	get_tree().paused = false
	mode = Mode.PLAYING
	wave_manager.start()


func _open_draft(then: Callable) -> void:
	mode = Mode.DRAFT
	get_tree().paused = true
	_after_draft = then
	if _autoplay:
		draft.auto_pick.call_deferred()
	else:
		draft.open()


## Every Game.SHOP_EVERY waves: perk draft, then the shop.
func _on_checkpoint() -> void:
	get_tree().paused = true
	# Remove leftover bullets so resuming is safe.
	for node in get_tree().get_nodes_in_group("bullets"):
		node.queue_free()
	_open_draft(_open_shop)


func _on_wave_started(n: int, is_boss: bool) -> void:
	var text := "WAVE %d" % n
	if n == 1 and Game.loop > 0:
		text = "NEW GAME+ %d\n\n%s" % [Game.loop, text]
	if is_boss:
		text += "\n\nWARNING: BOSS"
	hud.show_message(text, 2.0 if is_boss or Game.loop > 0 and n == 1 else 1.6, 30)


func _open_shop() -> void:
	mode = Mode.SHOP
	get_tree().paused = true
	if _autoplay:
		shop.auto_buy_and_close.call_deferred()
	else:
		shop.open()


func _on_shop_closed() -> void:
	get_tree().paused = false
	if mode == Mode.SHOP:
		mode = Mode.PLAYING
	wave_manager.continue_after_shop()


func _toggle_pause() -> void:
	var tree := get_tree()
	tree.paused = not tree.paused
	hud.show_message("PAUSED\n\n" + Game.perk_summary() if tree.paused else "", 0.0, 20)


func _on_player_destroyed() -> void:
	mode = Mode.GAME_OVER
	_input_lock = 1.5
	Game.save_high_score()
	await get_tree().create_timer(1.5).timeout
	if mode == Mode.GAME_OVER:
		var reached := "Wave %d" % Game.wave
		if Game.loop > 0:
			reached += "  (NG+%d)" % Game.loop
		hud.show_message("GAME OVER\n\nScore %d\n%s\nBest %d\n\nENTER - play again" % [Game.score, reached, Game.high_score], 0.0, 24)
