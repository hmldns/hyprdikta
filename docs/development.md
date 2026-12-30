# Development

Start with the [requirements](guide.md#requirements). Run commands from the repository root. Run `make build` before invoking Cargo directly. It prepares the models and runs the release build and Rust tests. Use `make help` for the full target list.

## Build and test

```sh
make build
./spikes/tinyasr/setup
python3 tests/service.py --long
./tests/nested
HYPRDIKTA_THEME=plain ./tests/nested
```

The setup step uses curl to fetch the public sample. The probe uses FFmpeg for file input. The nested tests require jq and Alacritty. The benchmark uses Linux cgroup v2, procfs and systemd user services. Leave their temporary desktop untouched while they run. They use fixture audio and disposable terminal readers. See [review notes](specs/review.md) for coverage and hardware checks.

## Check additional language packs

After fixture setup, install into a temporary directory to leave the running desktop untouched.

```sh
stage=$(mktemp -d)
make install-language CODE="de es" DESTDIR="$stage"
make install PACKS=en-fa DESTDIR="$stage"
make verify DESTDIR="$stage"
python3 tests/service.py --models "$stage/.local/share/hyprdikta/models"
make uninstall DESTDIR="$stage"
```

The test starts a recognition session for each advertised code using a simulated microphone, then runs the English insertion checks. [The catalog](../src/packs.json) drives both the installer and Settings. Match entries to the upstream model codes when updating the [pinned revision](../scripts/tinyasr.rev).

## File transcription benchmark

On a Lenovo Legion Tab Gen 5 running Omarchy, we decoded the same 11-second [English speech sample](../spikes/tinyasr/README.md#inputs) with three TinyASR CPU implementations. All produced the same transcript. NEON and I8MM are Arm CPU instructions. No GPU was involved.

| CPU implementation | Median decode time | Speedup over scalar |
| --- | ---: | ---: |
| Scalar | 9,098.9 ms | 1.0× |
| NEON | 262.7 ms | 34.6× |
| NEON + I8MM | 99.1 ms | 91.8× |

[View the benchmark card](images/performance.png)

Each mode used two threads, a beam width of four, one warm-up and five timed runs. The timer covers decoding the complete file in memory. It excludes FFmpeg conversion and model loading. For live dictation, see [streaming results](specs/spikes.md#s1--local-recognition-and-streaming) and [whole-app resource use](specs/review.md#whole-app-baseline).

After running `./spikes/tinyasr/setup`, repeat the comparison on an Arm Linux device with NEON and I8MM support.

```sh
for kernel in scalar neon auto; do
    echo "$kernel"
    TINYASR_KERNEL="$kernel" THREADS=2 BEAM=4 RUNS=5 HYPRDIKTA_LANG=en ./spikes/tinyasr/probe bench
done
```

The automatic choice on this tablet was NEON + I8MM. Other CPUs can select a different implementation.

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

Run `./spikes/loop/run` for the [combined dictation test](../spikes/loop/README.md). Try live insertion in the scratchpad or select **Review first** to insert manually. The desktop overlay starts idle.

```sh
./spikes/tinyasr/setup
./spikes/tinyasr/probe bench
./spikes/tinyasr/probe stream
```

The default input is a public speech sample. Use `./spikes/tinyasr/probe mic 8` for eight seconds of microphone input. The probe prints text in the terminal and never sends keystrokes. See [setup and tuning](../spikes/tinyasr/README.md).

Run `./spikes/focus/nested` from a Hyprland desktop to exercise the [focus and input experiment](../spikes/focus/README.md). It creates a private nested desktop and uses fixed text. It has no audio dependency.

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

hyprdikta's original work uses [Apache-2.0](../LICENSE). External source, models and sample audio retain their own terms and are fetched separately. See [third-party inputs](../spikes/tinyasr/README.md#inputs).
