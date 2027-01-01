-- Dictation: SUPER + D held while speaking, or tapped to start and again to
-- stop. The shell's, as a global shortcut: it is told when the key goes down
-- and up, whichever of the two is let go first.

nova.section("Dictation")

nova.bind("SUPER + D", "Dictation (hold to speak, tap for hands-free)", hl.dsp.global("nova:dictation"), { id = "dictation" })

-- ESCAPE cancels, while the pill is on screen and only then.
nova.bind_while_layer("nova-dictation", function()
  return { nova.bind("ESCAPE", "Cancel dictation", hl.dsp.global("nova:dictation-cancel")) }
end)
