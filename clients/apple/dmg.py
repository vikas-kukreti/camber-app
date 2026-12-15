import os

app = os.path.abspath(defines["app"])
files = [app]
symlinks = {"Applications": "/Applications"}
background = os.path.abspath("clients/apple/Install.png")
icon_locations = {os.path.basename(app): (137, 106), "Applications": (409, 106)}
window_rect = ((180, 180), (546, 270))
icon_size = 112
text_size = 14
show_status_bar = False
show_toolbar = False
default_view = "icon-view"
format = "ULFO"
