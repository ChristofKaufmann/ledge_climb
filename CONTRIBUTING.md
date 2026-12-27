# Contributing to Ledge Climb

This file describes the mod in detail: the exact rules for a climb, the animation, how it deals with network delay, the API for other mods, debugging and the tests. Players find an overview in [README.md](README.md). Background on why the code is the way it is, learned by trying things out, is in [AGENTS.md](AGENTS.md).

Bug reports and pull requests are welcome. Please add user-facing changes to [CHANGELOG.md](CHANGELOG.md) under `Unreleased`.

## Rules

A climb starts when all of these are true:

- The player walks towards the ledge: forward is pressed, and with a sideways key as well, the walking direction is at most 60 degrees away from the ledge. Jumping in place, jumping while walking sideways along a wall or walking backwards into it gives a normal jump.
- The player presses or holds jump, standing or in the air during a jump or fall (e.g. after jumping over a gap). Not while flying or gliding, and not when falling faster than 13 blocks per second (about 4.3 blocks of free fall).
- The player stands directly in front of the ledge and looks towards it. In the air, the wall may still be up to 0.6 blocks away; the climb carries the player on to it while pulling up. Of the four direct neighbors, the one closest to the look direction counts; diagonal ones never do. In a corner with ledges in front and to the right, looking less than 45 degrees to the right climbs the front one.
- The top of the ledge is within reach of the hands: it must be higher than the rest of the jump gets the player (lower ledges are reached by the jump itself), at least 0.3 blocks above the feet and at most 1.8. Jumping from the ground counts as the start of a jump, so the climb starts as soon as the jump has carried the player high enough. At the top of a normal jump, the hands reach about 2.85 blocks above the ground: a slab on a wall two blocks high can be climbed, a wall three blocks high cannot. Jumping higher, e.g. with a jump boost effect, reaches higher.
- A normal jump does not get the player up there. It carries the feet 1.05 to 1.08 blocks up, and the client steps up the last 0.2 blocks in the air, so ledges up to 1.277 blocks (Minetest Game) or 1.247 blocks (Mineclonia, VoxeLibre) are left to the jump. The mod computes this from the jump speed and gravity of the game and the player. The height counts from the solid ground in front of the ledge: with a slab or snow on both levels, the difference is still one block.
- There is room for the player on top of the ledge (two free blocks) and above the player's head all the way up.
- The top surface is at least half a block wide. Fence posts, glass panes and other thin nodes are not ledges, nor are nodes higher than a block (e.g. tall fences) and ladders.
- The player's head is not under water, and the player is not on a ladder or attached to something (e.g. a boat or cart).

Slabs work as expected: a bottom slab on top of a block is a ledge of 1.5 blocks, a top slab one of 2 blocks. A block with snow on it is jumped onto in Minetest Game (1.125 blocks) and climbed in Mineclonia and VoxeLibre from two layers of snow on (1.25 blocks; a single layer is not solid there).

### Water

- Wading through shallow water (feet in water, head above it) works like walking on land.
- Swimming at the surface of deep water, the player can climb out onto a ledge whose top is more than 0.4 and at most 2.1 blocks above the water surface. Without the mod, a swimming player cannot get out of the water even onto a block one block above the surface. Holding forward and jump, the player swims up; as soon as the head is above the water in front of such a ledge, the climb starts. This works in still water (liquid sources), not in flowing water.
- Under water, the player just swims.

### Holding the keys and cancelling

By default, forward and jump must be held until the player's feet are above the ledge, a bit less than half a second for a ledge two blocks high. Releasing one of them earlier cancels the climb, and the player drops back down. With the setting `ledge_climb_hold_jump` disabled, a short press on jump is enough.

In both modes, walking backwards (back key) cancels the climb while the feet are still below the ledge. The back key counts only once forward is released: with both held, the client sends neither to the server. Holding back while pressing jump starts no climb. After a cancelled climb, jump must be released before the player can climb again.

## Animation

The player model reaches up with both arms, pulls up with the body leaning forward and steps straight onto the ledge as soon as the feet are above it, only as far as needed to stand on it; from there the player walks on as they like. It keeps facing the look direction, as when walking. The animation rotates the bones `Arm_Left`, `Arm_Right`, `Leg_Left`, `Leg_Right` and `Body`, which the player models of Minetest Game, Mineclonia and VoxeLibre have; other player models with the same bone names work too. The bone overrides with interpolation need Luanti 5.9 or newer. The footstep sound of the ledge plays when the player arrives.

## Network delay and client hangs

- The climb is controlled by the server. In multiplayer it starts with the delay of the connection. In the air, the server knows the player's position only with a delay (positions arrive about every 0.05 to 0.1 seconds). So that a fast fall past a ledge is not missed between two positions, the mod also checks where the player will be 0.05 and 0.1 seconds later and may start the climb that much early. A climb that starts during a jump or fall can make the camera jerk a little. Jumping while standing at the wall, the player first hops a little on their own computer before the climb takes over.
- If the client hangs for a moment during a climb, it can report its old position afterwards, and the player would end up back where they started or inside the wall. For 1.5 seconds after a climb, the mod therefore puts a player who is still below the ledge where they started, or stuck in a block, onto the ledge (not while walking backwards).
- Mineclonia lowers the camera of players that are attached to something. The mod compensates for this during the climb.

## API

- `ledge_climb.find_ledge(player[, low[, high[, pos]]])` returns `{target = <feet position on the ledge>, dir = <unit vector towards the ledge, along x or z>, face = <distance from the position to the face of the ledge node>, node = <node>, def = <node definition>}` or `nil`. It looks at the position and look direction only, not at the keys or the player's motion. The top of the ledge must be above `low` and at most `high` (absolute heights; default: more than a normal jump reaches, see above, and at most 2.1 blocks above the player's feet); if several ledges fit, the lowest counts. `pos` is the feet position to look from instead of the player's (the mod uses it to look ahead along a jump). On the ground the player must almost touch the wall (center at most 0.65 from its face), in the air at most 0.9.
- `ledge_climb.try_climb(player[, low[, high[, pos[, start]]]])` starts a climb from `start` (default: the player's current position) if possible and returns `true` if it did. It does not check the keys either; whether jump must be held during the climb follows the setting.

## Settings

- `ledge_climb_hold_jump` (bool, default `true`): forward and jump must be held until the player is above the ledge; releasing them earlier cancels the climb. With `false`, a short press on jump is enough. Read at the start of each climb, so it can be changed while the server runs.
- `ledge_climb_trace` (bool, default `false`; in the settings menu only with "Show advanced settings"): for debugging, logs the position, velocity and keys of every player in every server step and the parameters of each climb to the action log (`debug.txt` or the server log). Read every server step, e.g. `/set -n ledge_climb_trace true` in the chat, `/set ledge_climb_trace false` to stop.

## Translations

The files `locale/ledge_climb.<language>.tr` translate the mod's description (`mod.conf`). Luanti 5.9 and later shows the translated description in the content list of the main menu, and ContentDB on the package page. The names and explanations of settings (`settingtypes.txt`) cannot be translated, because Luanti looks them up only in its own translations.

The left side of each line must match the English text exactly. When `description` in `mod.conf` changes, change it in every file as well. Keep translated descriptions within 200 characters; ContentDB cuts off the rest.

Corrections and further languages are very welcome: the translations other than German have not been checked by native speakers.

## Tests

Both scripts run real Luanti clients in virtual X displays and need `Xvfb` and `xdotool`.

- `tests/run.sh <gameid> [display [scenario,...]]` runs climbing scenarios (different ledges, obstacles, water, keys, parkour jumps over gaps, sprint jumps in Mineclonia and VoxeLibre) and reports which passed, for example `tests/run.sh minetest`, `tests/run.sh mineclone2` (VoxeLibre) or `tests/run.sh mineclonia :81 wall2,tap`. Needs ImageMagick for screenshots. With `TRACE=true`, the log contains the player's position and keys for every server step.
- `tests/record.sh <gameid> [dry|wade|swim|east]` records a climb as seen by another player and by the climber, on land, in shallow water, out of deep water or towards +x in third-person view. Needs `ffmpeg`.
