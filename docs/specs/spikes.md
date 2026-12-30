# Experiments and evidence

These small experiments isolate the highest risks before production adapters are built. Run them independently. Results describe one Linux ARM64 machine and a single English fixture.

## S1 · Local recognition and streaming

[D1–D5](requirements.md) · [Run the probe](../../spikes/tinyasr/README.md)

On 2026-12-29, Rust 1.101.0 release build, TinyASR c2e03f2, English, beam 4, 11.00 s public JFK clip. Each configuration used one warm-up and seven timed decodes in one process. FFmpeg ran before the timed section. Model loading took roughly 111–114 ms separately.

| Threads | Scheduling | Median decode | Audio seconds per second |
|---|---|---:|---:|
| 1 | OS default | 149.5 ms | 73.6 |
| 2 | OS default | 108.9 ms | 101.0 |
| 4 | OS default | 111.8 ms | 98.4 |
| 2 | CPUs 6 and 7 only | 120.9 ms | 91.0 |

The runs produced the same words. Start further tests at two threads without pinning. Avoid generalizing from one sample. Stream replay with two threads emitted the first words at 840 ms of audio and took 14.2 ms to finish after the final chunk. Replay was unpaced. Two seconds of generated silence produced no text. An unsupported language failed explicitly.

Still measure microphone-to-display latency, cold and warm triggers, resident memory, power, thermal drift, false starts in noise, word error rate and repeated names with and without vocabulary hints. Use consented evaluation clips and publish only aggregate results.

## S2 · Overlay focus

[D6–D10](requirements.md) · [Run the nested experiment](../../spikes/focus/README.md)

In nested Hyprland, a simulated pointer click reached a lower-left Quickshell layer with keyboard focus disabled. Alacritty remained active and received abc without Enter. A second click preserved a Qt TextInput selection. The result was exactly “left café 42 right”. This covers two controlled cases. Test physical touch, empty-space passthrough, fractional scale, rotation, workspace changes and keyboard coexistence before adopting this shape.

## S3 · Target and insertion matrix

[D6–D8 and D13](requirements.md) · Start with the [shared insertion fixture](insertion.md#shared-acceptance-fixture) in cooperative editors. Measure preview and commit delays separately. D18 covers focused terminal prompts. Run separately from speech with fixed benign text. Record the input route, observed target evidence, exact resulting text, focus, selection and whether the application submitted anything. Use disposable profiles. Never test against real secrets or send a prompt.

| Destination | Test | Expected result |
|---|---|---|
| Native Qt and GTK | Insertion in the middle, selection, undo, combining marks and emoji | Exactly one replacement, surrounding content intact |
| Chromium / Electron | Textarea, contenteditable and moving to another field in the same window | A stale target blocks delivery even when the window ID matches |
| Terminal | Alacritty and Ghostty, line editor, paste mode, shell prompt | Preserve Unicode and spaces. Escape, control sequences and implicit submission are blocked |
| Coding assistant | Codex prompt in a disposable terminal, existing draft and stationary caret | Existing draft survives. Nothing is submitted. No automatic pane detection is assumed |
| Sensitive fields | Dummy password, PIN, lock and permission dialog | No injection or automatic clipboard write |
| Interrupted target | Close, refocus, change workspace, cancel or change field during delivery | Retain draft on uncertainty. No retry or duplicate text |

Compare cooperative input-method commits, accessibility field evidence, virtual-keyboard typing and explicitly requested clipboard paste. Record missing privileges and coverage. Inspect Wayland [text input](https://wayland.app/protocols/text-input-unstable-v3) and [layer shell](https://wayland.app/protocols/wlr-layer-shell-unstable-v1). Never assume a generic client can inspect another client's text field. A route that types into a changed target fails the gate.

### Destination feedback and commit timing · D14–D15

A user observed insertion only after Stop. The cause is unverified. Replay identical events into a cooperative text field and an append-only test double. Use a partial, a commit while capture continues, another partial, Stop and a final commit. Check that the first span is acknowledged before Stop and the second reaches the field exactly once. Repeat with no commit until Stop, a duplicate commit, an edit and a focus switch.

Measure relative timestamps for first preview, provider commit, Stop request, delivery attempt and receipt. Record whether each commit came from streaming or the final flush. Keep these measurements free of text and audio. Separate recognition delay from waiting for target readiness or acknowledgment.

Move the window across outputs, change scale and rotate. Check the marker against the caret, field and window fallback. Remove geometry and confirm the panel still explains readiness. Verify the indicator cannot take focus or intercept taps. The terminal marker identifies the window only.

### Destination lock and annotation feasibility · D16–D17

Compare a cooperative editor, an input-method adapter and a window-only adapter. For each, record whether existing interfaces expose stable field identity, an edit generation, a directed write, geometry updates and native decoration. Identify specific missing capabilities before proposing an application or compositor plugin. Window geometry alone cannot prove field identity.

Start capture in A, switch to B and commit twice, once before Stop and once during the final flush. Check direct delivery to A and paused delivery for a focus-bound route. For an armed Live terminal (D19), verify that returning to A sends the committed suffix exactly once. Repeat with two terminal windows of the same class on the same workspace. Stop only and Review must keep the suffix pending until explicit insertion. Other focus-bound routes require confirmation. Change the document, reuse a window ID and simulate stale geometry. Check that B receives no text or badge. Also exercise capture failure, hidden windows, reduced motion, stale events and removal of cues at Stop.

### Window overlay experiment · D17

The [loop marker](../../spikes/loop/TargetMarker.qml) uses Quickshell’s built-in Hyprland IPC and a passive Wayland layer. It matches the locked address, PID and stable ID when available. It translates window bounds into output-local logical pixels and refreshes the client list every 180 ms only while recording. No compositor configuration or native plugin is needed. Geometry is only a visual hint. The delivery adapter independently checks the destination.

Run `spikes/loop/nested-terminal` with the sample installed. Check the microphone position inside the client corner diagonally opposite the panel before and after a tiling change, verify focus stays on the new window, click through the icon to the original and check removal on Stop. Verify that the microphone remains hidden when delivery is queued after Stop.

The marker can lag a moving window and its overlap check is approximate. Check touch, window dragging, occlusion, multiple displays and rotation on hardware. Explore a compositor decoration if the marker needs exact stacking, clipping or frame-synchronous movement. Field highlights still require geometry from a cooperating input adapter.

### UX friction log · D13–D19

For each new test, count extra taps beyond Record and Stop. Note the first confusing state, what the user had to do, the evidence needed to automate it and what the panel should show. Use disposable text. Keep audio, transcripts, window titles and identifiers out of this log.

| Situation | Extra taps | Prototype behavior and cue |
| --- | ---: | --- |
| Focus switches away from a stable scratchpad | 0 | Continue inserting directly at the tracked caret. Keep the original destination visible and mark it Away. |
| Focus stays on a recognized terminal | 0 | Send each new commit once. Show Terminal and leave provisional words in the panel. |
| Terminal loses focus after a commit | 0 after returning | Show Waiting in amber. Resume automatically on verified focus, even after Stop & insert. Offer **Return & insert** to navigate directly. |
| User wants to inspect the terminal first | 1 after returning | Select **Stop only** during recording or **Review** while waiting. Check the prompt and tap **Insert remaining**. |
| Caret moved in the scratchpad | 1 after placing caret | Hold delivery. **Insert** uses the newly chosen caret in that same pad. Never replace a selection automatically. |
| Ordinary app with unknown field | 1 if focused, 2 if away | Return to the original window if necessary. Let the user check the field before **Insert**. |
| Target closed or a revision overlaps sent text | Manual recovery | Explain the block, preserve the draft and offer **Copy text**. Never replay the transcript automatically. |

Observed failure in the first loop: the panel reported success after a pause even when the pad received nothing. The new acceptance check is that every final span is either sent or visible with a recovery action. Distinguish transport success from field acknowledgment. A terminal cannot confirm the final text.

Next usability check: ask someone to dictate, switch windows mid-sentence, then finish without instructions. Record whether they recognize the pending state, find the correct destination and recover without repeating speech. Compare one-tap return with deliberate inspection. Revisit the control labels if either path needs an explanation.

## S4 · Provider and processing contract

[D3–D5, D11](requirements.md) · Replay synthetic event sequences through the [provider contract](providers.md). Exercise partial replacement, reconnect duplicates, unsupported language options, a late response after cancel, failed rewriting and denial of network consent. Only then implement the local and Scribe providers. Live cloud evaluation requires a separately configured account and consented input.

## S5 · Embedding and lifecycle

[D2, D9–D12](requirements.md) · Exercise hotkey, one-finger lower-left edge swipe, standalone view and keyboard-local activation against one resident session. Confirm a warm trigger does not spawn another recognizer. Restart each client independently. Check ownership transfer, theme fallback, startup, stop, uninstall and failed capture recovery. Keep trigger geometry configurable until gesture conflict testing is complete.
