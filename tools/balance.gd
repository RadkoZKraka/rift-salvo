extends SceneTree
## Headless balance comparison: plays the real game with an autopilot ship that
## cannot die (hits are counted, not applied) and prints one metrics line per wave.
## Compare runs at different battlefield widths with the same seeds.
##
##   $G --headless --path . --fixed-fps 60 -s res://tools/balance.gd -- \
##       --test-saves --seeds=666,1234 --widths=480,1848,2270 --waves=1-12 [--csv]
##
## No perks are drafted and nothing is bought, so runs differ only by seed and
## width. Output columns are documented in GAME_CONTEXT.md ("Balance mode").

const COLUMNS := ["seed", "width", "S", "wave", "logical", "physical", "logical_hp",
	"damage_applied", "damage_wasted", "clear_s", "logical_kills", "physical_kills",
	"enemy_attacks", "incoming_hits", "credits_earned", "score", "pickup_opportunities",
	"pickups_dropped", "pickups_collected", "blasts", "pierce_uses", "crits", "rams", "sweeps", "transforms"]
const STAT_KEYS := ["logical_spawned", "physical_spawned", "logical_hp", "damage_applied",
	"damage_wasted", "logical_kills", "physical_kills", "enemy_attacks", "incoming_hits",
	"credits_earned", "pickup_opportunities", "pickups_dropped", "pickups_collected",
	"blasts", "pierce_uses", "crits", "rams", "sweeps", "transforms"]

var game: Node
var csv := false


func _initialize() -> void:
	game = root.get_node("Game")
	_main.call_deferred()


func _arg(name: String, default: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--%s=" % name):
			return a.split("=", true, 1)[1]
	return default


func _main() -> void:
	csv = "--csv" in OS.get_cmdline_user_args()
	var seeds := Array(_arg("seeds", "666").split(",")).map(func(s: String) -> int: return s.to_int())
	var widths := Array(_arg("widths", "480,1848").split(",")).map(func(s: String) -> float: return s.to_float())
	var range_s := _arg("waves", "1-10").split("-")
	var first := range_s[0].to_int()
	var last := range_s[1].to_int() if range_s.size() > 1 else first
	print(",".join(COLUMNS) if csv else " ".join(COLUMNS))
	for w: float in widths:
		for sd: int in seeds:
			await _play(sd, w, first, last)
	quit(0)


func _play(sd: int, w: float, first: int, last: int) -> void:
	game.set_field_width(w)
	game.pending_seed = sd
	var main: Node = load("res://scenes/main.tscn").instantiate()
	main._start_wave = first
	root.add_child(main)
	await physics_frame
	main._start_game(false)
	var wm: Node = main.wave_manager
	var p: Node = get_first_node_in_group("player")
	p.autopilot = true
	p.god_mode = true
	var st := {"base": {}, "started": 0.0, "wave": -1, "done": false}
	var t := [0.0]
	wm.wave_started.connect(func(n: int, _boss: bool) -> void:
		st.wave = n
		st.started = t[0]
		st.base = game.stats.duplicate()
		st.base["score"] = game.score)
	wm.intermission_started.connect(func(_next: int, _b: bool, _d: float, _c: int) -> void:
		if st.wave >= first and not st.done:
			_report(sd, w, st.wave, st.base, t[0] - st.started)
			st.done = st.wave >= last)
	while not st.done:
		await physics_frame
		t[0] += 1.0 / 60.0
		if paused:  # checkpoints: leave the shop without buying; boss loot is auto-picked (keyed)
			if main.mode == 3:  # Mode.SHOP
				main.shop._close()
			elif main.mode == 2 and main.draft._open:  # Mode.DRAFT
				main.draft.auto_pick(main.draft._artifact_mode)
		if t[0] - st.started > 900.0:
			print("# timeout at wave %d (seed %d, width %.0f)" % [game.wave, sd, w])
			break
	main.queue_free()
	await physics_frame


func _report(sd: int, w: float, wave: int, base: Dictionary, clear_s: float) -> void:
	var d := {}
	for k in STAT_KEYS:
		d[k] = game.stats.get(k, 0.0) - base.get(k, 0.0)
	var row := [sd, int(w), "%.2f" % (w / 480.0), wave, int(d.logical_spawned), int(d.physical_spawned),
		"%.0f" % d.logical_hp, "%.1f" % d.damage_applied, "%.1f" % d.damage_wasted, "%.1f" % clear_s,
		int(d.logical_kills), int(d.physical_kills), int(d.enemy_attacks), int(d.incoming_hits),
		int(d.credits_earned), game.score - int(base.score), int(d.pickup_opportunities),
		int(d.pickups_dropped), int(d.pickups_collected), int(d.blasts), int(d.pierce_uses),
		int(d.crits), int(d.rams), int(d.sweeps), int(d.transforms)]
	print((",".join(row.map(str))) if csv else " ".join(row.map(str)))
