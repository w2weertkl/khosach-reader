# HANDOVER — "TTS BOOX" (mượn cách NeoReader đọc sách cho KOReader) — ĐỢT RIÊNG, CHƯA LÀM

> 2026-11-17 · Ghi theo yêu cầu chủ dự án: *"ghi chú việc này là 'tts boox' sẽ làm ở sections
> khác"*. **Việc này TÁCH khỏi Q3 nhận lực** (Q3 đang làm tiếp ở phiên này).
> **QUAN TRỌNG: Tiếng Việt ĐÃ TEST OK trên NeoReader (chủ dự án xác nhận 2026-11-17)** —
> tức là TRÊN MÁY NÀY có đường TTS đọc được tiếng Việt, khác với engine Google đang lỗi
> (vi voice "requires Google Play Store") mà KOReader system-TTS đang vướng.

## 1. Mục tiêu (đợt sau)

KOReader đọc sách tiếng Việt theo kiểu NeoReader: tách câu → đọc từng câu → sync vị trí +
điều khiển qua notification/MediaSession. Engine nào đọc được vi trên máy này thì dùng.

## 2. ĐÃ KHẢO SÁT XONG (2026-11-17 — bóc APK thật, KHÔNG cần làm lại)

Nguồn: `/system/app/kreader2-release/kreader2-release.apk` (106MB, 15 dex, Java thuần,
**0 .so trong apk**) + `/system/app/Kime-release/Kime-release.apk` +
`/system/app/ai-assistant-release/`. (Bản copy trong `/tmp/opencode/neo/` — tmp có thể bị xoá,
nhưng mọi kết quả chính đã ghi ở đây.)

**Kiểu gọi = client–server AIDL (KHÔNG gọi TextToSpeech trực tiếp):**
- NeoReader (kreader2) = CLIENT: `com.onyx.android.sdk.tts.client.*` —
  `TtsClientStartAction/BatchSpeak/SetSpeaker/SetSpeed` · `BSpeed/BPitch/BVolume` ·
  nhận audio stream qua `TtsOutputCallback` → ghi wav tạm (`AddWavHeadAction`/
  `AppendAudioChunkToFileAction`) → phát.
- Bind service: `TtsServiceIntentCallback` (AIDL Stub) + `IReaderTtsNotificationService`.
- **SERVER = gói `com.onyx.kime`** (chứa `layout_baidu_speech_setting`,
  `layout_volcengine_speech_setting`, `SpeechLanguage`, `ImeTtsFragment` = setting TTS trong Settings).
- Pipeline đọc: tách câu (`SentenceProvider`/`ReaderSentenceProvider`) → synth câu →
  `UpdateTtsProgressEvent` sync → `TtsNotifiedService` (MediaSession/notification:
  play/pause/chương tiếp · `SetSpeechRateEvent`).

**4 engine bên trong server:**

| Engine | Bằng chứng | Ngôn ngữ |
|---|---|---|
| Baidu offline nhúng | `assets/speech_license.licbag` + `bd_etts_*.dat` (model **`mand_eng`**) + native **`/system/lib64/libBaiduSpeechSDK.so · libbd_etts.so · libbdtts.so`** (lib nằm ở system, không trong apk) | chỉ Trung + Anh |
| aispeech offline | `assets/aispeech_tts_zh-cn_v3.6.model` | chỉ zh-cn |
| Volcengine cloud (ByteDance) | `VolcSpeakerModel` · `isVolcengineSpeechAutoAddPunctuation` · layout setting trong Kime | cloud — **nguồn nghi ngờ đọc được vi (chưa xác nhận engine nào)** |
| AndroidTTS fallback | `TextToSpeech$OnInitListener` · provider `AndroidTTS` | = Google TTS = engine đang lỗi vi voice |

Có chuỗi `vi-VN` trong dex kreader/kime (danh sách locale) — **chưa rõ engine nào dùng**.

## 3. Đo runtime (việc CHƯA làm — đợt tới)

1. Bắt log: `adb shell 'logcat -c'` + `nohup logcat -v time -f /sdcard/tts-neo.log &`
2. Mở NeoReader → sách tiếng Việt → bật Đọc/TTS → nói 3–5 câu.
3. Grep: engine nào synth (`kime|baidu|volc|google|TextToSpeech`) · player nào chạy
   (`dumpsys audio | grep state:started`) · gói nào process hoạt động (`pidof com.onyx.kime`).
   → **CHỐT engine đọc được vi** → từ đó chọn đường cho KOReader.

### §3a — CẬP NHẬT 2026-11-17 (phiên 32): Phương án B ĐÃ LÀM — NeoReader (C) vẫn treo

- **Phương án B (Piper model đa giọng csa — KHÔNG cần NeoReader): ĐÃ XONG + TEST MÁY OK.**
  Model `vi_VN-csa-voice-piper-v3-medium.onnx` (77MB, **5 speaker**, metadata sherpa đã nhúng
  — xem ADB-TEST [V3.11] mục 2) · menu chọn giọng trong panel TTS · **giảm còn 3 giọng
  (Minh Anh/Quang Huy/Thu Hà — duyệt 2026-11-17)** · anti-ANR live-sid (đổi giọng không
  reload model) · **APK `KhoSach-V3.3.9-voice3-ai-20261117.apk` đã đóng gói (chưa cài).**
- **Đường C (mượn client–server AIDL NeoReader — §2): VẪN TREO** — chỉ làm tiếp nếu admin
  muốn notification/MediaSession kiểu NeoReader (Piper đã đủ dùng cho việc đọc sách).
- Đo runtime §3 CHƯA làm (không còn ưu tiên khi B đã OK).

## 4. Bối cảnh KOReader (đừng làm lại)

- KOReader **đã có** pipeline đọc câu + notification (`tts.koplugin`) và **Piper offline nói
  vi ĐƯỢC** (A5 PASS — fallback `piper lang=vi`).
- Đường system-TTS của KOReader gọi **cùng API** `TextToSpeech` mà NeoReader dùng ở fallback —
  lỗi là do ENGINE Google (môi trường), không phải do cách gọi.
- Vì vậy đợt "tts boox" cần trả lời: **engine vi trên máy này là gì (volc cloud? androidTTS
  bằng cách khác?)** rồi mới quyết mượn cách gọi nào. Nếu volc cloud cần key/Play Store → cân
  nhắc lại.

## 5. Quy tắc

- Đọc STATE header + file này trước; khảo sát §2 KHÔNG làm lại.
- Đợt này KHÔNG đụng Q3 nhận lực / plugin viettrang.
- Đo bằng log, đừng đoán (kinh nghiệm V3 TTS — planv3/AGENTS).
