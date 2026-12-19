# HANDOVER — PHIÊN FIX CRASH V3.3.10 → APK V3.3.11 (XONG) · ĐỢT MỚI: APK "LITE"

> 2026-11-18 · **PHẦN 1 = PHIÊN ĐÃ ĐÓNG** (đọc 1 lần là hiểu, KHÔNG cần đọc lại STATE/ADB-TEST cũ).
> **PHẦN 2 = ĐỢT "LITE" — ĐÃ BUILD XONG 2026-11-18** (APK `KhoSach-V1.4.0-lite-20261118.apk`
> 135.6MB = −60.7% · gate `exit=0` + `LITE_VERIFY_OK 46/46`) — **CHỜ ADMIN CÀI/TEST MÁY**.
> Bằng chứng chi tiết (log, ảnh, thứ tự archive): `ADB-TEST.md ## [V3.12]` — chỉ mở khi cần chứng minh.

---

## PHẦN 1 — PHIÊN CRASH FIX (ĐÃ XONG · ADMIN TEST OK CẢ 2 MÁY)

### 1.1 Tóm tắt 1 đoạn

APK `V3.3.10-fullwrite` cài vào Tab8C (gỡ app cũ rồi cài mới) → **crash lặp mỗi lần khởi
động** (`CrashReportActivity`, log `Skip installation` + `cannot open …/files/llapp_main.lua`).
Root cause = **bootstrap extract `koreader.7z` bị ngắt giữa chừng** (ANR đúng cửa sổ):
trong archive `git-rev` = file **#22** nhưng `llapp_main.lua` = **#551** → `git-rev` đã ghi
(khớp `version.txt`) mà core dở dang → `Assets.isNewBundle()` chỉ so `git-rev` →
**"Skip installation" vĩnh viễn, không bao giờ extract lại**. Fix = `Assets.kt isNewBundle()`
kiểm thêm `llapp_main.lua` tồn tại → thiếu thì bootstrap lại. Build **V3.3.11-bootfix**,
cài đè, máy tự hồi (`Incomplete bootstrap … → re-run` → `update installed in 2567ms` →
sách mở sạch). **Samsung + Tab8C test OK (admin 2026-11-18).**

### 1.2 Bằng chứng (đã chốt — KHÔNG điều tra lại)

- Log hồi máy thật: `Incomplete bootstrap: missing llapp_main.lua → re-run` →
  `Uncompressing module/koreader.7z` → `update installed in 2567 milliseconds`.
- APK xuất: `deploy/apk/KhoSach-V3.3.11-bootfix-20261117.apk` (345,630,009 B),
  sha256 `2ae5f13ffae422e547d17c9c01e0b8954c989ecbf61b64fe7d5a4e55ffe2c508`
  (host ↔ `.sha256` ↔ `sftp:/home/admin/backup/koreader/` khớp), ký `CN=Kho Sach 2ac4328f…`,
  marker `V1.3.19-fullwrite-20261117`, bundle 462 file.
- **Không root, không run-as** trên Tab8C → không sửa `filesDir` bằng tay được; cách duy
  nhất hồi máy = qua bootstrap (tức build APK fix).

### 1.3 File quan trọng của phiên (bản đồ nhanh)

| File | Vai trò |
|---|---|
| `koreader/platform/android/luajit-launcher/app/src/main/java/org/koreader/launcher/Assets.kt` | **Nơi fix** — `isNewBundle()` (dòng ~112) kiểm thêm `llapp_main.lua`. Backup `Assets.kt.bak-20261117` |
| `deploy/stage-apk.sh` | Stage bundle → `koreader/platform/android/deploy-bundle/`. Đã stage **8 file `proto-viettrang/viettrang.koplugin/*.lua`** tường minh (V3.3.10 fix nút viết). Backup `.bak-20261117-3` |
| `deploy/verify/*.lua` + `proto-viettrang/verify-viettrang.lua` | Gate: 6 verify (254+390+357…) + V-PROTOTYPE 304 → `GATE_EXIT=0` |
| `ADB-TEST.md ## [V3.12]` | Root cause đầy đủ + bẫy (grep `\|`, `RD loaded`=dbg) |
| `STATE.md` header (34) | Nhật ký phiên đầy đủ nhất |

### 1.4 Quy trình build/export ÁP DỤNG MỌI LẦN (đã chạy suông nhiều lần)

```bash
# 1) Gate TRƯỚC khi sửa (docker alpine, pipefail BẮT BUỘC):
#    V1_SYNTAX_OK + 6 verify → GATE_EXIT=0 · lua5.1 proto-viettrang/verify-viettrang.lua → 304/0
# 2) Sửa code (backup .bak-YYYYMMDD) → bash deploy/stage-apk.sh   # nếu đụng deploy/
# 3) Build (cd koreader/ TRƯỚC, background, log /tmp/opencode/build-*.log):
#    docker run --rm --user $(id -u):$(id -g) -v "$PWD":/src -v "$PWD/../deploy":/deploy \
#      -v /tmp/opencode/ko-home:/home/kobuild -w /src -e HOME=/home/kobuild \
#      -e JAVA_HOME=/usr/lib/jvm/java-17-openjdk-amd64 -e ANDROID_NDK_HOME=/opt/android-ndk-r23c \
#      -e ANDROID_HOME=/opt/android-sdk-linux -e ANDROID_SDK_ROOT=/opt/android-sdk-linux \
#      koreader/koandroid:0.9.1-22.04 bash -c 'export PATH=$ANDROID_HOME/build-tools/34.0.0:… && \
#      git config --global --add safe.directory "*" && make TARGET=android ANDROID_ARCH=arm64 \
#      OUTPUT_DIR=build INSTALL_DIR=install update'
#    → bắt buộc BUILD_EXIT=0 + grep -c '^e: ' = 0
# 4) Sign (script cd về deploy/ → chạy với path TƯƠNG ĐỐI từ deploy/):
#    bash deploy/sign-apk.sh ../koreader/koreader-android-arm64-*.apk apk/<ten>.apk  # CN=Kho Sach
# 5) V-PACK: marker · leak · 7z giải nén (docker root, HOME=/tmp nếu --user fail) ·
#    diff -r bundle vs stage · md5 file trọng yếu · FIX/KEYWORD kiểm trong classes.dex
# 6) Xuất: deploy/apk/<ten>.apk + .sha256 → docker cp sftp:/home/admin/backup/koreader/
#    → sha256sum đối chiếu host↔sftp · backup STATE/AGENTS/handover md5 3/3
```

**Bẫy lặp lại (vấp rồi — đừng vấp lần 3):** toybox grep **không có `\|`** → luôn `grep -E`
· `sign-apk.sh` cần path tương đối từ `deploy/` · 7z extract bằng `--user` non-root fail
`Unable to open log` → chạy root + `HOME=/tmp` · ảnh `screencap` dùng `shell`+`pull`
(không `exec-out`) · tap menu zone 1/8 màn (702,150) · **dừng sau 2 vòng tap sai** (đã mò
menu 3 vòng — để admin test tay).

---

## PHẦN 2 — ĐỢT MỚI: APK "LITE" (AI + ghi chú + TTS nhẹ) — LÀM TIẾP TỪ ĐÂY

### 2.1 Mục tiêu (admin nói 2026-11-18)

Bản APK **nhỏ hơn** cho máy yếu/người dùng cơ bản — chỉ giữ tính năng:
**AI (Gemini) · ghi chú · TTS "nhẹ nhàng"**. Còn lại CẮT.

### 2.2 Số liệu THẬT (đo 2026-11-18 — dùng để tính, đừng đo lại)

APK đầy đủ = **345.6 MB**, gồm `koreader-deploy.7z` **284 MB** + `koreader.7z` 20 MB
+ native/resources ~41 MB. Trong deploy-bundle (317 MB):

| Thành phần | Size | Giữ cho Lite? |
|---|---|---|
| **data/tts/vi** | **134 MB** (csa **74 MB** = 5 speaker trong 1 file · vais1000 61 MB = fallback cũ) | ✅ Giữ csa · **CẮT vais1000 (−61)** · Lite offer **1 giọng sid=2 (Quang Huy)** |
| data/tts/en | 75 MB | **CẮT** |
| data/tts/zh | 63 MB | **CẮT** |
| data/tts/espeak-ng-data | 19 MB | ✂️ **KHÔNG CẮT — BẮT BUỘC** (`tts_piper.lua:123` gán `data_dir`, `:187-191` chặn `missing_espeak_data` → thiếu là **TTS vi không mở nổi**; dòng "Piper vi không cần" **SAI**) |
| data/dict (8 từ điển) | 21 MB | ✅ **GIỮ** — admin 2026-11-18: *"cần dict cho en, không xoá"* |
| data/ambient (5 OGG) | 3.4 MB | ✅ **GIỮ** — admin: *"âm thanh [nền] … nhẹ nên giữ lại"* (giữ luôn plugin `ambientsound`) |
| fonts | 1.6 MB | Giữ (nhỏ, cần cho UI/đọc) |
| plugins (6) | 600 KB | ✅ Giữ `my_ai` + `writenote` + `tts` + **`ambientsound`** + **`viettrang`** · **CẮT `vlcplayer`** |
| patches + icons + logo | ~150 KB | Giữ (V1 defaults/splash/About) |

**Ước tính Lite ≈ 100–130 MB** (giữ csa + cắt en/zh/ambient/dict/vài plugin) — build thật
mới biết số chính xác. `koreader.7z` core + native GIỮ NGUYÊN (không được đụng).

### 2.3 Phương án kỹ thuật — **ĐÃ TRIỂN KHAI (xem §2.6 để biết 5 file thật)**

1. **`deploy/stage-apk.sh` thêm nhánh LITE** — ✅ ĐÃ LÀM (không tạo `stage-apk-lite.sh`):
   biến `LITE=1` → bỏ stage các mục ở cột "CẮT", file-list tường minh như hiện tại
   (KHÔNG `cp -r` cho plugin). Marker **RIÊNG** `V1.4.0-lite-20261118` (gạch nối —
   bẫy `_q3` crash platform đã gặp) → `Assets.isNewBundle`/`extractDeploy` xử lý bình thường.
   **BỔ SUNG so với dự kiến:** stage còn tạo sentinel **`.lite`** (Make `wildcard`) →
   `android.mk` tự thêm `-Plite=true` → `build.gradle` loại `libvlc*.so` + `libc++_shared.so`.
   Stage luôn `rm -rf` trước nên sentinel **không bao giờ rò sang nhánh full**.
   Dùng: `LITE=1 bash deploy/stage-apk.sh` · `bash deploy/stage-apk.sh` (full).
2. **Bẫy ĐÃ BIẾT — storage không tự nhỏ → ĐÃ CHỐT (admin 2026-11-18): KHÔNG LÀM prune.**
   `extractDeploy()` (Assets.kt) **không** `deleteRecursively` `/sdcard/koreader` — file bị cắt
   (model cũ) **vẫn tồn đọng** trên máy đã từng cài bản full → APK Lite cài lên máy cũ = APK
   nhỏ nhưng storage không giảm **+ menu VLC vẫn hiện** (plugin cũ còn trong datadir).
   → Quyết định: **chỉ cài Lite trên máy mới / máy đã xoá sạch**; muốn sạch phải **xoá tay
   `/sdcard/koreader` trước khi cài** (gỡ app KHÔNG xoá nó). **ĐỪNG tự sửa `extractDeploy`
   để "dọn"** — không cần nữa.
3. **Cùng data khi đổi full↔lite trên 1 máy:** marker đổi qua lại sẽ re-extract mỗi lần
   (bình thường, ~3s). Settings + plugin user-data (`my_ai/settings.lua`) nằm ngoài bundle
   → GIỮ NGUYÊN (đúng chính sách V1).
4. **Không đụng:** core `koreader.7z`, `.so`, model TTS còn giữ, `Assets.kt` fix bootfix.

### 2.4 Câu hỏi §2.4 — **ĐÃ CHỐT (admin 2026-11-18)**

| # | Câu | ĐÃ CHỐT |
|---|---|---|
| 1 | Danh sách cắt | **Cắt:** `tts/en` 75MB · `tts/zh` 63MB · `vi/vais1000` 61MB · plugin `vlcplayer`. **GIỮ (sửa so với dự kiến):** `data/dict` 21MB — admin: *"cần dict cho en, không xoá"* · `data/ambient` 3.4MB + plugin `ambientsound` — admin: *"âm thanh trí tuệ [nền] cũng nhẹ nên giữ lại"* · **`espeak-ng-data` 19MB** · `viettrang` |
| 2 | TTS | **1 giọng Quang Huy (sid 2)** trong Lite; bỏ vais1000. ⚠️ 3 vs 1 giọng = **0 byte** (csa là 1 file 74MB chứa 5 speaker) → thu hẹp ở tầng UI, không đụng ONNX |
| 3 | Tên + phát hành | APK **`KhoSach-V1.4.0-lite-20261118.apk`** · marker **`V1.4.0-lite-20261118`** (gạch nối) · **song song** với full — *"bản Lite là bản LÀM THÊM, bảng full vẫn là bảng chính"* |
| 4 | Dọn máy đã cài full | **KHÔNG làm cơ chế dọn.** Chỉ cài Lite trên máy mới/máy đã xoá sạch |
| 5 | Máy test | **Chỉ build + verify host** (không test máy đợt này) |

**Bổ sung 2 câu phát sinh khi khảo sát code (đã chốt luôn):**

| Câu | CHỐT |
|---|---|
| Cắt `espeak-ng-data`? | **KHÔNG — bắt buộc giữ.** `tts_piper.lua:123` gán `data_dir`, `:187-191` chặn `missing_espeak_data` → thiếu là TTS vi không mở nổi. (Bản khảo sát §2.2 ghi *"Piper vi không cần"* = **SAI**) |
| Cắt `libvlc.so` thì mất tab ▶? | **Cắt .so (−20.7MB) nhưng GIỮ tab ▶.** Tab "Chức năng" (icon `play`, góc trên phải) do plugin VLC đăng ký, mà `tts_main` + `ambient_*` nằm bên trong nó → Lite: **plugin TTS tự đăng ký lại cùng id `vlcplayer`** (bảng `menu_items` dùng chung — `readermenu.lua:341`) → 0 sửa file menu order. `libc++_shared.so` **chỉ** `libvlc.so` cần (đã readelf 11 .so) → bỏ luôn |

> ⚠️ **Cài Lite lên máy đang có full KHÔNG nhỏ storage:** gỡ app vẫn giữ `/sdcard/koreader`
> (settings/API key/history). Muốn sạch phải **xoá tay `/sdcard/koreader` trước khi cài Lite**
> (`adb shell rm -rf /sdcard/koreader` hoặc file manager) → mất settings + API key + vị trí đọc.
> Đã chốt: **không làm `extractDeploy` prune**.

### 2.5 Gate/verify áp dụng cho đợt Lite — **ĐÃ LÀM**

- Gate cũ TRƯỚC (`GATE_EXIT=0`) và SAU khi sửa (**cũng `exit=0`**) + V-PROTOTYPE **304/0**.
  **`verify-tts` giữ nguyên 254/0** — 3 check substring (`"VI_VOICE_SIDS = { 1, 2, 3 }"`,
  `"ipairs(VI_VOICE_SIDS)"`, `_VI_VOICE_SIDS == {1,2,3}`) vẫn đúng vì host không có file marker
  → **bản full không bị nới lỏng test nào**.
- **MỚI `deploy/verify/verify-lite.lua`** — tự nhận nhánh từ `deploy-version.txt`:
  lite → **46 check** (cắt phải vắng + giữ phải có + budget `<=125M`) · full → **39 check**
  (`FULL_VERIFY_OK`, đúng 462 file). **Đã thêm vào khối Verify của `AGENTS.md`**
  (mount repo + `-e KO_STAGE=...`; chưa stage → FAIL kèm hướng dẫn).
- V-PACK mở rộng (chạy thật): marker · `koreader-deploy.7z` **95.4MB** · bundle **447 file
  `diff -r`=0** với stage · **`libvlc.so`/`libvlcjni.so`/`libc++_shared.so` VẮNG** · 3 .so TTS CÓ ·
  bootfix string trong `classes.dex` CÓ · cắt vắng/giữ có · 0 `.wav`/user-data ·
  sha256 3 nơi · size thật Lite vs Full.

### 2.6 **KẾT QUẢ (2026-11-18) — APK ĐÃ XUẤT, CHỜ TEST MÁY**

| Hạng mục | Số thật |
|---|---|
| APK | `deploy/apk/KhoSach-V1.4.0-lite-20261118.apk` = **135,640,160 B** (full 345,630,009 B → **−60.7%**) |
| sha256 | `35491bf2b5364f6bad402cf2d207f7c9ba8c484cd579131c1bbaa6a1322d94e0` — host↔`.sha256`↔SFTP **khớp** |
| Ký | `CN=Kho Sach` `2ac4328f…` (không phải debug) |
| marker / bundle | `V1.4.0-lite-20261118` · **447 file `diff -r`=0** · stage **119M** (full 317M) · `koreader-deploy.7z` **95.4MB** (full 284.7 → −189MB) |
| core | `koreader.7z` **19.8MB không đổi** · bootfix string trong `classes.dex` **CÓ** |
| libvlc | `libvlc.so` + `libvlcjni.so` + `libc++_shared.so` **VẮNG** (cờ `-Plite=true` thật sự hiệu lực) |
| Build | `BUILD_EXIT=0` · `grep -c '^e: '` = **0** |
| Gate | `exit=0` = V1_SYNTAX_OK + 6 verify (**254/0, 357/0, 390/0 …**) + **`LITE_VERIFY_OK 46/46`** + V-PROTOTYPE **304/0** |

**5 file đã sửa (backup `.bak-20261118`):** `deploy/stage-apk.sh` (nhánh `LITE=1` + sentinel
`.lite`) · `deploy/plugins/tts.koplugin/main.lua` (`is_lite()`) ·
`koreader/platform/android/luajit-launcher/app/build.gradle` (`excludes`) ·
`koreader/make/android.mk` (wildcard `.lite` → `-Plite=true`) · **MỚI**
`deploy/verify/verify-lite.lua`.

**Còn lại:** admin cài/test tay — kiểm ① tab ▶ "Chức năng" góc trên phải vẫn hiện (chứa
"Đọc văn bản (TTS)" + "♪ Âm thanh") ② menu Giọng chỉ còn **Quang Huy** ③ TTS đọc được ·
âm thanh nền chạy · từ điển Anh tra được. **KHÔNG có cơ chế dọn storage** (đã chốt) — muốn
sạch phải xoá tay `/sdcard/koreader` trước khi cài.

---

## 2.7 BẢN LITE ĐỘC LẬP V2.0.0 (2026-11-19) — KhoSachLite-V2.0.0-20261119.apk

> **Admin chốt 2026-11-19:** bản Lite mới là **phiên bản KHÁC HẲN / ĐỘC LẬP** với bản
> `V1.4.0-lite-20261118` — **không phải bản update**. Người dùng muốn cài bản mới phải
> **GỠ app cũ + XOÁ TAY `/sdcard/koreader` rồi mới cài** cho an toàn (gỡ app KHÔNG xoá
> `/sdcard/koreader` — datadir nằm ngoài). Bản cũ **chỉ để tham khảo** (công thức build,
> số liệu cắt), KHÔNG dùng để update.

### 2.7.1 Khác gì bản tham khảo

| Hạng mục | `V1.4.0-lite-20261118` (tham khảo) | `V2.0.0-lite-20261119` (bản mới) |
|---|---|---|
| Tên APK | `KhoSach-V1.4.0-lite-20261118.apk` | **`KhoSachLite-V2.0.0-20261119.apk`** |
| marker | `V1.4.0-lite-20261118` | **`V2.0.0-lite-20261119`** |
| Nội dung TTS | trước audit (V3.3.11 base) | **toàn bộ fix audit TTS (phiên 39) + V3.3.24-full** |
| verify-tts | 254/0 | **311/0** |
| Kích thước | 135,640,160 B | **135,644,256 B** (+4KB, fix audit) |
| sha256 | `35491bf2…` | **`e68f36b690311026bba828fcea61337944996651dc09f23d06efb20ba1de2ec0`** |

### 2.7.2 Sửa so với đợt trước (2 file, backup `.bak-20261119-v2`)

- `deploy/stage-apk.sh`: nhánh `LITE=1` `VERSION="V2.0.0-lite-20261119"`.
- `deploy/verify/verify-lite.lua`: assert `marker == "V2.0.0-lite-20261119"`.

Không đụng gì khác — hạ tầng Lite (`is_lite()`, sentinel `.lite`, `-Plite=true`,
`build.gradle excludes`) giữ nguyên từ đợt 2026-11-18.

### 2.7.3 Gate + V-PACK (output thật)

```
Gate LITE:  V1_SYNTAX_OK + 6 verify (TTS 311/0 · WRITENOTE 357/0 · …)
            LITE_VERIFY_OK 46/46 · V-PROTOTYPE 304/0 · GATE_LITE_EXIT=0
            stage 447 file · 119M · sentinel .lite có
Build:      BUILD_EXIT=0 · grep -c '^e: ' = 0
Sign:       SIGNED_OK · CN=Kho Sach 2ac4328f… (apksigner RC=0 · zipalign RC=0)
V-PACK:     CRC 417/417 ALL_OK (testzip OK)
            marker V2.0.0-lite-20261119 · koreader-deploy.7z 95.4MB · core 19.8MB
            libvlc.so / libvlcjni.so / libc++_shared.so VẮNG
            3 .so TTS (onnxruntime / sherpa-onnx-c-api / ttsworker) CÓ
            classes.dex: llapp_main.lua + isNewBundle + UtteranceProgress CÓ
            bundle 447 file diff -r = 0 (trùng byte stage)
            keywords fix39: FAIL_LIMIT · "trip" sm×5+main×2 · max_chars or 440 · STOP_COOLDOWN_S
            0 .bak · 0 .wav · 0 user-data · 0 leak
Export:     sha256 khớp host ↔ .sha256 ↔ SFTP
            e68f36b690311026bba828fcea61337944996651dc09f23d06efb20ba1de2ec0
```

### 2.7.4 CÀI ĐẶT BẮT BUỘC (khác với update thường)

```
1. Gỡ app Kho Sách cũ (Settings → Apps → Uninstall)   — KHÔNG dùng "update đè"
2. Xoá tay data dir:  adb shell rm -rf /sdcard/koreader
                      (hoặc File manager xoá thư mục koreader)
   ⚠️ gỡ app KHÔNG xoá /sdcard/koreader → phải xoá tay, nếu không model cũ vẫn tốn
      storage + menu VLC cũ vẫn hiện + marker cũ còn → app tưởng bundle cũ.
3. Cài APK mới:  adb install KhoSachLite-V2.0.0-20261119.apk
```

### 2.7.5 Kiểm tra tay khi có máy

① tab ▶ "Chức năng" góc trên phải vẫn hiện (chứa "Đọc văn bản (TTS)" + "♪ Âm thanh")
② menu Giọng chỉ còn **Quang Huy (sid 2)** ③ TTS đọc được · âm thanh nền chạy · từ điển
Anh tra được ④ system TTS fail 5 lần → tự chuyển Piper (kể cả chọn "Hệ thống máy").
