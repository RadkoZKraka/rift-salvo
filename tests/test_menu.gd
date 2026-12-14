extends "res://tests/test_base.gd"
## Menu flow: empty slot -> NEW RUN screen (SEED / START / BACK); pause RESTART
## (two taps) starts over in the same slot with a new random seed.

func find_item(menu: Node, id: String) -> int:
	for i in menu._items.size():
		if menu._items[i].id == id:
			return i
	return -1


func _run() -> void:
	for i in 3:
		game.delete_slot(i)
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await frames(3)
	var menu: Node = main.menu
	menu._show_slots()
	check("slot screen starts with the SEED row", menu._items[0].id == "seed")
	var slot0 := find_item(menu, "slot")
	menu._activate(slot0)
	check("empty slot opens the NEW RUN screen", menu._screen == 2 and find_item(menu, "start") >= 0 and find_item(menu, "seed") >= 0)
	menu._activate(find_item(menu, "back_slots"))
	check("BACK from NEW RUN returns to the slot list", menu._screen == 1)
	menu._activate(find_item(menu, "slot"))
	menu._go_back()
	check("ESC / corner BACK from NEW RUN returns to the slot list", menu._screen == 1)
	menu._activate(find_item(menu, "slot"))
	# Type a seed on the NEW RUN screen.
	menu._activate(find_item(menu, "seed"))
	menu._seed_edit.text = "4242"
	menu._finish_seed_edit()
	check("seed typed on NEW RUN screen is kept there", menu._screen == 2 and game.pending_seed == 4242 and menu._items[0].text.contains("4242"))
	menu._activate(find_item(menu, "start"))
	await frames(3)
	check("START begins a run with that seed in that slot", game.run_seed == 4242 and game.slot == 0)
	if main.draft._open:
		main.draft.auto_pick(false)
	await frames(10)
	main._toggle_pause()
	await frames(2)
	var pm: Node = main.pause_menu
	pm._press("restart")
	check("first RESTART tap only asks", game.run_seed == 4242 and pm._restart_armed)
	pm._press("restart")
	await frames(3)
	check("second RESTART tap: new random seed, same slot, wave reset", game.run_seed != 4242 and game.slot == 0 and game.wave <= 1 and not paused or main.draft._open)
	check("restart opens a fresh run (score 0)", game.score == 0)
	for i in 3:
		game.delete_slot(i)
