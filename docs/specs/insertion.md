# Text insertion contract

[D13–D17](requirements.md) · [A9–A10](decisions.md) · [S3](spikes.md#s3--target-and-insertion-matrix)

A single insertion coordinator in the core owns each session’s destination, pending preview and delivery history. The overlay, keyboard and CLI request the same operations. Recognition adapters publish [normalized transcript events](providers.md). Neither a provider nor a client decides which characters to type.

## One policy, small target adapters

The coordinator consumes ordered draft revisions with a stable prefix and a provisional suffix. It checks ordering, chooses a delivery mode, tracks acknowledgements and handles cancellation. A target adapter translates these operations to its editor or input method. It owns native position units and reports external edits. An input method such as Fcitx5 is a candidate adapter. Ordinary terminal prompts use the [terminal caret](#terminal-caret) policy.

| Operation | Target contract |
|---|---|
| Bind | Return an opaque handle for the supported target and focus generation, sensitivity, the selection state and supported operations. Avoid reading surrounding text. |
| Observe | Report target identity, focus and edit generations, capabilities, sensitivity and optional caret, field or window bounds. Label the coordinate space and output. Report a change when any evidence becomes stale. |
| Preview | Replace the session’s provisional text at the captured caret. Keep it out of the document and undo history. Only use reversible composition, also called preedit. |
| Commit | Validate the handle and any tracked edit generation at the point of writing. Resolve the owned preview and apply the approved span once. Return a receipt and the new anchor when available. |
| Clear | Remove only the session’s provisional text. Preserve committed and pre-existing text. |
| Invalidate | Report lost target identity, changed selection, cursor movement, user input or loss of composition ownership. Distinguish acknowledged writes from external edits. |

Requests carry session, revision and operation IDs. A receipt distinguishes applied, rejected and unknown outcomes. Never replay a write after an uncertain outcome. An adapter unable to guard the destination or safely clear its own composition must decline that capability.

## Destination lock

Resolve the intended destination at invocation, before any UI can change focus. For insertion sessions, obtain a lock before opening the microphone. If binding fails, offer explicit draft-only recording without an insertion target. Never silently acquire a destination later. A sensitive target blocks capture.

The integration provider returns a typed binding with these independently negotiated properties.

| Property | Contract |
|---|---|
| Identity | Opaque session lock ID, original window handle and any available field handle, document generation and edit anchor. Keep native handles private to the adapter. A reused window ID cannot revive a lock. |
| Delivery | Report the actual insertion method and one of `DirectField`, `FocusBound` or `DraftOnly`. Report reversible composition and tracked append support separately. |
| Observation | Publish ordered changes to focus, anchor validity, editability, sensitivity, visibility and geometry for the locked destination, even when a different application is active. |
| Annotation | Offer optional window, field and caret bounds or a native decoration handle, plus output, coordinate space, visibility and geometry revision. Expose whether the host can draw a badge or field highlight itself. |
| Release | End observation, remove decorations and revoke the handle when the session ends. Ignore late events from revoked handles. |

**Focus loss alone preserves the destination.** A direct adapter may continue authorized delivery in the background only through a write addressed to the locked field that validates the original document and edit anchor atomically. A focus-bound adapter pauses writes and retains the destination and unsent spans. Require the original field to regain focus and revalidate the anchor. Ask for confirmation unless automatic terminal insertion remains armed under D19. Never synthesize input into the new foreground application or steal focus back. Stop follows the same rule.

Destroying the field, navigating to another document, changing the insertion anchor externally or losing proof of identity invalidates the write handle. Keep the unsent draft for review. A new binding requires an explicit action. Never replay an uncertain write.

## Terminal caret

An ordinary terminal is a `FocusBound` destination with an assumed caret. The user places the caret in the intended editable prompt and leaves the pane, input mode and caret alone while dictating. Each insertion advances the caret normally. Apply this policy to the focused terminal window, including a coding prompt inside it. The integration need not read the screen, save coordinates or move the caret back.

In Live and On Stop, verify the original terminal window before each write. Subscribe to focus changes before verifying the destination and sending the newly committed printable suffix once at the current caret. Stop the helper on a switch or loss of monitoring. The helper disables key repeat and queues each key press and release together. Before sending its first pair it writes one byte to a private pipe. If focus interrupts setup before that marker, the whole batch is still pending. Both modes may retry after a fresh check of the original window. Once the marker exists, treat an interrupted write as uncertain and never replay it. Never retry Enter. Already dispatched keystrokes cannot be recalled. Leave provisional text in the overlay. Never send cursor movement, backspaces, control sequences or Enter as part of a text write. Wait on a window or workspace switch. While armed, automatically deliver the accumulated committed suffix once when the same terminal regains focus and passes an identity check. This also applies after **Stop & insert**. The first release has no recording timeout. Never force focus without a user navigation action. **Stop only** and **Review** disarm queued insertion. Closing the original window, a changed delivered prefix or an uncertain write blocks automatic retries. Keep known sensitive destinations blocked. If the user moves the caret within the same terminal, later text can land at its new location. A successful keystroke send cannot confirm the receiving field or final document contents.

## Target readiness and feedback

While idle, follow focus to identify a candidate. On start, bind the verified target before showing controls. Publish one versioned target snapshot for the overlay and embedded clients. Include a safe application label, readiness, reason, effective delivery mode and optional geometry. Keep window titles and field contents private.

| Status | Meaning and presentation |
|---|---|
| Ready | A valid target supports the authorized operation. Show the destination and whether it accepts live commits or reviewed text. |
| Review only | The target or required capability cannot be verified. Keep text in the draft and explain why automatic insertion is unavailable. |
| Waiting | Automatic terminal delivery remains armed. Show amber until the original terminal is verified again. Show a green Ready label when delivery is allowed. |
| Paused | Explain whether the original target needs focus, the lock became invalid or delivery is uncertain. Retain a paused marker only while the original destination remains verified. |
| Blocked | A sensitive or prohibited destination prevents capture and delivery. Clear target details. |

When capture succeeds, show a microphone badge on the locked window. A brief pulse may signal start. Respect reduced motion with a steady badge. Keep the recording cue visible until capture stops, independently of delivery readiness. A paused badge must say that delivery is on hold. If the provider can locate the field, optionally outline it or mark the caret without obscuring text. Hide spatial cues when the target is hidden or occluded and retain the destination label in the panel. An outline identifies the window only. It never establishes editability. Track moves, scrolling, resizing, output scale and rotation. Drop stale geometry and fall back to the panel label. Never intercept input, reserve space or change focus. Use a text label as well as color. Remove the marker on cancellation, session end or invalidation.

Keep readiness independent of recognition progress. A ready field can still be waiting for final words. Show whether the recognizer is still revising text, a write is pending or the target acknowledged it. A target that can only append may accept live commits under the tracked-anchor or [terminal caret](#terminal-caret) policy. In Live, on each commit, validate and send the new span immediately without waiting for Stop. Never send provisional text to an append-only target. Only a temporary Wait on an armed terminal resumes automatically. If blocked or disarmed, retain pending words for review without replaying them on a focus change.

## Delivery modes

- **Review** is a user choice and the fallback when Live is unsupported. Keep the draft in the client until explicit acceptance. Check the destination again before inserting. If it cannot be verified, keep the draft available for manual transfer.
- **Inline preview** requires a verified field and reversible composition. Display the current provisional suffix immediately. Each partial replaces the previous preview. A change in recognition never authorizes deletion of existing text.
- **On Stop** holds committed and provisional speech in the session until recognition finishes successfully. Apply final corrections before sending the complete transcript once. If the locked terminal is away, wait for verified focus. Stop only retains a manual draft. Freeze this choice at recording start.
- **Live commit** is the default on supported targets. It requires either a tracked edit anchor or the [terminal caret](#terminal-caret) assumption. Deliver only newly finalized spans. Keep the unsettled suffix in preedit where supported or show it in the overlay. A provider commit describes recognition stability. The selected mode determines permission to write.

A selection defaults to review unless the adapter can preserve it through cancellation. Sensitive destinations block capture and delivery. On invalidation, pause delivery, discard the old handle and keep unsent text for review. Only the original locked destination is eligible for delivery. Stop flushes recognition once. Cancel clears composition and drops unsent work. Both leave acknowledged text intact.

## Latency and corrections

Use provider events for the stable boundary. A turn probability estimates whether speech has ended. It cannot certify individual words. Agreement across successive predictions may inform the preview, but early permanent insertion based on that heuristic remains experimental. Keep any such policy in the coordinator. Measure time to first visible text separately from time to first committed span and count revisions to previously stable-looking words.

Track the last acknowledged span independently from the current transcript. A whole-transcript correction or rewrite that intersects delivered text pauses live delivery and offers a separate review. Never infer a backspace count from a transcript diff. A client handoff resumes from the coordinator’s snapshot and cannot redeliver earlier spans.

## Shared acceptance fixture

Start with the caret between “before ” and “ after”. Replay “my name”, then “my fellow”, then a commit of “my fellow”, its duplicate and a partial “ citizens”. The inline target must show only the latest provisional suffix. In live mode the underlying text must be “before my fellow after”. Cancel clears “ citizens” and preserves that document. Review mode must leave the original unchanged until approval.

Run this fixture across both provider event mappings, a fake inline editor and a review-only target. Repeat with a user edit, a focus change, an unknown receipt and a client handoff. Verify that no existing text is removed, no span is written twice and no further write reaches a stale field.


## Explicit terminal submission

Only the separate **Stop & Enter** action requests Return. Enable and accept it only during a Live or On Stop recording in the focused, locked terminal with nonblank provisional, pending or already delivered speech. Recheck finalized text after recognition finishes. Disarm queued insertion while the recognizer finishes. After successful finalization deliver any remaining printable suffix to that terminal, then enter the cancellable `submitting` phase for 200 ms before sending one standalone Enter keypress. Keep processing Stop, Cancel and disconnects throughout. Immediately before Enter, independently recheck the destination and the compositor event stream, including any switch away and back. Show **Enter skipped** on focus loss. This gap applies only to explicit submission. A successful session must have delivered nonblank text. Focus loss, failed recognition, uncertain delivery, cancellation or a disconnected event stream invalidate the request. Never submit on focus recovery, hotkey, ordinary Stop or a manual draft insertion. This action may execute the entire existing prompt. Verification and virtual keyboard delivery still have a small race.
