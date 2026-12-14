# Voice orders: speak live orders in a coached match

*Issue #61. Code: `game/ai/voice/` (`voice_models.gd`, `voice_catalog.json`, `voice_audio.gd`, `voice_segmenter.gd`,
`whisper_engine.gd`, `mic_input.gd`), `game/ui/voice_coach.gd`, `game/ui/voice_settings.gd`, and the coached card in
`game/ui/thinking_panel.gd`.*

In a `coached` match ([orders.md](orders.md)) the coach can talk instead of typing. The game listens, transcribes
on this machine, and when the coach pauses it sends what was said as the live order, through the same
`MatchRunner.submit_order` path as a typed order. The speech model is an optional download; nothing about it is
compiled into the game or committed to the repo.

## Using it

1. **Settings › Voice.** Download the speech model (190 MB, once) and tick **Use the microphone**. Microphone
   input starts with the game, so restart it (the page has a **Restart now** button). Whisper also needs
   whisper.cpp: `brew install whisper-cpp`.
2. **In a coached match**, the coached seat's thinking card has a **MIC** button, a voice status line and a
   **HEARD** line.
   - **M** (spectate) or the MIC button turns listening on and off. Speak, then pause: after 0.8 s of quiet the
     utterance is sent.
   - **Hold V** (spectate) for push-to-talk: everything until you let go is one order, pauses included.
   - While you speak, HEARD shows the live transcript in grey; once the order is sent it shows the text and
     "→ sent", and the ORDER line above shows it with its time, as for a typed order.
   - "Clear the order" (or "cancel", "withdraw the order") withdraws the order, like the Clear button.
3. The first time the mic opens, macOS asks for microphone permission. If it is refused, the card says so and
   names the System Settings page.

The card offers what is missing: **Get speech model (190 MB)** with progress, or **Use the microphone (from next
start)**. Benchmark and strategy seats have no voice controls, and `VoiceCoach.start()` refuses them, so the
microphone never opens for them.

| Listening: the live transcript | Sent: the order and the model's acknowledgement |
|---|---|
| ![MIC ON, HEARD shows the live transcript](screens/voice_hearing.png) | ![HEARD shows the sent order; ORDER and the PLAN line acknowledge it](screens/voice_sent.png) |

These frames come from `--voice-check --voice-wav=…`, with the real Whisper model transcribing a WAV file fed through the mic path.

## Which engine it uses

Best first. `VoiceModels.choose()` decides, and the card and Settings show the result and what is missing.

| Engine | When | How |
|---|---|---|
| **Whisper** (the pick, below) | The model is downloaded, `whisper-server` is installed, and microphone input is on | The game starts `whisper-server` on 127.0.0.1 with the model and keeps it loaded for the match. It does its own pause detection (`VoiceSegmenter`) and posts each utterance as a 16 kHz WAV. |
| **macOS Dictation** | Any of those is missing, and the on-device Dictation model for your language is installed (`defaults read com.apple.assistant.support "Offline Dictation Status"`) | MIC focuses the order box. You press your Dictation key (the microphone key, or Fn twice); macOS types into the box; 1.2 s without new text sends it. The game opens no microphone itself. |
| **Off** | Neither | The card and Settings say what to install. Everything else works as before. |

macOS Dictation counts only when its on-device model is installed: without it, Dictation can send audio to Apple.
The web build has no voice (`OS.has_feature("web")`).

## Speech-to-text options compared

**Measured.** The Whisper rows were measured on this project's Mac, an Apple M4 Mac mini with 16 GB, through
`whisper-server` (whisper.cpp 1.9.5, Metal).
- **Test set:** 20 orders in this game's vocabulary × 4 macOS voices (Samantha, Daniel, Karen, Fred) = 80 clips,
  16 kHz.
- **Noisy:** the same clips with white noise at 10 dB SNR and 0.3 s of padding.
- **Prompt:** the vocabulary prompt in `voice_catalog.json` (masts, antiarmor, overclock…).
- **WER:** word error rate after lower-casing and stripping punctuation.
- **Latency:** wall time per clip (2–3 s of speech), median.

Synthetic voices are cleaner than a person in a room, so absolute WER is optimistic. Compare the rows with each
other.

| Model (whisper.cpp, quantized) | Download | WER clean | WER noisy | WER noisy + prompt | Latency | RAM |
|---|---|---|---|---|---|---|
| tiny.en q5_1 | 32 MB | 9.2% | 31.4% | 20.3% | 40 ms | 204 MB |
| base.en q5_1 | 60 MB | 5.6% | 20.5% | 13.5% | 70 ms | 257 MB |
| base.en q8_0 | 82 MB | 6.6% | 20.5% | 13.9% | 70 ms | 286 MB |
| **small.en q5_1** | **190 MB** | **3.6%** | **14.8%** | **8.3%** | **220 ms** | **490 MB** |
| large-v3-turbo q5_0 | 574 MB | 1.7% | 11.8% | 9.6% | 1.0 s | 737 MB |

Whisper weights and whisper.cpp are MIT. Loading any of these took under 0.5 s.

**Not measured here.** Facts from the projects' own documentation:

| Option | Size | Licence | Why not the pick |
|---|---|---|---|
| Moonshine tiny / base (Useful Sensors) | 27 M / 61 M parameters | MIT | Built for short live clips and fast, but English only and runs on ONNX Runtime or Python. There is no ready macOS server, so the game would need a GDExtension or a Python install. |
| NVIDIA Parakeet TDT 0.6B | 600 M parameters, about 0.6 GB as int8 ONNX | CC-BY-4.0 | Very accurate, but larger than the size budget. Its runtimes are NeMo or parakeet-mlx (Python), or sherpa-onnx. |
| Vosk small English | about 40 MB | Apache-2.0 | Small and streaming, but less accurate than Whisper on open vocabulary. It is a library with no maintained Homebrew server. |
| Apple Speech framework (SFSpeechRecognizer, SpeechAnalyzer on macOS 26) | built in | Apple | On-device and free, but GDScript cannot call it. A native helper would need its own signing and permission prompts. |
| macOS Dictation | built in | Apple | No API: it types into the focused text field, and the player presses the key. Used as the fallback. |

### Pick: whisper.cpp with `small.en` (q5_1), vocabulary prompt

- **Accuracy.** It is the most accurate model under 1 s per order. With the prompt it beats large-v3-turbo in
  noise, at a fifth of the latency and a third of the download.
- **Latency.** 220 ms per order is small next to the model's own think time, and fast enough for a live transcript
  every second.
- **Size.** 190 MB, inside the "tens to a few hundred MB" budget.
- **Licence and fit.** MIT throughout. `whisper-server` comes from Homebrew, like `llama-server`, which the game
  already uses for local models. Its HTTP interface needs no native code in the game.
- **Alternative.** `base.en` (60 MB, 70 ms, WER 13.5% noisy) is in the catalog too, for small disks or slow
  machines; Settings › Voice picks it.

## The download

- **Catalog:** `game/ai/voice/voice_catalog.json`.
- **Source:** Hugging Face `ggerganov/whisper.cpp`, pinned to revision `5359861c739e955e79d9a303bcbc70fb988958b1`.
  Each file has its size and sha256.
- **Destination:** `user://voice/`. On macOS that is `~/Library/Application Support/Godot/app_userdata/Neon Brass/voice/`.
- **Mechanics:** the model downloader's resumable HTTP code and disk-space guard.
  - Progress shows on the card and in Settings.
  - A file whose sha256 does not match is deleted.
  - Settings › Voice → **Delete** removes the model.
- **From the command line:**

```sh
godot --headless --path game -s res://ai/dev/voice_model.gd -- --status        # engine choice, model, runtime, dictation
godot --headless --path game -s res://ai/dev/voice_model.gd -- --download      # or --download=whisper-base.en-q5_1
godot --headless --path game -s res://ai/dev/voice_model.gd -- --delete
godot --headless --path game -s res://ai/dev/voice_model.gd -- --transcribe=<wav> --segment   # the match pipeline on a file
```

## Microphone input is opt-in

Godot opens audio input when the engine starts, from the project setting `audio/driver/enable_input`.

**Finding (Mac mini M4, no microphone):** with that setting on, Godot 4.7's CoreAudio driver fails in
`init_input_device`. The game then falls back to the dummy driver, which means **no sound at all**. Turning it on
in `project.godot` would have broken game audio on every Mac without a microphone.

So `project.godot` leaves it off and points `application/config/project_settings_override` at
`user://engine_override.cfg`. `MicInput` manages that file:

- **Turning it on.** It writes the file only when `system_profiler SPAudioDataType` reports a default input
  device; otherwise it refuses with "No microphone found". The setting takes effect at the next start.
- **A missing microphone later.** If input is on but the driver came up silent, `MicInput.startup_check()`
  (called from `main.gd`) removes the file and tells the player to restart for sound.
- **Permission.** macOS asks for it when the mic is first opened (`AudioServer.set_input_device_active`), not at
  launch. Until it is granted, the input delivers nothing, or silence once denied. After 2.5 s the card shows
  which case it is and where to allow it.
- **The exported app** carries `privacy/microphone_usage_description` and the `audio_input` entitlement
  (`game/export_presets.cfg`).

## Privacy

- **No audio leaves the machine.** Utterances are held in memory, sent to `whisper-server` on 127.0.0.1 (started
  with `--host 127.0.0.1`), and dropped. Nothing is written to disk.
- **No other network access.** The only voice-related request is the model download from the pinned URL.
- **The server's lifetime.** The game starts `whisper-server` and stops it when the match screen goes away; its
  logs go to `/dev/null`.

## Records and training

A spoken order is a normal live order:
- It is recorded in `prompt_meta.order`, `order_tick` and `orders_mode`, and counted in the match summary.
- Nothing marks it as spoken, so the trace format is unchanged and `validate_traces.py` passes.
- The training export rules in [orders.md](orders.md) apply unchanged: `halo_export.py` skips coached decisions
  unless `--include-orders` is given. On the check trace below it skipped 3 coached decisions, two of them spoken.

## Tests and checks

```sh
godot --headless --path game -s res://ai/tests/run_all.gd     # includes test_voice.gd
godot --path game --resolution 1600x900 -- --spectate --ruleset=v2 --voice-check[=<dir>]                   # scripted speech engine
godot --path game --resolution 1600x900 -- --spectate --ruleset=v2 --voice-check[=<dir>] --voice-wav=<wav> # real Whisper, WAV as the mic
```

**`test_voice.gd`** runs headless and offline. It covers:
- **Audio:** WAV encode/decode and the 48 → 16 kHz resampler, in one piece or in chunks.
- **Pause detector:** a pause ends an utterance; a 300 ms gap does not; a click is discarded; room noise never
  starts one; push-to-talk ignores pauses; long speech is cut.
- **Transcript cleanup:** `[BLANK_AUDIO]` and "Thank you." on silence are dropped; "clear the order" clears.
- **Catalog:** the URL is pinned and every model has a sha256.
- **Download** against the mock server: progress, the checksum, a corrupt file deleted, delete.
- **Dictation probe** parsing.
- **Engine choice:** every fallback, including "no model", plus `project.godot` leaving input off and the
  microphone opt-in refused without a default input device.
- **The order path from a transcript (fake STT):**
  - A scripted engine's text reaches a coached seat through `submit_order`, wakes it, appears in its next prompt,
    and is recorded as `prompt_meta.order` / `order_tick`.
  - Benchmark and strategy seats are refused, and the mic stays closed.
  - With no model, voice is off with its message.
  - macOS Dictation text in the order box is sent after a pause.

**`--voice-check`** plays a rendered spectate match. P1 is a coached LLM answered by the mock server. It presses M,
speaks, checks the live transcript and that the order reaches the model (system message unchanged), holds V for
push-to-talk, and presses M again. Results on 2026-12-13:
- **Scripted engine:** 19 of 19 checks pass.
- **`--voice-wav` with the downloaded small.en:**
  - The card showed "Pull back to the turrets" while the clip played.
  - It sent "Pull back to the turrets and build antiarmor." at tick 85.
  - Both traces validate.

## Not done

- **No live voice yet.** No real person has spoken into a real microphone with this build: the Mac it was built on
  has no microphone. The mic path (`AudioServer.get_input_frames` → resampler → pause detector) runs on synthetic
  audio and on WAV files fed in real time. The permission prompt and its failure messages are written but were not
  seen.
- **macOS Dictation unverified.** Typing into Godot's order box comes from macOS's text input system. It was checked
  only by setting the box's text.
- **Languages.** The models are English only (`.en`). A multilingual model would need a catalog entry and
  `-l auto`.
- **Runtime not bundled.** `whisper-server` comes from Homebrew; the exported app does not bundle it.
- **Platforms.** Windows and Linux are untested. The web build is out of scope.
