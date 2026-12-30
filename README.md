# hyprdikta

**Offline dictation for Hyprland, built for Linux tablets.** Swipe up, speak, and watch your words land in the focused terminal.

![The hyprdikta toolbar beside a second dictated prompt in Codex asking to check that everything is committed](docs/images/dictation.png)

hyprdikta started on a Legion Tab Gen 5 to make writing long prompts easier without a keyboard. It works on desktop too. You can dictate offline and reconnect when you're ready to send a prompt.

[TinyASR](https://github.com/dkaraush/tinyasr) runs locally. English, Russian and Ukrainian come with the default install. [Browse all 38 language packs](docs/languages.md) or see the [provider roadmap](docs/specs/providers.md#provider-status), including ElevenLabs Scribe.

## Install

Build with GNU Make and Rust. Run in a Hyprland session with PipeWire, Quickshell and systemd user services. Check the [full requirements](docs/guide.md#requirements) first. The initial build downloads the model. Omarchy is optional.

```sh
git clone https://github.com/hmldns/hyprdikta.git
cd hyprdikta
make install
make verify
```

Run `make list-languages` to find your language code. For German, run `make install-language CODE=de`. Choose the language in **Settings → Recognition language**. [Setup and test coverage](docs/guide.md#language-packs)

## Dictate

1. Focus a terminal prompt or text field. Swipe up from the **bottom-left corner** or press **Super+Shift+D** to start recording.
2. Speak into the default microphone. Supported terminals receive finalized words as you go.
3. Tap **Stop** or press the shortcut again to finish. In other apps, review the text and tap **Insert**.

**Stop & Enter** is a separate action that submits the entire terminal prompt, including existing text.

hyprdikta locks onto the original window. Keep the same tab and cursor position. If you switch away, queued words can appear as soon as you return.

**[History](docs/guide.md#history)** on the compact toolbar keeps each dictation as local text for three days, including cancelled runs. Open it directly with `hyprdikta history` to preview, copy or insert again without sending Enter. **More → Settings** lets you change retention or turn saving off. Audio is never saved.

With `~/.local/bin` on your PATH, run `hyprdikta settings` to choose a language or review text before insertion. Use `make enable` to start at login.

<details>
<summary>Tablet benchmark · 11 seconds of prerecorded audio in 99 ms</summary>

Median of five file transcriptions on a Legion Tab Gen 5 using two CPU threads with NEON and I8MM. Live dictation streams audio and waits for speech boundaries, so its timing differs.

[<img src="docs/images/performance.png" width="340" alt="Median file transcription times on the same tablet. Plain CPU 9,099 ms, NEON 263 ms, NEON with I8MM 99 ms.">](docs/images/performance.png)

[Reproduce the benchmark](docs/development.md#file-transcription-benchmark) · [Live CPU and memory measurements](docs/specs/review.md#whole-app-baseline)

</details>

[User guide](docs/guide.md) · [Development and specs](docs/development.md) · [Apache 2.0](LICENSE) · [Third-party inputs](spikes/tinyasr/README.md#inputs)
