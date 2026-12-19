# KẾT QUẢ — Bản ARM 32-bit (`armeabi-v7a`) cho máy e-ink cũ — **ĐÓNG ĐỢT 2026-12-02**

> Đợt: build bản 32-bit cho người dùng **Moaan InkPalm 5** (Allwinner B300 · Cortex-A7 · Android 8.1 ·
> 1 GB RAM) vì APK arm64 không cài được (`INSTALL_FAILED_NO_MATCHING_ABIS`).
> Hồ sơ khảo sát + số đo kỹ thuật: **`docs/reference/KHAOSAT-ARM-MOAAN-20261202.md`**.
> Trạng thái: **HOÀN THÀNH — CHỜ BÁO CÁO LỖI TỪ NGƯỜI DÙNG** (không còn việc chặn).

---

## 1. Sản phẩm

| | |
|---|---|
| File | `deploy/apk/KhoSachLite-V2.0.27-lite-s2s3r-20261201-arm.apk` |
| Size / sha256 | **157.598.907 B (150 MB)** · `1d0fad6a1d735e9542934288f1e2a1e83f5cef29a86ba53cfdcd992ad27c9cdc` |
| ABI | `native-code: armeabi-v7a` (8 `.so`, 0 file arm64) |
| versionCode | **122621** (arm64 = 122622 → **phải gỡ app trước khi cài**, không update đè) |
| Manifest | `org.koreader.launcher` · minSdk 18 · targetSdk 30 |
| Ký | `CN=Kho Sach` · v1 + v2 + v3 đều verified |
| Marker bundle | `V2.0.51-lite-s2s3r-20261201` — **trùng bản LITE arm64** (bundle y hệt từng byte) |
| Nơi lưu | `deploy/apk/` + `.sha256` · `sftp:/home/admin/backup/koreader/` · web `/download/…-arm.apk` |

Nội dung = **LITE**: có TTS Piper tiếng Việt (model `vi_VN-csa-voice-piper-v3-medium` 74 MB + espeak
19 MB), từ điển Anh–Việt/Trung–Việt, âm thanh nền, viết tay, syncbox. **Không** có VLC, không model TTS
en/zh, không fallback `vais1000` (giống bản LITE arm64).

## 2. Mã đã thêm/sửa (đều có backup/rollback)

| File | Loại | Ghi chú |
|---|---|---|
| `deploy/native/src/ttsworker.c` | **mới** | shim worker TTS viết lại từ hợp đồng Lua (source cũ thất lạc); đồng thời làm `CREDITS.md` đúng sự thật |
| `deploy/native/src/ttsworker-test.c` | mới | harness host + mock sherpa (26 assert) |
| `deploy/native/build-ttsworker.sh` | mới | build shim cho `armeabi-v7a`/`arm64-v8a`/`host-test`; mặc định **không** ghi đè binary arm64 |
| `deploy/native/armeabi-v7a/{libsherpa-onnx-c-api,libonnxruntime,libttsworker}.so` | mới | sherpa/onnx v1.13.8 prebuilt (ELF32, API 21/27) + shim |
| `deploy/build-apk.sh` | sửa nhỏ | thêm `ARCH=arm` (mặc định `arm64` → `build/`+`install/` **y nguyên**), + kiểm ABI thật trong APK · `.bak-20261202` |
| `koreader/build-arm/`, `koreader/install-arm/` | mới | thư mục build riêng, không đụng `build/`/`install/` |

**Không** sửa file nào trong bundle → **không bump marker**, không đổi `stage-apk.sh`,
`verify-lite.lua`, `verify-voiceinput.lua`, `asr.lua`; 3 `.so` arm64 giữ nguyên sha256.

## 3. Kiểm tự động (bằng chứng)

| Phép kiểm | Kết quả |
|---|---|
| Build | `ARCH=arm bash deploy/build-apk.sh lite` · **11 phút** · `BUILD_EXIT=0` · 0 dòng `^e: ` · `assembleArmRocksRelease` |
| ABI trong APK | `ABI_OK: armeabi-v7a (8 .so, ELF 32-bit.*ARM)` |
| Shim — host mock | **26/26 OK** (sid/speed pass-through, status 0→1, FIFO 5 job, `clear`→3 + xoá wav, shutdown/restart) |
| Shim — đối chiếu binary arm64 gốc | sid đi thẳng vào `Generate`, status bảng 64 slot, `clear`→3: **khớp** |
| Shim — chạy thật **32-bit trên máy** | `status=1` sau ~1,7 s · wav **1,80 s** (peak 16.786 · RMS 2.571) · `clear()`→**3** → PASS |
| arm64 không bị ảnh hưởng | build lại mặc định **PASS 152 MB**, `ABI_OK arm64-v8a`; sha 3 `.so` arm64 **không đổi** |
| Gate cuối | `stage-apk.sh` (FULL) → `verify.sh --full` **exit 0** (TTS 311 · WRITENOTE 357 · FULL 46/0 · LITE 53/0 · V-PROTOTYPE 370 · `CHECK_DOCS_OK`) |

## 4. Test tay của chủ dự án trên Tab8C (máy chạy 32-bit, `primaryCpuAbi=armeabi-v7a`)

| Hạng mục | Kết quả báo lại |
|---|---|
| Khởi động app | **OK, không crash** |
| TTS Piper | Khởi động **khá chậm nhưng chấp nhận**; đọc hết dòng, **lật trang qua OK** |
| Viết / vẽ | **OK** |
| Âm thanh (ambient) | **OK** |
| Syncbox | **OK** — tải được 1 file từ "Trang tổng" về máy |

→ Không có lỗi chặn. Bản ARM được coi là **dùng được** cho máy 32-bit.

## 5. Giới hạn đã biết (không phải lỗi)

1. **LITE**: không có VLC (mở video báo thiếu), TTS chỉ tiếng Việt (không en/zh, không `vais1000`).
2. **Nhập giọng nói (ASR) chưa hỗ trợ 32-bit** — `asr.lua` đang guard `sizeof(RecognizerConfig)==608`
   (64-bit). Plugin báo lỗi nhẹ, **không crash**. Muốn bật: đo giá trị 32-bit từ chính CDEF + thêm nhánh
   trong `verify-voiceinput.lua` + **bump marker cả 2 nhánh** → để **release kế tiếp** (tránh đụng đợt khác).
3. **Piper khởi động chậm** (đúng dự đoán cho CPU yếu; Tab8C nhanh hơn Cortex-A7 của InkPalm 5):
   nếu người dùng thấy khó chịu → giảm `num_threads` / cân nhắc model nhẹ hơn. Sửa `tts_piper.lua` là
   **file bundle** ⇒ chỉ làm khi đã định bump marker (hoặc chấp nhận push tay cho máy test).
4. `onnxruntime` bản arm yêu cầu **API 27** — InkPalm 5 (8.1) vừa đúng; máy 32-bit Android < 8.1 sẽ
   không load được Piper/ASR (tự fallback TTS hệ thống).

## 6. Trạng thái máy test (Tab8C) — cần biết khi chuyển đợt

- Đang cài **ARM LITE `122621`** (`primaryCpuAbi=armeabi-v7a`), bundle `/sdcard/koreader` =
  `V2.0.51-lite-s2s3r-20261201`, **không có** `vlcplayer` (đúng LITE).
- Dữ liệu FULL cũ (bundle + settings + `.sdr` + wav rác) đã **đổi tên** sang
  `/sdcard/koreader-backup-20261202` (357 MB) — không mất gì.
- Trả máy về arm64 (khi cần test nhánh khác):
  `adb uninstall org.koreader.launcher` → `adb install deploy/apk/KhoSach-V3.3.52-s2s3r-20261201.apk`
  → `adb shell pm enable --user 0 org.koreader.launcher` → `adb shell rm -f /sdcard/koreader/.lite`
  (muốn lấy lại dữ liệu cũ: gỡ app rồi `mv /sdcard/koreader-backup-20261202 /sdcard/koreader`).

## 7. Việc còn lại (không chặn — chờ báo cáo lỗi)

1. **Nhận báo cáo lỗi từ người dùng Moaan** → phân loại (app / bundle / hiệu năng) rồi fix.
   Lưu ý: sửa file trong `deploy/` (bundle) ⇒ theo AGENTS phải **bump marker cả 2 nhánh** + cập nhật
   `verify-lite.lua` cùng lúc.
2. **ASR 32-bit** (mục §5.2) — gộp vào release kế tiếp.
3. **Đo RTF Piper trên Cortex-A7** thật (InkPalm 5) để chốt `num_threads`/model.
4. (tuỳ chọn) thêm nút "Bản cho máy 32-bit" trên `koreader-web/site/tai-ve.html` — hiện file đã nằm ở
   `/download/KhoSachLite-V2.0.27-lite-s2s3r-20261201-arm.apk`, chỉ thiếu link.

## 8. Rollback

- Code/docs: snapshot **`reader-arm-moaan-20261202.tar.gz`** (385 MB, có `.sha256`, đã SFTP)
  → `tar xzf … -C /data/reader/` → `bash deploy/stage-apk.sh` → `bash deploy/verify.sh --full`.
- `deploy/build-apk.sh` → `cp deploy/build-apk.sh.bak-20261202 deploy/build-apk.sh`.
- Bản ARM: gỡ khỏi máy là xong; **không ảnh hưởng** APK arm64 đang phát hành (khác `versionCode`,
  cùng `applicationId` nên không cài song song).

## 9. Không ảnh hưởng tiến trình khác (cam kết đã kiểm)

- Bundle đang stage sau đợt = **FULL** `V1.3.76-s2s3r-20261201` (như trước đợt).
- `elite/` **không có file nào bị sửa** trong đợt (kiểm theo mtime).
- Marker **không bump** ở cả 3 nhánh; `deploy/native/arm64-v8a/*.so` sha256 không đổi.
- Mọi đường mới chỉ chạy khi `ARCH=arm` hoặc khi build shim; mặc định `bash deploy/build-apk.sh …`
  vẫn là `arm64` + `build/` + `install/`.
