extends "res://tests/test_base.gd"
## Stage 2: logical enemies, logical damage/overkill, pierce, Volatile Hulls,
## rewards exactly once, pickup rolls independent of physical population.

var main: Node
var wm: Node
var LE: Script
var EnemyS: Script
var BulletS: Script
var events := {"phys": 0, "phys_kill": 0, "logical": 0, "reward": 0}


func _run() -> void:
	LE = load("res://scripts/logical_enemy.gd")
	EnemyS = load("res://scripts/enemy.gd")
	BulletS = load("res://scripts/bullet.gd")
	main = await start_main(666)
	main._start_game(false)
	wm = main.wave_manager
	wm.active = false  # no wave flow: the tests drive combat directly
	await frames(2)
	check("test field is live (not paused)", not paused)
	wm._rows = 3
	wm._cols = 6
	wm.physical_enemy_destroyed.connect(func(_u: Node, r: int) -> void:
		events.phys += 1
		if r == 0:
			events.phys_kill += 1)
	wm.logical_enemy_defeated.connect(func(_g: RefCounted) -> void: events.logical += 1)
	wm.logical_reward_granted.connect(func(_g: RefCounted, _s: int, _c: int) -> void: events.reward += 1)
	_population_math()
	await _one_damage_kills_grunt()
	await _overkill()
	await _simultaneous_hits()
	await _pierce()
	await _volatile_hulls()
	await _loot_independent_of_population()
	await _ram_and_events()
	await _clean_sweep()
	await _missile_retarget()


var _n := 0
## A logical enemy with k units sitting in formation cell `cell`.
func group(kind: int, hp: float, k: int, cell: Vector2i, squad: String = "") -> RefCounted:
	_n += 1
	var g: RefCounted = LE.create("T_E%d" % _n, kind, 0.0, 0)
	g.max_hp = hp
	g.remaining_hp = hp
	g.cell = cell
	g.squad_id = squad
	g.full_population = k
	g.seq = _n
	wm._groups.append(g)
	wm._spawn_units(g, k, 0.0, wm.ENTRY_PATTERNS[0], 0.01)
	for u in g.units:
		u.state = EnemyS.State.FORMATION
		u.visible = true
		u.position = wm.slot_position(u)
	return g


func clear_field() -> void:
	await frames(1)  # let deferred spawns (coins, pickups) land first
	for g in wm._groups:
		for u in g.living():
			u.queue_free()
	wm._groups.clear()
	wm._squads.clear()
	for c in get_nodes_in_group("coins") + get_nodes_in_group("powerups") + get_nodes_in_group("bullets"):
		c.queue_free()
	await frames(2)


func sum_hp(g: RefCounted) -> float:
	var s := 0.0
	for u in g.living():
		s += u.hp
	return s


func bullet(dmg: float, attack: int, proj: int = 0, pierce: int = 0) -> Node:
	var b: Node = BulletS.create(Vector2(-500, -500), Vector2.ZERO, true, dmg)
	b.attack_id = attack
	b.proj_index = proj
	b.pierce = pierce
	return b


func _population_math() -> void:
	var ok := true
	for s: float in [1.0, 1.5, 2.0, 3.85, 4.69, 5.0]:
		for n: int in [26, 67, 109]:
			var total := 0
			var min_k := 99
			for i in n:
				var k: int = wm.population_for(i, s)
				total += k
				min_k = mini(min_k, k)
			if total != int(floor(n * s + 1e-9)) or min_k < 1:
				ok = false
				print("  S=%s N=%d total=%d" % [s, n, total])
	check("population_for: sum = floor(N*S), every logical enemy >= 1 unit", ok)
	var narrow := true
	for i in 50:
		narrow = narrow and wm.population_for(i, 0.75) == 1
	check("narrower than reference: exactly 1 unit per logical enemy", narrow)
	# kind proportions: rows of a 5x9 grid at S=3.85
	var per_kind := {0: [0, 0], 1: [0, 0], 2: [0, 0]}
	var kinds := [2, 1, 1, 0, 0]
	var seq := 0
	for r in 5:
		for c in 9:
			per_kind[kinds[r]][0] += 1
			per_kind[kinds[r]][1] += wm.population_for(seq, 3.85)
			seq += 1
	var prop_ok := true
	for k: int in per_kind:
		var ratio: float = per_kind[k][1] / float(per_kind[k][0])
		prop_ok = prop_ok and absf(ratio - 3.85) < 0.2
	check("kind composition preserved at S=3.85 (units/logical per kind ~3.85)", prop_ok, str(per_kind))


func _one_damage_kills_grunt() -> void:
	var all_ok := true
	for k in [1, 2, 3, 4, 5]:
		var score0: int = game.score
		var g := group(0, 1.0, k, Vector2i(0, k))
		await frames(1)
		var b := bullet(1.0, 1000 + k)
		wm.queue_hit(b, g.units[0])
		wm._resolve_hits()
		if not g.completed or game.score - score0 != 100 or g.remaining_hp != 0.0:
			all_ok = false
			print("  k=%d completed=%s score+%d" % [k, g.completed, game.score - score0])
	check("1 damage kills a 1-HP logical grunt at 1..5 units (one reward each)", all_ok)
	await clear_field()


func _overkill() -> void:
	var g := group(2, 20.0, 4, Vector2i(1, 1))
	await frames(1)
	var u0: Node = g.living()[0]
	wm.apply_damage(g, u0, 7.0)
	var lv: Array = g.living()
	check("overkill: 7 dmg on a 5-hp unit kills it and moves 2 to a sibling",
			lv.size() == 3 and near(lv[0].hp, 3.0) and near(g.remaining_hp, 13.0))
	check("invariant: sum(unit hp) == logical remaining hp", near(sum_hp(g), g.remaining_hp))
	var w0: float = game.stats.get("damage_wasted", 0.0)
	wm.apply_damage(g, lv[2], 100.0)
	check("overkill beyond the group is wasted, not spilled", g.completed and near(game.stats.get("damage_wasted", 0.0) - w0, 87.0))
	var g2 := group(1, 10.0, 3, Vector2i(2, 2))
	var g3 := group(1, 10.0, 3, Vector2i(2, 3))
	await frames(1)
	wm.apply_damage(g2, g2.living()[0], 25.0)
	check("overkill never reaches an unrelated logical enemy", g2.completed and near(g3.remaining_hp, 10.0) and near(sum_hp(g3), 10.0))
	await clear_field()


func _simultaneous_hits() -> void:
	var r0: int = events.reward
	var s0: int = game.score
	var g := group(0, 1.0, 4, Vector2i(0, 0))
	await frames(1)
	var bs: Array = []
	for i in 4:
		var b := bullet(1.0, 2000 + i)
		bs.append(b)
		wm.queue_hit(b, g.units[i])
	wm._resolve_hits()
	check("4 bullets hitting 4 units of one grunt in one tick: one reward", events.reward - r0 == 1 and game.score - s0 == 100)
	check("only the first bullet is used up; the others fly on", bs[0].spent and not bs[1].spent and not bs[3].spent)
	for b in bs:
		if is_instance_valid(b) and not b.is_queued_for_deletion():
			b.free()
	await clear_field()


func _pierce() -> void:
	var a := group(2, 8.0, 4, Vector2i(0, 0))
	var c := group(2, 8.0, 4, Vector2i(0, 1))
	var d := group(2, 8.0, 2, Vector2i(0, 2))
	await frames(1)
	var b := bullet(1.0, 3000, 0, 1)  # Piercing Rounds x1: may hit 2 logical enemies
	for u in a.units:
		wm.queue_hit(b, u)
	wm._resolve_hits()
	check("pierce: 4 units of one logical enemy take 1 damage total and use 1 charge",
			near(a.remaining_hp, 7.0) and b.pierce == 0 and not b.spent)
	for u in c.units:
		wm.queue_hit(b, u)
	wm.queue_hit(b, d.units[0])
	wm._resolve_hits()
	check("pierce: second logical enemy takes the last hit, bullet used up", near(c.remaining_hp, 7.0) and b.spent)
	check("pierce: a third logical enemy in the same tick is not hit", near(d.remaining_hp, 8.0))
	await clear_field()


func _volatile_hulls() -> void:
	game.perks["explosive"] = 1
	var blasts0: float = game.stats.get("blasts", 0.0)
	var kills0: int = events.logical
	var a := group(0, 1.0, 4, Vector2i(1, 0))
	var b := group(0, 1.0, 4, Vector2i(1, 1))   # 40 px away: in range (57)
	var c := group(1, 1.0, 4, Vector2i(1, 2))   # chained from b
	var far := group(2, 5.0, 4, Vector2i(1, 5)) # out of every blast
	await frames(1)
	wm.apply_damage(a, a.units[0], 1.0)
	var blasts: float = game.stats.get("blasts", 0.0) - blasts0
	check("Volatile Hulls: one blast per logical kill, chain a->b->c", a.completed and b.completed and c.completed and blasts == 3.0, "blasts=%s" % blasts)
	check("chain: each logical death processed once", events.logical - kills0 == 3)
	check("blast does not reach out-of-range enemy", near(far.remaining_hp, 5.0))
	var t := group(2, 10.0, 4, Vector2i(2, 0))
	var src := group(0, 1.0, 1, Vector2i(2, 1))
	await frames(1)
	wm.apply_damage(src, src.units[0], 1.0)
	check("a blast hits a split enemy once (1 dmg), not once per unit", near(t.remaining_hp, 9.0) and near(sum_hp(t), 9.0))
	game.perks.erase("explosive")
	await clear_field()


func _loot_independent_of_population() -> void:
	var seen: Array = []
	for k in [1, 3, 5]:
		var drops0: float = game.stats.get("pickups_dropped", 0.0)
		var opp0: float = game.stats.get("pickup_opportunities", 0.0)
		var credits := 0
		_n = 900  # same logical ids every round
		var gs: Array = []
		for i in 40:
			gs.append(group(2, 1.0, k, Vector2i(i % 3, i % 6)))
		await frames(1)
		for g in gs:
			wm.apply_damage(g, g.units[0], 99.0)
		await frames(2)
		for coin in get_nodes_in_group("coins"):
			credits += coin.value
		seen.append([game.stats.get("pickup_opportunities", 0.0) - opp0, game.stats.get("pickups_dropped", 0.0) - drops0, credits])
		await clear_field()
	check("40 logical tanks at 1/3/5 units: same opportunities, drops and coin total", seen[0] == seen[1] and seen[1] == seen[2] and seen[0][0] == 40.0 and seen[0][2] == 600, str(seen))
	var r: float = game.roll("pickup_drop", "T_E901")
	game.perks["lucky"] = 3
	check("Lucky Star changes the chance, not the underlying roll", r == game.roll("pickup_drop", "T_E901"))
	game.perks.erase("lucky")


func _ram_and_events() -> void:
	var p0: int = events.phys_kill
	var l0: int = events.logical
	var g := group(2, 30.0, 5, Vector2i(0, 4))
	await frames(1)
	g.units[2].rammed()
	check("ramming one unit kills the whole logical enemy once", g.completed and events.logical - l0 == 1)
	check("PhysicalEnemyDestroyed(KILL) once per unit, LogicalEnemyDefeated once", events.phys_kill - p0 == 5)
	await clear_field()


func _clean_sweep() -> void:
	var sweeps0: float = game.stats.get("sweeps", 0.0)
	wm._squads["SQ1"] = {"alive": 2, "formed": false}
	var a := group(0, 1.0, 3, Vector2i(0, 0), "SQ1")
	var b := group(0, 1.0, 3, Vector2i(0, 1), "SQ1")
	await frames(1)
	wm.apply_damage(a, a.units[0], 5.0)
	wm.apply_damage(b, b.units[2], 5.0)
	await frames(2)
	check("squad wiped before forming: one clean sweep", game.stats.get("sweeps", 0.0) - sweeps0 == 1.0)
	wm._squads["SQ2"] = {"alive": 2, "formed": false}
	var c := group(0, 1.0, 3, Vector2i(1, 0), "SQ2")
	var d := group(0, 1.0, 3, Vector2i(1, 1), "SQ2")
	wm.note_formed("SQ2")
	await frames(1)
	wm.apply_damage(c, c.units[0], 5.0)
	wm.apply_damage(d, d.units[0], 5.0)
	await frames(2)
	check("squad that formed: no sweep", game.stats.get("sweeps", 0.0) - sweeps0 == 1.0)
	await clear_field()


func _missile_retarget() -> void:
	var MissileS: Script = load("res://scripts/missile.gd")
	var g := group(2, 40.0, 4, Vector2i(0, 2))
	var other := group(2, 40.0, 1, Vector2i(2, 0))
	await frames(1)
	var m: Node = MissileS.create_missile(g.units[0].position + Vector2(0, 200), 1.0, 1.0)
	main.world.add_child(m)
	m._target = g.units[0]
	m._target_group = g
	wm._destroy_unit(g.units[0], 1)  # removed by a resize (TRANSFORM)
	await frames(3)
	check("missile whose unit vanished keeps chasing the same logical enemy", is_instance_valid(m) and m._target_group == g and m._target != null and m._target.logical == g)
	await clear_field()
