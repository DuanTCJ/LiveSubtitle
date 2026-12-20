import os

app_path = defines.get("app", "build/LiveSubtitle.app")
app_name = os.path.basename(app_path.rstrip("/"))
background_path = defines.get("background", "")
icon_path = defines.get("icon", "")

format = "UDZO"
compression_level = 9

files = [app_path]
symlinks = {"Applications": "/Applications"}

if icon_path and os.path.exists(icon_path):
    badge_icon = icon_path

if background_path and os.path.exists(background_path):
    background = background_path

window_rect = ((200, 160), (600, 400))
default_view = "icon-view"

show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
sidebar_width = 0

icon_size = 112
text_size = 13
grid_offset = (0, 0)
grid_spacing = 100
arrange_by = None

icon_locations = {
    app_name: (165, 190),
    "Applications": (435, 190),
}
