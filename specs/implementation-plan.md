# HyprDikta implementation checklist

The first release is a standalone local dictation widget. Activate it, speak, see provisional words, receive committed text in the original window, then stop. The [spikes](spikes.md) are disposable references. Check off production work only after its acceptance checks pass.

## 1. First working widget

Complete these layers in order. Keep the [session and insertion boundaries](architecture.md) small enough to exercise with one local provider and one client.

- [ ] **1A · Local session** (D1–D3, D11, D22)
  - [ ] Build a Rust session core with Start, Stop & insert, Stop only and Cancel. Track recording, destination readiness and pending delivery independently.
  - [ ] Use the system default microphone at each start. Capture mono audio through PipeWire and run TinyASR locally. Start with two threads. Publish partial, commit, final and error events through the [provider interface](providers.md).
  - [ ] Keep recording through silence and beyond 60 seconds. A pause may commit words. Only an explicit stop, cancellation or failure ends capture. Flush once on Stop and ignore late events after cancellation.
  - [ ] **Check** offline speech across a long pause, a second utterance after 60 seconds and microphone loss. Verify release of the microphone, no saved audio or transcript and no network requests.
- [ ] **1B · Window lock and delivery** (D6, D8, D13–D16, D18–D19)
  - [ ] Bind the foreground window before opening the widget or microphone. Verify its identity at each send. The user manages the caret. Keep the original lock when focus moves.
  - [ ] Use one [insertion coordinator](insertion.md). Default to Live on supported targets. In ordinary terminals send printable committed suffixes only. Keep unsettled words in the widget. Unknown targets require review. Block known sensitive targets.
  - [ ] Queue while the terminal is away. Automatically deliver once when the original terminal is ready. **Stop & insert** keeps this armed. **Stop only** disarms before flushing. **Cancel** drops unsent work. Leave earlier insertions intact.
  - [ ] **Check** two same-class terminals, text on both sides of the caret, repeated commits, returning before and after Stop, a closed window and an uncertain send. No Enter, erasure, duplicates, automatic retries of uncertain writes or redirection.
- [ ] **1C · Widget** (D7, D14, D17, D20, D23–D26)
  - [ ] Implement the [shared Omarchy design](design.md) with native popup geometry, live theme updates and a standalone fallback. Run its acceptance checks on the widget and Settings.
  - [ ] Render a compact translucent Quickshell panel at bottom left with no keyboard focus or reserved space. By default, activation shows it and starts capture immediately. Provide explicit stop actions and Cancel.
  - [ ] Show the original app, workspace, readiness and the selected preview. Offer Go to, manual insertion and discard where applicable. Stay visible during capture and while delivery is pending, uncertain or failed. Hide after Stop and successful delivery unless **Keep open** is enabled.
  - [ ] Default Live preview to the latest one or two unsent lines. Expand sideways to inspect the full session. Distinguish provisional, queued and inserted text. Label unconfirmed terminal sends **Sent** and flag uncertain writes separately.
  - [ ] Show a short error in the compact widget. Expand details horizontally inward from the docked side, with an explanation and a recovery action. Test both sides and narrow screens without taking focus or replaying text.
  - [ ] During recording show only a pulsing, click-through microphone inside the opposite corner of the locked window. Start with 18 logical pixels and a 3-pixel inset. Respect reduced motion. Remove the icon at Stop even if delivery is waiting.
  - [ ] **Check** pointer and touch, both orientations, opposite docking corners, retile, loss of focus and a closed target. Compare the result with the [UX friction log](spikes.md). Routine Live delivery needs no confirmation tap.
- [ ] **1D · Settings window** (D5, D7, D20–D21, D23, D25–D26)
  - [ ] Ship Settings with the first widget using the same theme adapter and native form controls. Open it from the panel without starting recording or changing the locked destination.
  - [ ] Let users choose immediate recording or opening the widget, Live or Review, docking corner, **Keep open** after successful delivery (off by default) and language. Remember the last manual language. Offer automatic detection only when supported.
  - [ ] Save the preview preference (**Pending only**, **Full transcript**, **Off**). With Off, keep status and controls visible. Require an explicit action to reveal text, including when viewing error details.
  - [ ] **Check** that preferences survive restart, pending text remains visible, and changing settings never redirects an active session or releases held words.

## 2. Everyday use

Depends on the working loop in 1. Test each addition with the same widget.

- [ ] **2A · Resident service** (D2, D9, D11)
  - [ ] Keep the loaded model in a per-user process with one microphone owner. Connect the widget through a versioned local socket. Use session IDs and ordered revisions to reject stale operations.
  - [ ] **Check** two launches reuse the process and model. Measure warm activation, first preview, commit latency, memory and power under normal use. Optimize only for observed problems.
- [ ] **2B · Desktop activation** (D10, D20)
  - [ ] Use the activation preference from 1D for both desktop triggers.
  - [ ] Route the configurable hotkey and lower-left upward swipe through the same start action. Keep Hyprland bindings and Omarchy styling optional. Use the passive overlay without a native plugin.
  - [ ] **Check** both activation preferences, repeated activation during capture and visible recovery when delivery is blocked.
- [ ] **2C · Install and validate** (D12)
  - [ ] Provide independent install, launch, service restart and uninstall instructions. Keep the test scratchpad and disposable prompt under spikes.
  - [ ] **Check** a clean installation without sibling projects, offline use after model setup, and removal without touching unrelated desktop settings.

## 3. Discuss after trying the widget

These topics do not block the first release. Record the decisions before scheduling implementation.

- [ ] **Semantic processing and additional modes** (D4). Revisit actual editing needs after using the widget. Leave triggers, processing timing, review and insertion behavior undecided.
- [ ] **Other recognition providers** (D5). Evaluate opt-in ElevenLabs against local results and confirm upload consent and supported controls.
- [ ] **Embedding** (D9–D10). Plan a separate keyboard client, keyboard-local gestures and a CLI against the same service.
- [ ] **Richer target integrations** (D13–D17). Revisit field identity, reversible inline composition and native decoration only if window-level delivery reveals a concrete limitation.
