# HyprDikta

HyprDikta is an open-source dictation project for Linux. The goal is to speak, review the text and insert it into the intended field. Plain dictation works locally. Optional rewriting and cloud recognition belong to separate adapters.

This repository contains three experiments. The persistent service and provider adapters are still in design. No background process starts during installation.

## Try the experiments

Run `./hyprdikta` for the [combined dictation test](spikes/loop/README.md). Try live insertion in the scratchpad or select **Review first** to insert manually. The desktop overlay starts idle.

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

## Contributing

Keep experiments reproducible with public fixtures. Include dependencies, a command, observations and unresolved risks. Never commit personal audio, transcripts, credentials or downloaded models. Keep host-specific settings in adapters. A new provider should pass the same session tests as the local backend.

HyprDikta's original work uses [Apache-2.0](LICENSE). External source, models and sample audio retain their own terms and are fetched separately. See [third-party inputs](spikes/tinyasr/README.md#inputs).
