class_name Perks
extends RefCounted
## Roguelike perk definitions. A run offers a draft of 3 random perks at the
## start and every Game.SHOP_EVERY waves. Effects are implemented where noted.

const DEFS := {
	"pierce": {"name": "Piercing Rounds", "desc": "Bullets pass through +1 enemy", "max": 3},          # Bullet
	"homing": {"name": "Seeker Missiles", "desc": "Fire homing missiles while shooting", "max": 3},   # Player, Missile
	"drone": {"name": "Wingman Drone", "desc": "A drone flies beside you and shoots", "max": 2},       # Player
	"explosive": {"name": "Volatile Hulls", "desc": "Killed enemies blast their neighbours", "max": 3}, # Enemy
	"crit": {"name": "Critical Shots", "desc": "+10% chance for triple damage", "max": 3},            # Player
	"greed": {"name": "Salvage Rights", "desc": "+50% credits from everything", "max": 3},            # Game
	"lucky": {"name": "Lucky Star", "desc": "+50% pickup drop chance", "max": 3},                     # Enemy
	"regen": {"name": "Shield Recharger", "desc": "+1 shield charge after every wave", "max": 1},     # WaveManager
	"overdrive": {"name": "Overdrive", "desc": "Rapid fire lasts 5 s longer", "max": 3},               # Player
	"chill": {"name": "Cryo Field", "desc": "Enemy bullets 15% slower", "max": 3},                    # Bullet
	"second_wind": {"name": "Second Wind", "desc": "Survive one fatal hit (used up)", "max": 2},      # Player
	"afterburner": {"name": "Afterburner", "desc": "+10% ship speed", "max": 2},                     # Game.ship_speed
	"glass": {"name": "Glass Cannon", "desc": "+2 bullet damage, but lose a ship now", "max": 1},    # Game
}
