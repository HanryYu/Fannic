# Fanline — selected concept implementation review

final result: passed

Scope: **rendered native view content**. This is not a pass for live window chrome, menu tracking, authorization, or physical fan control; those acceptance gaps are recorded in [VALIDATION.md](docs/VALIDATION.md).

## Visual truth and evidence

- User-selected direction: the third generated concept, [selected-concept.png](docs/images/selected-concept.png), 1488 × 1058 pixels, including the surrounding desktop, native window frame, and menu-bar example.
- Implementation: [main.png](docs/images/main.png), 1120 × 740 pixels; [main-compact.png](docs/images/main-compact.png), 900 × 620 pixels; [settings-general.png](docs/images/settings-general.png) and [settings-control.png](docs/images/settings-control.png), 570 × 540 pixels each.
- These are the actual SwiftUI views rendered by `NSHostingView` at one bitmap pixel per logical point. CSS dimensions and browser deviceScaleFactor do not apply. No screenshot was stretched or rescaled for a claimed pixel-exact match.
- State: light appearance, three preset profiles, Balanced selected at 70°C / 3200 RPM. An injected, clearly read-only hardware fixture has two fans, 65°C, and hardware limits of 2317–7826 RPM. No fixture is shipped as fallback telemetry.
- The concept and implementation images were opened together in the same comparison input. The main chart/profile/inspector proportions were compared within app content, excluding the reference desktop and title bar. Settings were checked as the requested extension to the selected direction.

## Findings and resolved iterations

1. **[P2, fixed] Inspector overflow.** Early point-input layout could exceed the available inspector height and hide actions. The inputs now use compact native horizontal rows. Secondary information scrolls, while Apply and setup/cancel actions stay pinned at the bottom. Post-fix evidence is both main-view images; all profile tiles, chart controls, Apply, and the setup link remain visible at 900 × 620.
2. **[P2, fixed] Default-size source clipping.** Pinning actions initially cut the source label at the default size. Reduced vertical spacing and removal of duplicated policy copy make the full source visible at 1120 × 740. At the minimum size, secondary details can be reached by scrolling without moving the action area.
3. **[P2, fixed] Control settings content below the fold.** Adding the experimental-hardware explanation pushed the final protection copy outside the initial 490-point content height. The Settings scene and render fixture now use 540 points. The complete Control page is visible in the post-fix evidence.
4. **[P2, fixed] Curve fill shape.** The original area-path construction could restart its path before closing to the baseline. It now draws each segment explicitly and closes only at the baseline. The rendered translucent area follows the visible polyline correctly.

## Required fidelity surfaces

| Surface | Review |
| --- | --- |
| Typography | Native system typography, clear title / field / secondary-text hierarchy, monospaced numeric readings. Concept typography is interpreted at native desktop density rather than copied from generated pixels. |
| Spacing and layout | Horizontal profile library, dominant left chart, 278-point right inspector, and a persistent bottom status strip preserve the selected composition. Default and minimum sizes keep primary actions available. |
| Colors and tokens | Semantic native surfaces and text, system accent blue, a thin curve and quiet area fill. Disabled Apply reflects the actual unauthorised state. Only light appearance was visually captured. |
| Image quality | The curve and thumbnails are live vector plots. Native controls use runtime system symbols. The original curve artwork for the app icon is reproducible from source; no screenshot is used as application UI. |
| Copy and content | Profiles remain temperature curves. Temporary speed uses a separate duration flow. The app discloses its built-in temperature source and experimental control status, and includes the requested Settings entrances and functionality. |

## Intentional adaptations

- Reference menu speeds are examples; implementation speed choices are constrained by the connected fans' shared hardware limits.
- The plotted RPM domain starts at zero and expands to encompass both curve points and hardware limits. This avoids suggesting that an arbitrary reference ceiling of 6000 RPM is universal.
- Profile name editing, hardware limits, service setup, and a cancellable Preparing state are added to make the concept operational.
- The reference's active blue Apply button becomes disabled before authorization. The rendered fixture does not pretend that privileged control is available.
- Native title-bar/settings-tab chrome is supplied by SwiftUI scenes, not drawn into the view. Offscreen content rendering does not capture that chrome.

## Validation and residual gaps

App-store tests cover profile creation/duplication/rename/deletion, point clamping and persistence, preferences, preparing-state transitions, and read-only gating. Render smoke tests produce the evidence above. Source-level inspection verifies toolbar SettingsLink, menu-bar SettingsLink, the Settings scene's Command-comma integration, speed → duration menus, and System Automatic actions.

ScreenCaptureKit returned `-3811` for native computer-use capture. Accordingly, actual mouse dragging, native menu tracking, tab switching, Command-comma, window chrome, dark-mode rendering, and the System Settings authorization flow are **not** claimed as end-to-end tested. The visible view-content comparison has no remaining actionable P0/P1/P2 findings; the separate native-interaction and hardware acceptance work remains documented.

Later runtime observation did confirm native status-menu traversal, a running authorized service, a real 5000-RPM temporary override, and automatic fan modes after the recorded expiration. These runtime checks add functional evidence but do not replace the missing visual/native-input automation coverage.
