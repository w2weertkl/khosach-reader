# voiceinput.koplugin — Nhập liệu bằng giọng nói tiếng Việt

Bấm 🎤 → ghi âm → VAD tự dừng khi im lặng → nhận dạng **offline** (sherpa-onnx)
→ tự chèn chữ vào ô nhập đang mở. Không có ô → clipboard.

## Luồng (plan koreader-voice-input-viet §2.2)

```
[bấm 🎤] nút trang (view module + tap zone) HOẶC nút "Nói" trong InputDialog
   │  chưa quyền RECORD_AUDIO → android.settings.requestPermission("record")
   │  thiếu model data/asr → báo rõ, không ghi
   ▼
[ghi âm] AudioRecord 16kHz mono PCM16, tick 0.1s read NON_BLOCKING
   │  Notification "Đang nghe… (im lặng sẽ tự dừng)"
   │  VAD RMS: hysteresis TH_ON 0.02 / TH_OFF 0.01
   │           + đủ 0.5s tiếng rồi im 1.2s → dừng · cap 20s → dừng cưỡng bức
   ▼
[nhận dạng] InfoMessage "Đang nhận dạng…" → forceRePaint → scheduleIn(0.1)
   │  pcall(Asr.decode) — chống ANR (pattern tts/main.lua:948-974)
   ▼
[chèn] target dialog còn mở → addTextToInput (trống → setInputText)
   │  không → quét UIManager._window_stack tìm InputDialog (note_hook pattern)
   │  không có ô nào → Device.input.setClipboardText + Notification
   ▼
[dọn] DestroyOfflineStream mỗi lượt · GIỮ recognizer (lazy-cache) ·
      unschedule(tick) · Record.stop() khi đóng sách
```

## File

| File | Vai trò |
|---|---|
| `main.lua` | lifecycle plugin · nút trang (view module + zone `voiceinput_tap`) · patch `InputDialog.show` (guard `_voiceinput_patched`) · session tick → VAD → decode → insert · menu toggle |
| `record.lua` | AudioRecord JNI thuần (khuôn `tts_android.lua`) · read non-blocking (API23+, fallback blocking) · **VAD RMS thuần** (`rms`/`vad_new`/`vad_feed` — host test) |
| `asr.lua` | sherpa-onnx C API qua FFI · CDEF **sinh tự từ header v1.13.8** (`gen-asr-cdef.py` → `asr_cdef_full.h` → `gen_asr_lua.py`) · version guard `1.13.8` + `sizeof==608` · recognizer lazy-cache |

## ABI sherpa (G2 đã chốt 2026-11-19)

- Header: `k2-fsa/sherpa-onnx` tag **v1.13.8** (`c-api.h`) — KHÔNG tự đoán field.
- `sizeof(SherpaOnnxOfflineRecognizerConfig) = 608`
  (`FeatureConfig=8 · Transducer=24 · OfflineModelConfig=504`).
- 9 symbol ASR xác nhận `nm -D` trong `deploy/native/arm64-v8a/libsherpa-onnx-c-api.so`.
- **KHÔNG sửa .so** — upgrade sherpa = PHẢI regen CDEF + đổi `EXPECTED_SIZEOF`.

## Model

`deploy/data/asr/` (fetch: `python3 tools/fetch-asr.py` — idempotent + sha256):
`encoder.int8.onnx` 26M · `decoder.onnx` 4.9M · `joiner.int8.onnx` 1M · `tokens.txt`.
License **CC BY-NC-ND 4.0** — xem `CREDITS.md` (quyết định chấp nhận rủi ro NC-ND
của chủ dự án 2026-11-19; thương mại hóa → phải đổi model Apache-2.0).

## Quyền

`RECORD_AUDIO` trong `AndroidManifest.xml` + `hasRecordAudio`/`requestRecordAudio`
(requestCode **2** — requestCode 1 bị exit app khi từ chối) + nhánh `"record"`
trong `android.settings` — **F5, bắt buộc build APK**.

## Test host

`lua5.1 deploy/verify/verify-voiceinput.lua` (stub ffi/android/UIManager như
verify-tts). Gate đầy đủ: xem AGENTS.md.
