extends "res://tests/test_base.gd"
## Stages 3-4: battlefield width model and the mid-wave transformation that a
## rotation / resize triggers. The battle must be the same logical battle after it.

var main: Node
var wm: Node
var transform_events := 0
var other_events := 0
var rewards := 0
var sweeps := 0

const S_LIST := [1.0, 1.5, 2.0, 3.85, 4.69, 5.0]
## iPhone 16 Pro landscape: 2622x1206 px.
const LANDSCAPE_W := 2270.0


func _run() -> void:
	_width_model()
	main = await start_main(666)
	wm = main.wave_manager
	wm.physical_enemy_destroyed.connect(func(_u: Node, r: int) -> void:
		if r == 1:
			transform_events += 1
		else:
			other_events += 1)
	wm.logical_reward_granted.connect(func(_g: RefCounted, _s: int, _c: int) -> void: rewards += 1)
	wm.sweep.connect(func() -> void: sweeps += 1)
	await _every_scale()
	await _acceptance_666()
	await _boss_preserved()
	await _stress()
	await _same_schedule_same_result()
	game.set_field_width(-1)


func _width_model() -> void:
	var gs: Script = load("res://scripts/game.gd")
	check("iPhone 16 Pro portrait -> reference width 480", gs.field_width_for(Vector2(1206, 2622)) == 480.0)
	check("iPhone 16 Pro landscape -> 2270 (S 4.73)", gs.field_width_for(Vector2(2622, 1206)) == LANDSCAPE_W)
	check("very wide window clamps to MAX_FIELD_W", gs.field_width_for(Vector2(10000, 300)) == 2400.0)
	check("very narrow window clamps to MIN_FIELD_W", gs.field_width_for(Vector2(300, 2000)) == 360.0)
	check("height is constant", game.VIEW_SIZE.y == 1044.0)


## Starts wave `wave` on a fresh run at width w and waits until it has formed up.
func begin(wave: int, w: float, settle: int = 420) -> void:
	game.set_field_width(w)
	game.pending_seed = 666
	main._start_wave = wave
	main._start_game(false)
	await frames(2)
	var p: Node = get_first_node_in_group("player")
	p.autopilot = true          # invulnerable...
	p.set_physics_process(false)  # ...and passive: the battle stays as spawned
	await frames(settle)


func snapshot() -> Dictionary:
	var groups := {}
	for g in wm.living_groups():
		groups[g.id] = g.remaining_hp
	var p: Node2D = get_first_node_in_group("player")
	return {
		"groups": groups, "score": game.score, "credits": game.credits, "lives": game.lives,
		"wave": game.wave, "loop": game.loop, "seed": game.run_seed, "counters": game.counters.duplicate(),
		"coins": get_nodes_in_group("coins").size(), "pickups": get_nodes_in_group("powerups").size(),
		"bullets": get_nodes_in_group("bullets").size(),
		"player_y": p.position.y, "player_nx": p.position.x / game.VIEW_SIZE.x,
	}


## Every living logical enemy: hp conserved in its units, unit count as specified.
func invariants(tag: String) -> bool:
	var s: float = game.spatial_factor()
	var ok := true
	for g in wm.living_groups():
		var lv: Array = g.living()
		var sum := 0.0
		for u in lv:
			sum += u.hp
		var full: int = 1 if g.kamikaze else wm.population_for(g.seq, s)
		var want: int = load("res://scripts/logical_enemy.gd").desired_units(g.full_population, g.remaining_hp, g.max_hp)
		if lv.is_empty() or not near(sum, g.remaining_hp, 1e-6 * maxf(1.0, g.max_hp)) \
				or (not g.kamikaze and (g.full_population != full or lv.size() != want)):
			ok = false
			print("  %s: %s units=%d want=%d full=%d/%d sum=%.4f rem=%.4f" % [tag, g.id, lv.size(), want, g.full_population, full, sum, g.remaining_hp])
	return ok


func same(a: Dictionary, b: Dictionary, keys: Array) -> bool:
	for k in keys:
		if a[k] != b[k]:
			print("  differs: %s %s -> %s" % [k, a[k], b[k]])
			return false
	return true


func _every_scale() -> void:
	await begin(4, 480.0)
	# Wound a few enemies so remaining < max matters for desired_units.
	var gs: Array = wm.living_groups()
	for i in mini(6, gs.size()):
		var g: RefCounted = gs[i]
		wm.apply_damage(g, g.living()[0], g.max_hp * 0.5)
	var widths: Array = [360.0, 400.0]
	for s: float in S_LIST:
		widths.append(roundf(480.0 * s))
	for w: float in widths:
		var before := snapshot()
		var ev0 := other_events
		var r0 := rewards
		var sw0 := sweeps
		game.set_field_width(w)
		var after := snapshot()
		check("to S=%.2f: logical battle unchanged (ids, hp, score, credits, lives, seed, counters)" % (w / 480.0),
				same(before, after, ["groups", "score", "credits", "lives", "wave", "seed", "counters", "coins", "pickups", "bullets", "player_y"]))
		check("to S=%.2f: populations and hp split as specified" % (w / 480.0), invariants("S%.2f" % (w / 480.0)))
		check("to S=%.2f: no kills, rewards or sweeps from the transform" % (w / 480.0), other_events == ev0 and rewards == r0 and sweeps == sw0)
		check("to S=%.2f: player keeps its relative x" % (w / 480.0), near(before.player_nx, after.player_nx, 1e-4))
		game.set_field_width(480.0)
		check("back to S=1 from %.0f: same battle, one unit each" % w, same(before, snapshot(), ["groups", "score", "credits"]) and invariants("back"))


func _acceptance_666() -> void:
	await begin(3, 480.0, 300)
	var gs: Array = wm.living_groups()
	wm.apply_damage(gs[0], gs[0].living()[0], gs[0].max_hp * 0.4)
	await frames(30)
	var before := snapshot()
	var t0 := transform_events
	game.set_field_width(LANDSCAPE_W)
	var mid := snapshot()
	var units_mid := 0
	for g in wm.living_groups():
		units_mid += g.living().size()
	await frames(20)  # play on in landscape
	var before_back := snapshot()
	game.set_field_width(480.0)
	var back := snapshot()
	check("seed 666 portrait->landscape: logical state preserved", same(before, mid, ["groups", "score", "credits", "lives", "wave", "seed", "counters", "coins", "bullets", "player_y"]))
	check("seed 666 landscape adds physical units (%d for %d logical)" % [units_mid, mid.groups.size()], units_mid > mid.groups.size())
	check("seed 666 landscape->portrait: logical state preserved", same(before_back, back, ["groups", "score", "credits", "lives", "wave", "seed", "counters", "coins", "bullets", "player_y"]))
	check("seed 666 back in portrait: one unit per logical enemy, hp conserved", invariants("666"))
	check("transform removals are TRANSFORM events only", transform_events > t0)


func _boss_preserved() -> void:
	await begin(10, 480.0, 600)
	var boss: Node2D = get_first_node_in_group("boss")
	check("boss present", boss != null)
	if boss == null:
		return
	var hp: float = boss.hp
	var st: int = boss.state
	var nx: float = boss.position.x / game.VIEW_SIZE.x
	game.set_field_width(LANDSCAPE_W)
	check("boss: never split, hp and state preserved", boss.hp == hp and boss.state == st and get_nodes_in_group("boss").size() == 1)
	check("boss: relative x preserved", near(boss.position.x / game.VIEW_SIZE.x, nx, 1e-4))
	game.set_field_width(480.0)
	check("boss: hp preserved on the way back", boss.hp == hp)


func _stress() -> void:
	await begin(5, 480.0, 200)
	var p: Node = get_first_node_in_group("player")
	p.set_physics_process(true)  # autopilot fights
	var widths := [480.0, LANDSCAPE_W, 720.0, 2400.0, 360.0, 1848.0, 480.0]
	var ok := true
	var r := 0
	for i in 90:
		game.set_field_width(widths[i % widths.size()])
		ok = ok and invariants("stress%d" % i)
		await frames(4 + (i % 5))
		r += 1
	check("rotation stress (90 resizes while fighting): invariants hold every time", ok)
	check("rotation stress: the run kept going (score %d)" % game.score, game.score > 0 and game.lives > 0)
	game.set_field_width(480.0)


## Same seed + same resize schedule + autopilot = same outcome.
func _run_schedule() -> Array:
	await begin(2, 480.0, 1)
	var p: Node = get_first_node_in_group("player")
	p.set_physics_process(true)
	for i in 40:
		if i == 10:
			game.set_field_width(LANDSCAPE_W)
		elif i == 25:
			game.set_field_width(480.0)
		await frames(15)
	var ids := []
	for g in wm.living_groups():
		ids.append([g.id, g.remaining_hp])
	return [game.score, game.credits, game.counters.duplicate(), ids]


func _same_schedule_same_result() -> void:
	var a := await _run_schedule()
	var b := await _run_schedule()
	check("same seed + same rotation schedule -> identical result", a == b, "%s vs %s" % [a.slice(0, 3), b.slice(0, 3)])
