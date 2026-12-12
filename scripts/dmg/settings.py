# The window Hoot.dmg opens, for dmgbuild (scripts/package-release.sh). It writes the window's layout
# itself instead of asking Finder, so it also works on GitHub. Run from the repository's root.
app = defines["app"]  # noqa: F821 (dmgbuild provides it)

files = [app]
symlinks = {"Applications": "/Applications"}
icon = app + "/Contents/Resources/AppIcon.icns"
background = "scripts/dmg/background.png"  # and background@2x.png
format = "UDZO"
filesystem = "HFS+"

window_rect = ((200, 160), (660, 420))
default_view = "icon-view"
show_status_bar = show_tab_view = show_toolbar = show_pathbar = show_sidebar = False
# The same places as in main.swift.
icon_locations = {"Hoot.app": (150, 225), "Applications": (510, 225)}
icon_size = 112
text_size = 13
hide_extensions = ["Hoot.app"]
