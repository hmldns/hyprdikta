# Disposable dictation loop

In a Hyprland session run `./spikes/loop/run` from the repository root. Dependencies are Quickshell, Python 3, PipeWire's pw-record, hyprctl, wtype and the [TinyASR probe](../tinyasr/README.md). The test terminal uses Alacritty. The launcher builds the probe on first use. After a source update run `./spikes/tinyasr/setup` again.

## Try live insertion

1. Click in the scratchpad. Type existing text and position the caret between words. Alternatively tap **Test terminal** to open a disposable line editor in Alacritty with a caret between existing words. It cannot run commands. Press Esc to close it.
2. Leave **Live** enabled. Choose EN, RU or UK. Tap **Record** and speak in sentences with pauses. The overlay shows tentative text. Finished segments appear at the caret as TinyASR commits them. **Stop & insert** finishes recognition and keeps automatic delivery armed. **Stop only** finishes recognition and keeps unsent words for manual review. Neither undoes earlier commits. Recording stops automatically after 60 seconds.
3. Move the caret or type mid-session. The test editor disarms automatic insertion. Stop to review the pending words. Place the caret and tap **Insert** or **Insert remaining**. Text already inserted stays in place. Cancel discards pending audio and text. There is no automatic backspacing, undo or Enter.
4. Tap **Live** to switch to **Review first** for manual delivery. **×** closes the experiment and discards the scratchpad.

The scratchpad and dedicated Alacritty prompt report cursor changes. A selected range in the pad defaults to review. The terminal helper receives text directly over a private socket and refuses further text on user input. It does not inject keystrokes into another shell. Keyboard input may only become visible as a pause in the overlay at the next commit.

## Destination button

Starting a recording captures the active window before audio begins. The panel shows its application ID, starting workspace and input route. **Scratchpad** is the built-in editable field, **Test prompt** is the disposable line editor, **Terminal** uses the current caret and **Window** means the specific field is unknown. Review mode keeps text in the panel until explicit insertion.

Tap **Go to** to focus the original window, including from another workspace. The destination is retained after Stop until Clear or another recording. The button navigates. Returning to an armed Live terminal also satisfies its focus condition, so queued text may arrive immediately. Choose **Stop only** or **Review** before returning to inspect the prompt. A closed target disables navigation. Returning to a window cannot restore a particular browser tab, terminal pane, selection or caret.

## Window marker

Start dictation with two windows side by side. A translucent microphone pulses inside the original window, diagonally opposite the panel. The default bottom-left panel puts the microphone at top right. Mint indicates live delivery and amber indicates a hold or preview. The icon disappears when recording stops. The panel continues to show pending delivery status.

Use `HYPRDIKTA_DOCK=top-right ./spikes/loop/run` to try the opposite arrangement. The other corners are `top-left`, `bottom-left` and `bottom-right`. Set `HYPRDIKTA_REDUCED_MOTION=1` for a steady icon. Restart the spike to change these options.

The marker accepts no input. Tapping through it goes to the underlying window, which can focus that window and release queued text. The marker identifies the whole window. It cannot identify a particular terminal pane or text field. The panel remains usable when the window is off-workspace or the marker cannot be placed.

## Recover pending words

The scratchpad and private test prompt can accept commits directly while another window has focus, as long as their tracked caret stays valid. Ordinary terminals wait on a switch. The microphone indicator stays separate from the destination status.

- **Ready** in green means Live can send new committed text to the original terminal. Assume the prompt and caret are safe and unchanged.
- **Waiting** in amber means committed text is queued. Return by hand or tap **Go to**. The terminal is checked before delivery. Automatic insertion stays armed after **Stop & insert** or the recording limit. No other window receives the queued suffix.
- **Stop only** during capture or **Review** while waiting disarms delivery. Return, inspect the prompt, then tap **Insert** or **Insert remaining**. **Discard** clears the queued text.
- When the target is closed or the final transcript conflicts with earlier delivery, use **Copy text** and check the destination yourself. Copy replaces the clipboard. **Discard** drops the pending text.

The [UX friction log](../../docs/specs/spikes.md#ux-friction-log--d13d19) tracks which steps can be removed and which require confirmation.

## Ordinary terminals

In **Live**, focus a terminal with an editable prompt, then tap **Record**. The panel shows **Terminal** when the foreground process is Alacritty, kitty, Ghostty, foot or wezterm-gui. Each TinyASR commit sends the new printable suffix through wtype. No provisional text, backspaces or Enter are sent. Keep the same prompt, pane and caret while Live is armed. Focus changes temporarily delay delivery.

This experimental route checks the original window address, PID and class before each write. It cannot detect changing panes, applications inside a terminal, password prompts, cursor edits or focus changes during a keystroke sequence. It cannot verify that the recipient accepted the text. Use **Review first** when uncertain. Avoid command-mode editors and sensitive prompts. Codex in a regular terminal follows the terminal mode.

Other windows use review mode. Focus a safe field, record, stop and verify the target and cursor before tapping **Insert**. This step sends single-line text via wtype. The window is checked again. Field identity, sensitivity and cursor movement within an arbitrary app remain unknown. Avoid sensitive fields and live command prompts. **Clear** discards the preview.

## Rehearsal

With the test closed, `HYPRDIKTA_SAMPLE=1 ./spikes/loop/run` uses the bundled test path to the public speech sample in place of a microphone. Wait for the first sentence, then type or move the caret. Verify the rest stays outside the field. In a separate run speak across multiple pauses and verify each phrase arrives only once. The recognizer runs per recording. Audio passes through a pipe. No background installation or login changes.

Check status with `qs ipc -p "$PWD/spikes/loop" call hyprdikta state`. Close with `qs ipc -p "$PWD/spikes/loop" call hyprdikta close`.


## Checks

Run `python3 -B spikes/loop/test_delivery.py` from the root for offline checks. Run `spikes/loop/nested-terminal` from a Wayland session after setup to exercise live Alacritty delivery and focus interruption inside nested Hyprland. This uses the public sample, a synthetic pointer and a raw input reader. No command interpreter receives speech.
