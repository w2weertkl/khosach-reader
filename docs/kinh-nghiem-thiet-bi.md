# Kinh nghiệm CÀI ĐẶT & AV SIDELOAD (koreader)

> Tách từ `AGENTS.md` ngày 2026-11-21 (giữ nguyên). Đọc khi: cài APK lên máy thật, bị AV cảnh báo,
> hoặc máy không cài được.

- **Bản ký `CN=Android Debug` bị AV cảnh báo.** Samsung A54: báo "nguy cơ" (vẫn cài được);
  Lenovo ZUI SafeCenter (engine **Tencent TMSDK**, KHÔNG phải Play Protect — Play Protect cho
  `ALLOW` và bị tắt): quét sau khi cài ~2s → cảnh báo "risky" ~3 phút sau.
  **Bản ký `CN=Kho Sach` → hết cảnh báo** (A/B cùng máy, đã đo: Lenovo quét 13:55:44 mà không báo).
  → **Luôn chạy `deploy/sign-apk.sh` trước khi xuất.**
- **Cách kiểm chữ ký:** `apksigner verify --print-certs <apk>` → phải `CN=Kho Sach`.
  **KHÔNG** so `dumpsys package … signatures:[540af70e]` với SHA-256 cert — hai metric khác nhau
  (từng kết luận sai "bản đang cài không phải bản mình xuất").
- **Lenovo nội địa (ZUI CN) cài qua file manager LUÔN fail** — "đang hủy"/"chưa cài đặt được",
  dừng ở progress=90, kèm `avc: denied { dac_read_search }` (system_server đọc FUSE) +
  `E/PackageManager: could not load root hash from incremental install`. **Mọi APK đều fail,
  kể cả file manager của chính Lenovo** → **không phải lỗi APK của mình**; cài bằng **adb** được
  (`pm install` từ `/data/local/tmp` — `pm install` từ `/sdcard` bị SELinux chặn).
- Cảnh báo còn lại **"Ứng dụng xây dựng phiên bản Android cũ, không bảo mật"** = do
  `targetSdkVersion 30` (máy Android 16) — **không phải virus**; muốn hết phải nâng targetSdk.
- **Gỡ app an toàn:** data dir KOReader trên Android = `/sdcard/koreader` (`datastorage.lua:22`)
  → settings / API key / history / vị trí đọc **giữ nguyên sau khi gỡ**.
- **APK 262MB do model TTS** → cài chậm + lần đầu mở lâu hơn trên Boox Leaf 3 — **bình thường,
  chủ dự án chấp nhận** (đổi lấy TTS chạy offline).

## QUY TẮC: sửa lỗi xong → GỠ + CÀI LẠI trên máy debug (đừng cài đè)

> Chốt 2026-11-26 sau ca thật: fix xong patch/plugin, push + `adb install -r` mà máy vẫn báo lỗi
> cũ. Nguyên nhân: **bản copy cũ trong `filesDir` (internal) vẫn còn** → `install -r` chỉ thay APK,
> **không xoá `filesDir`** → bootstrap/"Skip installation" giữ nguyên bản cũ, code mới không tới nơi.
> Chủ dự án xác nhận: **lấy máy khác, cài đúng bản mới nhất → lỗi hết** (= bản mới OK, máy debug cũ
> mới là vấn đề).

**Quy trình mỗi lần KIỂM SAU KHI SỬA (máy đang debug):**
```bash
adb uninstall org.koreader.launcher        # 1) GỠ — xoá filesDir (internal), KHÔNG mất /sdcard/koreader
adb install deploy/apk/<apk-mới>.apk      # 2) CÀI MỚI — bootstrap chạy lại từ đầu
adb shell appops set org.koreader.launcher MANAGE_EXTERNAL_STORAGE allow   # 3) agent/headless:
        # máy có người bấm thì KHÔNG cần — app tự hiện dialog "Mở Cài đặt" (APK từ 26-11)
# 4) mở app → test lại đúng lỗi vừa fix
```
- **Kiểm chứng đã cài mới thật:** `adb shell dumpsys package org.koreader.launcher | grep -E 'firstInstallTime|lastUpdateTime'`
  → bằng nhau = gỡ rồi cài mới (data internal trống); `lastUpdateTime` mới hơn = cài đè.
- **Gỡ có mất dữ liệu không?** KHÔNG — settings, API key, history, vị trí đọc nằm ở
  `/sdcard/koreader` (`datastorage.lua:22`), gỡ app vẫn giữ. Chỉ mất bản copy plugin cũ trong
  `filesDir` = đúng thứ cần mất.
- **Cài đè (`install -r`) chỉ dùng khi** chắc không có file nào trong `filesDir` cần bị xoá —
  ví dụ chỉ đổi `/sdcard/koreader` (bundle/patch) thì push là đủ. Còn sửa **Kotlin/native hoặc
  plugin** → luôn gỡ + cài.
- **Đừng** dùng cách "xoá tay `/sdcard/koreader`" để chữa lỗi bản cũ — đó là datadir (bản MỚI),
  không phải `filesDir` (bản CŨ đang đè) — xem `ADB-TEST.md` [V3.12] và patch `1-01-plugin-dedupe`.

## Nhắc nhanh sau khi cài lại

`adb shell appops set org.koreader.launcher MANAGE_EXTERNAL_STORAGE allow` — thiếu quyền này thì
bootstrap không chạy, `/sdcard/koreader` trống, app "không phản hồi" (xem `ADB-TEST.md` [V3.21]).
