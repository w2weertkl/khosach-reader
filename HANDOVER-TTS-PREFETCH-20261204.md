# HANDOVER — TTS ổn định sang trang + prefetch sớm (04/12/2026, chốt phiên)

> Phiên sau đọc file này là đủ ngữ cảnh. Không cần đọc lại log cũ
> (`/tmp/opencode/tts-baseline.log`, `tts-p1-retest.log` đã lưu máy build).
> Kế tiếp: kế hoạch **giao diện mới** (bảng kế hoạch riêng của chủ dự án).

## 1. Đang ở đâu

| Nhánh | Marker bundle | APK mới nhất | sha256 (8 đầu) | Trạng thái |
|---|---|---|---|---|
| ELITE | `V3.0.19-elite-20261204` (468) | `KhoSachElite-V3.0.19-elite-prefetch-debug-20261204.apk` (180.028.875 B) | `cc9fdfef65ef` | **đã cài lên Tab8C, CHƯA test xong** |
| FULL | `V1.3.86-s2s3r-20261204` (480) | (build PASS, chưa đóng gói) | — | gate xanh |
| LITE | `V2.0.61-lite-s2s3r-20261204` (465) | (build PASS, chưa đóng gói) | — | gate xanh |

- Gate: `verify --full` exit 0 ×3 (FULL 49/0 · LITE 56/0 · ELITE 56/0) · **TTS 311→316/0**
  (case mới `T3/prefetch-early`, 5 check; chạy trên code cũ FAIL 3 check → phân biệt thật) ·
  V-PROTOTYPE 370 · `check-docs --hash` exit 0 · build 3/3 PASS 0 `^e: `.
- Gear mới: TTS **316** · FULL/LITE **56/49** (AGENTS.md + STATE.md đã cập nhật).
- Snapshot `reader-tts-prefetch-20261204` (+ marker + apk-sha256) đã SFTP 04:04.
- Registry: dòng `ELITE debug PF` (§1d). STATE: entry PF dòng ~165 + marker dòng 38.

## 2. Vừa làm gì trong phiên (P0 → P1 → P1b → PF)

- **P0 đo Tab8c**: tiếng đầu 13s = `backend ready in 7s` + `synth wait #1→#70`
  (~7s synth chunk đầu); sang trang 3–5s = **mọi gap đều kèm `synth wait`**
  (4.2→5.9→4.9→2.2→1.0s→hết) = synth-trễ ấm dần, không phải SAF/render;
  dừng sau `.` ngắn = prosody tự nhiên (không có pause chủ đích trong code).
- **P1** (`V3.0.17`): lazy-close engine 5' + InfoMessage có `forceRePaint`.
  Kết quả đo lại: reuse 0s trong cùng process OK; nhưng **suspend đóng engine + Boox OS
  kill process** (log đổi PID liên tiếp) → thoát/vào lại vẫn 9–13s.
- **P1b** (`V3.0.18`): giữ engine **10' qua suspend** (`SUSPEND_KEEP_S=600`) + log 3 đường
  `cold/lazy-reuse/resume-warm` + `first-kick` riêng. Chấp nhận: OS kill thì vẫn cold.
- **PF** (`V3.0.19`, đang cài): **(A)** còn 2 câu cuối (`text_of(chunk+2)==nil`)
  → submit sớm `np,1..prefetch` (chống lặp `submitted[pkey]`, KHÔNG notify sớm);
  **(B)** warm `text_of(np,1)` một lần (guard `warmed[np]`). Chỉ sửa `tts_sm.lua` (+35 dòng).

## 3. Máy Tab8C — trạng thái bàn giao (QUAN TRỌNG)

- Đã `uninstall` sạch → cài mới `V3.0.19` **Success** + `pm enable`.
- **Boox tự đóng băng app** (`enabled=3`, `lastDisabledCaller: com.onyx`):
  shell bị `SecurityException` khi mở component → `monkey`/`am start` đều không chạy được.
  Đã thử 3 cách adb, dừng theo quy tắc.
- **User mở app bằng tay** (bấm icon Kho Sách) → tới màn hình chọn thư mục → bấm
  **Use this folder** (dừng ở đó, không vào sâu). Chưa có xác nhận đã mở được hay chưa.

## 4. Việc còn treo (phiên sau làm tiếp)

1. **Test V3.0.19 trên Tab8C** (ưu tiên 1): đọc hết 1 trang → kỳ vọng hết "chậm 1–2 chữ
   đầu" ở câu đầu trang mới (log: không còn `synth wait #1` lặp ở đầu trang);
   test suspend mở lại trong 10' → `resume-warm ≈ 0s`.
2. **Piper khởi động chậm: CHẤP NHẬN** (chủ dự án chốt) — P4 (threads/int8) và
   worker-thread create-engine để dành, chưa duyệt.
3. **Ngoại lai TẠM DỪNG** (chủ dự án: văn bản khó mới vấp). Đã dọn đường xong:
   điểm chèn duy nhất `tts_sm._submit_at`; phát hiện regex ASCII trần dính từ Việt
   (`trong/anh/ban`) → phải tokenize + allowlist; 7 edge-case + phiếu mẫu ở
   `/tmp/opencode/phieu-mau-ngoai-lai.md`. Chi tiết: plan
   `/home/ad/.opencode/plan/koreader-piper-vi-foreign-words-20261202.md`.
4. **en/zh**: đã rà — A+B áp ổn nguyên vẹn (logic nil-based, chunker có boundary cả hai,
   verify phủ). Rào cản duy nhất là ELITE/LITE **không đóng gói model en/zh**
   (chọn flavor, +~30MB nếu muốn) — quyết định đóng gói, chưa duyệt.
5. STATE có 2 entry P1b trùng nhau (dòng ~213/~264) — dọn ở phiên sau.

## 5. Lệnh mở đầu phiên sau

```bash
export ADB=$HOME/bin/platform-tools/adb DEV="-s 9E0C3DC4"
$ADB $DEV shell pidof vn.khosach.reader   # app còn sống không
$ADB $DEV shell logcat -d -v time | grep -aE 'tts:|tts_sm|tts_piper|resume-warm|resume-warm|synth wait #1 |gap=' | tail -30
```
