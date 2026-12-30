# Recognition provider design

## Provider status

| Provider | Availability | Where audio goes |
|---|---|---|
| [TinyASR](https://github.com/dkaraush/tinyasr) | Available now with [local language packs](../languages.md) | Stays on the device |
| [ElevenLabs Scribe](https://elevenlabs.io/docs/overview/capabilities/speech-to-text) | Planned, optional | Would require sending audio to ElevenLabs |

No cloud provider is enabled or available in this build. Deepgram appears below as a design reference only.

## Proposed contract

A provider interprets audio. It has no access to focused windows, insertion, shell commands or rewrite credentials.

## Typed interface

| Type | Proposed contract |
|---|---|
| Provider | Describe model capabilities, validate a request, open a session. Return explicit unsupported-setting errors before capture. |
| RecognitionRequest | Model ID, streaming or file mode, language policy, optional vocabulary, requested timestamp granularity and a typed provider configuration. |
| LanguagePolicy | Fixed language, detect once from allowed languages, or multilingual. A provider advertises supported variants. |
| Vocabulary | Phrases and optional weights. Distinguish initial and live updates. Report dropped terms, limits and unsupported weights. |
| ProviderOptions | Tagged variants for TinyASR, Scribe and future adapters. Keep defaults versioned. Credentials are opaque references resolved by the service. |
| AudioChunk | Sequence number, start sample and a bounded buffer of mono PCM. Normalize at the capture boundary. Adapters convert sample rate and encoding when necessary. |
| RecognitionSession | Push ordered chunks, update vocabulary when supported, finish once, cancel at any time. An asynchronous event stream allows zero or many results per push. |
| Error | Unsupported capability, invalid request, unavailable model, authentication, throttling, disconnect, audio overrun or decoding failure. Return retryability separately. |

Local work runs off the UI thread. Remote adapters must bound queued audio and acknowledge cancellation. No implicit cloud fallback or upload of captured history.

## Event semantics

Use session-scoped sequence numbers. A partial **replaces** the mutable suffix. A segment **commits** a stable span and clears its corresponding preview. A revision **replaces** a specified prior span or entire draft. A turn hint can occur without text. Word timings, language, confidence and speaker labels are optional. A complete event seals the recognition result. Failure and cancellation are terminal. The [insertion coordinator](insertion.md) consumes these events. Provider adapters never perform edits or choose a delivery mode.

A conformance test feeds “meet”, “meet on”, a committed “Meet on”, a duplicate commit, a partial “Friday”, and a final corrected sentence. The visible result must be “Meet on Friday.” exactly once. Then simulate cancellation, reconnect, a duplicate result and a new session. No late text may cross that boundary.

## Mapping evidence

| Aspect | TinyASR native | ElevenLabs Scribe realtime | Deepgram comparison |
|---|---|---|---|
| Text updates | Partial with open and tail words, Commit, optional Replace | Partial and committed transcripts, optional timestamps | Interim results can change until the segment is final |
| Turn handling | Pause and end-of-turn probability | Manual or automatic commits depending on model | Endpointing and finalization can be distinct |
| Tuning | Threads, beam width, low CPU, phrase score and model pack | Model-specific keyterms, language, commit strategy and timing controls | Keep endpoint options provider-specific |
| Language | One per session, optional detector before it starts | Fixed or supported multilingual modes by model | Negotiate capabilities per model |
| Data boundary | In-process audio | Authenticated remote audio | Remote, comparison only |

Do not assume an ElevenLabs commit ends an entire dictation. Retain provider segment identifiers where available for deduplication. If a connection drops and continuity cannot be proven, show the incomplete draft and stop. A processor accepts an immutable text revision and explicit instruction and returns a candidate revision. It never receives raw audio or authority to insert.

Sources reviewed for this design are the [pinned TinyASR API](https://github.com/dkaraush/tinyasr/blob/c2e03f26442ab2e4b9e14c3919a85eede2f86d84/src/lib.rs), [ElevenLabs realtime reference](https://elevenlabs.io/docs/api-reference/speech-to-text/v-1-speech-to-text-realtime), [Scribe model overview](https://elevenlabs.io/docs/overview/capabilities/speech-to-text), [Deepgram interim results](https://developers.deepgram.com/docs/interim-results) and [endpointing](https://developers.deepgram.com/docs/endpointing). No cloud requests are needed to run the current experiments.
