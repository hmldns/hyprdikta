# Using hyprdikta

[Quick start](../README.md) · [Terminal insertion](#terminal-insertion) · [Toolbar](#read-the-toolbar) · [Startup and removal](#desktop-and-lifecycle) · [Diagnostics](#diagnose-a-glitch)

## Requirements

- **Build** with Python 3.11+, Bash, GNU coreutils, gzip, recent Git with `clone --revision`, a C toolchain, a linker and current stable Rust with Cargo. The installer fetches pinned TinyASR source into the ignored `spikes/tinyasr/upstream` directory, verifies the model checksums and builds the locked dependencies. The first build needs network access.
- **Run** in a Linux Hyprland session with the Lua API, Wayland virtual keyboard support, systemd user services, PipeWire (`pw-record`), Quickshell (`qs` with Hyprland and Wayland support) and Qt Quick Controls and Shapes. Installation also uses sed. Make sure the session and user service manager can find `qs`, `python3`, `pw-record`, `timeout` and `hyprctl` on PATH. Dictation works offline.
- **Optional** Omarchy styling is detected at install time. The plain Qt widget works without Omarchy. The app has no dependency on a particular tablet, custom gesture plugin, cloud account, Codex or Filmctl.

## Install from source

```sh
git clone https://github.com/hmldns/hyprdikta.git
cd hyprdikta
./manage install
./manage verify
hyprdikta show
```

Installation starts the services in this session with the microphone off. Keep `~/.local/bin` on PATH. Use the app menu or `hyprdikta show` to see the controls without recording. The vertical toolbar starts with a microphone. Tap the chevron for labeled actions. Use the sliders icon or `hyprdikta settings` to choose activation, terminal insertion, preview, corner, swipe, language and whether the panel stays open.

## Language packs

Choose **English**, **Русский** or **Українська** in Settings before recording. English is the initial default. The app remembers your choice and uses one language per recording.

The [pinned TinyASR revision](https://github.com/dkaraush/tinyasr/tree/c2e03f26442ab2e4b9e14c3919a85eede2f86d84/models) contains 38 speech recognition packs, including options for Spanish, German, Japanese and many other languages. hyprdikta downloads only `en-ru-uk.tzf` and the voice activity detector. The engine and Settings currently support that single pack. Copying another pack into the models folder won't enable it.

## First dictation

1. Focus an empty terminal prompt. Press **Super+Shift+D**, run `hyprdikta` or swipe up from the bottom-left corner while the widget is hidden. By default, activation starts recording immediately.
2. Speak, then pause. TinyASR can revise provisional words in the panel. In recognized terminals, Live types only newly committed words. Switch windows and the queue waits for the original terminal. **Go to** returns there. Returning can release the queue immediately.
3. Press the shortcut again or tap the square (**Stop & insert**) to finish and keep queued delivery armed. Choose **Review first** to require a separate **Insert** action. If delivery is waiting, the plain magnifier (**Review instead**) disarms automatic delivery. The cross (**Cancel**) discards unsent words. Previously sent text stays in place. Other apps use **Stop** then **Insert** in the original window. Use the chevron (**More**) to inspect delivery and errors.

## Terminal insertion

Choose **Settings → Terminal insertion** before recording.

- **Live** (default) types each segment as soon as recognition commits it.
- **On Stop** keeps all words in the widget while you speak. Stop finishes recognition and inserts the complete text once. If the original terminal is away, delivery waits until it returns.
- **Review first** holds the text after Stop until you press **Insert**.

Changes apply to the next recording. Other apps always use **Review first**.

### Focus and recovery

The lock identifies a window. You control its tab, pane, prompt, selection and caret. Keep them steady. Avoid sensitive fields. Keep focus steady as words appear.

The bundled `hyprdikta-type` helper disables key repeat and sends each press and release together. A terminal title update can repeat the active-window notification. The engine and helper check each reported address against the locked window, including during Stop & Enter. If focus changes before the first possible key, automatic insertion keeps the text queued and tries again when the original window is verified.

If typing may have started, check the prompt for partial text. Use **Reveal** and **Copy** to recover words, then **Discard** and start a fresh dictation. Already dispatched keystrokes can still reach another window. **Sent** means the input helper succeeded, without confirmation from the receiving app. Normal stops never send Enter. hyprdikta never backspaces or retries uncertain writes. **Copy** explicitly replaces the clipboard and may enter clipboard history. Restarting services discards any pending session.

**Stop & Enter** is a separate square-and-return button for **Live** and **On Stop** in terminals. Use it only when you intend to submit the entire current prompt, including existing text. It stops recording and inserts the last words. After 200 ms it sends one separate Enter keypress, so fast text input and Enter can be processed separately by terminal editors such as Codex. It stays disabled until speech produces text and the original window is focused. If focus changes during finalization or the wait, the widget reports **Enter skipped**. Returning to the original prompt will never trigger a delayed submission. The ordinary Stop button and shortcut still only finish dictation.

## Read the toolbar

The crosshair stays in the toolbar. Green means the destination is focused. The warning color means you can tap to return. A dim crosshair means no destination is available. During capture, the clock above Stop measures elapsed recording time including pauses. The small waveform below it shows recent microphone volume. Green means Live insertion is armed and focused. The warning color means insertion is on hold. Silence leaves a dotted line. Scroll up to read earlier words and return to the bottom to follow new speech.

After two seconds without interaction, the compact toolbar fades over 1.1 seconds to 70% transparency, even during recording. Touch or move the pointer over it to restore it. The preview and microphone marker remain visible. Settings lets you turn off **Fade toolbar when idle**, adjust transparency from 0 to 90% and choose a delay from 1 to 30 seconds.

If you stop during silence, the widget stays open with **No speech detected**. Tap **Reset** to return to Record without closing the panel. If a failed session still holds words, use **Reveal** and **Copy** first if you need them. **Discard & reset** clears the draft. Neither action types anything, sends Enter or changes text already inserted.

**Speech under waveform** is on by default. Neutral dots mean the microphone is listening. Amber words scroll beneath the waveform while speech is provisional or waiting for insertion. A green check means words have been sent and none are waiting. The check reflects the input helper's receipt. Noise alone can move the waveform without producing words.

**Transcript preview** controls the separate side card. Choose **Pending only**, **Full transcript** or **Off** (default). The small × beside the words hides just this card. To hide all speech, turn off both settings. In review, the eye reveals the draft temporarily. The separate cross on the toolbar cancels or discards the session.

## Desktop and lifecycle

- `hyprdikta status` and `hyprdikta metrics` show state without transcript content. `hyprdikta stop`, `hold` and `cancel` control the current session.
- `./manage start`, `stop`, `restart` and `status` control the engine and widget. Login startup is opt-in with `./manage enable`. Use `./manage disable` to reverse it.
- The widget registers a session shortcut and skips conflicts. Set a chord such as `SUPER + ALT + D` or `off` in `~/.config/hyprdikta/hotkey` and restart the services. Settings live in `settings.json` alongside it, respecting `XDG_CONFIG_HOME`. The optional swipe surface occupies the bottom-left 64 × 10 logical pixels while hidden and idle.
- Omarchy controls load from the installed shell. To force the Qt fallback, run `HYPRDIKTA_THEME=plain ./manage install`. No desktop plugin or changes to packaged files are required.
- Run `./manage install` again to update. The installer verifies managed files before replacement. `./manage uninstall` removes the launcher, desktop entry, service units, app and model copies. Preferences and the build cache in the checkout remain.

## Diagnose a glitch

Inspect the user journal for the time of the incident. Use `-f` to follow it live.

```sh
journalctl --user -u hyprdikta.service -u hyprdikta-ui.service --since "10 minutes ago" -o short-iso-precise
```

The engine writes session events to stderr, captured by systemd under its normal retention policy. Session numbers restart on each widget connection. Check focus transitions, recognition commits, typing attempts and durations, Enter and errors. `repeated=true` means a recognition update or typing batch included at least 12 consecutive identical characters. A successful helper exit cannot verify what the destination received or detect keyboard repeat there.

Diagnostics exclude words, audio, individual keys, target titles and window identifiers. Timing, counts and terminal status still reveal activity. Review journal excerpts before sharing, especially desktop startup messages which may contain local paths.
