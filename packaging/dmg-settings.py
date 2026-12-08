"""Finder layout for the drag-to-install disk image, rendered by dmgbuild."""
import os

app = defines["app"]
files = [app]
symlinks = {"Applications": "/Applications"}
icon = os.path.join(app, "Contents", "Resources", "Builder.icns")
background = defines["background"]
format = "UDZO"
filesystem = "HFS+"
window_rect = ((180, 180), (520, 260))
icon_size = 88
text_size = 13
icon_locations = {"SignTools Builder.app": (136, 115), "Applications": (384, 115)}


def create_hook(mount_point, options):
    os.chmod(mount_point, 0o755)
