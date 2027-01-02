# The window that PinchRemote-mac.dmg opens with, for dmgbuild.
app = defines["app"]
here = defines["here"]
files = [app]
symlinks = {"Applications": "/Applications"}
format = "UDZO"
filesystem = "HFS+"
background = here + "/background.png"  # its @2x version is found by itself
window_rect = ((300, 300), (600, 388))  # 28 of it are the title bar
default_view = "icon-view"
show_status_bar = show_tab_view = show_toolbar = show_pathbar = show_sidebar = False
icon_size = 112
text_size = 13
icon_locations = {"Pinch Remote.app": (150, 170), "Applications": (450, 170)}
