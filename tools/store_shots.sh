#!/usr/bin/env bash
# Take the store page's screenshots from the game: tools/store_shots.gd plays each one through the
# real app and writes site/shots/NN.jpg. Needs Godot 4.7.2 (the editor binary, not --headless:
# a headless engine draws nothing) and a display; with no DISPLAY it runs under xvfb-run, which
# renders with Mesa's software GL.
#
#   tools/store_shots.sh                 # every shot
#   tools/store_shots.sh pins discs      # only these (names are in store_shots.gd)
#
# GODOT names the binary if `godot` is not on PATH.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT="${GODOT:-godot}"
OUT="$ROOT/site/shots"

# A fresh checkout needs the class cache before a script can name the game's classes.
if [ ! -d "$ROOT/src/.godot" ]; then
  "$GODOT" --headless --path "$ROOT/src" --import >/dev/null 2>&1 || true
fi

RUN=("$GODOT" --path "$ROOT/src" --resolution 1920x1080 --fixed-fps 60 --audio-driver Dummy
  -s "$ROOT/tools/store_shots.gd" -- "$OUT" "$@")
if [ -z "${DISPLAY:-}" ]; then
  xvfb-run -a -s "-screen 0 1920x1080x24" "${RUN[@]}"
else
  "${RUN[@]}"
fi
