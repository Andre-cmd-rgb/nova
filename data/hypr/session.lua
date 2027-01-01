-- Keys stay dead until the lock screen holds the session, unless the login
-- screen has checked a password (NOVA_LOGIN=password, nova-session-start). Any
-- other session, the autologin at boot above all, starts in the nova-boot submap,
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
