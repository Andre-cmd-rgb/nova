-- This computer's Hyprland settings, from its hardware profile: the
-- hyprland.lua of each folder nova-hw-detect --folders names, the maker's
-- down to the model's and then the owner's (/etc/nova/hardware), so where two
-- set the same thing the later one wins. It is the same reader the rest of
-- Nova asks, so the computer is recognised the same way everywhere
-- (docs/hardware/README.md).

local bin = os.getenv("NOVA_BIN")
if bin == nil or bin == "" then bin = nova.lib .. "/bin" end

local detect = io.popen("NOVA_HARDWARE=" .. nova.quote(nova.path .. "/hardware")
  .. " exec " .. nova.quote(bin .. "/nova-hw-detect") .. " --folders 2>/dev/null")
if detect then
  local folders = {}
  for folder in detect:lines() do
    if folder:sub(1, 1) == "/" then folders[#folders + 1] = folder end
  end
  detect:close()
  for _, folder in ipairs(folders) do nova.run_if_present(folder .. "/hyprland.lua") end
end
