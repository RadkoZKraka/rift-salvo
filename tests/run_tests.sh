#!/bin/sh
# Runs every tests/test_*.gd headless. Usage: tests/run_tests.sh [godot-binary] [filter]
# Uses --test-saves, so the player's own save files are never touched.
cd "$(dirname "$0")/.." || exit 1
GODOT="${1:-${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}}"
[ -x "$GODOT" ] || GODOT="$HOME/Downloads/Godot.app/Contents/MacOS/Godot"
FILTER="${2:-}"
fail=0
for t in tests/test_*.gd; do
	case "$t" in *test_base.gd) continue ;; esac
	[ -n "$FILTER" ] && case "$t" in *"$FILTER"*) ;; *) continue ;; esac
	out=$("$GODOT" --headless --path . --fixed-fps 60 -s "res://$t" -- --test-saves 2>&1)
	code=$?
	echo "$out" | grep -E "^(FAIL|RESULT)|SCRIPT ERROR|Parse Error" 
	[ $code -ne 0 ] && fail=1
	echo "$out" | grep -q "SCRIPT ERROR" && fail=1
done
[ $fail -eq 0 ] && echo "ALL TESTS PASSED" || echo "SOME TESTS FAILED"
exit $fail
