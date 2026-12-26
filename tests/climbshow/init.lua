-- Scene for tests/record.sh: a stone brick wall, the player "climber" in front
-- of it and the player "observer" looking at the climber from the side (HUD
-- and nametag hidden). Logs "ready" when both are in place, then shuts down.
-- Setting climbshow_scene: "dry" (default), "wade" (water one block deep),
-- "swim" (deep water, the wall one block above the surface, climber under water)
-- or "east" (wall towards +x, observer looking from the side, climber in
-- third-person view: the model must face the wall in both views).
local Y = 200
local SCENE = core.settings:get("climbshow_scene") or "dry"
local EAST = SCENE == "east"
if EAST then SCENE = "dry" end
local function water()
  return core.registered_nodes["default:water_source"] and "default:water_source" or "mcl_core:water_source"
end
local function log(m) core.log("action", "[climbshow] " .. m) end
local built, joined = false, {}
local function nodes()
  if core.registered_nodes["default:stonebrick"] then return "default:dirt_with_grass", "default:stonebrick" end
  return "mcl_core:dirt_with_grass", "mcl_core:stonebrick"
end
local function place(player)
  local name = player:get_player_name()
  if name == "climber" then
    player:set_pos({x = 0, y = Y - 0.5 - (SCENE == "swim" and 1.5 or 0), z = 0.15})
    player:set_look_horizontal(0); player:set_look_vertical(0.3)
    if EAST then
      player:set_pos({x = 0.15, y = Y - 0.5, z = 0}); player:set_look_horizontal(-math.pi / 2)
      player:set_camera({mode = "third"})
    end
  else
    -- in the swim scene the observer stands on a pillar at the water surface
    player:set_pos({x = -4.5, y = Y - 0.5 + (SCENE == "swim" and 1 or 0), z = -1.2})
    -- look at the climber: direction (4.5, 1.4)
    player:set_look_horizontal(math.atan2(-4.5, 1.6)); player:set_look_vertical(0.12)
    if EAST then player:set_pos({x = 0, y = Y - 0.5, z = -4.5}); player:set_look_horizontal(0) end
    player:hud_set_flags({crosshair = false, hotbar = false, healthbar = false, breathbar = false, wielditem = false, chat = false})
  end
  player:set_nametag_attributes({color = {a = 0, r = 255, g = 255, b = 255}, bgcolor = {a = 0, r = 0, g = 0, b = 0}})
end
local function check_ready()
  if built and joined.climber and joined.observer then
    for _, n in ipairs({"climber", "observer"}) do place(core.get_player_by_name(n)) end
    core.after(1, function()
      core.get_player_by_name("climber"):set_nametag_attributes({text = " ", bgcolor = {a = 0, r = 0, g = 0, b = 0}})
    end)
    core.set_timeofday(0.5)
    if core.global_exists("mcl_weather") then mcl_weather.change_weather("none", 600) end
    core.after(3, function() log("ready"); core.after(5, function() core.request_shutdown() end) end)
  end
end
core.register_on_joinplayer(function(player)
  local name = player:get_player_name()
  joined[name] = true
  player:set_pos({x = 0, y = Y + 10, z = -3})
  if not built then
    core.emerge_area({x = -16, y = Y - 8, z = -16}, {x = 16, y = Y + 16, z = 16}, function(_, _, rem)
      if rem > 0 or built then return end
      local FLOOR, WALL = nodes()
      for x = -12, 12 do for z = -10, 10 do
        for y = Y - 2, Y + 12 do core.set_node({x = x, y = y, z = z}, {name = "air"}) end
        local wall = z >= 1 and x >= -2
        if EAST then wall = x >= 1 end
        if SCENE == "swim" and x >= -6 and x <= -3 and z >= -3 and z <= 0 then
          for dy = -3, 0 do core.set_node({x = x, y = Y + dy, z = z}, {name = FLOOR}) end
        elseif SCENE == "swim" then
          core.set_node({x = x, y = Y - 3, z = z}, {name = FLOOR})
          for dy = -2, 1 do
            core.set_node({x = x, y = Y + dy, z = z}, {name = wall and WALL or dy <= 0 and water() or "air"})
          end
        else
          core.set_node({x = x, y = Y - 1, z = z}, {name = FLOOR})
          for dy = 0, 1 do
            if wall then core.set_node({x = x, y = Y + dy, z = z}, {name = WALL})
            elseif SCENE == "wade" and dy == 0 then core.set_node({x = x, y = Y, z = z}, {name = water()}) end
          end
        end
      end end
      built = true
      check_ready()
    end)
  else
    check_ready()
  end
end)
