"""What is in the disk image and where, for dmgbuild.  See installer.sh."""
import os

root = defines["root"]  # noqa: F821
files = [defines["app"]]  # noqa: F821
symlinks = {"Applications": "/Applications"}
hide_extensions = ["Moz.app"]
icon = os.path.join(root, "Resources", "Moz.icns")
# The one for Retina displays next to it is used, too.
background = os.path.join(root, "Resources", "Installer", "background.png")

# Both can be read by OS X 10.9, unlike what newer systems use.
filesystem = "HFS+"
format = "UDZO"

# The height includes the title of the window.
window_rect = ((200, 300), (520, 382))
default_view = "icon-view"
show_toolbar = show_sidebar = show_status_bar = show_pathbar = show_tab_view = False
icon_size = 128
text_size = 13
icon_locations = {"Moz.app": (135, 190), "Applications": (385, 190)}
