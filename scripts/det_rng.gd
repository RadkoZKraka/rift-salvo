class_name DetRng
extends RefCounted
## Deterministic keyed random numbers for every gameplay decision.
##
## A roll is a pure function of (seed, domain, event_id, index): it does not depend
## on call order, frame timing, node order or any other roll. The same key always
## gives the same value on every platform.
##
## Algorithm (ruleset 1, see Game.RULESET_VERSION):
##   key  = "%d/%s/%s/%d" % [seed, domain, event_id, index]   -> UTF-8 bytes
##   h    = FNV-1a 32-bit over the bytes (offset 2166136261, prime 16777619)
##   h    = murmur3 fmix32(h)                                   (avalanche)
##   roll = h / 2^32                                            -> [0, 1)
## All arithmetic is masked to 32 bits; every intermediate product stays below 2^57,
## so GDScript's 64-bit ints never overflow. Reference implementation and test
## vectors: tests/det_rng_reference.py, tests/test_rng.gd.
##
## Cosmetic randomness (particles, shake, sound pitch, starfield) must NOT use this:
## it uses Game.fx / Sfx's own RandomNumberGenerator.

const MASK := 0xFFFFFFFF
## Seeds are shown to and typed by players: keep them to 10 digits.
const MAX_SEED := 9_999_999_999


static func hash32(text: String) -> int:
	var h := 2166136261
	for b in text.to_utf8_buffer():
		h = ((h ^ b) * 16777619) & MASK
	h ^= h >> 16
	h = _mul32(h, 0x85EBCA6B)
	h ^= h >> 13
	h = _mul32(h, 0xC2B2AE35)
	h ^= h >> 16
	return h


## (a * b) mod 2^32 for 32-bit a, b without exceeding 2^49.
static func _mul32(a: int, b: int) -> int:
	return ((a * (b & 0xFFFF)) + (((a * (b >> 16)) & 0xFFFF) << 16)) & MASK


static func key(seed: int, domain: String, event_id: String, index: int = 0) -> String:
	return "%d/%s/%s/%d" % [seed, domain, event_id, index]


## Uniform float in [0, 1).
static func roll(seed: int, domain: String, event_id: String, index: int = 0) -> float:
	return hash32(key(seed, domain, event_id, index)) / 4294967296.0


## Uniform integer in [0, count).
static func pick(seed: int, domain: String, event_id: String, index: int, count: int) -> int:
	if count <= 1:
		return 0
	return mini(int(roll(seed, domain, event_id, index) * count), count - 1)


## Fisher-Yates shuffle driven by keyed rolls (index = position). Returns a copy.
## Callers must pass `items` in a canonical order (e.g. sorted ids).
static func shuffled(items: Array, seed: int, domain: String, event_id: String) -> Array:
	var out := items.duplicate()
	for i in range(out.size() - 1, 0, -1):
		var j := pick(seed, domain, event_id, i, i + 1)
		var tmp: Variant = out[i]
		out[i] = out[j]
		out[j] = tmp
	return out


## Seed typed by the player: a number is used as is, any other text is hashed.
static func seed_from_text(text: String) -> int:
	var t := text.strip_edges()
	if t.is_valid_int() and t.length() <= 10 and not t.begins_with("-"):
		return mini(t.to_int(), MAX_SEED)
	return hash32(t.to_lower())


## A fresh random seed for a new run (not used by any gameplay roll itself).
static func random_seed() -> int:
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	return rng.randi_range(1, 999_999_999)
