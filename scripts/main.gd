extends Node2D
## Root of the game: builds the scene tree, runs menu / playing / shop / game-over flow.
##
## Command-line options (after `--`):
##   --autoplay       start at once with an auto-firing ship; shops auto-buy (for testing)
##   --wave=N         start at wave N (e.g. --wave=10 for the first boss)
##   --skip-title     skip the menu (new run, no save slot)
##   --daily          start the daily run straight away
##   --shop           open the shop right after starting (with --credits=N to test buying)
##   --phone          desktop window shaped like an iPhone (tall playfield preview)
##   --touch-ui       show touch hints and the pause button on desktop (mouse acts as touch)

enum Mode { TITLE, PLAYING, DRAFT, SHOP, GAME_OVER }


var mode: Mode = Mode.TITLE
var world: Node2D
var wave_manager: WaveManager
var hud: Hud
var shop: Shop
var draft: PerkDraft
var menu: MainMenu
var pause_menu: PauseMenu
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
	menu = MainMenu.new()
	add_child(menu)
	pause_menu = PauseMenu.new()
	pause_menu.shop = shop
	add_child(pause_menu)
	pause_menu.resume_requested.connect(_toggle_pause)
	pause_menu.quit_requested.connect(_quit_to_menu)
	pause_menu.restart_requested.connect(_restart_run)
	hud.wave_manager = wave_manager

	wave_manager.wave_started.connect(_on_wave_started)
	wave_manager.intermission_started.connect(hud.show_intermission)
	wave_manager.sweep.connect(func() -> void:
		hud.show_message("CLEAN SWEEP!\nsquadron down before it formed up", 1.4, 26)
		Sfx.play("extra_life", 0.0))
	wave_manager.intermission_started.connect(func(_n: int, _b: bool, _d: float, _c: int) -> void: Game.save_run())
	menu.slot_chosen.connect(func(i: int) -> void: _start_game(true, i))
	menu.daily_chosen.connect(func() -> void: _start_game(true, -1, true))
	wave_manager.shop_requested.connect(_on_checkpoint)
	shop.closed.connect(_on_shop_closed)
	draft.picked.connect(func(_id: String) -> void: _after_draft.call())
	Game.shake_requested.connect(func(s: float) -> void: _shake = maxf(_shake, s))

	if _debug_shop:
		_start_game(false)
		Game.add_credits(_debug_credits)
		_open_shop()
	elif "--daily" in OS.get_cmdline_user_args():
		_start_game(true, -1, true)
	elif _autoplay or "--skip-title" in OS.get_cmdline_user_args():
		_start_game()
	else:
		_show_menu()


func _process(delta: float) -> void:
	_input_lock -= delta
	if _shake > 0.0:
		camera.offset = Vector2(Game.fx.randf_range(-1, 1), Game.fx.randf_range(-1, 1)) * _shake
		_shake = move_toward(_shake, 0.0, 40.0 * delta)
	else:
		camera.offset = Vector2.ZERO


func _unhandled_input(event: InputEvent) -> void:
	var tap := event is InputEventScreenTouch and (event as InputEventScreenTouch).pressed
	if tap:
		var pos := (event as InputEventScreenTouch).position
		if mode == Mode.PLAYING and not get_tree().paused and Game.pause_rect.has_point(pos):
			_toggle_pause()  # pause button; the pause menu handles taps while paused
		elif mode == Mode.GAME_OVER and _input_lock <= 0.0:
			_show_menu()
		return
	if event.is_action_pressed("fullscreen"):
		Game.toggle_fullscreen()
		get_viewport().set_input_as_handled()
	elif mode == Mode.PLAYING and get_tree().paused and event is InputEventKey \
			and (event as InputEventKey).pressed and (event as InputEventKey).physical_keycode == KEY_Q:
		_quit_to_menu()
	elif mode == Mode.PLAYING and event.is_action_pressed("pause"):
		_toggle_pause()
	elif mode == Mode.GAME_OVER and _input_lock <= 0.0 and event.is_action_pressed("start"):
		_show_menu()


func _show_menu() -> void:
	mode = Mode.TITLE
	get_tree().paused = false
	wave_manager.reset()
	for child in world.get_children():
		child.queue_free()
	hud.set_gameplay_labels_visible(false)
	hud.hide_intermission_now()
	hud.show_message("")
	menu.open()


## Leaves a paused run; its slot keeps the autosave from the start of this wave.
func _quit_to_menu() -> void:
	Game.save_high_score()
	pause_menu.close()
	_show_menu()


## Pause > RESTART: throws this run away and starts a new one in the same slot
## with a new random seed (the daily run restarts as the daily run).
func _restart_run() -> void:
	Game.save_high_score()
	pause_menu.close()
	var slot := Game.slot
	var daily := Game.daily
	if slot >= 0:
		Game.delete_slot(slot)
	Game.pending_seed = -1
	_start_game(true, -1 if daily else slot, daily)


## with_draft: open the starting perk draft before wave 1 (new runs).
## save_slot: resume that slot if it has a save, else start a new run saved there.
## daily: fixed-seed run without saving.
func _start_game(with_draft: bool = true, save_slot: int = -1, daily: bool = false) -> void:
	get_tree().paused = false
	menu.close()
	hud.hide_intermission_now()
	for child in world.get_children():
		child.queue_free()
	Game.reset()
	# Every gameplay roll is keyed by Game.run_seed (DetRng); the global RNG is unused.
	if daily:
		Game.daily = true
		Game.run_seed = Game.DAILY_SEED
	elif Game.pending_seed >= 0:
		Game.run_seed = Game.pending_seed
	else:
		Game.run_seed = DetRng.random_seed()
	Game.pending_seed = -1
	var resumed := save_slot >= 0 and Game.load_run(save_slot)
	if not resumed:
		Game.slot = save_slot
		Game.set_wave(_start_wave - 1)
	hud.set_gameplay_labels_visible(true)
	hud.show_message("")
	if resumed:
		with_draft = false  # perks come from the save

	var player := Player.new()
	player.position = Vector2(Game.VIEW_SIZE.x / 2.0, Game.VIEW_SIZE.y - 60.0 - Game.safe_bottom)
	player.autopilot = _autoplay
	player.destroyed.connect(_on_player_destroyed)
	world.add_child(player)

	if with_draft:
		_open_draft(_begin_waves)
	elif resumed:
		_begin_waves()
	else:
		wave_manager.reset()
		wave_manager.active = true
		mode = Mode.PLAYING


func _begin_waves() -> void:
	get_tree().paused = false
	mode = Mode.PLAYING
	wave_manager.start()


## artifacts: boss loot (pick a MAJOR artifact) instead of a perk.
func _open_draft(then: Callable, artifacts: bool = false) -> void:
	mode = Mode.DRAFT
	get_tree().paused = true
	_after_draft = then
	if _autoplay:
		draft.auto_pick.call_deferred(artifacts)
	elif artifacts:
		draft.open_artifacts()
	else:
		draft.open()


## Every Game.SHOP_EVERY waves: perk draft, then the shop. After a boss: artifact first.
func _on_checkpoint() -> void:
	get_tree().paused = true
	# Remove leftover bullets so resuming is safe.
	for node in get_tree().get_nodes_in_group("bullets"):
		node.queue_free()
	if Game.is_boss_wave(Game.wave):
		_open_draft(func() -> void: _open_draft(_open_shop), true)
	else:
		_open_draft(_open_shop)


func _on_wave_started(n: int, is_boss: bool) -> void:
	var text := "WAVE %d" % n
	if n == 1 and Game.loop > 0:
		text = "NEW GAME+ %d\n\n%s" % [Game.loop, text]
	if is_boss:
		text += "\n\nWARNING: BOSS"
		Sfx.play("boss_warning", 0.0)
	else:
		Sfx.play("wave_start", 0.0)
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
	hud.show_message("")
	if tree.paused:
		pause_menu.open()
	else:
		pause_menu.close()


func _on_player_destroyed() -> void:
	mode = Mode.GAME_OVER
	_input_lock = 1.5
	Game.save_high_score()
	Game.delete_slot(Game.slot)  # the run is over: free its slot
	await get_tree().create_timer(1.5).timeout
	if mode == Mode.GAME_OVER:
		var reached := "Wave %d" % Game.wave
		if Game.loop > 0:
			reached += "  (NG+%d)" % Game.loop
		var best := Game.daily_best if Game.daily else Game.high_score
		var title := "DAILY RUN OVER" if Game.daily else "GAME OVER"
		hud.show_message("%s\n\nScore %d\n%s\nBest %d\nSeed %d\n\n%s - menu" % [title, Game.score, reached, best, Game.run_seed, "TAP" if Game.touch_ui else "ENTER"], 0.0, 24)
