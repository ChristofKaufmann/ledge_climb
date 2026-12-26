#!/bin/bash
# Records a climb as seen by another player and by the climber: starts a server
# and two clients ("observer" and "climber") in virtual X displays, presses
# forward and jump in the climber's window and records both displays with ffmpeg.
# Needs: luanti, Xvfb, xdotool, ffmpeg.
# Usage: tests/record.sh <gameid> [dry|wade|swim|east]   e.g. tests/record.sh minetest
# Scenes: dry (default), wade (water one block deep), swim (the climber starts
# under water, swims up holding forward and jump and climbs out onto a wall one
# block above the surface), east (climb towards +x, climber in third-person view).
# Output: observer.mp4, climber.mp4 and observer frames (30 fps) in a temp dir.
set -u
GAME=${1:?usage: $0 <gameid> [dry|wade|swim|east]}
SCENE=${2:-dry}
HOLD=0.8; DUR=2.4
[ "$SCENE" = swim ] && HOLD=2.5 && DUR=4
PORT=30290
MOD_DIR=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d)
W=$TMP/world
mkdir -p "$W/worldmods" "$TMP/frames"
ln -s "$MOD_DIR" "$W/worldmods/ledge_climb"
cp -r "$MOD_DIR/tests/climbshow" "$W/worldmods/climbshow"
printf 'gameid = %s\nbackend = sqlite3\ncreative_mode = false\nenable_damage = false\n' "$GAME" > "$W/world.mt"
printf 'port = %s\nenable_damage = false\nclimbshow_scene = %s\n' "$PORT" "$SCENE" > "$TMP/server.conf"
printf 'screen_w = 960\nscreen_h = 720\nenable_sound = false\nlanguage = en\n' > "$TMP/client.conf"
LOG=$TMP/server.txt

luanti --server --world "$W" --config "$TMP/server.conf" --logfile "$LOG" >/dev/null 2>&1 & SP=$!
Xvfb :88 -screen 0 960x720x24 >/dev/null 2>&1 & X1=$!
Xvfb :89 -screen 0 960x720x24 >/dev/null 2>&1 & X2=$!
sleep 3
DISPLAY=:88 luanti --go --address 127.0.0.1 --port $PORT --name observer --config "$TMP/client.conf" --logfile "$TMP/observer.txt" >/dev/null 2>&1 & C1=$!
sleep 2
DISPLAY=:89 luanti --go --address 127.0.0.1 --port $PORT --name climber --config "$TMP/client.conf" --logfile "$TMP/climber.txt" >/dev/null 2>&1 & C2=$!
for _ in $(seq 900); do sleep 0.1; grep -q "climbshow\] ready" "$LOG" 2>/dev/null && break; done

ffmpeg -loglevel error -y -f x11grab -framerate 30 -video_size 960x720 -i :88 -t $DUR "$TMP/observer.mp4" & F1=$!
ffmpeg -loglevel error -y -f x11grab -framerate 30 -video_size 960x720 -i :89 -t $DUR "$TMP/climber.mp4" & F2=$!
sleep 0.3
WID=$(DISPLAY=:89 xdotool search --class luanti | head -1)
DISPLAY=:89 xdotool windowfocus "$WID"
DISPLAY=:89 xdotool keydown w; sleep 0.2
DISPLAY=:89 xdotool keydown space; sleep $HOLD; DISPLAY=:89 xdotool keyup space w
wait $F1 $F2
kill $C1 $C2 2>/dev/null; sleep 1; kill $SP 2>/dev/null; sleep 2; kill $X1 $X2 2>/dev/null

ffmpeg -loglevel error -i "$TMP/observer.mp4" -vf fps=30 "$TMP/frames/f%03d.png"
grep -E "ERROR" "$LOG" | head -5
echo "Videos and frames: $TMP"
