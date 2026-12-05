#!/usr/bin/env python3
"""Write and read back Finder layout metadata for the Fannic installer DMG."""

from __future__ import annotations

import argparse
from pathlib import Path

from ds_store import DSStore
from mac_alias import Alias


WINDOW_BOUNDS = "{{100, 422}, {700, 460}}"
POSITIONS = {
    "Fannic.app": (190, 298),
    "Applications": (510, 298),
    ".background": (1100, 298),
}


def expected_bwsp() -> dict[str, object]:
    return {
        "ShowStatusBar": False,
        "ShowToolbar": False,
        "ShowTabView": False,
        "ContainerShowSidebar": False,
        "WindowBounds": WINDOW_BOUNDS,
        "ShowSidebar": False,
    }


def expected_icvp(background_alias: bytes) -> dict[str, object]:
    return {
        "arrangeBy": "none",
        "backgroundColorBlue": 1.0,
        "backgroundColorGreen": 1.0,
        "backgroundColorRed": 1.0,
        "backgroundImageAlias": background_alias,
        "backgroundType": 2,
        "gridOffsetX": 0.0,
        "gridOffsetY": 0.0,
        "gridSpacing": 100.0,
        "iconSize": 112.0,
        "labelOnBottom": True,
        "showIconPreview": True,
        "showItemInfo": False,
        "textSize": 13.0,
        "viewOptionsVersion": 1,
    }


def configure(mount_point: Path) -> None:
    mount_point = mount_point.resolve(strict=True)
    background_path = mount_point / ".background" / "background.tiff"
    if not background_path.is_file():
        raise FileNotFoundError(f"DMG background not found: {background_path}")

    for item_name in POSITIONS:
        item_path = mount_point / item_name
        if not item_path.exists():
            raise FileNotFoundError(f"DMG layout item not found: {item_path}")

    background_alias = Alias.for_file(str(background_path)).to_bytes()
    bwsp = expected_bwsp()
    icvp = expected_icvp(background_alias)
    store_path = mount_point / ".DS_Store"

    with DSStore.open(str(store_path), "w+") as store:
        store["."]["bwsp"] = bwsp
        store["."]["icvp"] = icvp
        store["."]["vstl"] = ("type", b"icnv")
        for item_name, position in POSITIONS.items():
            store[item_name]["Iloc"] = position

    with DSStore.open(str(store_path), "r") as store:
        read_bwsp = store["."]["bwsp"]
        read_icvp = store["."]["icvp"]
        read_view_style = store["."]["vstl"]
        read_positions = {
            item_name: store[item_name]["Iloc"] for item_name in POSITIONS
        }

    if read_bwsp != bwsp:
        raise RuntimeError(f"DS_Store window settings failed readback: {read_bwsp!r}")
    if read_icvp != icvp:
        raise RuntimeError("DS_Store icon-view settings or background alias failed readback")
    if read_view_style != (b"type", b"icnv"):
        raise RuntimeError(f"DS_Store root view style failed readback: {read_view_style!r}")
    if read_positions != POSITIONS:
        raise RuntimeError(f"DS_Store icon positions failed readback: {read_positions!r}")

    print(f"DS_Store readback: {store_path}")
    print(f"  window bounds: {read_bwsp['WindowBounds']}")
    print(f"  icon size/text size: {read_icvp['iconSize']:.0f}/{read_icvp['textSize']:.0f}")
    print(f"  root view style: {read_view_style[1].decode('ascii')}")
    for item_name, position in read_positions.items():
        print(f"  {item_name}: {position}")
    print("  background alias: verified")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mount_point", type=Path, help="private writable DMG mount point")
    args = parser.parse_args()
    configure(args.mount_point)


if __name__ == "__main__":
    main()
