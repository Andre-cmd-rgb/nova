-- The cursor theme: Nova's own (theme/cursor), or the one you chose: an
-- XCURSOR_THEME or HYPRCURSOR_THEME the session started with, or your default
-- theme (~/.local/share/icons/default/index.theme or ~/.icons, Inherits=...),
-- where nwg-look and lxappearance write it. Hyprland draws the theme's
-- Hyprcursor form, apps load its XCursor form.

local home = os.getenv("HOME") or ""
local data_home = os.getenv("XDG_DATA_HOME") or ""
if data_home == "" then data_home = home .. "/.local/share" end
local data_dirs = os.getenv("XDG_DATA_DIRS") or ""
if data_dirs == "" then data_dirs = "/usr/local/share:/usr/share" end

-- Your icon folders, then the system's.
local yours = { data_home .. "/icons" }
if data_home ~= home .. "/.local/share" then yours[#yours + 1] = home .. "/.local/share/icons" end
yours[#yours + 1] = home .. "/.icons"

local icons = {}
for _, dir in ipairs(yours) do icons[#icons + 1] = dir end
for dir in data_dirs:gmatch("[^:]+") do icons[#icons + 1] = dir .. "/icons" end

local function readable(path)
  local file = io.open(path)
  if file then file:close() end
  return file ~= nil
end

-- The first <icons>/<theme>/<file> there is, or nil.
local function find(theme, file)
  for _, dir in ipairs(icons) do
    local path = dir .. "/" .. theme .. "/" .. file
    if readable(path) then return path end
  end
end

local function has_hyprcursor(theme)
  return find(theme, "manifest.hl") ~= nil or find(theme, "manifest.toml") ~= nil
end

local function has_xcursor(theme)
  return find(theme, "cursors/default") ~= nil or find(theme, "cursors/left_ptr") ~= nil
end

-- The theme your default theme stands for: the first its Inherits= names, or
-- "default" where it has cursors of its own. Never "default" otherwise: that is
-- also the system's, which the cursor libraries would read beside yours.
local function your_default()
  for _, dir in ipairs(yours) do
    local file = io.open(dir .. "/default/index.theme")
    if file then
      local inherits
      for line in file:lines() do
        local list = line:match("^%s*Inherits%s*=%s*(.-)%s*$")
        if list then
          inherits = list:match("^([^,%s]+)")
          break
        end
      end
      file:close()
      if readable(dir .. "/default/cursors/default") or readable(dir .. "/default/cursors/left_ptr") then
        return "default"
      end
      if inherits and inherits ~= "default" and
        (has_xcursor(inherits) or has_hyprcursor(inherits) or find(inherits, "index.theme")) then
        return inherits
      end
      return nil
    end
  end
end

-- A reload must not take for your choice what this set before: NOVA_CURSOR
-- keeps that, "<XCURSOR_THEME>/<HYPRCURSOR_THEME>".
local set_x, set_h = (os.getenv("NOVA_CURSOR") or ""):match("^([^/]*)/([^/]*)$")
local function chosen(name, set)
  local value = os.getenv(name) or ""
  if value == "" or value == "Nova" or value == set then return nil end
  return value
end

local xcursor = chosen("XCURSOR_THEME", set_x)
local hyprcursor = chosen("HYPRCURSOR_THEME", set_h)
local default_theme = your_default()
local mine_x, mine_h = "", ""

if not xcursor then
  if default_theme then
    xcursor = default_theme
  elseif has_xcursor("Nova") then
    xcursor = "Nova"
  else
    return -- Nova's theme is not installed: the cursor libraries' own default.
  end
  hl.env("XCURSOR_THEME", xcursor)
  mine_x = xcursor
end

if not hyprcursor then
  if has_hyprcursor(xcursor) then
    hl.env("HYPRCURSOR_THEME", xcursor)
    mine_h = xcursor
  else
    -- Hyprcursor, asked for a theme it cannot find, takes any it can. What
    -- it was given before stays in the environment, and stays marked as ours.
    mine_h = os.getenv("HYPRCURSOR_THEME") or ""
    hl.config({ cursor = { enable_hyprcursor = false } })
  end
end
hl.env("NOVA_CURSOR", mine_x .. "/" .. mine_h)
