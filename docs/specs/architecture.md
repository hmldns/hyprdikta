# Architecture

The proposed service owns the draft. Each client renders a revision of that draft. The [insertion coordinator](insertion.md) controls preview and delivery for every client.

```text
Hotkey or gesture ─┐
Overlay ───────────┼── local IPC ── session coordinator ── insertion coordinator ── target adapter
Embedded keyboard ─┤                       │
CLI ───────────────┘                revisioned draft ── optional text processor
                                           ↑
PipeWire → bounded audio queue → recognition adapter
```

## First implementation

The [review build](review.md) implements the local path. `src/session.rs` owns state and delivery history. `src/main.rs` routes commands and checks readiness through `src/target.rs`. A single worker in `src/audio.rs` owns TinyASR and one capture child at a time. The widget talks to `$XDG_RUNTIME_DIR/hyprdikta/v1.sock` with newline-delimited version 1 JSON. Each command supplies an increasing request number and current session ID. Each command reply carries an ordered full snapshot. Clients may opt in to a compact microphone meter with `"meter": true` on Start. During recording, interleaved frames contain only `version`, session `id` and `level` (0–100). Ignore stale IDs and keep these frames separate from the snapshot sequence. The service samples the loudest recent block roughly every 80 ms, without queueing audio or replaying transcript history for the meter. See [the service test](../../tests/service.py) for a runnable client.

The first service accepts one widget at a time. Directory and socket permissions restrict access to the user. Disconnect cancels capture and releases the destination lock. The last saved text remains available in [History](../guide.md#history). The launcher forwards actions through Quickshell. Independent clients, capability negotiation, peer checks and handoff remain future design work. The current target adapter requires Hyprland. The desktop binding and Omarchy styling are optional. A separate touch surface in the widget handles the lower-left swipe. No plugin is required.

## History

The engine owns one SQLite row per nonempty run. Changes to provisional text overwrite the same row. Committed text is saved before dispatch and the delivery outcome is updated afterwards. A crash can leave an interrupted checkpoint with uncertain delivery. Only text and outcome metadata survive, with no live handles. A conflicting final revision replaces the complete draft.

Clients can request previous entries while recording. The engine excludes the active checkpoint and blocks reinsertion until idle. Only that response contains history data. Scrolling loads older previews by ID. Expanding, copying and inserting request the full entry on demand. The last list or preview grants a single insertion attempt for a displayed ID. The widget captures the destination at the tap and checks it again before using the grant. The engine resolves text from storage, verifies the displayed destination against the active window, checks printability and uses the existing focus guard. This operation starts no recording, creates no row, queues no retry and sends no Enter. Copy is a local widget action.

## Boundaries

| Owner | Responsibility | Test double |
|---|---|---|
| Core library | Session transitions, revisions, consent and routing | Deterministic clock, scripted commands |
| User service | Microphone lease, model cache, worker lifetime, IPC | PCM replay, private socket |
| Recognition provider | Audio in, typed text revisions and turn signals out | Recorded protocol events with synthetic content |
| Processor | Original text plus explicit instruction in, candidate text out | Identity or failing processor |
| Insertion coordinator | Apply the [shared policy](insertion.md), track delivered spans and handle revision conflicts | Scripted receipts |
| Target adapter | Report field evidence and implement supported native operations | Fake editor |
| Clients | Trigger, show status, preview, accept, cancel | Headless test client |

The core has no compositor, theme, provider SDK or host application dependency. A keyboard can render the same draft inline or ask the service to show the standalone overlay. Only one client holds the session control lease. A handoff transfers that lease explicitly.

## Lifecycle

1. A client requests start. Resolve the [destination lock](insertion.md#destination-lock) before mapping any overlay or acquiring audio. An unknown target requires explicit draft-only mode. A known sensitive target blocks capture.
2. Acquire the microphone for this session. Show recording only after capture starts. Deliver bounded chunks to a worker. Report an overrun instead of silently losing audio.
3. Publish updated drafts. Route revisions through the selected insertion mode. End-of-turn events are hints. Silence never stops the session. Pause drains and closes the microphone, then suspends delivery while preserving the recognizer, destination and History entry. Resume opens a new microphone stream for the same run. Stop and Cancel can end a paused session directly. Stop closes capture and flushes the provider once. Stop only disarms automatic delivery before the flush. Stop & insert preserves authorized delivery to the original target. Cancel invalidates outstanding work and releases capture. If saving is enabled, keep any recognized words as a cancelled entry.
4. In review mode, present the final draft for approval. A requested processor creates an alternative tied to the original revision. Undo restores the original draft inside hyprdikta. Stale responses cannot affect newer sessions.
5. In review mode, Accept includes the session, revision and unique request ID. Recheck the target immediately before delivery. Consume the request once. If delivery is uncertain, ask the user to inspect the field and never retry automatically.

The service releases capture on owner loss. Reconnection begins idle. History never re-arms delivery. A service restart invalidates all old handles. Model memory may stay resident while the microphone is closed.

## Embedding and IPC

Proposed transport is a per-user Unix socket below `$XDG_RUNTIME_DIR/hyprdikta/` with a private directory, peer UID checks and versioned, size-limited JSON messages. Use tagged Rust enums internally and generate schemas or conformance fixtures for other clients. Distinguish permission to trigger a session from permission to read its text. Same-UID peer checks alone cannot establish trust among unrelated applications.

A client negotiates protocol version and capabilities, requests a delivery mode at Start and uses Stop with an explicit delivery choice, Cancel, Snapshot, Subscribe or Insert. Rewrite and SelectRevision are deferred. Replies carry request IDs. Events carry session ID and increasing revision or sequence numbers. On a gap, request a snapshot. Never transport executable commands in transcript fields.

Hyprland owns global bindings and edge recognition. An Omarchy adapter resolves theme, motion, scale and placement. A keyboard owns gestures inside its input region. The overlay takes no keyboard focus, reserves no space and only accepts input on visible controls. A different desktop can supply a new trigger and insertion adapter without changing recognition.

## Destination feedback

The target adapter supplies evidence. The coordinator derives [readiness and delivery state](insertion.md#target-readiness-and-feedback) and publishes a snapshot plus ordered updates. Each client renders the same state. A native decoration or passive desktop layer can show the badge and field highlight. Choose one renderer per cue. The renderer receives geometry and display state without write access or transcript content. Focus changes update availability without changing the destination. Discard updates for a previous binding.

## Target evidence

The [insertion contract](insertion.md) defines the adapter boundary. A [terminal adapter](insertion.md#terminal-caret) binds the foreground window and assumes the user maintains the insertion point.

Track the compositor window identity, focus generation and, where available, a field identity and input purpose. Avoid collecting field content. A terminal window cannot reliably distinguish a shell from an editor or nested terminal prompt. A window match alone is weak evidence. Outside the explicit terminal mode, when a field cannot be verified, offer an explicit copy action with a clipboard privacy warning. Never redirect the draft to a newly focused application.

Prefer a cooperative field or input-method commit where supported. Evaluate accessibility and virtual-keyboard delivery separately. Clipboard paste is opt-in. A check followed by synthetic keys can race a focus change. Classify this route as best effort and limit live synthetic typing to the recognized terminal route in Live mode.
