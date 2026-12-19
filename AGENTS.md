# koreader

> Tinh chỉnh KOReader thành APK **"Kho Sách"**. **Chạy Verify rồi mới báo xong.**
> Môi trường: project thật `/data/reader`, `/home/ad/reader` là **symlink**; `koreader/build|install`
> là **thư mục thật**; gradle cache ở `/data/reader-cache/gradle-home`.

## Mục tiêu

APK "rocks" + thương hiệu Kho Sách: splash logo, tiếng Việt mặc định, mosaic covers, font Be Vietnam Pro
+ Bokerlam San, từ điển Anh–Việt/Trung–Việt, VOS patches, AI Gemini, VLC (live HLS/RTSP/mp4), TTS offline,
nhập giọng nói, SYNC. **Bàn giao V1.1: máy mới cài APK `*-full-*` là chạy đủ, KHÔNG cần push.sh.**

## Verify — BẮT BUỘC trước khi báo xong

```bash
bash deploy/stage-apk.sh          # FULL; LITE=1 bash deploy/stage-apk.sh cho nhánh LITE
bash deploy/verify.sh --full      # syntax + 8 bộ verify + V-PROTOTYPE + verify-lite + check-docs (tài liệu)
bash deploy/verify.sh --quick     # khi chỉ sửa tài liệu (syntax + MY_AI + verify-lite)
```
- Kỳ vọng: `V1_SYNTAX_OK` · `*_VERIFY_OK` ×8 · `V-PROTOTYPE: N PASS, 0 FAIL` · `(FULL|LITE)_VERIFY_OK` ·
  `CHECK_DOCS_OK` · **exit=0**.
- Script tự lo `set -o pipefail`, JSON host cho MY_AI, và kiểm bundle đã stage.
- Gear hiện tại: MY_AI 390 · TTS 316 · WRITENOTE 357 · AMBIENT 99 · V1DEFAULTS 24 · FULL 54 /
  LITE 61 / ELITE 61 · voiceinput 135 · syncbox 364 · **V-PROTOTYPE 370** · **QSL-PANELS 116**. Trên máy: `adb logcat -d | grep -c 'Patching failed'` = 0.
- Kiểm tay khi phát hành: V-FTP · V-dict · V-AI · V-VLC · V-About · V-AMBIENT.

## Build APK — dùng script, đừng chép tay

```bash
bash deploy/build-apk.sh full            # stage FULL + build + tự kiểm PASS
bash deploy/build-apk.sh lite --sign     # stage LITE + build + ký CN=Kho Sach
ARCH=arm bash deploy/build-apk.sh lite   # ARM 32-bit (máy e-ink cũ: Moaan InkPalm 5) → registry §1c, xem kinh-nghiem-build-apk.md
```
Script tự: kiểm `df ≥2GB` → stage đúng nhánh → build (cache gradle HDD, `GRADLE_USER_HOME`) →
kiểm `BUILD_EXIT=0`, 0 dòng `^e: `, không `could not execute zipalign`, size hợp lệ (>300MB FULL / >100MB LITE).
**Bẫy cứng:** `build/`+`install/` phải là thư mục thật (symlink → `mkdir … File exists`) · thiếu
`GRADLE_USER_HOME` → Java `user.home="?"` ghi `?/.gradle` và fail · sửa `deploy/` → stage lại ·
ổ đầy → APK cắt ~39MB. Chi tiết: **`docs/kinh-nghiem-build-apk.md`**.

## Bẫy chết người (đừng lặp)

- Global `_` không tồn tại → `local _ = require("gettext")`; `for _, x` trong hàm có `_()` → dùng `_i`.
- `lfs.dir` trả **(iterator, dir_obj)**; JNI `env[0].Field(env, …)` (2 tầng).
- **Plugin trùng 2 nơi** (CWD + `/sdcard/koreader`) → bản CŨ đè `ui.tts`; fix `1-01-plugin-dedupe`.
- Font face chỉ lấy từ `Font.sizemap`. Lua patterns **không có `|`**. Lỗi ngoài `pcall` vẫn giết main script.
- `package.loadlib … [ui/manager]` chỉ là thông báo searcher, không phải stack trace.
- **Cần thao tác vật lý / trên thiết bị → YÊU CẦU NGƯỜI DÙNG HỖ TRỢ, đừng tự vật lộn.** Luật debug:
  nếu việc đó cần bấm tay trên màn hình, cắm cáp, gõ mật khẩu/OTP, quét QR… mà **công cụ adb bấm không
  được** → thử tối đa **3 cách** rồi **hỏi ngay** (hỏi = nói rõ *đang ở bước nào · cần làm gì · làm ở đâu*).
  Bằng chứng: phiên E2b.3b (02/12) bấm `input tap` vào **ô thư mục** của picker SAF không có tác dụng
  ~30 phút (thanh công cụ bấm được, ô danh sách không) — hỏi user là xong bằng 3 cái bấm tay.
- Ký release: `apksigner verify --print-certs` phải `CN=Kho Sach`; `sign-apk.sh` cần **path tuyệt đối**.
- **Cài mới: KHÔNG cần adb appops** (từ APK 26-11-2026): app tự hiện dialog tiếng Việt →
  bấm *Mở Cài đặt* → mở trang "Truy cập tất cả các file" của app → người dùng gạt công tắc
  → app **tự chạy tiếp** (không cần khởi động lại). `appops set` chỉ còn dùng cho môi trường
  agent/test headless (không có người bấm).
- **Sửa lỗi xong → GỠ + CÀI LẠI APK trên máy đang debug** (đừng chỉ `install -r`/push file):
  `install -r` chỉ thay APK, **không xoá `filesDir`** → bản copy cũ trong bootstrap vẫn còn →
  code mới "không có tác dụng", triệu chứng bản cũ lòi lại. Quy trình: `adb uninstall` →
  `adb install <apk mới>` → mở app → cấp quyền qua dialog → test.
  (Ca thật 2026-11-26: Samsung chạy syncbox cũ → "Gửi Trang tổng" chỉ đi ghi chú; **chủ dự án
  lấy máy khác cài đúng bản mới nhất → lỗi hết** = bản mới OK, máy debug cũ mới là vấn đề.)
  Mất gì: `/sdcard/koreader` (settings/API key/lịch sử) **giữ nguyên**; chỉ mất bản cũ trong
  `filesDir` = đúng thứ cần mất. Chi tiết: **`docs/kinh-nghiem-thiet-bi.md`**.

## Thử nghiệm giao diện / đổi trong bundle — 4 quy tắc bắt buộc

1. **Đổi file trong bundle → bump marker CẢ 2 nhánh (`stage-apk.sh`) + sửa `verify-lite.lua` cùng lúc**
   — không thì máy **âm thầm giữ code cũ** (đã vấp 1 lần 29/11: sửa UI xong nhưng máy vẫn chạy bundle
   cũ vì marker không đổi → phải build lại 3 lần mới lên máy).
2. **Không sửa plugin khác trong cùng lần đổi** — plugin mới tự chứa trong **1 thư mục riêng**; chỉ thêm
   `1-01-plugin-dedupe` + 2 file `settings/*_menu_order` đúng chỗ → gỡ plugin là sạch hết, không sót gì.
3. **Gate trước khi cài máy**: `stage-apk.sh` → `verify.sh --full` **exit 0** rồi mới build/cài.
4. **Trước mỗi đợt thử nghiệm tạo snapshot MỚI** (đổi `YYYYMMDD`) → nhiều mốc rollback, không phụ thuộc 1 bản.
   Git **chưa có commit** (chưa dùng); mốc rollback chủ yếu là snapshot + APK release:

```bash
S=/data/reader-cache/snapshots/reader-ui-$(date +%Y%m%d); cd /data/reader
tar czf "$S.tar.gz" --exclude=deploy/apk --exclude=deploy/native --exclude=deploy/data \
  --exclude=deploy/syncbox-worker/node_modules --exclude=deploy/backup-test-cu --exclude='*.apk' \
  .gitignore AGENTS.md STATE.md ADB-TEST.md HANDOVER-*.md deploy docs proto-viettrang
tr -d '\n' < koreader/platform/android/deploy-bundle/deploy-version.txt > "$S.marker.txt"
sha256sum deploy/apk/*.apk > "$S.apk-sha256.txt"; sha256sum "$S.tar.gz" > "$S.tar.gz.sha256"
for f in "$S".*; do docker cp "$f" sftp:/home/admin/backup/koreader/; done   # backup SFTP bắt buộc
```
   Rollback code: `tar xzf <snapshot>.tar.gz -C /data/reader/` → `stage-apk.sh` → `verify.sh --full`.
   Rollback máy: gỡ app → cài `deploy/apk/KhoSach-V3.3.51-penfast-20261127.apk` (không xoá
   `/sdcard/koreader`); user data máy đã snapshot riêng (settings/history) ở `…/snapshots/device-…/`.

## APK — nguồn sự thật duy nhất: **`docs/apk-registry.md`**

Bảng bản phát hành / bản đang cài từng máy / rollback / sha256 / marker đều ở đó. **Không lặp lại trong
AGENTS/STATE** (đã từng gây lệch trạng thái). `bash deploy/check-docs.sh` kiểm file + sha + marker khớp.

## Mặc định V1 (đừng gỡ): `1-00-v1-defaults` (vi, system_fonts, plugins on) + `2-03-v1-mosaic` + template settings.

## Bản đồ thư mục

| Đường dẫn | Vai trò |
|---|---|
| `koreader/` | KOReader + submodule `luajit-launcher` (Kotlin/APK) |
| `deploy/patches/` | 13 patch: 8 VOS + splash/about/no-ota + `1-00-v1-defaults` + `2-03-v1-mosaic` |
| `deploy/plugins/` | `my_ai` · `vlcplayer` · `ambientsound` · `voiceinput` · `tts` · `writenote` · `syncbox` |
| `deploy/data/`, `fonts/`, `icons/`, `logo.png` | 8 dict · 5 OGG ambient · model STT 32MB · 7 font · 9 icon · logo |
| `deploy/verify.sh` · `build-apk.sh` · `check-docs.sh` | gate · build · kiểm tài liệu (mới 21/11) |
| `deploy/stage-apk.sh` · `sign-apk.sh` · `push.sh` | stage bundle · ký release · push test |
| `deploy/verify/` | 9 bộ verify host (không push lên máy) + V-PROTOTYPE ở `proto-viettrang/` |
| `deploy/apk/` | APK xuất + `.sha256` (xem `docs/apk-registry.md`) |
| `deploy/syncbox-worker/` | Server syncbox (Worker + D1 + R2) — `README.md` |
| `deploy/keystore/`, `deploy/.env` | **SECRET** — không sửa, không chép nội dung vào MD |
| `elite/` | **Bản ELITE (lên CH Play)** — `README.md` + `KEHOACH-ELITE-20261201.md`; tách khỏi FULL/LITE, chưa code |
| `docs/` | `INDEX.md` + 4 chuyên đề + `reference/` + `archive-20261121/` |

## Điều cấm

- Sửa `.env`, keystore, file secret, `data/` khi chưa được yêu cầu.
- Chạy `sudo`, `rm -rf`, `git push`, restart service khi chưa được xác nhận.
- Báo xong khi chưa Verify · ghi mật khẩu vào MD.

## Definition of done

1. `bash deploy/verify.sh --full` → exit 0, dán output thật. 2. Cập nhật `STATE.md` + 1 dòng nhật ký.

## Tài liệu — mở đúng file (bản đồ: `docs/INDEX.md`)

- Đang mở: `HANDOVER-QSL-LAYOUT-20261204.md` (QSL9c **TEST MÁY PASS 04/12**: 9 sách + cột trái 3 khối 1/3 + font thời tiết; §7) ·
  `HANDOVER-SYNCBOX-V2-20261121.md` · `HANDOVER-V34-DICTVOCAB.md` · `HANDOVER-TTS-BOOX.md` ·
  `elite/KEHOACH-ELITE-20261201.md` (CH Play — chờ duyệt).
- Chuyên đề: `docs/kinh-nghiem-{build-apk,lua-patch,tts,thiet-bi}.md` · Test máy: `ADB-TEST.md` (85 KB, chỉ khi test).
- Tham chiếu: `docs/reference/` · Lịch sử: `docs/archive-20261121/` (`MANIFEST.sha256`).
