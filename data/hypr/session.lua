-- Keys stay dead until the lock screen holds the session, unless this user's
-- password was already typed (greetd then sets NOVA_LOGIN=password). Any other
-- session, the autologin at boot above all, starts in the nova-boot submap,
-- where no key does anything; the shell leaves it once the lock is up.
if os.getenv("NOVA_LOGIN") ~= "password" then
  -- Hyprland makes a submap only for a bind in it: one that does nothing.
  hl.define_submap("nova-boot", function()
    hl.bind("F24", function() end)
  end)

  hl.on("hyprland.start", function()
    hl.dispatch(hl.dsp.submap("nova-boot"))
  end)
end
