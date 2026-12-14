extends "res://tests/test_base.gd"
## Stage 1: deterministic keyed RNG, cosmetic isolation, seed persistence.

const VECTORS := [  # from tests/det_rng_reference.py
	[666, "perk_draft", "L0_W5", 0, 1412673384],
	[666, "artifact_offer", "L0_W10", 0, 172760471],
	[666, "pickup_drop", "L0_W3_E12", 0, 1513566317],
	[666, "pickup_kind", "L0_W3_E12", 0, 3269719290],
	[666, "critical_hit", "A154_P2", 0, 184146401],
	[666, "plating", "H82", 0, 2287005464],
	[666, "formation_pattern", "L0_W7", 0, 2137889994],
	[20261214, "perk_draft", "L0_W0", 0, 1887306782],
	[0, "", "", 0, 376143001],
	[4294967295, "zażółć", "gęślą_jaźń", 7, 2659568929],
]


func _run() -> void:
	var R: GDScript = load("res://scripts/det_rng.gd")
	# --- algorithm -------------------------------------------------------------
	var all_ok := true
	for v: Array in VECTORS:
		var h: int = R.hash32(R.key(v[0], v[1], v[2], v[3]))
		if h != v[4]:
			all_ok = false
			print("  vector ", v, " got ", h)
	check("hash32 matches reference test vectors", all_ok)
	var r: float = R.roll(666, "pickup_drop", "L0_W3_E12", 0)
	check("roll = hash / 2^32", near(r, 1513566317 / 4294967296.0, 1e-12))
	var in_range := true
	for i in 2000:
		var x: float = R.roll(i, "range", "t", i)
		in_range = in_range and x >= 0.0 and x < 1.0
	check("2000 rolls in [0, 1)", in_range)

	var forward: Array = []
	for i in 50:
		forward.append(R.roll(666, "order", "E%d" % i, 0))
	var backward: Array = []
	for i in range(49, -1, -1):
		backward.append(R.roll(666, "order", "E%d" % i, 0))
	backward.reverse()
	check("roll values do not depend on call order", forward == backward)

	var mean := 0.0
	for i in 10000:
		mean += R.roll(1, "mean", "e", i)
	mean /= 10000.0
	check("roll mean ~0.5 over 10k keys", absf(mean - 0.5) < 0.01, str(mean))

	var items := range(20)
	var s1: Array = R.shuffled(items, 666, "shuf", "x")
	var s2: Array = R.shuffled(items, 666, "shuf", "x")
	var sorted := s1.duplicate()
	sorted.sort()
	check("keyed shuffle is deterministic and a permutation", s1 == s2 and sorted == items and s1 != items)
	check("seed_from_text: digits are the seed", R.seed_from_text(" 666 ") == 666)
	check("seed_from_text: words hash, case-insensitive", R.seed_from_text("Banana") == R.seed_from_text("banana") and R.seed_from_text("banana") >= 0)

	# --- no gameplay code uses Godot's global RNG ---------------------------------
	var re := RegEx.new()
	re.compile("(?<![\\w.])(randf|randi|randf_range|randi_range|randfn|seed|randomize)\\(|\\.shuffle\\(|\\.pick_random\\(")
	var offenders: Array = []
	for f in DirAccess.get_files_at("res://scripts"):
		if not f.ends_with(".gd"):
			continue
		var lines := FileAccess.get_file_as_string("res://scripts/" + f).split("\n")
		for n in lines.size():
			if re.search(lines[n]) and not lines[n].strip_edges().begins_with("#"):
				offenders.append("%s:%d" % [f, n + 1])
	check("no global RNG calls in scripts/ (only Game.fx / DetRng)", offenders.is_empty(), str(offenders))

	# --- game-level determinism -----------------------------------------------------
	game.run_seed = 666
	game.loop = 0
	game.wave = 5
	var a: Array = game.roll_perks(3)
	game.fx.randomize()
	for i in 500:
		game.fx.randf()
	var sfx: Node = root.get_node("Sfx")
	for i in 50:
		sfx.play("explode")
	var b: Array = game.roll_perks(3)
	check("cosmetic RNG use does not change perk draft", a == b, "%s vs %s" % [a, b])
	game.set_sfx_level(0)
	var c: Array = game.roll_perks(3)
	game.set_sfx_level(3)
	check("sound settings do not change perk draft", a == c)
	check("reroll changes the draft key", game.roll_perks(3, 1) != a or game.roll_perks(3, 2) != a)
	var arts: Script = load("res://scripts/artifacts.gd")
	var o1: Array = arts.roll(2, "artifact_offer", game.wave_key())
	game.loop = 1
	var k1: String = game.wave_key()
	var o2: Array = arts.roll(2, "artifact_offer", game.wave_key())
	game.loop = 0
	check("NG+ loops use different event ids", k1 == "L1_W5" and game.wave_key() == "L0_W5")
	var differ := 0
	for w in range(1, 41):
		game.wave = w
		var x0: Array = game.roll_perks(3)
		game.loop = 1
		if game.roll_perks(3) != x0:
			differ += 1
		game.loop = 0
	check("NG+ drafts are not copies of loop 0 (>=30 of 40 differ)", differ >= 30, str(differ))
	check("artifact offers are distinct ids", o1.size() == 2 and o1[0] != o1[1] and o2.size() == 2)

	# --- checkpoint save/load reproduces opportunities ------------------------------
	game.reset()
	game.slot = 0
	game.run_seed = 666
	game.set_wave(6)
	game.counters = {"attack": 1234, "incoming": 7}
	game.weapon_level = 3
	game.save_run()
	var draft_before: Array = game.roll_perks(3)
	var arts_before: Array = arts.roll(2, "artifact_offer", game.wave_key())
	game.reset()
	game.run_seed = 1
	check("load_run restores the seed slot", game.load_run(0))
	game.set_wave(game.wave + 1)  # WaveManager advances to the saved wave
	check("seed, counters and progression restored", game.run_seed == 666 and game.counters.attack == 1234
			and game.counters.incoming == 7 and game.weapon_level == 3 and not game.seed_migrated)
	check("reloaded checkpoint offers the same draft and artifacts",
			game.roll_perks(3) == draft_before and arts.roll(2, "artifact_offer", game.wave_key()) == arts_before)

	# legacy save (no seed): explicit migration
	var cfg := ConfigFile.new()
	cfg.set_value("run", "wave", 4)
	cfg.set_value("run", "score", 900)
	cfg.save(game.SLOT_PATH % 1)
	game.reset()
	check("legacy save loads", game.load_run(1))
	check("legacy save is flagged migrated with a new seed", game.seed_migrated and game.run_seed > 0 and game.score == 900)
	cfg.set_value("run", "seed", 42)
	cfg.set_value("run", "ruleset", 0)
	cfg.save(game.SLOT_PATH % 1)
	game.reset()
	game.load_run(1)
	check("old-ruleset save keeps its seed but is flagged migrated", game.run_seed == 42 and game.seed_migrated)
	game.delete_slot(0)
	game.delete_slot(1)

	# --- full scene: same seed -> same opening draft regardless of cosmetics ---------
	var main: Node = await start_main(666)
	main._start_game(true, -1)
	await frames(2)
	var first: Array = main.draft._offers.duplicate()
	for i in 300:
		game.fx.randf()
	game.pending_seed = 666
	main._start_game(true, -1)
	await frames(2)
	check("same seed -> same opening perk draft in the real game", main.draft._offers == first and first.size() == 3)
	check("active seed is 666", game.run_seed == 666)
	game.pending_seed = 667
	main._start_game(true, -1)
	await frames(2)
	check("pending seed is consumed by the new run", game.run_seed == 667 and game.pending_seed == -1)
