-- Test scenarios for ledge_climb, driven by tests/run.sh: builds a platform in
-- the air, puts the player in front of different ledges, logs
-- "ready <name> keys=<key events> hold=<seconds>" (run.sh then presses and
-- releases these keys) and checks whether a climb started and the height
-- reached 3 seconds later.
local function pick(...) for _, n in ipairs({...}) do if core.registered_nodes[n] then return n end end error("none of " .. table.concat({...}, ",")) end
local STONE = pick("default:stone", "mcl_core:stone")
local SLAB = pick("stairs:slab_stone", "mcl_stairs:slab_stone")
local FENCE = pick("default:fence_wood", "mcl_fences:fence")
local PANE = pick("xpanes:pane_flat", "xpanes:pane_natural_flat", "mcl_panes:pane_natural_flat", "xpanes:pane")
local WATER = pick("default:water_source", "mcl_core:water_source")
local TOPSLAB, TOPP2 = SLAB, 20
if core.registered_nodes["mcl_stairs:slab_stone_top"] then TOPSLAB, TOPP2 = "mcl_stairs:slab_stone_top", 0 end
-- snow on a block: 1.125 blocks high in Minetest Game, 1.25 (two layers; one is
-- not solid) in Mineclonia and VoxeLibre
local SNOW = pick("default:snow", "mcl_core:snow_2")
local SNOW_HEIGHT = SNOW == "default:snow" and 0.125 or 0.25
-- layers of one to three eighths of a block, for all games
local LAYER = {}
for i = 1, 3 do
  LAYER[i] = "climbtest:layer" .. i
  core.register_node(LAYER[i], {tiles = {"blank.png^[noalpha^[colorize:#ddd"}, drawtype = "nodebox", paramtype = "light",
    node_box = {type = "fixed", fixed = {-0.5, -0.5, -0.5, 0.5, i / 8 - 0.5, 0.5}}})
end
local Y = 100
local function log(m) core.log("action", "[climbtest] " .. m) end

local ready_time -- when the current scenario's keys start
local orig = ledge_climb.try_climb
local climbed = false
local first_target -- target of the first climb in the current scenario
ledge_climb.try_climb = function(...)
  local r = orig(...)
  if r then
    climbed = true
    local mover = (...):get_attach()
    local ent = mover and mover:get_luaentity()
    first_target = first_target or (ent and ent._target)
    local start = ent and ent._start
    local info = core.get_player_information((...):get_player_name()) or {}
    log(("climb started%s%s (rtt avg %.3f min %.3f max %.3f, jitter avg %.3f max %.3f)"):format(
      ready_time and (" at %.2f s"):format((core.get_us_time() - ready_time) / 1e6) or "",
      start and (" from y=%.2f z=%.2f"):format(start.y - (Y - 0.5), start.z) or "",
      info.avg_rtt or -1, info.min_rtt or -1, info.max_rtt or -1, info.avg_jitter or -1, info.max_jitter or -1))
  end
  return r
end

-- highest feet position while a scenario runs; with the setting
-- climbtest_trace, also a log line per server step (time since ready, feet
-- position relative to the arena floor, keys, attached)
local peak
local TRACE = core.settings:get_bool("climbtest_trace", false)
core.register_globalstep(function()
  if not peak then return end
  for _, p in ipairs(core.get_connected_players()) do
    local pos = p:get_pos()
    peak = math.max(peak, pos.y - (Y - 0.5))
    if TRACE then
      local c = p:get_player_control()
      log(("trace t=%.2f x=%.2f y=%.2f z=%.2f vy=%.2f up=%s jump=%s attached=%s"):format(
        (core.get_us_time() - ready_time) / 1e6, pos.x, pos.y - (Y - 0.5), pos.z, p:get_velocity().y,
        tostring(c.up), tostring(c.jump), tostring(p:get_attach() ~= nil)))
    end
  end
end)

-- front: column in front of the player (z = 1), list of {dy, node[, param2]}
-- extra: extra nodes {x, dy, z, name}; floor: dy of the floor (default -1)
-- water: dy levels filled with water; start: player feet relative to Y - 0.5
-- expect: height reached (nil: not checked); climb: whether a climb must start
-- (default: if expect > 0; "any": not checked); peak: minimum height reached by a normal jump
-- keys: key events for run.sh, "key@seconds" presses a key, "-key@seconds"
-- releases it, "stall@seconds" stops the client for 1.2 s (default: forward,
-- then jump); hold: when run.sh releases all
-- keys (default 1 s: jump held until the player is above the ledge)
-- at: player feet {x, z} (default {0, 0.15}); look: degrees to the right of +z
-- dest: node {x, z} the first climb must go to (not checked if nil)
-- settings: mod settings for this scenario
-- pits: floor areas {x1, z1, x2, z2} left out; a pit floor lies 3 blocks lower
-- boxes: stone blocks {x1, z1, x2, z2, dy1, dy2}
-- turns: look direction changes {seconds, degrees to the right of +z}
-- turn_after_climb: look direction (degrees) set again when the first climb
-- has ended (VoxeLibre sometimes lost a turn made during the climb)
-- pitch: vertical look angle (default 0.3, slightly down)
-- min_z: the player must end up at least this far along +z
-- privs: privileges granted for this scenario
local WALL2 = {{0, STONE}, {1, STONE}}
-- Running jumps: jump this long after forward, from z = -3.5, to take off near
-- the edge at z = 0.5 (Minetest Game walks slower than Mineclonia and VoxeLibre)
local RUN_JUMP = "w@0 space@" .. (core.get_modpath("default") and "1.0" or "0.9")
local SWIM = "w@0 space@0 -w@1.3"
-- A row of nodes at height dy, from z1 to z2 straight ahead of the player.
local function row(dy, z1, z2, name, list)
  list = list or {}
  for z = z1, z2 do list[#list + 1] = {0, dy, z, name} end
  return list
end
local scenarios = {
  {name = "wall2", expect = 2, front = WALL2},
  -- lower or unsuitable ledges: a normal jump (it may land on them)
  {name = "wall1", front = {{0, STONE}}},
  {name = "wall3", expect = 0, front = {{0, STONE}, {1, STONE}, {2, STONE}}},
  -- from a jump, the hands reach a slab on a wall two blocks high (2.5)
  {name = "slab_on_wall2", expect = 2.5, front = {{0, STONE}, {1, STONE}, {2, SLAB}}},
  {name = "ceiling", expect = 0, front = WALL2, extra = {{0, 2, 0, STONE}}},
  {name = "blocked_top", expect = 0, front = {{0, STONE}, {1, STONE}, {3, STONE}}},
  -- (two blocks deep: walking on after the climb, the player stepped off a
  -- single one)
  {name = "slab_on_block", expect = 1.5, front = {{0, STONE}, {1, SLAB}},
    extra = {{0, 0, 2, STONE}, {0, 1, 2, SLAB}}},
  {name = "top_slab", expect = 2, front = {{0, STONE}, {1, TOPSLAB, TOPP2}}},
  {name = "fence_on_block", front = {{0, STONE}, {1, FENCE}}},
  {name = "pane_on_block", front = {{0, STONE}, {1, PANE}}},
  {name = "low_ceiling", expect = 0, front = WALL2, extra = {{0, 3, 0, STONE}}},
  -- a normal jump gets up 1.277 blocks in Minetest Game and 1.247 in Mineclonia
  -- and VoxeLibre: no climb there. With 1.25, the latter need the climb.
  {name = "layer_on_block", climb = false, expect = 1.125, hold = 0.8, front = {},
    extra = row(1, 1, 5, LAYER[1], row(0, 1, 5, STONE))},
  {name = "layer2_on_block", climb = core.get_modpath("mcl_core") ~= nil, expect = 1.25, hold = 0.8, front = {},
    extra = row(1, 1, 5, LAYER[2], row(0, 1, 5, STONE))},
  {name = "snow_on_block", climb = SNOW_HEIGHT == 0.25, expect = 1 + SNOW_HEIGHT, hold = 0.8, front = {},
    extra = row(1, 1, 5, SNOW, row(0, 1, 5, STONE))},
  -- the same on both levels: only one block higher
  {name = "slab_on_both", climb = false, start = 0.5, expect = 1.5, hold = 0.8, front = {},
    extra = row(0, -1, 0, SLAB, row(1, 1, 5, SLAB, row(0, 1, 5, STONE)))},
  {name = "snow_on_both", climb = false, start = SNOW_HEIGHT, expect = 1 + SNOW_HEIGHT, hold = 0.8, front = {},
    extra = row(0, -1, 0, SNOW, row(1, 1, 5, SNOW, row(0, 1, 5, STONE)))},
  -- wading in water one block deep
  {name = "wading_wall2", expect = 2, water = {0}, front = WALL2},
  {name = "wading_wall3", water = {0}, front = {{0, STONE}, {1, STONE}, {2, STONE}}},
  -- swimming up to the surface; the wall is 1, 2 or 3 blocks above the water;
  -- forward is released before the player is on top of the narrow ledge
  {name = "swim_ledge1", expect = 2, keys = SWIM, hold = 2.5, floor = -3, start = -1, water = {-2, -1, 0},
    front = {{-2, STONE}, {-1, STONE}, {0, STONE}, {1, STONE}}},
  {name = "swim_ledge2", expect = 2, keys = SWIM, hold = 2.5, floor = -3, start = -1.5, water = {-2, -1},
    front = {{-2, STONE}, {-1, STONE}, {0, STONE}, {1, STONE}}},
  {name = "swim_ledge3", keys = SWIM, hold = 2.5, floor = -3, start = -1.5, water = {-2, -1},
    front = {{-2, STONE}, {-1, STONE}, {0, STONE}, {1, STONE}, {2, STONE}}},
  -- inner corner with ledges in front and to the right: the one closer to the
  -- look direction is climbed
  {name = "corner_front", expect = 2, at = {0.2, 0.2}, look = 35, dest = {0, 1},
    front = WALL2, extra = {{1, 0, 0, STONE}, {1, 1, 0, STONE}}},
  {name = "corner_right", expect = 2, at = {0.2, 0.2}, look = 55, dest = {1, 0},
    front = WALL2, extra = {{1, 0, 0, STONE}, {1, 1, 0, STONE}}},
  -- only when walking towards the ledge: forward and sideways (45 degrees) climbs;
  -- jumping in place, sideways or walking backwards into the wall is a normal jump
  {name = "diagonal", expect = 2, keys = "w@0 a@0 space@0.2", front = WALL2,
    extra = {{-1, 0, 1, STONE}, {-1, 1, 1, STONE}, {-2, 0, 1, STONE}, {-2, 1, 1, STONE}}},
  {name = "jump_in_place", expect = 0, peak = 0.8, keys = "space@0", hold = 0.4, front = WALL2},
  {name = "jump_sideways", expect = 0, peak = 0.8, at = {-0.6, 0.15}, keys = "d@0 space@0.15", hold = 0.4,
    front = WALL2},
  {name = "backwards_into_wall", expect = 0, look = 180, keys = "s@0 space@0.2", hold = 0.6, front = WALL2},
  -- walking backwards or releasing jump or forward cancels the climb while
  -- rising; with back held, no climb starts (forward and back held together
  -- reach the server as no key)
  {name = "cancel_back", climb = true, expect = 0, keys = "w@0 space@0.2 -w@0.45 s@0.45", front = WALL2},
  {name = "cancel_jump", climb = true, expect = 0, keys = "w@0 space@0.2 -space@0.4", front = WALL2},
  {name = "cancel_forward", climb = true, expect = 0, keys = "w@0 space@0.2 -w@0.4", front = WALL2},
  {name = "back_jump", expect = 0, keys = "w@0 s@0 space@0.2", front = WALL2},
  -- with hold_jump off, a short press on jump is enough, and so is a short one on forward
  {name = "tap", expect = 2, keys = "w@0 space@0.2 -space@0.3 -w@0.3", settings = {ledge_climb_hold_jump = "false"},
    front = WALL2},
  -- the client hangs while the player is moved onto the ledge and detached
  {name = "client_stall", expect = 2, keys = "w@0 space@0.2 -w@0.9 -space@0.9 stall@0.95", front = WALL2},
  -- after the climb, a short press on back steps off the ledge again; the
  -- player must not be put back onto it (the check for a hanging client)
  {name = "step_back_off", climb = true, expect = 0, peak = 2, keys = "w@0 space@0.2 -w@1.0 -space@1.0 s@1.2 -s@1.5", hold = 2, front = WALL2},
  -- the same with back pressed already while moving onto the ledge, so that it
  -- is still held when the climb ends
  {name = "step_back_early", climb = true, expect = 0, peak = 2, keys = "w@0 space@0.2 -w@0.8 -space@0.8 s@0.85 -s@1.5", hold = 2, front = WALL2},
  -- the same by turning around on the ledge and walking forward
  {name = "turn_back_off", climb = true, expect = 0, peak = 2, keys = "w@0 space@0.2 -space@0.8 -w@1.7", turn_after_climb = 180, hold = 2,
    front = WALL2},
  {name = "client_stall_rising", expect = 2, keys = "w@0 space@0.2 stall@0.5 -w@0.6 -space@0.6", front = WALL2},
  -- jump held all the time while walking up to the wall: the server rarely sees
  -- the player on the ground between two hops
  {name = "held_jump_wall2", expect = 2, at = {0, -1.5}, keys = "space@0 w@0.3", hold = 2, front = {},
    boxes = {{-3, 1, 3, 7, 0, 1}, {-3, 7, 3, 7, 2, 4}}},
  -- flying up (fly mode, toggled with K) in front of a ledge: no climb
  {name = "fly_up", climb = false, privs = {fly = true}, front = {{2, STONE}, {3, STONE}},
    keys = "k@0 -k@0.05 space@0.3 w@0.9 -w@1.4 -space@1.4 k@1.5 -k@1.55", hold = 1.7},
  -- under water: swimming, no climbing
  {name = "underwater", water = {0, 1, 2, 3}, front = WALL2},
  -- parkour: a running jump (walking speed, about 2.5 blocks far) from the
  -- edge at z = 0.5 over a gap against a wall two blocks high; 3-block rims
  -- keep the player on the plateaus
  {name = "gap1_wall2", expect = 2, at = {0, -3.5}, keys = RUN_JUMP, hold = 1.6, front = {},
    pits = {{-3, 1, 3, 1}}, boxes = {{-3, 2, 3, 7, 0, 1}, {-3, 7, 3, 7, 2, 4}}},
  {name = "gap2_wall2", expect = 2, at = {0, -3.5}, keys = RUN_JUMP, hold = 1.8, front = {},
    pits = {{-3, 1, 3, 2}}, boxes = {{-3, 3, 3, 7, 0, 1}, {-3, 7, 3, 7, 2, 4}}},
  -- a jump that falls short: the far side is one block higher or at the same
  -- height (there, the jump sometimes just makes it), the player reaches its
  -- face below the top (it is solid down to the
  -- pit floor, so that a player who falls in cannot walk on below it)
  {name = "gap3_short_up1", expect = 1, at = {0, -3.5}, keys = RUN_JUMP, hold = 2.5, front = {},
    pits = {{-3, 1, 3, 3}}, boxes = {{-3, 4, 3, 7, -3, 0}, {-3, 7, 3, 7, 1, 3}}},
  {name = "gap3_short_level", climb = "any", expect = 0, min_z = 3.5, at = {0, -3.5}, keys = RUN_JUMP, hold = 2.5, front = {},
    pits = {{-3, 1, 3, 3}}, boxes = {{-3, 4, 3, 7, -3, -1}, {-3, 7, 3, 7, 0, 2}}},
  -- a running jump down one block over a gap of four: the player reaches the
  -- far wall only falling fast, between 11 and 13 blocks per second, and the
  -- ledge is in reach for about 0.1 s (caught by looking ahead)
  {name = "gap4_down1", climb = "any", expect = 0, min_z = 4.5, start = 1, at = {0, -3.5}, keys = RUN_JUMP, hold = 2.5, front = {},
    pits = {{-3, 1, 3, 4}}, boxes = {{-3, -4, 3, 0, 0, 0}, {-3, 5, 3, 7, -3, -1}, {-3, 7, 3, 7, 0, 2}}},
  -- climb a ledge two blocks high, then jump in a curve to the left onto a
  -- plateau two blocks higher that touches the first ledge only at a corner
  -- (corner_jump) or is one block away from it (corner_gap_jump)
  {name = "corner_jump", expect = 4, at = {-0.25, 0.15}, keys = "w@0 space@0.2", turns = {{0.9, -40}}, turn_after_climb = -40, hold = 2.4,
    front = WALL2, boxes = {{-3, 2, -1, 7, 0, 3}, {-3, 2, -3, 7, 4, 6}, {-3, 7, -1, 7, 4, 6}}},
  {name = "corner_gap_jump", expect = 4, at = {-0.25, 0.15}, keys = "w@0 space@0.2", turns = {{0.9, -40}}, turn_after_climb = -40, hold = 2.4,
    front = WALL2, boxes = {{-3, 3, -1, 7, 0, 3}, {-3, 3, -3, 7, 4, 6}, {-3, 7, -1, 7, 4, 6}}},
  -- three ledges two blocks high in a row, two blocks deep each, with forward
  -- and jump held all the time
  {name = "stairs2_hold", expect = 6, at = {0, -1.5}, keys = "w@0 space@0", hold = 4, front = {},
    boxes = {{-3, 1, 3, 2, 0, 1}, {-3, 3, 3, 4, 0, 3}, {-3, 5, 3, 6, 0, 5}, {-3, 7, 3, 7, 0, 8}}},
  -- walking up to the wall and jumping on reaching it (released after the
  -- climb: walking on, the player could step off the far side)
  {name = "run_up_wall2", expect = 2, at = {0, -1.5}, keys = "w@0 space@0.4 -w@1.1 -space@1.1", hold = 1.4,
    front = WALL2},
  -- hopping up stairs of 1-block steps with jump held: steps are walked or
  -- jumped up, never climbed (solid ground one block below the ledge in front)
  {name = "stairs_hop", climb = false, expect = 4, at = {0, -1.5}, keys = "w@0 space@0", hold = 3, front = {},
    boxes = {{-3, 1, 3, 1, 0, 0}, {-3, 2, 3, 2, 0, 1}, {-3, 3, 3, 3, 0, 2}, {-3, 4, 3, 6, 0, 3}, {-3, 7, 3, 7, 0, 6}}},
  -- the same with steps of 1.125 blocks
  {name = "stairs_hop_high", climb = false, expect = 3.375, at = {0, -1.5}, keys = "w@0 space@0", hold = 3, front = {},
    boxes = {{-3, 1, 3, 2, 0, 0}, {-3, 3, 3, 4, 0, 1}, {-3, 5, 3, 6, 0, 2}, {-3, 7, 3, 7, 0, 6}},
    extra = row(1, 1, 2, LAYER[1], row(2, 3, 4, LAYER[2], row(3, 5, 6, LAYER[3])))},
}
-- Sprinting (aux1, E by default) exists only in Mineclonia and VoxeLibre:
-- about 5.7 instead of 4.4 blocks/s. A sprint jump over a gap of four just
-- falls short (in 6 of 6 runs the player climbed; a perfect take-off may
-- land), one onto a ledge one block higher needs the climb. Over a gap of five
-- it worked in 4 of 6 runs; not kept.
if core.get_modpath("mcl_sprint") then
  local SPRINT_JUMP = "w@0 e@0 space@0.7"
  local more = {
    {name = "sprint_gap4_level", climb = "any", expect = 0, min_z = 4.5, at = {0, -3.5}, keys = SPRINT_JUMP, hold = 2.5, front = {},
      pits = {{-3, 1, 3, 4}}, boxes = {{-3, 5, 3, 7, -3, -1}, {-3, 7, 3, 7, 0, 2}}},
    {name = "sprint_gap4_up1", expect = 1, min_z = 4.5, at = {0, -3.5}, keys = SPRINT_JUMP, hold = 2.5, front = {},
      pits = {{-3, 1, 3, 4}}, boxes = {{-3, 5, 3, 7, -3, 0}, {-3, 7, 3, 7, 1, 3}}},
  }
  for _, sc in ipairs(more) do scenarios[#scenarios + 1] = sc end
end

-- Setting climbtest_only: comma-separated names of the scenarios to run.
local only = core.settings:get("climbtest_only") or ""
if only ~= "" then
  local keep = {}
  for _, sc in ipairs(scenarios) do
    if ("," .. only .. ","):find("," .. sc.name .. ",", 1, true) then keep[#keep + 1] = sc end
  end
  scenarios = keep
end

local function build(sc)
  local floor_y = Y + (sc.floor or -1)
  local water = {}
  for _, dy in ipairs(sc.water or {}) do water[Y + dy] = true end
  local function in_pit(x, z)
    for _, r in ipairs(sc.pits or {}) do
      if x >= r[1] and x <= r[3] and z >= r[2] and z <= r[4] then return true end
    end
    return false
  end
  -- Floor, water and boxes with a VoxelManip: the server then sends the
  -- changed map blocks whole. With set_node, every node went to the client as
  -- a packet of its own, and with network latency the client sometimes still
  -- had parts of the previous scenario when the next one started.
  local minp, maxp = {x = -3, y = Y - 4, z = -4}, {x = 3, y = Y + 7, z = 7}
  local vm = core.get_voxel_manip()
  local emin, emax = vm:read_from_map(minp, maxp)
  local area = VoxelArea:new({MinEdge = emin, MaxEdge = emax})
  local data, param2 = vm:get_data(), vm:get_param2_data()
  local function put(x, y, z, name)
    local i = area:index(x, y, z)
    data[i], param2[i] = core.get_content_id(name), 0
  end
  for x = -3, 3 do for z = -4, 7 do
    local fy = in_pit(x, z) and Y - 4 or floor_y
    for y = Y - 4, Y + 7 do
      -- (a bottom layer everywhere, for players who fall into a pit and
      -- move on below the floor)
      local n = (y == fy or y == Y - 4) and STONE or y > fy and water[y] and WATER or "air"
      put(x, y, z, n)
    end
  end end
  for _, b in ipairs(sc.boxes or {}) do
    for x = b[1], b[3] do for z = b[2], b[4] do for dy = b[5], b[6] do
      put(x, Y + dy, z, STONE)
    end end end
  end
  vm:set_data(data)
  vm:set_param2_data(param2)
  vm:write_to_map(true)
  -- (set_node for the few special nodes: their callbacks, e.g. of panes, run)
  for _, f in ipairs(sc.front) do core.set_node({x = 0, y = Y + f[1], z = 1}, {name = f[2], param2 = f[3] or 0}) end
  for _, e in ipairs(sc.extra or {}) do core.set_node({x = e[1], y = Y + e[2], z = e[3]}, {name = e[4]}) end
end

local results = {}
local function run(player, i)
  local sc = scenarios[i]
  if not sc then
    log("SUMMARY " .. table.concat(results, " ")); core.request_shutdown(); return
  end
  build(sc)
  -- place the player only after the client has received the changed nodes
  core.after(0.5, function()
    local at = sc.at or {0, 0.15}
    player:set_pos({x = at[1], y = Y - 0.5 + (sc.start or 0), z = at[2]})
    player:set_look_horizontal(-math.rad(sc.look or 0)); player:set_look_vertical(sc.pitch or 0.3)
    for k, v in pairs(sc.settings or {}) do core.settings:set(k, v) end
    local saved_privs = core.get_player_privs(player:get_player_name())
    if sc.privs then
      local privs = table.copy(saved_privs)
      for k, v in pairs(sc.privs) do privs[k] = v end
      core.set_player_privs(player:get_player_name(), privs)
    end
    sc.saved_privs = saved_privs
    core.after(1.5, function()
      climbed = false
      first_target = nil
      peak = player:get_pos().y - (Y - 0.5)
      ready_time = core.get_us_time()
      local hold = sc.hold or 1
      for _, turn in ipairs(sc.turns or {}) do
        core.after(turn[1], function() player:set_look_horizontal(-math.rad(turn[2])) end)
      end
      if sc.turn_after_climb then
        local was_attached = false
        local function watch()
          if player:get_attach() then
            was_attached = true
          elseif was_attached then
            player:set_look_horizontal(-math.rad(sc.turn_after_climb))
            return
          end
          if ready_time and core.get_us_time() - ready_time < (sc.hold or 1) * 1e6 then core.after(0, watch) end
        end
        watch()
      end
      log(("ready %s keys=%s hold=%s"):format(sc.name, (sc.keys or "w@0 space@0.2"):gsub(" ", ","), hold))
      core.after(hold + 3, function()
        local pos = player:get_pos()
        local got = pos.y - (Y - 0.5)
        local want = sc.climb
        if want == nil then want = (sc.expect or 0) > 0 end
        -- dest: the node the first climb went to (the end position is only
        -- just past the edge, or short of it if the client lagged)
        local t = first_target
        local on_dest = not sc.dest
          or (t and math.floor(t.x + 0.5) == sc.dest[1] and math.floor(t.z + 0.5) == sc.dest[2])
        local ok = (want == "any" or climbed == want) and (not sc.expect or math.abs(got - sc.expect) < 0.15)
          and on_dest
          and (not sc.peak or peak >= sc.peak)
          and (not sc.min_z or pos.z >= sc.min_z)
        log(("result %s expect=%s got=%.2f peak=%.2f climbed=%s at=%.2f,%.2f%s %s"):format(
          sc.name, sc.expect and ("%.2f"):format(sc.expect) or "-", got, peak, tostring(climbed), pos.x, pos.z,
          player:get_attach() and " attached" or "", ok and "OK" or "FAIL"))
        peak = nil
        for k in pairs(sc.settings or {}) do core.settings:remove(k) end
        if sc.privs then core.set_player_privs(player:get_player_name(), sc.saved_privs) end
        results[#results + 1] = sc.name .. "=" .. (ok and "OK" or "FAIL")
        run(player, i + 1)
      end)
    end)
  end)
end

-- Build the arena at server start, so that it is there and loaded when the
-- player joins; a player placed above an arena that is built later can fall
-- through it on the client.
local arena_ready = false
core.after(0, function()
  core.emerge_area({x = -8, y = Y - 8, z = -8}, {x = 8, y = Y + 8, z = 8}, function(_, _, remaining)
    if remaining == 0 then build(scenarios[1]); arena_ready = true end
  end)
end)

core.register_on_joinplayer(function(player)
  local function start()
    if not arena_ready then core.after(0.5, start); return end
    player:set_pos({x = 0, y = Y - 0.5, z = 0.15})
    -- give the client time to load the map around the arena
    core.after(4, function() run(player, 1) end)
  end
  start()
end)
