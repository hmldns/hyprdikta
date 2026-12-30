# TinyASR probe

Requirements include recent Git with `clone --revision` and partial clone support, Rust stable with Cargo (edition 2024), Bash, gzip, curl, sha256sum and FFmpeg. Microphone mode uses PipeWire's `pw-record`. Setup checks `~/.cargo/bin` for a user-local toolchain. Initial setup needs network access.

```sh
cd spikes/tinyasr
./setup
THREADS=2 RUNS=7 ./probe bench
./probe stream
./probe bench recording.wav
HYPRDIKTA_LANG=uk ./probe stream recording.wav
PHRASES='hyprdikta|Wayland' LOW_CPU=1 ./probe mic 8
```

Use short clips. Bench buffers the entire file, excludes FFmpeg and model loading from decoding time, warms up once and checks that all measured transcripts agree. Stream replays 20 ms chunks as fast as possible. First words are measured on the audio timeline. Push time includes printing drafts. Live microphone capture is opt-in, limited to 1–60 seconds and writes no recording. Text is visible in terminal scrollback. The final transcript goes to stdout and diagnostics to stderr.

| Variable | Default | Range |
|---|---|---|
| HYPRDIKTA_LANG | en | en, ru or uk, one per run |
| THREADS | 1 | 1–16 |
| BEAM | 4 | 1–16, full-context decoding only |
| RUNS | 5 | 1–100 measured file decodes |
| PHRASES | empty | Pipe-separated vocabulary hints |
| LOW_CPU | 0 | 1 enables reduced work in streaming |

Setup fetches a pinned upstream revision, checks decompressed assets and sample hashes, builds locally and runs the Rust tests offline. Run it again after source edits. Nothing is installed globally. The generated directories are `assets/`, `upstream/` and `target/`. They can be removed after checking for any local work.

## Inputs

[TinyASR source, language pack and Silero VAD](https://github.com/dkaraush/tinyasr/tree/c2e03f26442ab2e4b9e14c3919a85eede2f86d84) are external inputs. See the [model card](https://huggingface.co/TelegramMessenger/TinyASR) and upstream notices for terms. The public [JFK speech sample](https://github.com/ggml-org/whisper.cpp/blob/master/samples/jfk.wav) comes from whisper.cpp. No third-party audio or models are tracked here.
