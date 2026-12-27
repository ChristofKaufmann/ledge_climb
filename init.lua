-- Ledge Climb: jump against a ledge that is too high for a normal jump
-- (up to two and a half blocks) and the player
-- pulls themself up onto it.

local modname = core.get_current_modname()

ledge_climb = {}

-- Ledge heights (top of the ledge minus the player's feet) that find_ledge
-- looks for by default, from what a normal jump reaches (see jump_reach) up to
-- MAX_HEIGHT, which is also how far the hands reach above the water surface when
-- swimming. Jumps (also from the ground) and falls use AIR_REACH and
-- AIR_MIN_HEIGHT.
local MAX_HEIGHT = 2.1
-- In the air, the client lifts a player who touches a wall onto it if its top
-- is at most this far above the feet (LocalPlayer::move; on the ground 0.6).
-- So a normal jump gets up ledges higher than the jump itself: 1.277 blocks in
-- Minetest Game, 1.247 in Mineclonia and VoxeLibre (tried out: 1.25 works in
-- the former only).
local AIR_STEP = 0.2
-- In the air, the hands reach this far above the feet: at the top of a normal
-- jump (feet 1.03 to 1.08 blocks up) ledges up to about 2.85 blocks above the
-- ground, a slab on a wall two blocks high, but not a wall three blocks high,
-- also not from shallow water, where swimming up first carries the feet to
-- about 1.14 (1.9 was tried first and reached 3.04 there). Jumping higher
-- (jump boost) reaches higher.
local AIR_REACH = 1.8
-- In the air, the ledge must be higher than the rest of the jump gets the
-- player (with AIR_STEP), and at least this high above the feet.
local AIR_MIN_HEIGHT = 0.3
-- Swimming at the surface, heights are measured from the water surface and
-- lower ledges count too: they cannot be reached by swimming either.
local SWIM_MIN_HEIGHT = 0.4
-- No catching a ledge when falling faster (about 4.3 blocks of free fall; a
-- running jump down one block over a gap of four reaches the far wall at
-- 11 to 13 blocks per second).
local MAX_FALL_SPEED = 13 -- blocks per second
-- In the air, the vertical speed must fit a jump or fall that started on the
-- ground (no flying, no gliding): at most the jump speed minus gravity times
-- the time since then, plus this much for the delay of the reported positions.
local BALLISTIC_TOLERANCE = 3 -- blocks per second
-- Maximum distance from the player's center to the face of the ledge. The
-- collision box has a radius of 0.3, so standing, the player must almost touch
-- the wall. In the air, the ledge can be grabbed from a bit farther away
-- (AIR_GRAB; at most 1, so that the ledge is always the direct neighbor of the
-- player's node); the climb then carries the player on to the wall while
-- pulling up. That gives more time to catch a ledge between two position
-- packets of the client.
local REACH = 0.65
local AIR_GRAB = 0.9
-- The climb keeps the collision box this far off the wall. Client positions
-- reach the server rounded, so a player touching the wall can start inside it
-- by a hair; put there by the mover, the client then stands on the edges of
-- the wall's blocks after a cancelled climb, and hops up the wall with jump
-- held.
local WALL_GAP = 0.01 -- blocks
-- The server sees a client position only about every 0.05 to 0.1 s. Falling
-- fast, the ledge is in reach for about as long, so in the air the mod also
-- checks where the player will be this many seconds later.
local LOOKAHEAD = {0.05, 0.1}
local COOLDOWN = 0.25 * 1e6    -- microseconds
-- Movement: straight up, and forward onto the ledge as soon as the feet are
-- above it, only as far as needed to stand on it.
local UP_SPEED = 4        -- blocks per second
local FORWARD_SPEED = 3   -- blocks per second
local LIFT_EXTRA = 0.1    -- rise a bit higher than the ledge to avoid scraping its edge
-- How far the player's center ends up past the edge of the ledge. A player
-- stands on a block as long as the collision box (radius 0.3) overlaps it at
-- all; the rest is a margin for a client that shows the mover a bit late.
local STEP_ONTO = 0.15    -- blocks
-- Time the mover rests on the target before the player is detached, so that
-- the client's smoothed position of the mover has arrived there.
local SETTLE_TIME = 0.1   -- seconds
-- A climb needs the movement keys to point towards the ledge: forward pressed
-- and the walking direction at most this far from the direction to the ledge.
local MAX_MOVE_ANGLE = 60 -- degrees
-- After a climb, the position is checked this long for signs of a client that
-- hung during the climb (see check_arrival).
local ARRIVAL_CHECK = 1.5 * 1e6 -- microseconds
-- After the detach, position packets the client sent while it still was
-- attached keep arriving for about a round trip. They hold the client's
-- (late) view of the climb, e.g. below the ledge. For the round trip time plus
-- twice the jitter plus this margin (the client sends its position about every
-- 0.09 s), the mod neither checks the arrival nor starts a new climb while the
-- reported position lies on the path of the climb. A position off that path
-- (see is_fresh) shows that the client has moved on and is used at once.
local STALE_MARGIN = 0.1 -- seconds
-- How far off the path of the climb a reported position must be to count as
-- one from after the detach.
local FRESH_DISTANCE = 0.05 -- blocks

-- Climbing animation: bone rotations in degrees (x, y, z), relative to the
-- current animation of the player model. Positive x swings arms and legs
-- forward and leans the body back. Works with the player models of
-- Minetest Game and Mineclonia; bones a model does not have are ignored.
local POSES = {
	reach = {Arm_Right = {165, 0, -10}, Arm_Left = {165, 0, 10}},
	pull = {
		Arm_Right = {70, 0, -10}, Arm_Left = {70, 0, 10},
		Leg_Left = {55, 0, 0}, Leg_Right = {-10, 0, 0},
		Body = {-20, 0, 0},
	},
	step = {
		Arm_Right = {25, 0, -5}, Arm_Left = {25, 0, 5},
		Leg_Right = {50, 0, 0}, Leg_Left = {-15, 0, 0},
		Body = {-10, 0, 0},
	},
}
local BONES = {"Arm_Left", "Arm_Right", "Leg_Left", "Leg_Right", "Body"}
local REACH_TIME = 0.08   -- seconds to raise the arms
local RELEASE_TIME = 0.15 -- seconds to return to the normal pose

-- Setting ledge_climb_trace (for debugging; in the settings menu only with
-- "Show advanced settings"): logs the players' positions every server step
-- and the parameters of each climb (action log, with the server time in
-- microseconds).
local function trace(fmt, ...)
	if core.settings:get_bool("ledge_climb_trace", false) then
		core.log("action", ("[ledge_climb trace] t=%d "):format(core.get_us_time()) .. fmt:format(...))
	end
end

local climbs = {}        -- player name -> mover entity object
local takeoff = {}       -- player name -> time (microseconds) of the last ground contact or jump
local last_vy = {}       -- player name -> vertical speed in the previous server step
local cooldown_until = {}
local wait_release = {}  -- player name -> true after a cancelled climb, until jump is released
local arrivals = {}      -- player name -> {start, target, ...} after a climb (see finish_climb)

local function round(x)
	return math.floor(x + 0.5)
end

-- Returns walkable, node, def. Unloaded or unknown nodes count as solid.
local function get_solid(pos)
	local node = core.get_node_or_nil(pos)
	if not node or node.name == "ignore" then
		return true
	end
	local def = core.registered_nodes[node.name]
	if not def then
		return true
	end
	return def.walkable ~= false, node, def
end

local function is_free(pos)
	return not get_solid(pos)
end

-- Whether the nodes of a column are free from node y1 up to height top.
local function column_free(x, z, y1, top)
	for y = y1, math.floor(top + 0.5 - 1e-3) do
		if not is_free({x = x, y = y, z = z}) then
			return false
		end
	end
	return true
end

-- Height of the player's collision box above their feet and its horizontal radius.
local function body_size(player)
	local box = player:get_properties().collisionbox
	if not box then
		return 1.77, 0.3
	end
	return box[5], math.max(-box[1], box[4], -box[3], box[6])
end

local function clamp(x, low, high)
	return math.max(low, math.min(high, x))
end

-- Minimum width of the top surface: thinner things (fence posts, glass
-- panes) are not ledges.
local MIN_FOOTPRINT = 0.5

-- Appends the boxes of a box list ({x1, y1, z1, x2, y2, z2} or a list of those).
local function add_boxes(list, boxes)
	if type(boxes) ~= "table" then
		return
	end
	if type(boxes[1]) == "number" then
		boxes = {boxes}
	end
	for _, b in ipairs(boxes) do
		list[#list + 1] = {
			math.min(b[1], b[4]), math.min(b[2], b[5]), math.min(b[3], b[6]),
			math.max(b[1], b[4]), math.max(b[2], b[5]), math.max(b[3], b[6]),
		}
	end
end

-- Height of the walkable surface of a node relative to its center, or nil if
-- the node is not suitable as a ledge (fences, ladders, odd collision boxes).
local function surface_height(node, def)
	if def.climbable or (def.liquidtype and def.liquidtype ~= "none") then
		return nil
	end
	local box = def.collision_box
	if not box and def.drawtype == "nodebox" then
		box = def.node_box
	end
	if not box or box.type == "regular" then
		return 0.5
	end

	local boxes = {}
	if box.type == "fixed" then
		add_boxes(boxes, box.fixed)
	elseif box.type == "connected" then
		-- Use all parts: a fence post with rails is as high as its highest part.
		for key, b in pairs(box) do
			if key == "fixed" or key:find("^connect_") or key:find("^disconnected") then
				add_boxes(boxes, b)
			end
		end
	else
		return nil -- leveled, wallmounted: height depends on param2
	end
	if #boxes == 0 then
		return nil
	end

	local p2type = def.paramtype2
	if p2type == "facedir" or p2type == "colorfacedir" then
		local axis = math.floor((node.param2 % 32) / 4)
		if axis == 5 then
			-- upside down (e.g. top slabs): mirror vertically
			for _, b in ipairs(boxes) do
				b[2], b[5] = -b[5], -b[2]
			end
		elseif axis ~= 0 then
			return 0.5 -- rotated sideways: approximate as a full block
		end
	end

	local top = -0.5
	for _, b in ipairs(boxes) do
		top = math.max(top, b[5])
	end
	if top > 0.5 then
		return nil -- higher than a block (tall fences, walls)
	end
	-- Rotation around the vertical axis does not change the smaller width.
	local footprint = 0
	for _, b in ipairs(boxes) do
		if b[5] >= top - 0.01 then
			footprint = math.max(footprint, math.min(b[4] - b[1], b[6] - b[3]))
		end
	end
	if footprint < MIN_FOOTPRINT then
		return nil
	end
	return top
end

-- Jump speed and gravity of the player as the client applies them (the client
-- doubles the gravity setting).
local function jump_physics(player)
	local o = player:get_physics_override()
	local speed = (tonumber(core.settings:get("movement_speed_jump")) or 6.5) * (o.jump or 1)
	local gravity = 2 * (tonumber(core.settings:get("movement_gravity")) or 9.81) * (o.gravity or 1)
	return speed, math.max(gravity, 0.1)
end

-- Height of the ledges the player gets up from the ground with a normal jump. At
-- least a block, so that stairs are no ledges with a reduced jump either.
local function jump_reach(player)
	local speed, gravity = jump_physics(player)
	return math.max(speed ^ 2 / (2 * gravity) + AIR_STEP, 1.01)
end

-- Whether there is solid ground at node (x, y, z) or the one below, in front of
-- a ledge with the top at top, at most reach (see jump_reach) lower than that
-- top: a step that walking or a normal jump gets up, no ledge to climb. Liquids
-- do not count (swimming out needs a climb).
local function is_step(x, y, z, top, reach)
	for ny = y, y - 1, -1 do
		local node = core.get_node_or_nil({x = x, y = ny, z = z})
		local def = node and core.registered_nodes[node.name]
		if not def then
			return false
		end
		if def.walkable ~= false then
			local surface = surface_height(node, def)
			return surface ~= nil and ny + surface >= top - reach
		end
	end
	return false
end

-- Looks for a climbable ledge in front of the player whose top is above low
-- and at most high (absolute heights; default: more than a normal jump reaches
-- and at most MAX_HEIGHT above the player's feet). If several fit, the lowest one counts.
-- pos (optional) is the feet position to look from instead of the player's,
-- e.g. where a jump will have carried the player a moment later. From the
-- ground, the player must almost touch the wall (REACH), in the air not quite
-- (AIR_GRAB).
-- Returns {target = feet position on the ledge, dir = direction to the ledge
-- (a unit vector along x or z), face = distance from pos to the face of the
-- ledge node, node = ledge node, def = its definition} or nil.
function ledge_climb.find_ledge(player, low, high, pos)
	pos = pos or player:get_pos()
	local reach = jump_reach(player)
	low = low or pos.y + reach
	high = high or pos.y + MAX_HEIGHT
	-- The direct neighbor in the direction closest to the look direction (at
	-- most 45 degrees off). Never a diagonal one: that would cut corners.
	local yaw = player:get_look_horizontal()
	local lx, lz = -math.sin(yaw), math.cos(yaw)
	local px, pz = round(pos.x), round(pos.z)
	local dx, dz = 0, 0
	if math.abs(lx) > math.abs(lz) then
		dx = lx > 0 and 1 or -1
	else
		dz = lz > 0 and 1 or -1
	end
	local gap = dx ~= 0 and (px + dx * 0.5 - pos.x) * dx or (pz + dz * 0.5 - pos.z) * dz
	local grounded = get_solid({x = px, y = round(pos.y - 0.1), z = pz})
	if gap > (grounded and REACH or AIR_GRAB) then
		return nil
	end
	local fx, fz = px + dx, pz + dz
	local height_body, radius = body_size(player)

	local fy = round(pos.y) -- node containing the player's feet
	-- Surfaces lie between 0.5 below and 0.5 above a node's center.
	for y = math.floor(low - 0.5), math.ceil(high + 0.5) do
		local ledge_pos = {x = fx, y = y, z = fz}
		local solid, node, def = get_solid(ledge_pos)
		if solid and node then
			local surface = surface_height(node, def)
			if surface then
				local target_y = y + surface
				if target_y > low and target_y <= high
						-- no step up from solid ground right in front of it
						and not is_step(px, y - 1, pz, target_y, reach)
						-- room for the player on top of the ledge
						and is_free({x = fx, y = y + 1, z = fz})
						and is_free({x = fx, y = y + 2, z = fz})
						-- room to rise in the player's own column, up to the
						-- head at the highest point
						and column_free(px, pz, fy + 1, target_y + LIFT_EXTRA + height_body) then
					-- Step straight forward, STEP_ONTO past the edge; keep the
					-- sideways position, as far as the collision box stays
					-- within the ledge node.
					local side = 0.5 - radius
					local onto = 0.5 - math.min(STEP_ONTO, 0.5) -- target from the node center, backwards
					local tx = dx ~= 0 and fx - dx * onto or clamp(pos.x, fx - side, fx + side)
					local tz = dz ~= 0 and fz - dz * onto or clamp(pos.z, fz - side, fz + side)
					return {
						target = vector.new(tx, target_y, tz),
						dir = vector.new(dx, 0, dz),
						face = gap,
						node = node,
						def = def,
					}
				end
			end
		end
	end
	return nil
end

-- Returns the forward and sideways input (my, mx) and the walking direction
-- (vx, vz, not normalized) the movement keys or the joystick give.
local function walking_direction(player, control)
	local mx, my = control.movement_x, control.movement_y
	if not mx or (mx == 0 and my == 0) then
		-- older engines and clients: keys only
		mx = (control.right and 1 or 0) - (control.left and 1 or 0)
		my = (control.up and 1 or 0) - (control.down and 1 or 0)
	end
	local yaw = player:get_look_horizontal()
	-- forward is (-sin, cos), right is (cos, sin)
	return my, mx, -math.sin(yaw) * my + math.cos(yaw) * mx, math.cos(yaw) * my + math.sin(yaw) * mx
end

-- Whether the player walks towards the ledge in direction dir: forward is
-- pressed and the walking direction (forward plus sideways) is at most
-- MAX_MOVE_ANGLE away from dir.
local function walks_towards(player, control, dir)
	local my, _, vx, vz = walking_direction(player, control)
	if not control.up or my <= 0 then
		return false
	end
	local len = math.sqrt(vx * vx + vz * vz)
	return vx * dir.x + vz * dir.z >= len * math.cos(math.rad(MAX_MOVE_ANGLE))
end

-- The horizontal velocity (x, z) the client accelerates towards with the
-- current movement keys, and how fast it gets there (blocks per second
-- squared), as the engine computes it: walking (or sneaking) speed in the
-- walking direction, with the air acceleration (it is only used for jumps and
-- falls).
local function walk_target(player, control)
	local _, _, vx, vz = walking_direction(player, control)
	local o = player:get_physics_override()
	local len = math.sqrt(vx * vx + vz * vz)
	local f = 0
	if len > 0 then
		local speed = control.sneak and (tonumber(core.settings:get("movement_speed_crouch")) or 1.35)
			or (tonumber(core.settings:get("movement_speed_walk")) or 4)
		-- (keys: full speed, also diagonally; a joystick: as far as tilted)
		f = speed * (o.speed or 1) * math.min(len, 1) / len
	end
	local accel = (tonumber(core.settings:get("movement_acceleration_air")) or 2) * (o.acceleration_air or 1)
	-- (the engine multiplies the setting by 10)
	return {x = vx * f, z = vz * f, accel = accel * 10}
end

local function on_ground(pos)
	return get_solid({x = round(pos.x), y = round(pos.y - 0.1), z = round(pos.z)})
end

local function node_def(x, y, z)
	local node = core.get_node_or_nil({x = x, y = y, z = z})
	return node and core.registered_nodes[node.name] or {}
end

local function is_liquid(def)
	return def.liquidtype ~= nil and def.liquidtype ~= "none"
end

-- Returns "blocked" on ladders and similar nodes and with the head under
-- water (no climbing there), "swimming" at the surface of deep water (feet in
-- a liquid source with more liquid below, head above), otherwise nil. Wading
-- through shallow water counts as being on land.
local function liquid_state(pos)
	local x, y, z = round(pos.x), round(pos.y), round(pos.z)
	local feet, head = node_def(x, y, z), node_def(x, y + 1, z)
	if feet.climbable or head.climbable or is_liquid(head) then
		return "blocked"
	end
	if feet.liquidtype == "source" and is_liquid(node_def(x, y - 1, z)) then
		return "swimming"
	end
	return nil
end

-- Bone overrides need Luanti 5.9 (interpolation on the client side).
local function set_pose(player, pose, duration)
	if not player.set_bone_override then
		return
	end
	for _, bone in ipairs(BONES) do
		local d = pose and pose[bone] or {0, 0, 0}
		player:set_bone_override(bone, {rotation = {
			vec = vector.new(math.rad(d[1]), math.rad(d[2]), math.rad(d[3])),
			interpolation = duration,
		}})
	end
end

-- Stops the game from changing the player's animation while climbing and
-- shows the standing animation as a base for the bone rotations.
-- Returns a function that undoes this.
local function hold_game_animation(player)
	local name = player:get_player_name()
	local attached, set_animation
	if core.global_exists("player_api") and player_api.player_attached then
		-- Minetest Game
		attached, set_animation = player_api.player_attached, player_api.set_animation
	elseif core.global_exists("mcl_player") and mcl_player.player_set_animation then
		-- VoxeLibre animates players unless marked as attached here; Mineclonia
		-- does not animate attached players anyway and maps the table to its
		-- own player data.
		attached, set_animation = mcl_player.player_attached, mcl_player.player_set_animation
	end
	if not set_animation then
		return function() end
	end
	local previous
	if attached then
		previous = attached[name]
		attached[name] = true
	end
	set_animation(player, "stand")
	return function()
		if attached then
			attached[name] = previous
		end
	end
end

-- Mineclonia lowers the eye height of attached players (riding pose). Returns
-- how much lower the camera would be while climbing, so that it can be
-- compensated.
local function attached_eye_drop(player)
	local riding = core.global_exists("mcl_player") and mcl_player.player_props_riding
	if not (riding and riding.eye_height) then
		return 0, nil
	end
	local eye = player:get_properties().eye_height or riding.eye_height
	return math.max(eye - riding.eye_height, 0), riding.eye_height
end

local function smoothstep(t)
	return t * t * (3 - 2 * t)
end

-- The t in 0..1 for which smoothstep(t) = s.
local function smoothstep_inverse(s)
	return 0.5 - math.sin(math.asin(1 - 2 * s) / 3)
end

-- Microseconds after the detach during which the client's reported positions
-- can still be from before it (see STALE_MARGIN).
local function stale_time(name)
	local info = core.get_player_information(name)
	return ((info and info.avg_rtt or 0) + 2 * (info and info.avg_jitter or 0) + STALE_MARGIN) * 1e6
end

-- Horizontal distance of pos from the line from a to b.
local function distance_to_line(pos, a, b)
	local dx, dz = b.x - a.x, b.z - a.z
	local len2 = dx * dx + dz * dz
	local f = len2 > 0 and math.min(math.max(((pos.x - a.x) * dx + (pos.z - a.z) * dz) / len2, 0), 1) or 0
	local ox, oz = pos.x - (a.x + f * dx), pos.z - (a.z + f * dz)
	return math.sqrt(ox * ox + oz * oz)
end

-- Whether a position reported after a climb is from after the detach: the
-- mover goes up to the peak and horizontally from the start on to the wall and
-- then to the target, never higher and never off these lines, so a position
-- above the peak or off them (jumped again, walked on, or sideways) cannot
-- come from the client's view of the climb.
local function is_fresh(pos, a)
	return pos.y > a.peak_y + FRESH_DISTANCE
		or math.min(distance_to_line(pos, a.start, a.touch), distance_to_line(pos, a.touch, a.target))
			> FRESH_DISTANCE
end

local function finish_climb(name, mover, success)
	climbs[name] = nil
	trace("finish %s success=%s", name, tostring(success))
	local now = core.get_us_time()
	local stale_until = now + stale_time(name)
	cooldown_until[name] = now + COOLDOWN
	local player = core.get_player_by_name(name)
	local ent = mover and mover:get_luaentity()
	if player and player:get_attach() == mover then
		-- No set_pos: the mover rests on the target, and a position packet
		-- reaches the client before the detach and made the camera jerk for a
		-- frame in Mineclonia.
		player:set_detach()
		if ent and ent._eye_height then
			-- Restore the eye height now; the game would do it one step later,
			-- and the camera would drop for that step.
			player:set_properties({eye_height = ent._eye_height})
		end
	end
	if player and ent then
		ent._release_animation()
		set_pose(player, nil, RELEASE_TIME)
		local saved = ent._saved_overrides
		core.after(RELEASE_TIME, function()
			local p = core.get_player_by_name(name)
			if p and not climbs[name] then
				for _, bone in ipairs(BONES) do
					p:set_bone_override(bone, saved[bone])
				end
			end
		end)
	end
	if ent then
		-- check: only after a climb that reached the ledge
		arrivals[name] = {start = ent._start, touch = ent._touch, target = ent._target, peak_y = ent._peak.y,
			detached = now, stale_until = stale_until, check = success,
			until_time = stale_until + ARRIVAL_CHECK}
	else
		arrivals[name] = nil
		cooldown_until[name] = math.max(now + COOLDOWN, stale_until)
	end
	if success and ent then
		-- The player stands on the ledge now, even if the server never sees it
		-- (with jump held, the client jumps again at once).
		takeoff[name] = core.get_us_time()
	end
	last_vy[name] = nil
	if success and ent and ent._sound then
		core.sound_play(ent._sound, {pos = ent._target, max_hear_distance = 16}, true)
	end
	if ent then
		-- Remove the mover a moment later. Detaching and new properties reach
		-- the client only with the player's next server step, the removal of
		-- the mover at once; the client would detach the player with the old
		-- eye height for a moment, and the camera would jerk.
		ent._remove_in = 0.2
	elseif mover then
		mover:remove()
	end
end

core.register_entity(modname .. ":mover", {
	initial_properties = {
		physical = false,
		collide_with_objects = false,
		pointable = false,
		-- Must stay "visible" with a transparent texture: the client creates no
		-- scene node for invisible objects, and attached players would then not
		-- move with it (only the camera would). Not "sprite": the client never
		-- rotates sprites, so attached players would not turn with the mover.
		visual = "upright_sprite",
		textures = {"blank.png", "blank.png"},
		static_save = false,
	},

	on_step = function(self, dtime)
		if self._remove_in then
			self._remove_in = self._remove_in - dtime
			if self._remove_in <= 0 then
				self.object:remove()
			end
			return
		end
		local player = self._player and core.get_player_by_name(self._player)
		if not player or player:get_attach() ~= self.object then
			-- player left, died or was attached to something else
			if self._player and climbs[self._player] == self.object then
				finish_climb(self._player, self.object, false)
			else
				self.object:remove()
			end
			return
		end

		-- The model faces the look direction, as when walking (attached players
		-- take the rotation of their parent).
		self.object:set_yaw(player:get_look_horizontal())

		self._time = self._time + dtime
		local t = self._time
		-- Walking backwards cancels the climb while the feet are below the
		-- ledge, and so does releasing jump or forward if they must be held; the
		-- player drops back down. Later the player moves onto the ledge.
		-- (With forward and back held together, the client sends neither.)
		local control = player:get_player_control()
		if t < self._t_clear and (control.down
				or (self._hold_jump and not (control.jump and control.up))) then
			wait_release[self._player] = true
			finish_climb(self._player, self.object, false)
			return
		end
		if self._pose == "reach" and t >= REACH_TIME then
			self._pose = "pull"
			set_pose(player, POSES.pull, math.max(self._t_clear - t, 0.05))
		elseif self._pose == "pull" and t >= self._t_clear then
			self._pose = "step"
			set_pose(player, POSES.step, self._t_end - self._t_clear)
		end
		-- Rest on the target for SETTLE_TIME, counted from the step that moved
		-- the mover there: after a long server step (lag), the time could
		-- otherwise be over before the client has seen the mover arrive.
		if t >= self._t_end then
			if not self._arrived then
				self._arrived = t
			elseif t >= self._arrived + SETTLE_TIME then
				finish_climb(self._player, self.object, true)
				return
			end
		end
		-- Up to the peak, then settling down onto the ledge (the peak is
		-- LIFT_EXTRA higher). Onto the ledge from the moment the feet are above
		-- it, while still rising.
		local y
		if t < self._t_up then
			y = self._start.y + (self._peak.y - self._start.y) * smoothstep(t / self._t_up)
		else
			local s = smoothstep(math.min((t - self._t_up) / (self._t_end - self._t_up), 1))
			y = self._peak.y + (self._target.y - self._peak.y) * s
		end
		-- Horizontally (distance along the path start, wall, target): on to the
		-- wall while rising (if grabbed from a distance), then onto the ledge.
		local d1, d2 = self._d_approach, self._d_forward
		local l
		if self._glide then
			l = math.min(t * self._speed, d1 + d2)
		elseif t < self._t_clear then
			l = math.min(t * self._speed, d1)
		else
			l = d1 + d2 * smoothstep(math.min((t - self._t_clear) / self._t_forward, 1))
		end
		local from, to, s = self._start, self._touch, 1
		if l < d1 then
			s = l / d1
		else
			from, to = self._touch, self._target
			s = d2 > 0 and math.min((l - d1) / d2, 1) or 1
		end
		local p = vector.new(
			from.x + (to.x - from.x) * s,
			y + self._lift,
			from.z + (to.z - from.z) * s)
		self.object:move_to(p, true)
	end,
})

-- Starts climbing onto the ledge in front of the player. low, high and pos as
-- in find_ledge; the climb starts at start (default: the player's position).
-- Returns true if a climb was started.
function ledge_climb.try_climb(player, low, high, pos, start)
	local name = player:get_player_name()
	if climbs[name] or player:get_attach() then
		return false
	end
	local ledge = ledge_climb.find_ledge(player, low, high, pos)
	if not ledge then
		return false
	end

	start = start or player:get_pos()
	-- (The face distance counts from pos, which can be a little ahead of
	-- start.)
	local _, radius = body_size(player)
	local dir = ledge.dir
	local face = ledge.face + ((pos or start).x - start.x) * dir.x + ((pos or start).z - start.z) * dir.z
	local back = math.min(math.max(WALL_GAP - (face - radius), 0), 0.05)
	if back > 0 then
		start = vector.new(start.x - dir.x * back, start.y, start.z - dir.z * back)
		face = face + back
	end
	-- In Mineclonia the mover runs higher by the eye height drop and the player
	-- hangs that much below it, so the camera stays at the normal height.
	local lift, attached_eye = attached_eye_drop(player)
	local mover = core.add_entity(vector.new(start.x, start.y + lift, start.z), modname .. ":mover")
	if not mover then
		return false
	end
	local ent = mover:get_luaentity()
	-- Attached players take the rotation of their parent: face the look direction.
	mover:set_yaw(player:get_look_horizontal())
	local peak = vector.new(start.x, ledge.target.y + LIFT_EXTRA, start.z)
	ent._player = name
	ent._lift = lift
	ent._time = 0
	ent._start = start
	ent._peak = peak
	ent._target = ledge.target
	ent._t_up = math.max(peak.y - start.y, 0.1) / UP_SPEED
	-- the moment the feet are above the ledge
	local above = math.min(math.max((ledge.target.y - start.y) / math.max(peak.y - start.y, 0.01), 0), 1)
	ent._t_clear = smoothstep_inverse(above) * ent._t_up
	-- Horizontally: on to the wall (collision box touching it) straight ahead
	-- while pulling up, with the player's speed towards it (at least
	-- FORWARD_SPEED; faster looked like a teleport on low ledges, where the
	-- pull-up is short). At the wall before the feet are above the ledge: on
	-- from there as when standing. Otherwise on to the target without a stop.
	local approach = math.max(face - radius - WALL_GAP, 0)
	ent._touch = vector.new(start.x + dir.x * approach, start.y, start.z + dir.z * approach)
	local v = player:get_velocity()
	ent._speed = math.max(v.x * dir.x + v.z * dir.z, FORWARD_SPEED)
	ent._d_approach = approach
	ent._d_forward = vector.distance(
		vector.new(ent._touch.x, 0, ent._touch.z), vector.new(ledge.target.x, 0, ledge.target.z))
	ent._glide = approach / ent._speed > ent._t_clear
	-- end of the movement: forward done and down from the peak
	if ent._glide then
		ent._t_end = math.max((approach + ent._d_forward) / ent._speed, ent._t_up + 0.05)
	else
		ent._t_forward = math.max(ent._d_forward, 0.1) / FORWARD_SPEED
		ent._t_end = math.max(ent._t_clear + ent._t_forward, ent._t_up + 0.05)
	end
	ent._sound = ledge.def.sounds and ledge.def.sounds.footstep
	ent._hold_jump = core.settings:get_bool("ledge_climb_hold_jump", true)

	-- The attachment offset is in 1/10 blocks.
	player:set_attach(mover, "", vector.new(0, -lift * 10, 0), vector.new(0, 0, 0))
	if attached_eye then
		-- Set it now instead of one step later by the game, to avoid a jerk.
		ent._eye_height = player:get_properties().eye_height
		player:set_properties({eye_height = attached_eye})
	end
	climbs[name] = mover
	trace("climb %s start=%s touch=%s target=%s face=%.2f speed=%.2f glide=%s t_up=%.3f t_clear=%.3f t_end=%.3f",
		name, core.pos_to_string(start, 2), core.pos_to_string(ent._touch, 2), core.pos_to_string(ent._target, 2),
		ledge.face, ent._speed, tostring(ent._glide), ent._t_up, ent._t_clear, ent._t_end)

	ent._saved_overrides = {}
	if player.get_bone_override then
		for _, bone in ipairs(BONES) do
			ent._saved_overrides[bone] = player:get_bone_override(bone)
		end
	end
	ent._release_animation = hold_game_animation(player)
	ent._pose = "reach"
	set_pose(player, POSES.reach, REACH_TIME)
	return true
end

-- Heights a ledge may have for a player in the air with the feet at y and
-- vertical speed vy (see the rules in the README), or nil if none.
local function air_bounds(y, vy, gravity)
	if vy < -MAX_FALL_SPEED then
		return nil
	end
	-- Lower ledges than the rest of the jump reaches are left to the jump.
	local rise = vy > 0 and vy ^ 2 / (2 * gravity) + AIR_STEP or 0
	local low, high = y + math.max(rise, AIR_MIN_HEIGHT), y + AIR_REACH
	if low < high then
		return low, high
	end
end

-- Whether a player with the feet at y and this body height and radius would
-- overlap a solid node if their center were at (x, z). (Touching it, as when
-- sliding down a wall, does not count.)
local function body_blocked(x, y, z, height, radius)
	radius = radius - 0.01
	for nx = round(x - radius), round(x + radius) do
		for nz = round(z - radius), round(z + radius) do
			if not column_free(nx, nz, round(y), y + height) then
				return true
			end
		end
	end
	return false
end

-- Where a player in the air will be t seconds later, and with what velocity:
-- moving on horizontally, as far as walls let them, and falling with gravity.
-- With walk (see walk_target), the horizontal velocity changes as the
-- movement keys make the client accelerate (a jump from standing still is at
-- walking speed only about 0.2 s later), otherwise it stays.
-- nil if the player will have landed or hit something above.
local function predict(pos, v, vy, gravity, t, height, radius, walk)
	local y = pos.y + vy * t - gravity * t ^ 2 / 2
	if body_blocked(pos.x, y, pos.z, height, radius) then
		return nil
	end
	-- Move on in steps of at most 0.02 s and 0.2 blocks, so that no wall is
	-- skipped. Against a wall, the player stops moving along that axis, as
	-- near the wall as the collision box allows: in front of the node face
	-- ahead of the front of the box at the last free position (with the
	-- tolerance of body_blocked; the new position may already be inside the
	-- wall node, and a player touching the wall was put on its far side
	-- before).
	local r = radius - 0.01
	local vx, vz = v.x, v.z
	local fastest = math.max(math.abs(vx), math.abs(vz))
	if walk then
		fastest = math.max(fastest, math.abs(walk.x), math.abs(walk.z))
	end
	local n = math.max(1, math.ceil(t / 0.02), math.ceil(fastest * t / 0.2))
	local dt = t / n
	local x, z = pos.x, pos.z
	for _ = 1, n do
		if walk then
			local ax, az = walk.x - vx, walk.z - vz
			local d = math.sqrt(ax * ax + az * az)
			local max = walk.accel * dt
			if d > max then
				ax, az = ax * max / d, az * max / d
			end
			vx, vz = vx + ax, vz + az
		end
		if vx ~= 0 then
			local nx = x + vx * dt
			if body_blocked(nx, y, z, height, radius) then
				nx = vx > 0 and round(x + r) + 0.5 - radius - 1e-3
					or round(x - r) - 0.5 + radius + 1e-3
				vx = 0
			end
			x = nx
		end
		if vz ~= 0 then
			local nz = z + vz * dt
			if body_blocked(x, y, nz, height, radius) then
				nz = vz > 0 and round(z + r) + 0.5 - radius - 1e-3
					or round(z - r) - 0.5 + radius + 1e-3
				vz = 0
			end
			z = nz
		end
	end
	return vector.new(x, y, z), vector.new(vx, vy - gravity * t, vz)
end

-- Finds a ledge for a player in the air at pos with velocity v: there and, if
-- there is none, where the jump or fall will have carried the player a moment
-- later (LOOKAHEAD; walk as for predict). Returns the ledge and the low, high
-- and pos arguments it was found with.
local function find_air_ledge(player, pos, v, gravity, lookahead, walk)
	local vy = v.y
	local low, high = air_bounds(pos.y, vy, gravity)
	local ledge = low and ledge_climb.find_ledge(player, low, high, pos)
	if ledge or not lookahead then
		return ledge, low, high, pos
	end
	local height, radius = body_size(player)
	for _, t in ipairs(LOOKAHEAD) do
		local at = predict(pos, v, vy, gravity, t, height, radius, walk)
		if not at then
			return nil
		end
		low, high = air_bounds(at.y, vy - gravity * t, gravity)
		ledge = low and ledge_climb.find_ledge(player, low, high, at)
		-- The climb starts at the current position: room to rise there too.
		if ledge and column_free(round(pos.x), round(pos.z), round(pos.y) + 1,
				ledge.target.y + LIFT_EXTRA + height) then
			return ledge, low, high, at
		end
	end
	return nil
end

-- A client that hangs during a climb does not follow the mover, and afterwards
-- reports the old position, which the server takes over: the player ends up
-- back where the climb started, or inside the wall. Puts the player onto the
-- target in that case. Returns true when done checking. Only called with a
-- position from after the detach.
local function check_arrival(player, now, control)
	local a = arrivals[player:get_player_name()]
	if now > a.until_time or not a.check and now >= a.stale_until then
		return true
	end
	if not a.check then
		return false
	end
	-- Walking away from the ledge (back, or turned around) is allowed: done.
	-- Only pausing the check while back was held put players back onto the
	-- ledge who released back while falling.
	local _, _, vx, vz = walking_direction(player, control)
	if vx * (a.target.x - a.start.x) + vz * (a.target.z - a.start.z) < 0 then
		return true
	end
	local pos = player:get_pos()
	local below = pos.y < a.target.y - 0.5
	local in_start_column = math.abs(pos.x - a.start.x) < 0.4 and math.abs(pos.z - a.start.z) < 0.4
	local node = core.get_node_or_nil({x = round(pos.x), y = round(pos.y + 0.6), z = round(pos.z)})
	local def = node and core.registered_nodes[node.name]
	local stuck = def and def.walkable ~= false and surface_height(node, def) == 0.5
	if (below and in_start_column) or stuck then
		core.log("action", ("[%s] Put %s onto the ledge at %s after the climb (client did not follow;"
			.. " reported %s %.2f s after the detach, %s)"):format(
			modname, player:get_player_name(), core.pos_to_string(a.target, 1), core.pos_to_string(pos, 1),
			(now - a.detached) / 1e6, stuck and "inside a block" or "below the ledge"))
		player:set_pos(a.target)
		return true
	end
	return false
end

core.register_globalstep(function()
	local now = core.get_us_time()
	for _, player in ipairs(core.get_connected_players()) do
		local name = player:get_player_name()
		do
			local c = player:get_player_control()
			trace("step %s pos=%s v=%s up=%s jump=%s down=%s attached=%s yaw=%.2f", name,
				core.pos_to_string(player:get_pos(), 3), core.pos_to_string(player:get_velocity(), 2),
				tostring(c.up), tostring(c.jump), tostring(c.down), tostring(player:get_attach() ~= nil),
				player:get_look_horizontal())
		end
		if not climbs[name] and not player:get_attach() then
			local pos = player:get_pos()
			-- Shortly after a climb, a position on the path of the climb may
			-- still be from the client's view of it (with jitter, also after
			-- a newer one): neither check it nor climb from it.
			local a = arrivals[name]
			local stale = false
			if a and now < a.stale_until then
				if not is_fresh(pos, a) then
					stale = true
				elseif not a.fresh then
					-- The client has jumped again or walked on just now.
					a.fresh = true
					takeoff[name] = now
				end
			end
			if a and not stale and check_arrival(player, now, player:get_player_control()) then
				arrivals[name] = nil
			end
			local vy = player:get_velocity().y
			local jump_speed, gravity = jump_physics(player)
			local grounded = on_ground(pos)
			local in_liquid = is_liquid(node_def(round(pos.x), round(pos.y), round(pos.z)))
			if grounded or (last_vy[name] and last_vy[name] < 0 and vy > 0) then
				-- (Falling before, rising now: the player has landed and jumped
				-- again between two reported positions, with jump held.)
				takeoff[name] = now
			end
			last_vy[name] = vy
			local since = takeoff[name]
			local state = liquid_state(pos)
			-- On the ground with jump held, the client jumps at once (also in
			-- shallow water), so this counts as the start of a jump.
			-- Where the client is by the time an answer reaches it: the
			-- reported position is half a round trip old, and a climb
			-- arrives half a round trip later. In the air with gravity and
			-- the movement keys held (not in water, where swimming up does
			-- not follow gravity).
			-- Reach and the start of a climb go by this position, so that a
			-- client that has fallen past a ledge meanwhile is not pulled
			-- back up.
			local control = player:get_player_control()
			local v = player:get_velocity()
			local jumping = grounded and vy <= 0 and control.jump
			local present, present_v = pos, jumping and vector.new(v.x, jump_speed, v.z) or v
			local walk = walk_target(player, control)
			local info = core.get_player_information(name)
			local rtt = info and info.avg_rtt or 0
			if rtt > 0 and not in_liquid and state ~= "swimming" and (jumping or not grounded or vy > 0) then
				local height, radius = body_size(player)
				local p, pv = predict(pos, v, present_v.y, gravity, rtt, height, radius, walk)
				if p then
					present, present_v = p, pv
				end
			end
			local low, high, air
			if state ~= "blocked" and not stale and now >= (cooldown_until[name] or 0) then
				if state == "swimming" then
					-- Swimming at the surface: measure from the water surface.
					-- A jump out of the water starts there.
					local surface = round(pos.y) + 0.5
					low, high = surface + SWIM_MIN_HEIGHT, surface + MAX_HEIGHT
					takeoff[name] = now
				elseif jumping or not since
						-- in shallow water, jump swims up at a steady speed
						or in_liquid
						or vy <= jump_speed - gravity * (now - since) / 1e6 + BALLISTIC_TOLERANCE then
					-- Jumping, falling or standing (not flying): the hands
					-- reach AIR_REACH above the feet.
					air = true
				end
			end
			if wait_release[name] and not control.jump then
				wait_release[name] = nil
			end
			-- Only with jump pressed while walking towards the ledge, and after
			-- a cancelled climb only once jump has been released. Otherwise
			-- the normal jump works, e.g. jumping in place in front of a wall.
			if (air or low and low < high) and control.jump and not control.down and not wait_release[name] then
				local ledge, at
				if air then
					-- (swimming up in shallow water does not follow gravity)
					ledge, low, high, at = find_air_ledge(player, present, present_v, gravity, not in_liquid,
						not in_liquid and walk or nil)
				else
					ledge, at = ledge_climb.find_ledge(player, low, high, present), present
				end
				if ledge and walks_towards(player, control, ledge.dir) then
					ledge_climb.try_climb(player, low, high, at, present)
				end
			end
		end
	end
end)

core.register_on_leaveplayer(function(player)
	local name = player:get_player_name()
	if climbs[name] then
		finish_climb(name, climbs[name], false)
	end
	takeoff[name] = nil
	last_vy[name] = nil
	cooldown_until[name] = nil
	wait_release[name] = nil
	arrivals[name] = nil
end)

core.register_on_dieplayer(function(player)
	local name = player:get_player_name()
	arrivals[name] = nil
	if climbs[name] then
		finish_climb(name, climbs[name], false)
	end
end)
