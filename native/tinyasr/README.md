# TinyASR runtime for Moss

`vendor/` is an unmodified source snapshot fetched from
https://github.com/dkaraush/tinyasr (`main`, 2026-12-31), C API version **10**.
The upstream API's commit endpoint returned a stale version during import;
`vendor/SHA256SUMS.json` pins the actual imported bytes instead of claiming an
unverified commit. No upstream models, binaries or unrelated web assets are vendored.
The upstream Apache-2.0 license is included verbatim. Silero VAD is MIT licensed;
its attribution is in `assets/voice/tinyasr-NOTICE.txt`.

The outer Cargo manifest builds those sources as a shared library, without
patching the upstream manifest or adding dependencies. `cargo build --release
--offline --manifest-path native/tinyasr/Cargo.toml` builds a desktop runtime.
Android builds are performed **only by GitHub Actions**, using the NDK linker
for `aarch64-linux-android`. No model is built into the APK.
The macOS CI uses `--macos-universal` to compile both Apple architectures and
combine them with `lipo`; it can run on an Intel hosted runner.

Moss uses `tinyasr_load_file` and the full-context file API in a dedicated Dart
isolate, reusing loaded weights between utterances. This change does not yet
connect microphone streaming or the end-of-turn API to the call UI. Calls retain
their existing recording/segmentation behavior. The runtime is released after
two minutes without a transcription, or before redownloading its model.

Chinese INT4 and Silero VAD are pinned to Hugging Face revision
`0b8ad96c026b90e3d47e20fa2b3d7b0c87a68239`, with exact compressed and
uncompressed sizes and SHA-256 in `lib/voice/asr_models.dart`. The recognition
language is explicitly `zh` (Simplified Chinese), not automatic language ID.
The gzip files total **39,185,289 bytes**; installed files total **52,056,506 bytes**.

The Web build continues to use the user's existing browser/online transcription
path. It does not claim to run the native TinyASR library.
