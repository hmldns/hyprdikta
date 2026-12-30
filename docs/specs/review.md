# Stages 1 and 2 · Review build

**Decision requested after hands-on use** — does plain dictation feel reliable enough for everyday use? The first build uses the system microphone, a remembered language and immediate activation. Live delivery is on by default for supported terminals. The [checklist](implementation-plan.md) distinguishes implemented behavior from remaining acceptance checks. Additional modes, cloud providers, inline composition and a separate keyboard client are outside this review.

## Five-minute walkthrough

1. Open `hyprdikta show`. In Settings choose the speech language and leave Live on. Close Settings. Focus a disposable prompt such as `python3 -c 'input("Dictate here > ")'`. Keep the caret between two existing words. Avoid active commands, real chat prompts and sensitive text.
2. Press **Super+Shift+D**. Confirm that the name, workspace and microphone identify the original window. Speak a sentence and pause. Check that committed words appear once before Stop, the pending preview shrinks, and both sides of the caret survive. Stop should finish the last words and hide the widget.
3. Repeat, switch windows and speak. Check for a held queue. Choose **Stop & insert**, then **Go to**. Only the first terminal should receive the remaining text. Repeat and choose **Review instead** while delivery is waiting. Return and confirm the text waits for **Insert**. Cancel leaves sent text intact.
4. Try **Review** by turning Live off, then switch preview between Pending only, Full transcript and Off. Turn off Speech under waveform and the side preview to hide all words until Reveal. Try Keep open, the other corners and open-only activation.
5. With the widget hidden, swipe up from the lower-left edge. Try portrait and landscape, and check for interference with desktop gestures. Switch the system input between recordings. Check for room noise, natural pauses, and any delayed or repeated characters.

## Evidence

| Area | Result |
|---|---|
| Rust release tests | Ten tests passed for microphone levels, settings migration, finalization, pending return, cancellation, conflicting replacements, target identity, focus round trips and control rejection. |
| Local service | Replayed the public speech fixture through a private capture double with networking restricted to Unix sockets. Reused one service PID. A second utterance committed at 64.7 s without reactivation. Stale commands, duplicate Insert, owner disconnect, unavailable input and preference persistence passed. |
| Delivery failures | Interrupting keyboard setup before the first key preserved the full draft for a successful retry. A simulated one-byte partial write returned failure. The session surfaced uncertainty and refused replay. Closing the target preserved pending words. Changing preferences did not release a held draft. |
| Nested Hyprland | Real Quickshell, the bundled Wayland keyboard and two Alacritty windows with disposable input readers. The first 27 bytes matched the sample before Stop. Focus loss queued words and returning during capture or after Stop delivered them. Stop only, Cancel and auto-hide passed. The second reader stayed empty. Ordinary stops sent no Enter. With silent input the submission control stayed disabled and Reset restored Record in place. The separate Stop & Enter button finalized the last words before exactly one Return in a raw terminal reader. The button was disabled in the other window. With the earlier wtype backend, an isolated Codex CLI 0.179.0 session in Alacritty with a loopback-only provider recorded exactly one user message from the button. In a separate burst test, 0–100 ms left a line break in the composer while 150 ms and 250 ms submitted. The widget uses a 200 ms gap. A switch away and back during the gap suppressed Enter. Switching during a write interrupted typing and left the session in review with uncertain delivery. These checks cannot guarantee acceptance by every terminal application. |
| Activation and presentation | Tested the Hyprland global dispatcher, shortcut registration and removal, a simulated edge gesture, idle open-only activation, 18 px marker, Settings and Qt fallback. The widget responded to base font changes during capture. The icon toolbar measures 60 × 248 logical pixels at idle and 60 × 345 with the speech indicator during Live recording on the reference theme. |
| Packaging | Built from a clean Git archive with the pinned upstream checkout and Cargo cache available offline. Staged install, hash verification and uninstall left no managed files. Verified the per-user installation, both services, shortcut and idle widget on Hyprland. Login startup remains optional. |

One offline fixture run measured **126 ms** to a cold service snapshot, **33 ms** from warm Start to the first capture block, **873 ms** to first preview, **2.74 s** to first commit from the beginning of the sample and **46 ms** from Stop to final. Engine RSS after the test was about **83 MiB**. These are single-run observations on this device. They include fixture pacing and exclude the real microphone, desktop activation and display latency.

### Whole-app baseline

Measured the release build at `e58ffce` on a Lenovo Legion Tab Y700 5th Gen with eight logical CPUs. Two [automated runs](../development.md#measure-the-whole-app) each launched a fresh engine and widget and replayed the same 11-second fixture three times. All six trials delivered text to the private terminal without Enter. The installed pair stayed running separately. No microphone or screen recording was used.

| Workload | Average CPU, one core = 100% | Average share of all CPU time | Resident memory, median PSS per trial |
|---|---:|---:|---:|
| Fresh start, idle | 0.0% | 0.0% | 106–107 MiB |
| Live speech and insertion | 49.5% | 6.19% | 144–153 MiB |
| Listening to silence | 10.2% | 1.28% | 152–154 MiB |
| Idle after replay | 0.0% | 0.0% | 140 MiB |
| Installed app, idle in two separate eight-second samples | 0.62% | 0.08% | 183 MiB |

Speech averaged 46.0% of one core for the engine and its helpers and 3.5% for the widget. The highest combined PSS sample during speech was 158 MiB. The installed app had a different session history and shared some libraries with the test processes. These short samples cannot establish a long-term memory trend. Repeat the passive measurement during real dictation to include the normal microphone client.

### Interrupted typing

In a nested raw terminal, killing the old helper after key-down and before release produced repeated input. The new helper uses a non-repeating XKB map and queues each press and release before a single round trip. The nested test interrupts a long write, waits beyond the repeat delay, then verifies fresh Unicode input. The original incident predates detailed logging, so its precise trigger remains unknown.

In a stress test with two raw Alacritty readers, switching focus during a long helper write interrupted all 30 writes. Fresh input worked on return and no key kept repeating. In 3 of those switches one character reached the second reader. Keep focus steady while text appears. Per-pair synchronization and focus checks reduce exposure but cannot bind a virtual key to a window atomically.

## Open checks and limits

- [ ] Check actual microphone switching, release, accuracy and latency for the three default languages and additional installed packs. Measure battery impact during ordinary use. No personal audio was used for automated acceptance.
- [ ] Check touch routing and rotation on hardware. The nested test enables mouse events on a test copy of the swipe area. The installed version accepts touch only. The 64 × 10 edge surface can intercept other gestures there. Disable it in Settings if necessary.
- [ ] Finish the [visual matrix](design.md#4-acceptance-checks), including narrow widths, all corners, theme transitions, reduced motion, Settings keyboard navigation and marker pass-through.
- [ ] Repeat the existing-text test and watch for stray characters. Intermittently the nested raw reader had one extra leading byte before the expected phrase. The cause is unresolved. Subsequent runs passed byte-for-byte, including the Qt fallback. The test now checks for input before activation and before the first commit.
- [ ] Assess real desktop delivery under rapid focus changes. Window identity is checked just before virtual typing. Verification and keystrokes cannot be atomic. **Sent** is a helper receipt. A window lock cannot identify a pane, selection, caret, password field or receiving program inside a terminal. Known sensitive classes and titles are blocked heuristically.
- [ ] Verify opt-in login startup after an actual login. Reconnecting a lost widget starts empty. Verify the last saved text is recoverable from the toolbar History button and never automatically resent.

See [installation and commands](../guide.md) and [test instructions](../development.md).
