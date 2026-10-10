# Fannic visual identity

The name is **Fannic**. Revision 6 is a hand-authored, multilayer SVG exhaust-fan icon: a blue engineering grid, borderless background, recessed intake, four broad ice-white blades, sculpted edge faces and a central bearing. The borderless tile occupies 954 of the 1024 canvas units (93%), with the rotor filling the intake. Build 6 packages this artwork.

Revision 6 removes the outer metal housing, perimeter strokes, outside shadow and corner fasteners. The blue tile retains a clean transparent rounded boundary with 35-unit margins; the internal intake ring and blade shading remain.

The SVG is the production master. It contains 8 named groups with editable paths, gradients and shadows, with no embedded raster images. Every group is also exported as a separate 1024 × 1024 SVG under `Resources/Branding/Layers/{Default,Dark,Light}`. The three appearances share identical geometry. `Rotor.svg` combines the four rotor/hub groups on a transparent canvas. These SVGs can be imported into a vector editor; this revision was authored locally, not in a Figma cloud file.

The installation background is an artistic laptop-internals concept: twin radial blowers, heat pipes, a central shield and circuit-board detail under cold blue lighting. It is not a technical diagram of a particular MacBook model. A light blue lower panel preserves readable Finder labels and the App → Applications flow.

## Deliverables

- `Resources/Branding/AppIcon-Default.png`: blue/white primary icon with transparent exterior.
- `Resources/Branding/AppIcon-Dark.png`: darker blue artwork variant, separately supplied as ICNS.
- `Resources/Branding/AppIcon-Light-Source.png`: pearl-white artwork variant, also supplied as ICNS; this is not an automatically selected system rendition.
- `Resources/Branding/AppIcon-Source.svg`, `AppIcon-Dark.svg`, `AppIcon-Light.svg`: editable full-layer masters.
- `Resources/Branding/Layers`: individual vector layers and a transparent rotor composition.
- `Resources/Branding/Exploration-v4`: prior reference, image-generation prompts and archived raster artwork.
- `Resources/AppIcon.icns`: ten conventional representations, 16 through 1024 pixels.
- `Resources/Branding/MenuBar`: original matching geometry and small-size PNG/SVG exports. The running menu uses an AppKit template so macOS owns its tint.
- `Resources/DMG/background.tiff`: 700 × 460 pt, 1x/2x representations. `background.png` is 1400 × 920 pixels.
- `Resources/Branding/preview.html`: icon sizes, variants, menu-bar appearances and an installation layout preview.
- `script/render_layered_icon.cjs`: deterministic source for all vector layers and raster exports. The image-generation prompts in `Exploration-v4` describe the superseded raster concept; background prompts remain in `Exploration-v3/Archived-Flat-Production/Generation-Prompts.txt`.

The DMG contains real draggable `Fannic.app` and an `/Applications` symlink. The arrow is part of the background. Icon centers are `(190,298)` and `(510,298)`. The layout helper writes and reads back the icon view, background alias, window settings and item positions. Packaging uses a private mount without opening Finder.

## Rebuild

The main icon is rendered directly from its layered SVG; the menu glyph remains the hand-drawn framed exhaust fan from build 4. Run the SVG generator with Node.js and Sharp available on `NODE_PATH`, then package its raster outputs. Do not run the archived v3 flat renderer.

```sh
node script/render_layered_icon.cjs
swiftc -module-cache-path work/swift-module-cache Sources/Fanline/Views/MenuBarFanIcon.swift script/export_menu_bar_icon.swift -o work/export-menu-icon
work/export-menu-icon
swift -module-cache-path work/swift-module-cache script/make_icon.swift Resources/Branding/AppIcon.iconset Resources/AppIcon.icns
swift -module-cache-path work/swift-module-cache script/make_dmg_background.swift
FANLINE_SDK=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk ./script/build_and_run.sh --build
./script/package_dmg.sh
```

DMG dependencies are pinned in `script/requirements-dmg.txt`. Install them in a local virtual environment and set `DMG_PYTHON` to its Python executable; the script also recognizes `work/dmg-inspection-env`. The explicit 26.5 SDK works around an unavailable SwiftUI macro plugin in this CLT-only host's 27 SDK.

## Native appearance limitation

`Resources/AppIcon.icon` is an archived, manually authored, unvalidated v3 draft. `DRAFT-NOT-FOR-BUILD` prevents that obsolete flat artwork from silently replacing v6 when Xcode becomes available. The current editable v6 layers live in `Resources/Branding/Layers`; import them into Icon Composer, configure appearances, and validate them before replacing the draft and removing this marker. This host has no full Xcode, Icon Composer or `actool`; no `Assets.car` has been built. The app therefore packages the conventional selected ICNS.

**Native macOS 26/27 clear and tinted appearance switching is not delivered or verified.** Static variants and a transparent SVG do not provide that behavior. Rebuild and validate the source in Icon Composer, compile with Apple's tooling, and inspect all system appearances before claiming support. See [Apple Icon Composer](https://developer.apple.com/icon-composer/) and [Apple's icon workflow](https://developer.apple.com/documentation/xcode/creating-your-app-icon-using-icon-composer).

## Validation and scope

The release app uses a local development signature; the DMG is not notarized. The CLT-only toolchain cannot resolve XCTest, so the earlier targeted test attempt was blocked rather than passed. Current build, signing and layout evidence is under `work/branding-v6`.

The display name is Fannic. Stable bundle IDs, modules, helper/executable names, preferences and storage paths remain unchanged. No commit or push was performed.

## Installed icon refresh (build 2)

The previous builds reused build number 1 and the old `AppIcon` bundle resource name. Build 2 uses `FannicAppIcon.icns`; its two menu-bar template PNG representations are explicitly copied into the application. Runtime loads these materialized 18/36 pixel representations at an 18-point logical size, with the vector renderer retained for source/export use.

`FANLINE_SDK=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk ./script/build_and_run.sh --install` backs up the installed bundle under `work`, installs the signed build into `/Applications/Fannic.app`, refreshes that application's Launch Services registration, and launches that exact path. The obsolete `/Applications/Fanline.app` registration is removed if present; its files and user settings are retained.
