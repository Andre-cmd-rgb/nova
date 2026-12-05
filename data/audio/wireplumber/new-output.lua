-- Nova: sound moves to a new output as it is plugged in, as on a Mac. That
-- is a display's speakers (HDMI or DisplayPort, through a dock or a USB-C
-- cable too, on any graphics card that gives a display an output of its own:
-- NVIDIA's, AMD's, and Intel's under SOF and UCM; an older Intel card's is a
-- profile of the laptop's own card, which this does not switch), or a USB
-- headset; never a dock's own sound, whose jack may have nothing in it. It
-- moves only from the computer's own speakers, or from no output:
-- headphones, Bluetooth, a USB headset or a display in use keep it. Nor
-- does it move while the output the user chose is away (Bluetooth
-- headphones turned off): the speakers only stand in for it then, and the
-- sound goes back to it as it comes. When the new output goes, sound goes
-- back to the output before it, and a choice made after it is kept.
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
-- user's choice change. The outputs already offered, and the one this hook
-- last chose ("chosen"), are kept in
-- ~/.local/state/wireplumber/nova-new-output.

log = Log.open_topic ("s-nova-new-output")

local state = State ("nova-new-output")
local offered = state:load () or {}

-- The hook's first run, after the update that brings it: the outputs there
-- are no news to the user, so they are recorded as offered and nothing is
-- chosen. WirePlumber finds them one by one as it starts, so this holds for
-- every look in its first five seconds. The state says so from then on.
local recording_until = nil
if offered ["first-run"] == nil then
  recording_until = GLib.get_monotonic_time () + 5000000
  offered ["first-run"] = "done"
  state:save_after_timeout (offered)
end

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

-- Nova's speaker tuning: a sink of its own in front of a laptop's speakers
-- (nova-audio-tuning), which stands for them.
local TUNING = "nova_speaker_tuning"

-- Whether a node is the computer's own speakers: Nova's tuning in front of
-- them, or a sound card's output that plays through its speaker port now
-- (ALSA's or UCM's port of the speaker type), not its headphone jack, a line
-- out or a display; failing a port that says, a card the computer has inside
-- it. A USB or Bluetooth output is never these.
local function is_builtin_speakers (props, devices_om)
  if props ["node.name"] == TUNING then
    return true
  end
  if props ["device.api"] ~= "alsa" or props ["device.bus"] == "usb" then
    return false
  end
  local route = node_route (props, devices_om)
  if route then
    if is_display_route (route) then
      return false
    end
    local kind = route_info (route.info, "port.type")
    if kind == "speaker" then
      return true
    end
    if kind ~= nil and kind ~= "unknown" and kind ~= "analog" then
      return false
    end
  end
  return props ["device.form-factor"] == "internal"
end

-- A USB output worn on the head, by its form factor: udev's sound rules give
-- it from the device's name (78-sound-card.rules), and WirePlumber hands it
-- on to the output. A dock's own sound, a DAC or a USB speaker is none of
-- these, nor is a headset whose name does not say so: chosen once in
-- Settings, WirePlumber's history brings that one back by itself.
local HEADSETS = { headset = true, headphone = true, handset = true }

-- What kind of new output a node of the default's candidates is: "display",
-- "headset", or nil for any other (the laptop's speakers, Bluetooth, a dock's
-- sound, a filter's sink); and the name it is offered under. A display's port
-- counts once a monitor is on it, as its jack says ("yes"), never on an
-- unknown: a card that cannot tell would have its port taken for a display at
-- every start. And only once the monitor has said its name (ELD): for a
-- moment after a plug or a wake the jack says yes before the name comes, and
-- that nameless moment would be a new output of its own, written as the
-- user's choice.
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
    if monitor == "" then
      return nil
    end
    return "display", name .. "|" .. monitor
  end
  if props ["device.bus"] == "usb" and HEADSETS [props ["device.form-factor"] or ""] then
    return "headset", name
  end
  return nil
end

-- The state file's keys are kept to plain characters.
local function key_of (offer)
  return (offer:gsub ("[^%w%._-]", "_"))
end

-- The output the user chose last, as WirePlumber keeps it
-- (default.configured.audio.sink), or nil.
local function configured_sink (metadata)
  local value = metadata and metadata:find (0, "default.configured.audio.sink")
  if not value then
    return nil
  end
  local ok, parsed = pcall (function () return Json.Raw (value):parse () end)
  return ok and type (parsed) == "table" and parsed.name or nil
end

-- Whether WirePlumber can play on the output named, now.
local function is_available (name, available)
  for _, node in ipairs (available) do
    if node ["node.name"] == name then
      return true
    end
  end
  return false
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
    local metadata_om = source:call ("get-object-manager", "metadata")
    local metadata = metadata_om:lookup { Constraint { "metadata.name", "=", "default" } }
    -- Every new output is offered once; of those that came together (a
    -- monitor and a headset), a display's first, then the higher priority.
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
    if recording_until and GLib.get_monotonic_time () < recording_until then
      log:info ("first run: " .. best .. " was there already, and is left alone")
      return
    end

    -- Nor while the output the user chose last is away, as Bluetooth
    -- headphones turned off are: the speakers WirePlumber fell back to only
    -- stand in for it, and the sound goes back to it as it comes. A new
    -- output written as the choice now would come before it in
    -- WirePlumber's history, and keep it silent. An output this hook chose
    -- is no choice of the user's: it only ever takes the sound from the
    -- speakers, and they are the user's again once it goes.
    local configured = configured_sink (metadata)
    if configured and configured ~= offered ["chosen"] and not is_available (configured, available) then
      log:info ("new output " .. best .. ": the sound waits for " .. configured)
      return
    end

    -- The sound moves only from the computer's own speakers, or from no
    -- output: never from headphones, Bluetooth, a USB headset or a display
    -- someone listens on, which WirePlumber's own hooks chose before this one.
    -- The new output is offered all the same, and so stays where the user
    -- leaves it.
    local current = event:get_data ("selected-node")
    if current ~= nil then
      local movable = false
      for _, node in ipairs (available) do
        if node ["node.name"] == current then
          movable = is_builtin_speakers (node, devices_om)
        end
      end
      if not movable then
        log:info ("new output " .. best .. ": the sound stays on " .. current)
        return
      end
    end

    log:info ("new output " .. best .. ": the default from now on")
    offered ["chosen"] = best
    state:save_after_timeout (offered)
    if metadata then
      metadata:set (0, "default.configured.audio.sink", "Spa:String:JSON",
          Json.Object { ["name"] = best }:to_string ())
    end
    event:set_data ("selected-node", best)
    event:set_data ("selected-node-priority", 40000)
  end
}:register ()
