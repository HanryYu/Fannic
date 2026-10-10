# Fannic editable SVG layers

The Default, Dark and Light folders each contain 8 named layers on the same 1024 × 1024 canvas. Place them at the same origin in numerical order, with 01 at the back. The full grouped masters are one level above this folder. All artwork is vector; no bitmap is embedded.

- 01–02: borderless background and blueprint grid
- 03–04: intake bezel and recessed interior
- 05–06: blade sidewalls, shadows, sculpted faces and highlights
- 07–08: bearing and hub cap

Rotor.svg is a convenience composition of 05–08; do not stack it alongside those individual layers.


SVG filters supply the soft shadows. If an editor omits SVG filters during import, recreate those shadows in the editor; the master PNG is the rendering reference. Importing these files into Figma or Icon Composer has not been validated on this host.

Regenerate using `node script/render_layered_icon.cjs` with Sharp available. Production PNG files are rendered from exactly these SVG masters, then packaged into ICNS with `script/make_icon.swift`.
