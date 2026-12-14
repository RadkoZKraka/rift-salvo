extends Node
## Autoload "Sfx": retro sound effects synthesised in code at startup (no audio files).
## Sfx.play("coin"). Each sound is a list of segments
## [wave, start_hz, end_hz, seconds, volume] played back to back; waves are
## "square", "saw", "sine", "tri" and "noise".

const RATE := 22050
const VOICES := 12

## name -> {segs, db, gap}. gap = minimum seconds between two plays (stops spam).
const DEFS := {
	"shoot": {"segs": [["square", 1250.0, 620.0, 0.05, 0.5]], "db": -17.0, "gap": 0.06},
	"enemy_shot": {"segs": [["tri", 620.0, 300.0, 0.08, 0.6]], "db": -16.0, "gap": 0.05},
	"hit": {"segs": [["square", 420.0, 240.0, 0.04, 0.6]], "db": -14.0, "gap": 0.03},
	"explode": {"segs": [["noise", 900.0, 120.0, 0.28, 0.9]], "db": -10.0, "gap": 0.03},
	"big_explode": {"segs": [["noise", 600.0, 50.0, 0.9, 1.0]], "db": -5.0, "gap": 0.2},
	"coin": {"segs": [["square", 1320.0, 1320.0, 0.04, 0.45], ["square", 1980.0, 1980.0, 0.07, 0.45]], "db": -15.0, "gap": 0.04},
	"powerup": {"segs": [["tri", 520.0, 520.0, 0.06, 0.7], ["tri", 660.0, 660.0, 0.06, 0.7], ["tri", 880.0, 880.0, 0.06, 0.7], ["tri", 1040.0, 1040.0, 0.12, 0.7]], "db": -9.0, "gap": 0.1},
	"shield": {"segs": [["sine", 900.0, 300.0, 0.25, 0.9]], "db": -8.0, "gap": 0.1},
	"player_die": {"segs": [["saw", 500.0, 60.0, 0.6, 0.7], ["noise", 500.0, 80.0, 0.5, 0.8]], "db": -6.0, "gap": 0.3},
	"dive": {"segs": [["sine", 1400.0, 500.0, 0.45, 0.5]], "db": -18.0, "gap": 0.25},
	"wave_clear": {"segs": [["square", 660.0, 660.0, 0.08, 0.5], ["square", 880.0, 880.0, 0.08, 0.5], ["square", 1320.0, 1320.0, 0.2, 0.5]], "db": -12.0, "gap": 0.5},
	"wave_start": {"segs": [["saw", 220.0, 440.0, 0.25, 0.5]], "db": -13.0, "gap": 0.5},
	"boss_warning": {"segs": [["square", 330.0, 330.0, 0.22, 0.6], ["sine", 0.0, 0.0, 0.08, 0.0], ["square", 330.0, 330.0, 0.22, 0.6], ["sine", 0.0, 0.0, 0.08, 0.0], ["square", 247.0, 247.0, 0.4, 0.6]], "db": -9.0, "gap": 1.0},
	"click": {"segs": [["square", 900.0, 900.0, 0.025, 0.5]], "db": -16.0, "gap": 0.02},
	"buy": {"segs": [["square", 784.0, 784.0, 0.06, 0.5], ["square", 1175.0, 1175.0, 0.12, 0.5]], "db": -11.0, "gap": 0.05},
	"error": {"segs": [["saw", 160.0, 120.0, 0.18, 0.6]], "db": -11.0, "gap": 0.1},
	"select": {"segs": [["tri", 660.0, 990.0, 0.1, 0.7]], "db": -10.0, "gap": 0.05},
	"extra_life": {"segs": [["square", 1047.0, 1047.0, 0.08, 0.5], ["square", 1319.0, 1319.0, 0.08, 0.5], ["square", 1568.0, 1568.0, 0.08, 0.5], ["square", 2093.0, 2093.0, 0.2, 0.5]], "db": -10.0, "gap": 0.5},
}

var enabled := true
## Added to every sound's volume (options menu: OFF / LOW / MED / HIGH).
var master_db := 0.0
const BOOST_DB := 6.0  # phone speakers need it
var _streams := {}
var _last := {}
var _players: Array[AudioStreamPlayer] = []
var _next := 0


## Own RNG for pitch jitter: sound settings must never shift gameplay randomness.
var _pitch_rng := RandomNumberGenerator.new()


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS  # menus and the shop run while paused
	_pitch_rng.randomize()
	for i in VOICES:
		var p := AudioStreamPlayer.new()
		add_child(p)
		_players.append(p)
	for id: String in DEFS:
		_streams[id] = _build(DEFS[id].segs)


func play(id: String, pitch_jitter: float = 0.05) -> void:
	if not enabled or not _streams.has(id):
		return
	var now := Time.get_ticks_msec() / 1000.0
	if now - float(_last.get(id, -10.0)) < DEFS[id].gap:
		return
	_last[id] = now
	var p := _players[_next]
	_next = (_next + 1) % VOICES
	p.stream = _streams[id]
	p.volume_db = DEFS[id].db + BOOST_DB + master_db
	p.pitch_scale = 1.0 + _pitch_rng.randf_range(-pitch_jitter, pitch_jitter)
	p.play()


func _build(segs: Array) -> AudioStreamWAV:
	var data := PackedByteArray()
	var phase := 0.0
	var noise_hold := 0.0
	var noise_t := 0.0
	var rng := RandomNumberGenerator.new()
	rng.seed = 1234  # deterministic sounds; keeps the game's own RNG (daily seed) untouched
	for seg: Array in segs:
		var wave: String = seg[0]
		var f0: float = seg[1]
		var f1: float = seg[2]
		var n := int(float(seg[3]) * RATE)
		var vol: float = seg[4]
		for i in n:
			var t := float(i) / maxf(n - 1, 1)
			var f := f0 * pow(f1 / f0, t) if f0 > 0.0 and f1 > 0.0 else 0.0
			phase = fmod(phase + f / RATE, 1.0)
			var s := 0.0
			match wave:
				"square":
					s = 1.0 if phase < 0.5 else -1.0
				"saw":
					s = phase * 2.0 - 1.0
				"tri":
					s = 1.0 - 4.0 * absf(phase - 0.5)
				"sine":
					s = sin(phase * TAU)
				"noise":
					# Sample-and-hold noise: the "frequency" sets how gritty it sounds.
					noise_t += f / RATE
					if noise_t >= 1.0:
						noise_t = fmod(noise_t, 1.0)
						noise_hold = rng.randf_range(-1.0, 1.0)
					s = noise_hold
			var attack := minf(1.0, i / (0.004 * RATE))
			var env := attack * pow(1.0 - t, 1.6)
			var v := clampi(int(s * env * vol * 26000.0), -32768, 32767)
			data.append(v & 0xFF)
			data.append((v >> 8) & 0xFF)
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = RATE
	wav.stereo = false
	wav.data = data
	return wav
