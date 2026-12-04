-- Nova: sound moves to a new output as it is plugged in, as on a Mac. That
-- is a display's speakers (HDMI or DisplayPort, on any graphics card, through
-- a dock or a USB-C cable too), or a USB output: a dock's own sound, a USB
-- headset or DAC. When it goes, sound goes back to the output before it, and
-- a choice made after it is kept.
--
-- WirePlumber does the last two by itself: it keeps the outputs chosen, the
-- newest first (default.configured.audio.sink and its history, in
-- ~/.local/state/wireplumber/default-nodes), and plays on the newest of them
-- that is there. What it does not do is choose an output nobody has chosen
-- yet, whatever its priority, while a chosen one is there. So this hook,
-- among those that pick the default output, chooses a new output for the
-- user, as the volume menu would: it writes it as the configured default
-- once, the first time it is there, and WirePlumber's history does the rest.
-- An output is new once: one the user turned away from stays where the user
-- left it, plugged in again or not, until it is chosen again. A display's
-- output is told apart by the monitor on it too, as the same connector's
-- output serves any monitor plugged into it.
--
-- Nothing polls: the hook runs when WirePlumber looks for the default output,
-- as an output, a device's routes (a monitor plugged into a port) or the
-- user's choice change. The outputs already offered are kept in
-- ~/.local/state/wireplumber/nova-new-output.

log = Log.open_topic ("s-nova-new-output")

local state = State ("nova-new-output")
local offered = state:load () or {}

-- A field of a route's info: SPA's struct of a count, then keys and values
-- in turn, as WirePlumber parses it ({ 10, "port.type", "hdmi", ... }), or a
-- table by key.
local function route_info (info, key)
  if type (info) ~= "table" then
    return nil
  end
  if info [key] ~= nil then
    return info [key]
  end
  local first = type (info [1]) == "number" and 2 or 1
  for i = first, #info - 1, 2 do
    if info [i] == key then
      return info [i + 1]
    end
  end
  return nil
end

-- The route a device plays a node through now, from its Route params.
local function node_route (props, devices_om)
  local device_id = props ["device.id"]
  local card_device = tonumber (props ["card.profile.device"])
  if not device_id or not card_device then
    return nil
  end
  local device = devices_om:lookup {
    Constraint { "bound-id", "=", device_id, type = "gobject" },
  }
  if not device then
    return nil
  end
  for param in device:iterate_params ("Route") do
    local parsed = param:parse ()
    local route = parsed and parsed.properties
    if route and tonumber (route.device) == card_device then
      return route
    end
  end
  return nil
end

-- A display's port: ALSA's HDMI type, which DisplayPort's share, or by its
-- name where a UCM profile names it ([Out] HDMI1, hdmi-output-0).
local function is_display_route (route)
  local kind = route_info (route.info, "port.type")
  if kind == "hdmi" or kind == "displayport" then
    return true
  end
  local words = string.lower ((route.name or "") .. " " .. (route.description or ""))
  return words:find ("hdmi", 1, true) ~= nil or words:find ("displayport", 1, true) ~= nil
end

-- What kind of new output a node of the default's candidates is: "display",
-- "usb", or nil for any other (the laptop's speakers, Bluetooth, a filter's
-- sink); and the name it is offered under. A display's port counts once a
-- monitor is on it, as its jack says ("yes"), never on an unknown: a card
-- that cannot tell would have its port taken for a display at every start.
local function classify (props, devices_om)
  local name = props ["node.name"]
  if not name then
    return nil
  end
  local route = node_route (props, devices_om)
  if route and is_display_route (route) then
    if route.available ~= "yes" then
      return nil
    end
    local monitor = route_info (route.info, "device.product.name") or ""
    return "display", name .. "|" .. monitor
  end
  if props ["device.bus"] == "usb" then
    return "usb", name
  end
  return nil
end

-- The state file's keys are kept to plain characters.
local function key_of (offer)
  return (offer:gsub ("[^%w%._-]", "_"))
end

SimpleEventHook {
  name = "nova/new-output",
  after = { "default-nodes/find-selected-default-node",
            "default-nodes/find-stored-default-node",
            "default-nodes/find-best-default-node" },
  before = "default-nodes/apply-default-node",
  interests = {
    EventInterest {
      Constraint { "event.type", "=", "select-default-node" },
      Constraint { "default-node.type", "=", "audio.sink" },
    },
  },
  execute = function (event)
    local props = event:get_properties ()
    if props ["default-node.type"] ~= "audio.sink" then
      return
    end
    local available = event:get_data ("available-nodes")
    available = available and available:parse ()
    if not available then
      return
    end

    local source = event:get_source ()
    local devices_om = source:call ("get-object-manager", "device")
    -- Every new output is offered once; of those that came together (a
    -- dock's display and its own sound), a display's first, then the higher
    -- priority.
    local best, best_rank, changed = nil, nil, false
    for _, node in ipairs (available) do
      local kind, offer = classify (node, devices_om)
      if kind and offered [key_of (offer)] == nil then
        offered [key_of (offer)] = kind
        changed = true
        local rank = (kind == "display" and 1000000 or 0) + (tonumber (node ["priority.session"]) or 0)
        if not best_rank or rank > best_rank then
          best, best_rank = node ["node.name"], rank
        end
      end
    end
    if changed then
      state:save_after_timeout (offered)
    end
    if not best then
      return
    end

    log:info ("new output " .. best .. ": the default from now on")
    local metadata_om = source:call ("get-object-manager", "metadata")
    local metadata = metadata_om:lookup { Constraint { "metadata.name", "=", "default" } }
    if metadata then
      metadata:set (0, "default.configured.audio.sink", "Spa:String:JSON",
          Json.Object { ["name"] = best }:to_string ())
    end
    event:set_data ("selected-node", best)
    event:set_data ("selected-node-priority", 40000)
  end
}:register ()
