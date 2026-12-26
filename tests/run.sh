#!/bin/bash
# Runs the climbing scenarios in a real Luanti client inside a virtual X display
# and presses and releases the keys each scenario asks for (mostly forward, then
# jump) with xdotool.
# Needs: luanti, Xvfb, xdotool, ImageMagick.
# Usage: tests/run.sh <gameid> [display [scenario,...]]   e.g. tests/run.sh minetest :81
# TRACE=true logs the player's position and keys every server step.
# LATENCY=<ms> delays every packet between client and server by that much (in
# a network namespace of its own, with tc netem; no root needed), JITTER=<ms>
# varies that delay (netem reorders packets then).
# CAMLOG=true loads a client-side mod that logs the camera height every frame.
set -u
GAME=${1:?usage: $0 <gameid> [display]}
DISP=${2:-:81}
ONLY=${3:-}
TRACE=${TRACE:-false}
LATENCY=${LATENCY:-}
JITTER=${JITTER:-0}
CAMLOG=${CAMLOG:-false}
MOD_DIR=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d)
W=$TMP/world
mkdir -p "$W/worldmods" "$TMP/shots"
ln -s "$MOD_DIR" "$W/worldmods/ledge_climb"
cp -r "$MOD_DIR/tests/climbtest" "$W/worldmods/climbtest"
printf 'gameid = %s\nbackend = sqlite3\ncreative_mode = false\nenable_damage = false\n' "$GAME" > "$W/world.mt"
printf 'screen_w = 1280\nscreen_h = 720\nenable_sound = false\nlanguage = en\nport = 30%03d\nclimbtest_only = %s\nclimbtest_trace = %s\n' "${DISP#:}" "$ONLY" "$TRACE" > "$TMP/client.conf"
LOG=$TMP/log.txt
CLIENT_ENV=()
if $CAMLOG; then
	# client-side mod in a user path of its own (singleplayer: the server
	# reads the same config, so csm_restriction_flags applies too)
	mkdir -p "$TMP/user/clientmods/camlog"
	printf 'name = camlog\n' > "$TMP/user/clientmods/camlog/mod.conf"
	cat > "$TMP/user/clientmods/camlog/init.lua" <<'LUA'
core.register_globalstep(function()
	local p = core.localplayer and core.localplayer:get_pos()
	if p then
		core.log("action", ("[camlog] t=%d y=%.3f z=%.3f cam=%.3f"):format(
			core.get_us_time(), p.y, p.z, core.camera:get_pos().y))
	end
end)
LUA
	printf 'load_mod_camlog = true\n' > "$TMP/user/clientmods/mods.conf"
	printf 'enable_client_modding = true\ncsm_restriction_flags = 0\n' >> "$TMP/client.conf"
	CLIENT_ENV=(LUANTI_USER_PATH="$TMP/user")
fi

Xvfb "$DISP" -screen 0 1280x720x24 >/dev/null 2>&1 & XP=$!
sleep 1
CLIENT=(luanti --go --world "$W" --name tester --config "$TMP/client.conf" --logfile "$LOG")
if [ -n "$LATENCY" ]; then
	# unshare and sh exec the client, so $LP is the client's PID (for stall)
	env DISPLAY="$DISP" "${CLIENT_ENV[@]}" unshare -rn sh -c \
		'ip link set lo up && tc qdisc add dev lo root netem delay "$0"ms "$1"ms && shift && exec "$@"' \
		"$LATENCY" "$JITTER" "${CLIENT[@]}" >/dev/null 2>&1 & LP=$!
else
	env DISPLAY="$DISP" "${CLIENT_ENV[@]}" "${CLIENT[@]}" >/dev/null 2>&1 & LP=$!
fi

seen=""
for _ in $(seq 3000); do
	sleep 0.1
	grep -q "SUMMARY" "$LOG" 2>/dev/null && break
	r=$(grep -o "climbtest\] ready [a-z0-9_]*" "$LOG" 2>/dev/null | tail -1 | awk '{print $3}')
	if [ -n "$r" ] && [ "$r" != "$seen" ]; then
		seen=$r
		WID=$(DISPLAY=$DISP xdotool search --class luanti 2>/dev/null | head -1)
		[ -n "$WID" ] && DISPLAY=$DISP xdotool windowfocus "$WID" 2>/dev/null
		line=$(grep -o "climbtest\] ready .*" "$LOG" | tail -1)
		# key events: key@seconds presses a key, -key@seconds releases it,
		# stall@seconds stops the client for 1.2 seconds
		events=$(echo "$line" | sed 's/.* keys=\([^ ]*\).*/\1/' | tr , ' ')
		hold=$(echo "$line" | sed 's/.* hold=\([0-9.]*\).*/\1/')
		# mid-climb screenshot, in the background: it takes about a second and
		# would otherwise keep the keys pressed that much longer
		(sleep 0.4; DISPLAY=$DISP import -window root "$TMP/shots/$r.png") &
		now=0; pressed=""
		for ev in $events; do
			k=${ev%@*}; t=${ev#*@}
			sleep "$(awk -v t="$t" -v n="$now" 'BEGIN { print (t > n ? t - n : 0) }')"
			now=$(awk -v t="$t" -v n="$now" 'BEGIN { print (t > n ? t : n) }')
			if [ "$k" = stall ]; then
				# simulate a client that hangs for a moment (in the background,
				# so that keys can be released meanwhile)
				(kill -STOP "$LP"; sleep 1.2; kill -CONT "$LP") &
			elif [ "${k#-}" != "$k" ]; then
				DISPLAY=$DISP xdotool keyup "${k#-}"
			else
				DISPLAY=$DISP xdotool keydown "$k"; pressed="$pressed $k"
			fi
		done
		sleep "$(awk -v h="$hold" -v n="$now" 'BEGIN { print (h > n ? h - n : 0) }')"
		for k in $pressed; do DISPLAY=$DISP xdotool keyup "$k"; done
	fi
done
wait $(jobs -p | grep -vx -e "$LP" -e "$XP") 2>/dev/null   # pending screenshots
kill "$LP" 2>/dev/null; sleep 2; kill "$XP" 2>/dev/null
grep -E "climbtest\] (result|SUMMARY)|ERROR" "$LOG" | sed 's/^.*: //'
echo "Log and screenshots: $TMP"
grep -q "SUMMARY" "$LOG" && ! grep -q "FAIL" "$LOG"
