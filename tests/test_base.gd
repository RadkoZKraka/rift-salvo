extends SceneTree
## Base for headless tests: `extends "res://tests/test_base.gd"`, implement
## _run() (may await frames) and call check(). Run all: tests/run_tests.sh
## Classes that use the Game autoload must be reached through load() at runtime,
## because the test script itself is compiled before autoloads exist.

var failures := 0
var passes := 0
var game: Node


func _initialize() -> void:
	game = root.get_node("Game")
	_start.call_deferred()


func _start() -> void:
	await _run()
	print("RESULT %s: %d passed, %d failed" % [get_script().resource_path.get_file(), passes, failures])
	quit(1 if failures > 0 else 0)


func _run() -> void:
	pass


func check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		passes += 1
		print("PASS ", name)
	else:
		failures += 1
		print("FAIL ", name, ("  -- " + detail) if detail != "" else "")


func near(a: float, b: float, eps: float = 1e-6) -> bool:
	return absf(a - b) <= eps


func frames(n: int) -> void:
	for i in n:
		await physics_frame


## Starts the real game scene (Main) and returns it.
func start_main(args_seed: int = 666) -> Node:
	game.pending_seed = args_seed
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await frames(2)
	return main
