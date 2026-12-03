-- The apps a key opens. Settings → Keyboard Shortcuts changes their keys.

nova.section("Apps")

nova.bind("SUPER + RETURN", "Terminal", { nova = "terminal" }, { id = "terminal" })
nova.bind("SUPER + SHIFT + RETURN", "Browser", { nova = "browser" }, { id = "browser-return" })
nova.bind("SUPER + SHIFT + B", "Browser", { nova = "browser" }, { id = "browser" })
nova.bind("SUPER + SHIFT + ALT + B", "Private browser window", { nova = "browser --private" }, { id = "private-browser-window" })
nova.bind("SUPER + SHIFT + F", "Files", { nova = "nautilus" }, { id = "files" })
nova.bind("SUPER + ALT + SHIFT + F", "Files, in the terminal's folder", { nova = "nautilus-cwd" }, { id = "files-in-terminal-folder" })
nova.bind("SUPER + SHIFT + N", "Editor", { nova = "editor" }, { id = "editor" })
nova.bind("SUPER + CTRL + T", "Activity", { tui = "btop" }, { id = "activity" })
-- The Calculator key some keyboards have.
nova.bind("XF86Calculator", "Calculator", "nova-calculator", { id = "calculator" })
