# hyprdikta design specification

Applies to the first widget and its Settings window ([D7, D10, D17, D23–D26](requirements.md)). Use the current Omarchy popup and form controls as the visual reference. The [loop spike](../../spikes/loop/README.md) demonstrates interaction. Its fixed colors, radii and dimensions do not define the production design.

## 1. Source of truth

Use an optional Quickshell theme adapter shared by the widget, details view, marker and Settings. Keep the service independent of shell modules. Resolve the installed modules at setup and load the adapter only when compatible. Keep packaged files read-only. Avoid copying shell components into the project.

| Reference under `/usr/share/omarchy/shell/` | What to reuse |
| --- | --- |
| `Commons/Color.qml`, `Style.qml`, `Border.qml` | Surface roles, fonts, spacing, interaction states, motion, rounding, margins and per-side or gradient borders |
| `Ui/PopupCard.qml`, `KeyboardPanel.qml`, `BorderSurface.qml` | Surface geometry and output fitting. Use the surface inside a non-focusing layer for dictation. Reserve keyboard focus for Settings. |
| `Ui/Button.qml`, `Dropdown.qml`, `ToggleSwitch.qml`, `PanelSectionHeader.qml` | Intrinsic sizing, padding, label placement, focus, hover, pressed and selected states |
| `plugins/services/media/BarWidget.qml`, `plugins/panels/audio/Panel.qml`, `plugins/menu/Menu.qml` | Compact popup, full panel and wide menu width references |

**Live updates.** Use the merged current theme and user overrides from Omarchy Commons. Watch `$XDG_STATE_HOME/omarchy/current/theme.generation` (default state root `~/.local/state`). On change, debounce, reload the palette and shell files and refresh Style. Observe changes to the user shell settings, output, scale, orientation and Hyprland geometry. Recompute layout in place. Preserve capture, locked destination, pending text, expanded state and keyboard focus. If a reload fails, retain the last complete style.

**Standalone fallback.** When Omarchy is absent, use the Qt system palette, system monospace font, square corners, 2 px edge gap and the reference spacing below scaled from a 12 px base. Use Qt highlight roles for selection and explicit text for warnings. The fallback must work without another project, a shell plugin or a running Omarchy process.

## 2. Measured reference

A windowless Quickshell probe instantiated the installed controls on 2026-12-29. Omarchy 4.0.0.alpha, Jade Horse, JetBrainsMono Nerd Font via `monospace`. User `shell.toml` raises the font base from 12 to 14. The live Hyprland output used scale 3.2 and a 21 px top reservation. Values below are **logical pixels**. Never multiply them by monitor scale again. Bind to the named tokens at runtime. The measurements are a regression fixture for this configuration.

| Element | Source | Measured or derived value |
| --- | --- | --- |
| Radius and edge margin | `Style.cornerRadius`, `Style.gapsOut` | 0 and 2. Hyprland rounding was 0 and outer gaps were 4. |
| Popup shell | `Ui.BorderSurface`, `Border.surfaceSpec("popups", "border", Color.popups.border, Math.max(1, Style.space(2)))` | 2 px default border. Use actual insets on each side. |
| Inner spacing | `Style.spacing.popupPadding`, `panelPadding`, `panelGap` | 16, 21, 16 |
| Rows | `popupRowHeight`, `rowPaddingX`, `rowGap`, `labelGap` | 33, 14, 9, 5 |
| Controls | `controlHeight`, `controlPaddingX`, `controlPaddingY`, `controlGap` | 33, 12, 7, 9 |
| Typography | `Style.font.caption`, `bodySmall`, `body`, `title`, `heading`, `icon` | 12, 13, 14, 16, 19, 16 |
| Settings controls | `Ui.Dropdown` without label, `Ui.ToggleSwitch` track | 280 × 33 and 42 × 22. Follow the switch's native rounding. |
| Action buttons | `Ui.Button` implicit sizes, default flags, English labels | Stop & insert 135.08 × 32, Stop only 101.52 × 32, Cancel 76.34 × 32 |

Use `Style.space(n)` for design sizes and named tokens directly for spacing. Here the effective spacing scale is 14/12. Never rescale an already resolved token. Measure real labels again after a language or font change.

| Role | Omarchy binding | Jade Horse reference |
| --- | --- | --- |
| Popup surface and text | `Color.popups.background`, `Color.popups.text` | `#142620`, `#dfede5` |
| Popup border and active accent | `Color.popups.border`, `Color.accent` | Both `#8bcbb1` here. Resolve independently. |
| Waiting and error | `Color.warning`, `Color.urgent` | `#c5cc91`, `#d88d91` |
| Idle, hover, selected, pressed | Native button states and Style fill tokens | Fill alpha 0.04, 0.08, 0.18, 0.22 where applicable. Preserve native priority and borders. |

The installed popup background is opaque. For the requested translucent widget, cap only the background alpha at 0.95. Honor a lower theme alpha. Keep text, controls and borders fully legible. Settings uses the original popup background. These opacity and touch choices are hyprdikta defaults.

## 3. Layout and interaction

**Compact widget.** Anchor to the chosen corner, bottom left by default. Apply the theme edge gap once. Fit the panel to its visible controls with one third of the popup padding and control gap rounded up. On the reference theme the idle strip is 60 × 248 logical pixels. Preserve keyboard focus and reserve no desktop space.

1. Use a single vertical column of icons at idle. Show Record, the target crosshair, History, More and Close in that order. Keep the History clock above the chevron during recording. History opens a side card and preserves the current toolbar width and labels. Use one scrollable list with inline expansion. Align the 16 px status icon, timestamp and outcome with Copy, Insert and Delete on the right. Use small borderless icons for Copy and Delete, an accent text label for Insert and at least 44 px per touch target. Show up to two full-width lines of text below the status line. Tap to expand the full text in place. Tap History again or the top-right × to restore the previous view. Only More expands the compact toolbar. Put Settings at the top of More. Omit the product name. Provide accessible action names and hover hints. Keep the icons on the left of each action, with the same vertical spacing and hit areas. Reveal labels to their right when expanded. Reverse the chevron while More is open.
2. Place controls first. In Live and On Stop the square stops and inserts, the square with a return arrow explicitly submits the prompt in a focused terminal, and the cross cancels. Keep each control at least 44 × 44 logical pixels. Scroll vertically when constrained by the output.
3. Keep the crosshair visible. Use the theme green when focused and disable it. Use the theme warning color and enable return only when the original window is available elsewhere. Dim the unavailable state. Place an elapsed recording clock and a 9 px microphone waveform above the pulsing Stop square. Together the clock and waveform form one tap target at least 44 × 44 logical pixels. A tap during recording cancels in place and returns the microphone button. Preserve the current More or Less view. During capture, show 11 recent input levels from left to right, with a dotted baseline during silence. Use theme green for focused Live insertion and warning for held insertion. Reserve the same space at all levels and disable height animation under reduced motion. The optional Pending only side preview contains just the latest words and a small cross with a 44 px touch target. Closing it persists Off without changing capture, the queue or the destination. Restore it from Transcript preview in Settings. Keep the empty space beside the toolbar click-through. Keep target and language details available when expanded. Show errors and waiting states even when transcript preview is Off.

**Motion.** Slide in from the docked edge over 180 ms and out over 140 ms. Size the transparent layer to the maximum panel bounds for the screen and theme. Changes to History, More or the caption must never resize the layer. Anchor the toolbar and side card independently to the docked corner. Animate the side card independently and pass input through empty space. Disable slide and pulse with reduced motion. Pause automatic scrolling during manual scrollback and resume at the bottom.

**Speech under waveform.** Stack the clock, waveform and a single clipped line above Stop. Reserve the same small row directly beneath the waveform in More and Less. Show neutral dots before speech, scrolling amber words while recognition or insertion is pending, and a green check once words have been sent and the queue and provisional text are empty. Follow provisional corrections, respect reduced motion and limit layout work to 192 recent characters. Enable this indicator by default. The independent transcript side card starts off. Preserve saved Pending only and Full transcript preferences. Both controls must be off to hide all speech.

**Closing.** Keep the last visible toolbar, card and layer dimensions during finalization and exit. A compact Stop must never summon a temporary status card. Move and fade the surfaces together, release input on dismissal and clear the view once hidden. Expose waiting, review or error states immediately if delivery needs attention. Honor reduced motion.

**Idle transparency.** Fade the compact toolbar after two seconds of inactivity, including during recording. Default to 70% transparency. Let Settings disable fading, choose a 1–30 second delay and adjust transparency between 0 and 90%. Use a 1,100 ms fade and a 70 ms restore on touch, pointer motion or target change. Skip animation under reduced motion. Speech and clock updates leave the timer alone. Keep Settings, expanded details, review, errors, waiting states, preview and the microphone marker independent of fading.

**Details.** Expand toward the screen interior with the docked edge fixed. Target a total width of `Style.space(520)` (607 here), clamped to available space. On narrow screens use the same surface with a scrollable detail area and pinned actions. Show the error, cause and recovery action. Separate provisional, queued, sent and confirmed text. Off requires an explicit reveal. Expanding cannot change delivery or focus.

**Settings.** Use a separate focusable window with the Audio panel's preferred width `Style.space(380)` (443 here) and height capped by `Style.space(560)` (653 here) and the available work area. Use panel padding and section gaps. Group activation and the **Terminal insertion** dropdown (Live, On Stop, Review first), transcript and docking, then language. Use native section headers, dropdowns for choices and a toggle for **Keep open**. Switch to a stacked label and control when a row cannot fit. Support Tab, keyboard selection, Escape and touch. Opening Settings cannot replace the locked target.

**Recording marker.** Keep the tested 18 × 18 transparent microphone, 3 px inside the original window corner diagonally opposite the widget. Use accent for Live and warning for held delivery. No window outline, backing plate or label. Ignore all input. Pulse between 48% and 95% opacity over 820 ms each way. Use `Style.duration` for motion and a steady icon under reduced motion. Hide at Stop, cancellation, failure or loss of reliable geometry. Queued delivery remains visible in the panel.

## 4. Acceptance checks

- [ ] Compare the widget beside a native popup and Settings beside Audio on the same output. Verify measured fonts, gaps, corners, padding, borders, switch geometry and button states. Allow one logical pixel for rounding.
- [ ] Change between light and dark themes, square and rounded corners, base 12 and 14, larger type and a gradient border. Verify live updates without restarting dictation or losing pending text.
- [ ] Exercise all dock corners, portrait and landscape, fractional scale and a reserved bar. Check long translated labels, touch areas, inward expansion and the smallest available width.
- [ ] Confirm that clicks pass through the marker, the overlay preserves typing focus and reduced motion stops the pulse. Check that hiding transcript text also hides it from error details.
- [ ] Launch without Omarchy. Verify the fallback widget and Settings, then simulate an incomplete theme refresh during a recording.
