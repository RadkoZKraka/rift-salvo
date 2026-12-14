class_name LogicalEnemy
extends RefCounted
## The gameplay enemy a seed generates: its id, kind, health budget and rewards.
##
## It is drawn and collided with through one or more physical `Enemy` units
## (`units`). How many depends on the battlefield width (Game.spatial_factor());
## the logical enemy does not: its max_hp, rewards and loot rolls are the same on
## every screen. The units' hp always sums to remaining_hp (WaveManager keeps
## that invariant; remaining_hp is authoritative and units are re-derived from it).
##
## Rewards, loot rolls, Volatile Hulls blasts and squad (clean sweep) accounting
## happen once, when the logical enemy is completed (WaveManager._complete).

enum Kind { GRUNT, SHOOTER, TANK }

const BASE_HP := {Kind.GRUNT: 1.0, Kind.SHOOTER: 2.0, Kind.TANK: 4.0}
const POINTS := {Kind.GRUNT: 100, Kind.SHOOTER: 150, Kind.TANK: 300}
const DROP_CHANCE := {Kind.GRUNT: 0.03, Kind.SHOOTER: 0.05, Kind.TANK: 0.12}

## Stable id within the run, e.g. "L0_W3_E12" (minions: "L0_W10_M4").
var id := ""
var kind: int = Kind.GRUNT
var max_hp := 1.0
var remaining_hp := 1.0
## Squad id ("L0_W3_S0"), "" for boss minions.
var squad_id := ""
## Formation cell (row, col); (-1, -1) for minions.
var cell := Vector2i(-1, -1)
## Score (already x(1+loop)) and coin credits this enemy is worth.
var points := 100
var coins := 5
## Boss minion: no coins, no drops, leaves the screen at the end of its dive.
var kamikaze := false
## Completed = gone for good (killed, or a minion that flew off). Never comes back.
var completed := false
var reward_claimed := false
## Physical units representing it (may contain freed nodes: use living()).
var units: Array = []
## Units this enemy has at full health on the current battlefield.
var full_population := 1
## Creation number within its wave: drives the deterministic population split.
var seq := 0
## Dives started (keys its dive-shot rolls).
var dives := 0


static func create(enemy_id: String, k: int, d: float, loop: int) -> LogicalEnemy:
	var e := LogicalEnemy.new()
	e.id = enemy_id
	e.kind = k
	var m := (1.0 + 6.0 * d + 13.0 * d * d) * (1 + loop)
	e.max_hp = float(roundi(BASE_HP[k] * m))
	e.remaining_hp = e.max_hp
	e.points = POINTS[k] * (1 + loop)
	e.coins = maxi(1, int(e.points / 20.0))
	return e


## Living physical units, ordered by unit_index (deterministic).
func living() -> Array:
	var out: Array = []
	for u in units:
		if is_instance_valid(u) and not u.dead:
			out.append(u)
	out.sort_custom(func(a: Node, b: Node) -> bool: return a.unit_index < b.unit_index)
	return out


func ratio() -> float:
	return remaining_hp / max_hp if max_hp > 0.0 else 0.0


## Units it should have now: full_population scaled by remaining health, at least 1.
## A nearly dead enemy stays small however often the screen is rotated.
static func desired_units(full: int, remaining: float, max_value: float) -> int:
	if max_value <= 0.0:
		return 1
	return clampi(ceili(full * remaining / max_value - 1e-9), 1, full)
