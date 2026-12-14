class_name Artifacts
extends RefCounted
## Artifacts: passive items that stack for the whole run. Each comes in two
## strengths: a MINOR version sold in the shop and a MAJOR version (about 3x as
## strong) that you can only pick after beating a boss.
## Effect value = minor_count * minor + major_count * major (see Game.artifact()).
## `icon` is an Icons id, `fmt` formats the total value for the UI.

const DEFS := {
	"reactor": {"name": "Reactor Core", "desc": "fire rate", "minor": 0.06, "major": 0.18, "fmt": "+%d%%", "pct": true, "icon": "fire_rate"},          # Player.fire_delay
	"overcharger": {"name": "Overcharger", "desc": "bullet damage", "minor": 0.07, "major": 0.20, "fmt": "+%d%%", "pct": true, "icon": "damage"},       # Game.bullet_damage
	"plating": {"name": "Ablative Plating", "desc": "chance to shrug off a hit", "minor": 0.05, "major": 0.15, "fmt": "%d%%", "pct": true, "icon": "shield"},  # Player._take_hit
	"ion_coil": {"name": "Ion Coil", "desc": "ship speed", "minor": 0.05, "major": 0.15, "fmt": "+%d%%", "pct": true, "icon": "speed"},                # Game.ship_speed
	"salvage": {"name": "Salvage Lens", "desc": "credits from every source", "minor": 0.12, "major": 0.35, "fmt": "+%d%%", "pct": true, "icon": "greed"},      # Game.add_credits
	"capacitor": {"name": "Capacitor", "desc": "seconds of Rapid fire", "minor": 2.0, "major": 6.0, "fmt": "+%d", "pct": false, "icon": "overdrive"},  # Player.rapid_duration
	"lodestone": {"name": "Lodestone", "desc": "px magnet reach", "minor": 15.0, "major": 40.0, "fmt": "+%d", "pct": false, "icon": "magnet"},          # Game.magnet_radius
	"phase": {"name": "Phase Emitter", "desc": "s invulnerability after a hit", "minor": 0.4, "major": 1.2, "fmt": "+%.1f", "pct": false, "icon": "glass"},  # Player._set_invuln
}

## Most a hit can be shrugged off by Ablative Plating.
const PLATING_CAP := 0.5


## UI text for a value, e.g. "+18% fire rate".
static func describe(id: String, value: float) -> String:
	var d: Dictionary = DEFS[id]
	var shown: Variant = roundi(value * 100.0) if d.pct else (value if "%.1f" in d.fmt else roundi(value))
	return (d.fmt % shown) + " " + d.desc


## Badge text for an icon tile (just the number).
static func badge(id: String, value: float) -> String:
	var d: Dictionary = DEFS[id]
	var shown: Variant = roundi(value * 100.0) if d.pct else (value if "%.1f" in d.fmt else roundi(value))
	return d.fmt % shown


## `count` distinct artifact ids chosen by the run's seed for this offer
## (domain "artifact_offer" = shop, "artifact_loot" = boss; event = wave key).
static func roll(count: int, domain: String, event_id: String) -> Array[String]:
	var ids: Array = DEFS.keys()
	ids.sort()
	var out: Array[String] = []
	out.assign(DetRng.shuffled(ids, Game.run_seed, domain, event_id).slice(0, count))
	return out
