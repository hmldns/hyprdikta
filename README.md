# hyprdikta

Local speech-to-text for Hyprland. A small Quickshell widget controls a resident Rust service running TinyASR. Audio comes from the default PipeWire microphone and stays on this device. The first [review build](specs/review.md) supports English, Russian and Ukrainian. Choose a language in Settings.

## Install and try

- **Build** with Python 3.11+, Bash, GNU coreutils, gzip, recent Git with `clone --revision`, a C toolchain and linker and current stable Rust with Cargo. Run `./manage build` before using Cargo directly. It fetches pinned TinyASR source into the ignored `spikes/tinyasr/upstream` directory, verifies the model checksums and builds the locked dependencies. The first build needs network access.
- **Run** in a Linux Hyprland session with the Lua API, Wayland virtual keyboard support, systemd user services, PipeWire (`pw-record`), Quickshell (`qs` with Hyprland and Wayland support) and Qt Quick Controls and Shapes. Installation also uses sed. Make sure the session and user service manager can find `qs`, `python3`, `pw-record`, `timeout` and `hyprctl` on PATH. Dictation works offline.
- **Optional** Omarchy styling is detected at install time. The plain Qt widget works without Omarchy. The app has no dependency on a particular tablet, custom gesture plugin, cloud account, Codex or Filmctl.

```sh
./manage install
./manage verify
hyprdikta show
```

Installation starts the services in this session with the microphone off. Keep `~/.local/bin` on PATH. Use the app menu or `hyprdikta show` to see the controls without recording. The vertical toolbar starts with a microphone. Tap the chevron for labeled actions. Use the sliders icon or `hyprdikta settings` to choose activation, terminal insertion, preview, corner, swipe, language and whether the panel stays open.

1. Focus a disposable text prompt. Press **Super+Shift+D**, run `hyprdikta` or swipe up from the bottom-left corner while the widget is hidden. By default, activation starts recording immediately.
2. Speak, then pause. TinyASR can revise provisional words in the panel. In recognized terminals, Live types only newly committed words. Switch windows and the queue waits for the original terminal. **Go to** returns there. Returning can release the queue immediately.
3. Press the shortcut again or tap the square (**Stop & insert**) to finish and keep queued delivery armed. Choose **Review first** to require a separate **Insert** action. If delivery is waiting, the plain magnifier (**Review instead**) disarms automatic delivery. The cross (**Cancel**) discards unsent words. Previously sent text stays in place. Other apps use **Stop** then **Insert** in the original window. Use the chevron (**More**) to inspect delivery and errors.

Choose **Settings → Terminal insertion** before recording.

- **Live** (default) types each segment as soon as recognition commits it.
- **On Stop** keeps all words in the widget while you speak. Stop finishes recognition and inserts the complete text once. If the original terminal is away, delivery waits until it returns.
- **Review first** holds the text after Stop until you press **Insert**.

Changes apply to the next recording. Other apps always use **Review first**.

The lock identifies a window. You control its tab, pane, prompt, selection and caret. Keep them steady. Avoid sensitive fields. Keep focus steady as words appear. The bundled `hyprdikta-type` helper disables key repeat and sends each press and release together. A terminal title update can repeat the active-window notification. The engine and helper check each reported address against the locked window, including during Stop & Enter. If focus changes before the first possible key, automatic insertion keeps the text queued and tries again when the original window is verified. If typing may have started, check the prompt for partial text. Use **Reveal** and **Copy** to recover words, then **Discard** and start a fresh dictation. Already dispatched keystrokes can still reach another window. **Sent** means the input helper succeeded, without confirmation from the receiving app. Normal stops never send Enter. hyprdikta never backspaces or retries uncertain writes. **Copy** explicitly replaces the clipboard and may enter clipboard history. Restarting services discards any pending session.

**Stop & Enter** is a separate square-and-return button for **Live** and **On Stop** in terminals. Use it only when you intend to submit the entire current prompt, including existing text. It stops recording and inserts the last words. After 200 ms it sends one separate Enter keypress, so fast text input and Enter can be processed separately by terminal editors such as Codex. It stays disabled until speech produces text and the original window is focused. If focus changes during finalization or the wait, the widget reports **Enter skipped**. Returning to the original prompt will never trigger a delayed submission. The ordinary Stop button and shortcut still only finish dictation.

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

## Test and develop

```sh
./manage build
./spikes/tinyasr/setup
python3 tests/service.py --long
./tests/nested
HYPRDIKTA_THEME=plain ./tests/nested
```

The setup step uses curl to fetch the public sample. The probe uses FFmpeg for file input. The nested tests require jq and Alacritty. The benchmark uses Linux cgroup v2, procfs and systemd user services. Leave their temporary desktop untouched while they run. They use fixture audio and disposable terminal readers. See [review notes](specs/review.md) for coverage and hardware checks.

## Measure the whole app

Run `./scripts/benchmark --seconds 30` during a normal test to observe the two installed user services. It reads Linux counters only. It never starts recording, touches focus or reads the transcript. Start and stop dictation yourself to choose the workload.

After the development setup above, use the following command to repeat the [whole-app baseline](specs/review.md#whole-app-baseline).

```sh
./tests/nested --benchmark | tee /tmp/hyprdikta-benchmark.jsonl
```

This starts a fresh release engine and widget on an isolated desktop. It measures idle, three real-time speech playbacks with Live insertion into a disposable Alacritty reader, silent capture and idle again. A fixture process supplies audio in place of the microphone. The test checks that the opening phrase arrives once without Return. Leave the test desktop alone until it exits. Requires a systemd user manager, cgroup v2 and readable `/proc/*/smaps_rollup`.

Each line contains one phase with `engine`, `widget` and combined `app` counters, including child processes. The compositor, terminal, benchmark runner and system audio server are outside those totals.

- `core_pct` counts one logical CPU as 100%. `capacity_pct` divides by the number of online CPUs, without weighting for clock speed or core type. `host_busy_pct` includes all workloads on the machine.
- `pss_mib` is median resident memory with shared pages divided among processes. `peak_pss_mib` is the highest sampled total at roughly four samples per second. Short spikes can be missed.
- `charged_mib` is median cgroup memory including charged cache. It is a separate accounting method. Never add it to PSS.

## Try the experiments

Run `./spikes/loop/run` for the [combined dictation test](spikes/loop/README.md). Try live insertion in the scratchpad or select **Review first** to insert manually. The desktop overlay starts idle.

```sh
./spikes/tinyasr/setup
./spikes/tinyasr/probe bench
./spikes/tinyasr/probe stream
```

The default input is a public speech sample. Use `./spikes/tinyasr/probe mic 8` for eight seconds of microphone input. The probe prints text in the terminal and never sends keystrokes. See [setup and tuning](spikes/tinyasr/README.md).

Run `./spikes/focus/nested` from a Hyprland desktop to exercise the [focus and input experiment](spikes/focus/README.md). It creates a private nested desktop and uses fixed text. It has no audio dependency.

## Design

- [Implementation checklist](specs/implementation-plan.md)
- [Widget and Settings design](specs/design.md)
- [Requirements and acceptance checks](specs/requirements.md)
- [Architecture and session lifecycle](specs/architecture.md)
- [Decisions and trade-offs](specs/decisions.md)
- [Shared insertion contract](specs/insertion.md)
- [Recognition provider contract](specs/providers.md)
- [Experiments and results](specs/spikes.md)

## Sharing a source snapshot

From a clean checkout, export the committed tree with `git archive --format=tar.gz --prefix=hyprdikta/ -o ../hyprdikta-source.tar.gz HEAD^{tree}`. This excludes Git history, downloaded models, local settings and build output. Check commit identities separately before pushing a repository. For binary distribution, inspect the final binaries for embedded paths, especially when overriding Cargo flags, and review the third-party notices.

## Contributing

Keep experiments reproducible with public fixtures. Include dependencies, a command, observations and unresolved risks. Never commit personal audio, transcripts, credentials or downloaded models. Keep host-specific settings in adapters. A new provider should pass the same session tests as the local backend.

hyprdikta's original work uses [Apache-2.0](LICENSE). External source, models and sample audio retain their own terms and are fetched separately. See [third-party inputs](spikes/tinyasr/README.md#inputs).
