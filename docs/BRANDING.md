# Fannic Visual Identity

Fannic's application icon is an original multilayer vector exhaust-fan mark: a blue engineering grid, borderless tile, recessed intake, four sculpted ice-white blades, and a central hub bearing.

## Source Assets

- `Resources/AppIcon.icns` — Production macOS icon bundle (16 px through 1024 px representations).
- `Resources/Branding/AppIcon-Default.png` — Primary 1024 × 1024 raster icon used by `script/make_icon.swift`.
- `Resources/Branding/AppIcon-Source.svg`, `AppIcon-Dark.svg`, `AppIcon-Light.svg` — Editable full-layer vector masters.
- `Resources/Branding/Layers/{Default,Dark,Light}/` — Individual 1024 × 1024 SVG layers and transparent `Rotor.svg`.
- `Resources/Branding/MenuBar/` — Vector and 18 px / 36 px AppKit template PNGs for the macOS menu bar.
- `Resources/DMG/background.tiff` & `background.png` — 700 × 460 pt (1x/2x) installer DMG background generated from `Resources/Branding/DMG-Background-Source.png`.

## Rebuilding Assets

To rebuild `Resources/AppIcon.icns` from `Resources/Branding/AppIcon-Default.png`:

```sh
mkdir -p work
swift script/make_icon.swift "$PWD/work/AppIcon.iconset" "$PWD/Resources/AppIcon.icns"
```

To rebuild the DMG Finder background TIFF from `Resources/Branding/DMG-Background-Source.png`:

```sh
swift script/make_dmg_background.swift "$PWD/Resources/DMG"
```
