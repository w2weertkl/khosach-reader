# KẾ HOẠCH — APK "Kho Sách ELITE" (bản lên Google Play)

> 2026-12-01 · Trạng thái: **E1a ✅ PASS — sắp sửa sang E1b** · Định nghĩa Elite: `elite/README.md`
> Dựng trên G1–G3 của `HANDOVER-PLAY-RELEASE.md` (G0 xong 24/11) + **kiểm lại toàn bộ yêu cầu 01/12/2026**.
> Phạm vi Elite = bản **LITE** tinh chỉnh sâu (đẹp/an toàn/hiệu quả) cho Play; FULL/LITE ngoài giữ nguyên.
> Nguyên tắc thực thi: **§8** (OpenCode tự quyết kỹ thuật · bắt buộc hỏi Admin ở 6 loại việc §8.3).

## 1. Yêu cầu CH Play — KIỂM LẠI LẠI 2026-12-01 (nguồn chính thức, đọc ngày 01/12)

| # | Yêu cầu | Hạn | Trạng thái với dự án |
|---|---|---|---|
| 1 | **targetSdk 36 (Android 16)** cho app mới **và** update | **31/08/2026** — gia hạn 01/11/2026 **đã hết** | ❌ đang **30** (`luajit-launcher/build.gradle:3`) — kém 6 cấp |
| 2 | **AAB** bắt buộc với app mới | từ 08/2021 | ❌ pipeline chỉ `assemble…`→APK (`make/android.mk:144`), không có `bundleRelease` |
| 3 | **16KB page size** (app target 35+ phải hỗ trợ trên thiết bị 64-bit) | update không hỗ trợ sẽ **không release được từ 01/02/2027** | ❌ NDK **r23c**, chưa check `.so` nào |
| 4 | **64-bit** bắt buộc | — | ✅ arm64-v8a build sẵn |
| 5 | Package mới `vn.khosach.reader` (G0) | — | ⏳ chờ làm (hiện `org.koreader.launcher`) |
| 6 | Size tải nén base module | ≤ **500MB** | ✅ LITE 159MB — còn dư |

- Nguồn: `developer.android.com/google/play/requirements/target-sdk` (cập nhật 19/11/2026),
  Play Console Help *Target API level requirements*, `developer.android.com/guide/practices/page-sizes`,
  `developer.android.com/guide/app-bundle` — **đều đọc 01/12/2026**.
- Kết luận: khảo sát 24/11 (`HANDOVER-PLAY-RELEASE.md` §3) **vẫn đúng**, chỉ bổ sung: hạn 01/11 đã qua
  (không còn đường vòng) và mốc 16KB dời tới 01/02/2027.

## 2. Thực trạng kỹ thuật — verify từ code + container 2026-12-01

| Hạng mục | Hiện tại | Nguồn |
|---|---|---|
| `compileSdk`/`targetSdk` | **30** / **30**, `minSdk` 18 | `luajit-launcher/build.gradle:2-4` |
| AGP / Gradle / Kotlin / JDK | **8.4.2** / wrapper **8.6** / 1.9.24 / 17 ✅ | `build.gradle:6`, `gradle-wrapper.properties:3` |
| NDK | **r23c** (`ndkVersion 23.2.8568313`) | `app/build.gradle:6` |
| Container build `koandroid:0.9.1-22.04` | **chỉ có** platform `android-30` + build-tools `34.0.0` + NDK r23c + cmdline-tools 11.0 — **thiếu `android-36`, build-tools 36, NDK r28** (đã `docker run` kiểm thật 01/12) | `/opt/android-sdk-linux/…` |
| Flavor CHANNEL | `fdroid` · `rocks` — `rocks` bật `IN_APP_UPDATES=true` + manifest `REQUEST_INSTALL_PACKAGES` + `DOWNLOAD_WITHOUT_NOTIFICATION` (**vi phạm Play**) | `app/build.gradle:96-100`, `app/src/rocks/AndroidManifest.xml:6-7` |
| Build mặc định | `ANDROID_FLAVOR ?= Rocks` | `make/android.mk:56` |
| Output | **chỉ APK** (`NativeActivity.apk`), ký sau bằng uber-apk-signer + `sign-apk.sh` (`CN=Kho Sach`) | `android.mk:145-146`, `deploy/sign-apk.sh` |
| Quyền rủi ro Play | `MANAGE_EXTERNAL_STORAGE`, `QUERY_ALL_PACKAGES`, `WRITE_SETTINGS`, `RECORD_AUDIO`, `usesCleartextTraffic=true`, `requestLegacyExternalStorage=true` | `app/src/main/AndroidManifest.xml:12-37` |
| **TestActivity `exported=true`** có intent `MAIN` | ⚠️ activity test lộ ra ngoài — không được lên Play | `AndroidManifest.xml:160-168` |
| `resizeableActivity="false"` + khoá xoay | API 36 **bỏ qua** chặn này trên màn lớn | `AndroidManifest.xml:43-47` |
| Size | FULL 369MB · LITE 159MB | `docs/apk-registry.md` |

**Chuỗi công cụ bắt buộc khi nhắm `compileSdk 36`** (bảng tương thích AGP chính thức, đọc 01/12):
`compileSdk 36` → **AGP ≥ 8.9.1** → **Gradle ≥ 8.11.1** → (AGP mới cảnh báo Kotlin 1.9.x → có thể phải **Kotlin 2.0.x**)
→ container phải cài **SDK Platform 36 + Build-Tools 36.x + NDK r28+**.
`targetSdk` nên **tách theo flavor**: Elite=36, FULL/LITE **giữ 30** (không phá 2 nhánh đang chạy ổn định).

## 3. Gap P0 — không sửa thì không nộp được

1. **Toolchain**: image/container mới (sdkmanager `platforms;android-36` + `build-tools;36.*` + `ndk;r28`) →
   AGP 8.4.2→8.9.1+ → Gradle 8.6→8.11.1+ → `compileSdk 36` → **smoke build lại FULL + LITE** (targetSdk chưa đổi) →
   thêm flavor `elite` (CHANNEL thứ 3) với `targetSdk 36`.
2. **AAB**: thêm `bundle<Arch>EliteRelease` vào pipeline + ký bằng **upload key**
   (Play App Signing: Play ký lại) + kiểm bằng `bundletool dump manifest … @android:targetSdkVersion` = 36.
3. **16KB**: NDK r23c→**r28+**, rebuild native `koreader/base/`; kiểm **từng `.so`**
   (`readelf -lW … | grep LOAD` align `0x4000`) gồm: lib KOReader, **`libvlc*.so` (maven 3.6.4 — chưa chắc đã aligned)**,
   **sherpa/onnx trong `deploy/native/` (prebuilt)**.
4. **Package** `vn.khosach.reader`: đổi identity → user tự migrate (gỡ + xoá `/sdcard/koreader` như quy trình FULL↔LITE);
   `versionCode` package mới bắt đầu từ 1 được.
5. **Gỡ self-update bản Play**: flavor `elite` **không** kế thừa `IN_APP_UPDATES` / `REQUEST_INSTALL_PACKAGES` /
   `DOWNLOAD_WITHOUT_NOTIFICATION` (manifest override `tools:node="remove"`).
6. **`QUERY_ALL_PACKAGES`**: gỡ khỏi elite (`tools:node="remove"`).
7. **`usesCleartextTraffic=true`** → `false` cho elite (syncbox đã https; rà nốt endpoint còn http).
8. **`TestActivity`**: `exported=false` + bỏ intent-filter trong elite.
9. **`MANAGE_EXTERNAL_STORAGE` — CHỐT LÀM SAF (quyết định #3)**: không phụ thuộc quyền All-files
   nữa → **không cần khai Play permission** (bỏ luôn rủi ro bị từ chối). Việc lớn: remap truy cập file
   (`/sdcard/koreader`, home `/sdcard/ebooks`, mọi chỗ Lua dùng đường dẫn trực tiếp) sang SAF/MediaStore
   — thành **phase E2b** (§5). Đúng nguyên tắc §8.1 nhưng là **thay đổi lớn nhất** của Elite; FULL/LITE
   GIỮ NGUYÊN cơ chế quyền hiện tại (không đụng).
10. **Size**: 159MB dưới ngưỡng 500MB — nếu sau này cắt thêm thì xem Play Asset Delivery.

## 4. Gap P1 — có trước khi submit

- [x] **Play App Signing** → **CHỐT keystore RIÊNG cho Elite** (quyết định #4, 01/12); khi tạo key:
      backup 2 nơi (local + SFTP), password `chmod 600`, **ghi rõ ai giữ custody** (mất key = mất app).
- [ ] **Data safety form + URL chính sách quyền riêng tư** (INTERNET · mic voiceinput · sync server
      `synccbox…workers.dev` · Gemini API trong `my_ai`) — domain `koreader.mdsboox.shop` đã có.
- [x] **Gemini key** → **ĐÃ RÀ 02/12 — KHÔNG có key trong APK**: `ai_config.lua` (có stage) mặc định
      `api_key=""` (`ai_config.lua:27`) · key thật do user nhập qua UI và lưu ở `settings.lua` — file
      **KHÔNG BAO GIỜ** stage (rule `stage-apk.sh:6` + SAFETY check dòng 176 chặn) → không rủi ro
      quét/lạm dụng key nhúng. **Đóng gap.**
- [x] **minSdk bản Elite** → **CHỐT 24** (Android 7.0, quyết định #2 01/12) — chỉ Elite; FULL/LITE giữ 18.
- [ ] **TTS foreground service + wake lock** (việc đang mở): target 34+ bắt buộc khai `foregroundServiceType`.
- [ ] **Behavior API 36 phải test thật**: edge-to-edge **ép buộc** (không opt-out) → kiểm UI e-ink Tab8C,
      predictive back, bỏ chặn resize/orientation trên màn lớn.
- [ ] **⚠️ BẮT BUỘC qua 1 thiết bị Android 14+ trước khi coi E5.1 PASS** (bài học 03/12: Tab8C =
      Android 11 → không enforce `RECEIVER_*`; A54 Android 14+ crash ngay `MainActivity.kt:148` →
      debug `elite/HANDOVER-DEBUG-RECEIVER-20261203.md`). Ghi nhận: test Tab8C trước không isolate.
- [x] **Video ngoài tree → CHỐT 03/12: spike root, fallback (b)** — xem §5 hàng "QUYẾT ĐỊNH VIDEO"
      (spike `OPEN_DOCUMENT_TREE` chọn `/storage/emulated/0` được không; không được → default VLC sang
      `/sdcard/ebooks`). Thuộc E5.1.
- [ ] Content rating · listing (adaptive icon, feature graphic, mô tả) · **closed test ≥14 ngày**
      (tài khoản mới; kiểm lại số tester yêu cầu khi mở Console) · tài khoản $25.

## 5. Lộ trình (E0 ✅ → E6)

| Phà | Việc | Cổng |
|---|---|---|
| **E0 ✅ 01/12** | Định nghĩa Elite · thư mục `elite/` · plan này · kiểm lại yêu cầu CH Play | — |
| **E1 Toolchain** | Image container mới (SDK36+BT36 — **NDK r28 để E4**, quyết định #5) → AGP 8.9.1 → Gradle 8.11.1 → `compileSdk 36` + `minSdk 24` (chỉ elite) → **build lại FULL+LITE smoke** → flavor `elite` target 36 | `verify --full` 2 nhánh + `build-apk.sh full|lite` PASS như cũ |
| **E2 Chính sách** | Gỡ self-update/`QUERY_ALL_PACKAGES`/TestActivity/cleartext theo flavor elite · package `vn.khosach.reader` · rà Gemini key | `verify --full` + đọc merged manifest elite |
| **E2b SAF/MediaStore** ★ | **Quyết định #3 (làm ngay)**: remap truyập file trực tiếp (`/sdcard/koreader`, home `/sdcard/ebooks`, đường dẫn Lua) sang SAF/MediaStore cho elite — **việc lớn nhất đợt này**; FULL/LITE giữ nguyên cơ chế cũ. Bắt đầu bằng **khảo sát các điểm đụng file** rồi chọn phương án đơn giản nhất (§8.4) | elite cài được + đọc sách mở file bình thường **không cần quyền All-files**; FULL/LITE không đổi |
| **E3 AAB** | `bundle…EliteRelease` + ký **upload key mới (keystore riêng)** + `bundletool` verify 36/64-bit/16KB | AAB mở được, targetSdk=36 |
| **E4 16KB** | Rebuild native + check từng `.so` — **baseline đo 03/12: 6/11 FAIL** (base×4 + launcher + ttsworker) · **libvlc/sherpa/onnx ĐÃ aligned, không đụng** | 0 `.so` align < 0x4000 |
| **E5 Test máy + tinh chỉnh** | **E5.1** test gate §8.5 trên Tab8C/A54 (đọc sách · AI · TTS · FTP · video · edge-to-edge · hồi quy FULL/LITE) → **E5.2** OpenCode đề xuất tinh chỉnh, Admin chọn (quyết #6) | gate §8.5 toàn bộ PASS (test thật, không suy đoán) |
| — **CHECKLIST TEST TAY** | **`elite/E5-TEST-TAY-20261203.md`** — 3 nhóm cho Admin (Tab8C 7' chức năng+AI+TTS+FTP+video · **Máy phụ 5' cài mới tinh + SPIKE ROOT video** · InkPalm 5 3' arm32) — bám playbook ADB-TEST V3.10, báo gộp 1 lần, agent canh log song song | Kết quả → `elite/E5-KETQUA-<date>.md` đối chiếu §8.5 |
| — **⚠️ E5.1 vấp crash 03/12** | **Tab8C: PASS** (toàn bộ chức năng + sync download sách PASS) · **A54: CRASH ngay mở app** — `SecurityException: RECEIVER_EXPORTED/NOT_EXPORTED` tại `MainActivity.kt:148` (target 36 + Android 14+). Nguyên nhân code đã xác minh; **Tab8C Android 11 không thể gặp lỗi này**; test Tab8C trước không isolate (2 app) — ghi nhận | **Debug: `elite/HANDOVER-DEBUG-RECEIVER-20261203.md`** (tự chứa: stack thật · 3 chỗ registerReceiver · nghi phạm `DOWNLOAD_COMPLETE` · phương án A/B · gate G1–G4 gồm smoke **Android 14+**) |
| — **✅ DEBUG RECEIVER + E5.3 03/12** | Sửa `MainActivity.kt:148` (`RECEIVER_EXPORTED` + gate API 33) · xác minh `DOWNLOAD_COMPLETE` **không** protected bằng framework A54 (1446 protected-broadcast) · **E5.3**: SAF chuyển sang **copy cache** (CRE Android 16 không đọc symlink `/proc/self/fd/N`) + **chặn JNI ở fork child** (abort ART `FindStackTop`), marker `V3.0.4-elite-20261203` · `verify --full` exit 0 ×3 + build 3/3 PASS · **A54 Android 16: mở app KHÔNG crash, mở EPUB 0.103s / PDF 0.143s**, fork child không abort, **G4 event power/download PASS**, **G3 FULL final PASS** (0.377s). **Còn tồn**: download ghi vào SAF tree (bridge ghi) + self-update dialog → E5.4, không chặn đọc sách | **`elite/DEBUG-KETQUA-20261203.md`** · APK `KhoSachElite-V3.0.4-elite-debug-20261203.apk` (sha `bfc5fe6a…`) |
| — **✅ PHIẾU E5.4 03/12** | **SAF write** (`safWriteFile/safMkdir/safDelete` + syncbox `ensure_dir/copy_file/unique_path`) · **OTA guard** (elite bỏ `DOWNLOAD_COMPLETE` + patch `2-06`) · **syncbox**: `ebooks_dir` elite mặc định tree/home_dir, `do_accept` lưu vào thư viện (không còn `books-inbox`) · self-test bridge `mkdir/write/seen/del=1` · marker `V3.0.7-elite-20261203`; **Admin test Lenovo + Samsung: tải Trang tổng → `/sdcard/ebooks` PASS**; V3.0.7 thêm refresh/đưa FileManager về thư viện (tránh nhầm với thư mục `syncbox` của app) | **`elite/E54-KETQUA-20261203.md`** · APK `KhoSachElite-V3.0.7-elite-debug-20261203.apk` (sha `31708cc7…`) |
| — **✅ PHIẾU E5.5 03/12** | **Dựng sẵn skeleton thư mục** sau cài: `ai-notes`, `notes`, `pagestrokes`, `syncbox/{tmp,pending}` — **A: nội bộ app**, **cả 3 nhánh**, **giữ `books-inbox`**. Patch `1-02-bootstrap-dirs.lua`; marker FULL `V1.3.80` (480) · LITE `V2.0.55` (465) · ELITE `V3.0.8` (467); `verify --full` exit 0 ×3 + build 3/3 PASS + `check-docs --hash` exit 0; **chờ Admin wipe/cài test mục 3 phiếu** | **`elite/E55-KETQUA-20261203.md`** · APK debug Elite `KhoSachElite-V3.0.8-elite-debug-20261203.apk` |
| — **✅ E6a 03/12** | **Fix "thư mục ban đầu của KOReader biến mất" + syncbox liệt kê tree qua SAF** (3 lỗi verify `file:dòng`): `sb_util.list_entries/list_dir/tree_root/in_tree` (trong tree → `safListDir`, ngoài → lfs) · `_ebooks_scan`/`_find_books_dir` dùng `list_entries` · `ebooks_dir()` **không fallback thư mục ma** trong sandbox · `2-05` bước 8 hook `getDefaultDir` + `showFiles` → tree root (tự chữa `lastdir`) · chuẩn hoá root/home bỏ `/` cuối. Marker FULL `V1.3.81` (480) · LITE `V2.0.56` (465) · ELITE `V3.0.9` (467); `verify --full` **exit 0 ×3** + build **3/3 PASS** + `check-docs --hash` exit 0 · **test A54 PASS** (FM "Thư mục chính" đủ 6 sách · `Patching failed`=0 · giả lập `lastdir`=cache → FM vẫn mở thư viện, thoát app `lastdir` tự về tree). **Chưa test**: sync LÊN thật (cần nhóm + Lenovo) · luồng `content://` từ file manager ngoài | **`elite/E6A-KETQUA-20261203.md`** · APK `KhoSachElite-V3.0.9-elite-e6a-debug-20261203.apk` (sha `b086b010…`) |
| — **VIDEO (Admin chốt 03/12)** | **Spike trước**: Android có cho `ACTION_OPEN_DOCUMENT_TREE` chọn `/storage/emulated/0` (root) không? **Được** → hướng dẫn user chọn root khi setup tree (video/Download hoạt động, `VideoPlayerActivity.kt:539` + default `main.lua:210` giữ nguyên) · **Không được** → **fallback (b)**: đổi default VLC `Download`→`/sdcard/ebooks` + hướng dẫn để video cùng thư mục sách. **Không đụng FULL/LITE** | Spike có bằng chứng + video chạy thật trên máy |
| — **✅ LOGO CHUẨN 14/12** | Admin chốt `finallogo` (SFTP backup) làm logo chuẩn → copy vào `deploy/logo.png` (PNG 512, pixel IDENTICAL, backup `.bak-20261214`) · **bump marker 3 nhánh** `V1.3.139-logo-20261214` / `V2.0.114-lite-logo-20261214` / `V3.0.74-elite-logo-20261214` + `verify-lite.lua` 3 assert (backup `.bak-20261214`) · **P1 mới: crash sync sách số lượng lớn** (báo cáo người dùng) + kế hoạch test 2 máy + rà tồn đọng → **`elite/KEHOACH-TIEP-THEO-20261214.md`** | logo splash đổi thật · gate verify exit 0 |
| **E6 Console** | Account · signing · data safety · rating · listing · closed test ≥14 ngày → production | Play Console duyệt |

Mỗi phà: **snapshot trước** (quy tắc AGENTS §4) → sửa → `stage` → `verify --full` exit 0 → build → test máy.

### 5.1. Chi tiết từng pha (thứ tự: E1a → E1b → E2 → E2b → E3 → E4 → E5 → E6)

> **Chỉ 2 điểm DỪNG hỏi Admin trong toàn bộ lộ trình** (§8.3): **E2b.2** (kiến trúc SAF — ảnh hưởng dữ liệu người dùng) ·
> **E3.1** (xác nhận custody khi tạo keystore). Còn lại tự quyết §8.2, làm theo §8.4.

**E1a — Container có SDK 36** ✅ **PASS 01/12** *(tự quyết — bàn giao `elite/E1a-KETQUA-20261201.md`)*
- Repo **không có Dockerfile** của image `koreader/koandroid:0.9.1-22.04` (image pull sẵn, kiểm 01/12) →
  tự quyết: build **image phụ** `khosach-android:0.1` (`FROM koreader/koandroid:0.9.1-22.04` +
  `sdkmanager "platforms;android-36" "build-tools;36.0.0"`), đổi tag image trong `build-apk.sh` +
  `sign-apk.sh`. **Giữ NDK r23c** (r28 để E4 — quyết #5).
- Snapshot → sửa 2 script → gate: `sdkmanager --list_installed` có android-36 + BT 36 ·
  `build-apk.sh full|lite` **PASS** · `verify --full` exit 0.
- **Kết quả**: image `khosach-android:0.1` (4.03GB, có android-36 + BT 36.0.0, giữ r23c/BT34/uber-apk-signer)
  · Dockerfile `deploy/docker/khosach-android-0.1.Dockerfile` · đổi tag ở `build-apk.sh` + `sign-apk.sh`
  (hết chỗ nào dùng tag cũ) · build full **PASS** (352MB) + lite **PASS** (152MB) · `verify --full`
  **exit 0** (`V-PROTOTYPE 370`, `CHECK_DOCS_OK`) · `sign-apk.sh` **SIGNED_OK** `CN=Kho Sach` ·
  marker **không bump** · snapshot `reader-elite-e1a-20261201` (sha `764caafb…`) đã SFTP.
  *Còn tồn không chặn*: warning `cd /home/ko` khi ký (cơ chế image cũ, exit vẫn 0) · 2 APK test
  `*-e1a-*.apk` còn trong `koreader/` (PM giữ/xoá sau).

**E1b — AGP 8.9.1 + Gradle 8.11.1 + compileSdk 36** ✅ **PASS 02/12** *(tự quyết — bàn giao `elite/E1b-KETQUA-20261201.md`)*
- `luajit-launcher/build.gradle`: AGP `8.4.2→8.9.1`, `compileSdk 30→36`; `gradle-wrapper.properties`
  `8.6→8.11.1`. **Giữ targetSdk 30 · minSdk 18 · NDK r23c · Kotlin 1.9.24** (AGP không chặn → không nâng).
- Snapshot → sửa → gate: **FULL/LITE build PASS + smoke 1 máy chạy y hệt trước** · `verify --full`
  2 nhánh exit 0.
- **Kết quả**: 2 lần build FAIL đầu (AGP 8.9.1 đòi build-tools 35, image không có + `/opt` không ghi
  được) → **fix trong phạm vi**: ghim `buildToolsVersion '36.0.0'` (đã có trong image; **đừng gỡ** —
  có ghi `docs/kinh-nghiem-build-apk.md`) → build full **PASS** 352MB + lite **PASS** 152MB (0 `^e: `) ·
  `verify --full` **exit 0 cả 2 nhánh** (LITE 53/0 · FULL 46/0 · V-PROTOTYPE 370 · CHECK_DOCS_OK) ·
  **smoke Tab8C** (`9E0C3DC4`): uninstall→install→mở sách bìa đúng, **`Patching failed`=0** ·
  marker **không bump** · snapshot `reader-elite-e1b-20261201` sha `caf8859a…` đã SFTP.
  *Còn tồn*: máy Tab8C đang ở **bản test e1b** · APK test `*-e1b-*` chờ PM · build LITE đè tên FULL
  (lần sau `mv` ngay) · NDK r28/16KB dành cho E4.

**E2.1 — Flavor `elite`** ✅ **PASS 02/12** *(identity đã chốt #1, #2 — bàn giao `elite/E2-KETQUA-20261202.md`)*
- `app/build.gradle`: flavor `elite` (CHANNEL thứ 3) — `applicationId "vn.khosach.reader"` · override
  `targetSdkVersion 36` · `minSdkVersion 24` · tắt `IN_APP_UPDATES`; `make/android.mk` nhận
  `ANDROID_FLAVOR=Elite` (build `assemble<Arch>EliteRelease`).
- Snapshot → gate: build Elite **PASS**, output tên `KhoSachElite-…` · **FULL/LITE variant không đổi**.
- **Kết quả**: build 3/3 PASS (full 352MB · lite 152MB · **elite 180MB**) · APK thật kiểm bằng `aapt2`:
  `vn.khosach.reader` · minSdk **24** · targetSdk **36** · compileSdk 36 · manifest rocks diff **0 dòng** ·
  marker FULL/LITE không bump · snapshot `reader-elite-e2-20261202` sha `23985f08…` đã SFTP.

**E2.2 — Manifest + stage + pipeline cho elite** ✅ **PASS 02/12** *(cùng file kết quả E2)*
- Manifest nguồn `app/src/elite/AndroidManifest.xml`: gỡ `QUERY_ALL_PACKAGES` ·
  `usesCleartextTraffic=false` · `TestActivity exported=false` (bỏ intent MAIN) · bỏ
  `requestLegacyExternalStorage` · giữ `RECORD_AUDIO` (voiceinput — sẽ khai data safety) · rà
  `WRITE_SETTINGS` còn dùng **thật** không (bằng chứng trong code — tự quyết).
- `stage-apk.sh` thêm nhánh **`ELITE=1`**: nội dung **gốc LITE** + marker **`V?-…-elite-…`** (đầu
  `V3` cho nhất quán V1/V2) · `verify-lite.lua` nhận nhánh elite · `check-docs.sh` thêm nhánh marker
  elite (grep + case) + STATE nhắc marker elite · `build-apk.sh` thêm mode `elite`.
- Gate: **merged manifest FULL/LITE không đổi 1 byte** (so sánh trước/sau) · stage 3 nhánh →
  `verify --full` exit 0 từng nhánh · build 3 variant PASS.
- **Kết quả**: đủ 6 gate a–f PASS — verify 3 nhánh (FULL 46/0 · LITE 53/0 · **ELITE 53/0 `ELITE_VERIFY_OK`**)
  · build 3/3 `BUILD_RESULT=PASS` 0 `^e: ` · merged manifest rocks **sha giống nhau `b7be38b1…`, diff 0 dòng** ·
  `WRITE_SETTINGS` **GIỮ** (bằng chứng: `MainActivity.kt:704` · `Timeout.kt:134` · `lights/*Controller`) ·
  0 chỗ hard-code package vỡ (`TtsHelper` theo `namespace` không đổi, FileProvider `${applicationId}` tự thích nghi).
  *Còn tồn*: elite **chưa cài/test máy** (VLC, edge-to-edge → E5.1) · label APK vẫn "KOReader" (branding E5/E6).

**E2b.1 — Khảo sát điểm đụng file (survey, CHƯA code)** ✅ **XONG 02/12** *(tự quyết — `elite/E2b1-KHAOSAT-FILE-20261201.md`)*
- Bảng liệt kê: `Assets.kt` (extract → `/sdcard/koreader`) · `MainActivity.kt` (luồng quyền/appops) ·
  Lua `lfs` (mở/ghi) · `home_dir=/sdcard/ebooks` · data dict/tts/asr · settings · syncbox scan —
  phân loại từng điểm: **data app / data người dùng / thư mục người dùng chọn**.
- **Kết quả: 83 điểm** (data người dùng 36 · thư mục chọn 21 · data app 9 · file từ app khác 6 ·
  quyền 7 · khác 3); độ khó: **Dễ 14 · Trung bình 36 · Khó 22**. 2 **shock**: sidecar `<sách>.sdr` ghi
  **bên cạnh sách** (upstream có sẵn mode `"hash"` gom về datadir, **chưa bật** — đòn bẩy lớn) ·
  `KO_HOME` đổi datadir không sửa core nhưng phải set ở asset `android.lua` (set trong patch = quá muộn).
  KOReader **không có sẵn SAF tree** (0 `takePersistableUriPermission`/`DocumentFile`); `content://`
  đã có pattern copy-into-app-dir sẵn. → 3 phương án P1/P2/P3 nộp **E2b.2**.

**E2b.2 — ⛔ DỪNG: trình Admin kiến trúc SAF** ✅ **CHỐT 02/12** *(§8.3 — ảnh hưởng dữ liệu người dùng)*
- Trình 2–4 phương án đúng format (vấn đề → phương án → đề xuất → rủi ro): data app đặt ở đâu
  (`getExternalFilesDir` vs giữ `/sdcard/koreader` bằng tree SAF) · home sách chọn qua SAF tree hay
  `Download`/MediaStore · có cần cơ chế mở file cũ không. **Không code trước khi chốt.**
- **LỜI CHỐT CỦA ADMIN**: **P2 — SÁCH KHÔNG COPY**. Datadir → app sandbox (`KO_HOME` →
  `getExternalFilesDir`, bắt buộc vì bỏ All-files) · **home sách giữ nguyên `/sdcard/ebooks`** (đường
  dẫn thật), duyệt như hiện tại, **không import/copy** — user chọn P2 dù khảo sát đánh giá **Cao/Cao**
  (~21 điểm Khó: `lfs.dir`/`io.open`/`os.rename` không hiểu URI → phải viết lớp chuyển đổi
  path↔DocumentFile/fd cho elite). UX import 3 bước (multi-select) đã trình bày nhưng Admin ưu tiên
  thư viện lớn để nguyên tại chỗ. *Từ chối*: P1 (copy vào app dir) · MediaStore (không trả path thật).

**E2b.3a — datadir → app sandbox** ✅ **PASS 02/12** *(bàn giao `elite/E2b3a-KETQUA-20261202.md`)*
- Đã làm: set `KO_HOME` gate `flavor=="elite"` ở `luajit-launcher/assets/android.lua:2792-2813`
  (TRƯỚC `userpatch`→`datastorage`, `core frontend đổi 0 dòng`) · nguồn datadir duy nhất
  `MainApp.kt:45 datadir()` (elite → `getExternalFilesDir(null)/koreader`) · `Assets.kt` +
  `MainActivity.kt`/`LuaInterface` bridge · sửa 2 hard-code `tts_piper.lua:31` + `asr.lua:27` ·
  **giữ nguyên** `MANAGE_EXTERNAL_STORAGE` + luồng quyền (E2b.4 gỡ).
- Gate: verify **3/3 exit 0** (FULL 478/46 · LITE 463/53 · ELITE 464/53 `ELITE_VERIFY_OK`, V-PROTOTYPE
  370, CHECK_DOCS_OK) · build **3/3 PASS** 0 `^e: ` · **smoke Tab8C PASS**: bundle 485 file extract vào
  sandbox → log `KO_HOME=/storage/emulated/0/Android/data/vn.khosach.reader/files/koreader` ·
  `Patching failed`=0 · **mở được sách `/sdcard/ebooks`** (0.739s) · chứng minh elite chỉ ghi vào sandbox
  (syncbox 2 app ghi 2 chỗ, bằng chứng trong file kết quả) · stage cuối FULL · snapshot
  `reader-elite-e2b3a-20261202` sha `a6c93002…` đã SFTP. *Tồn*: FULL/LITE **chưa smoke lại máy**
  (không được PASS suy đoán) · `dumpLogcat`+`coverimage` còn hard-code (edge case).

**E2b.3b — SAF tree home sách (KHÔNG copy)** ☐ *— CHƯA LÀM, việc lớn nhất dự án*: home sách
`/sdcard/ebooks` qua **SAF tree persistable + lớp chuyển đổi path↔URI KHÔNG copy** (~21 điểm Khó —
việc lớn nhất dự án; gồm cả `document_metadata_folder="hash"` để sidecar gom về datadir) · **E2b.4** =
gỡ quyền + gate.
➡️ **PHIẾU GIAO VIỆC CHI TIẾT: `elite/PHIEU-E2b3b-SAF-TREE-20261202.md`** (tự chứa — 7 choke point đã
verify `file:dòng` · kỹ thuật fd-trick `/proc/self/fd` · spike Bước 1 bắt buộc · 7 bước + gate · rủi ro
video/syncbox · điểm dừng §8.3).

**E2b.4 — Gate SAF** ✅ **PASS 02/12** *(bàn giao `elite/E2b4-KETQUA-20261202.md`)*
- Elite **không còn `MANAGE_EXTERNAL_STORAGE`** (manifest elite `tools:node="remove"`; APK thật kiểm
  `aapt2 dump permissions`). Gỡ chuỗi chặn ở Java: `hasRequiredPermissions()=true` cho elite
  (`jni/main.c:92` break) · bỏ dialog/chờ quyền (`MainActivity` onCreate/onResume/extractAssets) ·
  tree picker elite **bỏ điều kiện** `hasMandatoryPermissions()` (trước đó luôn false → picker kẹt).
  **FULL/LITE 0 đổi** (manifest diff 0 + verify/build xanh).
- Gate: verify 3 nhánh exit 0 · build 3/3 PASS · **smoke deny cold-boot** (quyền bị thu hồi khi cài đè:
  boot 330/346ms, `extractAssets` ngay, `safListDir ok len=2685`, mở sách 0.134s, `Patching failed`=0) ·
  **smoke FULL/LITE TTS**: menu mở + engine load, **Piper phát thật** (`MediaPlayer state:started`,
  `tts: page+ 5→6`) cả 2 nhánh.
- Còn tồn: chưa test **cài mới tinh** (uninstall xoá highlight trong app sandbox → để E5.1 máy phụ) ·
  video ngoài tree chờ Admin quyết.

**E3 — AAB + keystore elite** ✅ **XONG 03/12**
- **E3.1 ✅ XONG 02/12** — tạo `deploy/keystore/elite.keystore` (PKCS12, RSA 2048, validity 10.000 ngày,
  alias `elite`, **CN=Kho Sach Elite** — Admin chốt) + `elite.pass` (`chmod 600` cả 2). **Custody: Admin
  là người giữ bản backup cuối** (chốt 02/12) — backup đã 2 nơi: local `deploy/keystore/` + SFTP
  `backup/koreader/` (sha256 khớp: keystore `fef51c39face…`, pass `7ee5efb17084…`). Key này = **upload
  key** cho Play App Signing. Lưu ý image build chạy user `ko` → tạo key phải `docker run --user host`.
- **E3.2 ✅ XONG 03/12** — `deploy/build-aab.sh` (stage ELITE → native arm64 + arm → gộp libs
  `armeabi-v7a` → `make bundle-aab` → **jarsigner** bằng `elite.keystore`) + flavor `universal`
  (`abiFilters` 2 loại, versionCode 122625) + target `bundle-aab` (`PHONY` bắt buộc) ·
  bundletool **1.18.3** tại `/data/reader-cache/tools/` (sha `a099cfa1…`).
  **Kết quả**: AAB **233.295.195 B** sha `e8289f9a…` · `jar verified` · cert `CN=Kho Sach Elite` ·
  bundletool = `vn.khosach.reader` min **24** target **36** · **11 `.so` arm64 + 11 `.so` arm32** ·
  regression verify ×3 + build 3/3 xanh · **smoke Tab8C**: cài từ AAB (gỡ bản debug, backup 32 file dữ
  liệu trước) → picker SAF hiện (cài mới tinh) → grant → mở sách 0.370s → **trang 4/320 + highlight còn**
  → `Patching failed`=0. Bàn giao **`elite/E32-KETQUA-20261203.md`**.
- Gate: `bundletool dump manifest` → **targetSdk 36 + package `vn.khosach.reader`** · AAB cài được
  (`bundletool install-apks`) 1 máy · FULL/LITE APK không đổi. ✅ **ĐỦ 3/3.**

**E4 — 16KB page size** ✅ **PASS 03/12** *(quyết #5 — hoá ra KHÔNG cần NDK r28)*
- **Đã làm (phương án B — KHÔNG nâng NDK)**: `LDFLAGS += -Wl,-z,max-page-size=16384` trong
  `koreader/base/Makefile.defs` (chỉ `ifdef ANDROID`; phủ 5 lib base + **`libluajit-launcher.so`** —
  hoá ra lib này build trong `base/cmake`, không phải gradle) + flag tương tự trong
  `deploy/native/build-ttsworker.sh` (rebuild 2 ABI prebuilt). Spike `libttsworker` PASS ngay → không
  cần `khosach-android:0.2`/NDK r28.
- **Kết quả**: **arm64 0/11 FAIL** (trước 6/11) trên APK full/lite/elite **và** AAB **và** 6 lib đã
  extract trên Tab8C · arm32 10/11 (còn `libc++_shared` của AAR VLC — Play chỉ bắt buộc 64-bit) ·
  không đụng VLC/sherpa/onnx/`useLegacyPackaging` · AAB E4 233.335.946 B sha `2fb27dee…` (`jar verified`,
  `CN=Kho Sach Elite`) · smoke ELITE (cài `install -r` bản AAB, giữ dữ liệu) + FULL sideload OK.
  Bàn giao **`elite/E4-KETQUA-20261203.md`**.

**E5 — Test máy thật + tinh chỉnh** ☐

**E5 — Test máy thật + tinh chỉnh** ☐
- **E5.1 Test gate §8.5** (cần máy Tab8C + A54, adb): cài Elite → đọc sách · AI · TTS · FTP · video ·
  edge-to-edge/predictive back API 36 · **hồi quy FULL/LITE** (chạy như trước). Ghi PASS/FAIL từng mục.
- **E5.2 Tinh chỉnh** (quyết #6): tôi đề xuất danh sách ứng viên từ khảo sát → **Admin chọn** → làm
  từng mục, gate sau mỗi mục.

**E6 — Play Console** ☐ *(phần lớn Admin thao tác, tôi soạn nội dung)*
- Account $25 · App signing (upload key = keystore E3.1) · **Data safety form** (tôi soạn từ bảng quyền
  thật) · privacy policy URL `koreader.mdsboox.shop` · content rating · listing (icon/feature graphic/
  mô tả — tôi soạn) · **closed test ≥14 ngày** → production.
- Gate: Console duyệt · không lỗi nghiêm trọng (§8.5).

## 6. Quyết định — **ĐÃ CHỐT 2026-12-01** (hết chờ duyệt)

> Trình bày theo §8.3 (vấn đề → phương án → đề xuất → rủi ro) ngày 01/12 — Admin đã chọn:

| # | Quyết định | **LỜI CHỐT** | Hệ quả |
|---|---|---|---|
| 1 | Package | **`vn.khosach.reader`** (giữ G0) | App Play độc lập, versionCode từ 1; FULL/LITE giữ `org.koreader.launcher` |
| 2 | minSdk Elite | **24 (Android 7.0)** | Chỉ bản Elite; FULL/LITE vẫn 18. Mở dependency AndroidX mới cho compileSdk 36 |
| 3 | `MANAGE_EXTERNAL_STORAGE` | **B — làm SAF/MediaStore NGAY từ đầu** | **Không khai Play permission** → không rủi ro từ chối; thành **phase E2b** (xem §5) — việc lớn nhất đợt này |
| 4 | Upload key | **Tạo keystore RIÊNG cho Elite** | Tách khỏi `khosach.keystore` sideload; custody: backup 2 nơi (local + SFTP), password `chmod 600`, **ghi rõ người giữ** khi tạo |
| 5 | Thời điểm NDK r28 | **Tách 2 nấc: E1 (giữ r23c) → E4 (r28 + 16KB)** | Mỗi vòng 1 biến; smoke FULL/LITE sau E1 |
| 6 | Tinh chỉnh E5 | **OpenCode đề xuất sau khi E1–E4 xong, Admin chọn** | Không quyết vội khi chưa có build Elite |

## 7. Rủi ro lớn nhất

1. AGP/Gradle/NDK bump **phá build FULL/LITE** đang ổn định → E1 phải smoke cả 2 nhánh ngay sau mỗi nấc,
   và **không đổi targetSdk** cho FULL/LITE.
2. Edge-to-edge API 36 **vỡ UI e-ink** (Tab8C) → test thật trước khi đóng E1.
3. **SAF (E2b, quyết định #3)** — rủi ro lớn nhất còn lại: remap đường dẫn file trực tiếp của Lua
   (`/sdcard/koreader`, home `/sdcard/ebooks`, mọi chỗ dùng `lfs`) → **nguy cơ vỡ đọc sách/mở file**.
   Giảm bằng: khảo sát kỹ điểm đụng file trước (§8.4), chọn phương án đơn giản nhất, **chỉ elite đổi —
   FULL/LITE giữ nguyên**, test đọc sách mở file thật trước khi đóng E2b.
4. Native rebuild bằng NDK mới vỡ lib cũ → check từng lib, giữ khả năng build r23c cho sideload nếu cần.
5. `libvlc`/sherpa prebuilt `.so` không 16KB → phải upgrade/rebuild bên thứ ba.

## 8. BỔ SUNG — NGUYÊN TẮC THỰC THI ELITE

> Duyệt cùng plan này (2026-12-01). Nguyên tắc chi phối **cách** làm các phà E1–E6 (gồm E2b), không đổi phạm vi.

### 8.1. Nguyên tắc chung

- Ưu tiên giải pháp đơn giản, ít thay đổi, ít rủi ro.
- Không overengineering, không mở rộng phạm vi ngoài mục tiêu Google Play.
- Bảo vệ tuyệt đối hoạt động hiện tại của FULL/LITE.
- Elite là flavor độc lập, không làm thay đổi cấu hình hai bản hiện tại.
- Ưu tiên tận dụng code và công cụ sẵn có.

### 8.2. Quyền tự quyết của OpenCode

OpenCode được tự khảo sát, đánh giá và quyết định phương án phù hợp đối với:

- AGP, Gradle, SDK và cấu hình build.
- Dependency và thư viện native.
- Cách xử lý manifest và permission.
- Phương án hỗ trợ 16KB.
- Pipeline APK/AAB.
- Test, sửa lỗi và tối ưu build.

Không cần hỏi Admin đối với các quyết định kỹ thuật thông thường nếu có thể kiểm chứng bằng build và test thực tế.

### 8.3. Những trường hợp bắt buộc hỏi Admin

Chỉ dừng và báo cáo khi gặp:

- Thay đổi package name hoặc application identity.
- Thay đổi kiến trúc lưu trữ dữ liệu, SAF hoặc quyền truy cập file.
- Quyết định ảnh hưởng đến khả năng tương thích dữ liệu người dùng.
- Upload key, signing và bảo mật.
- Thay đổi lớn có nguy cơ phá vỡ FULL/LITE.
- Không thể giải quyết vấn đề an toàn bằng phương án ít rủi ro.

Khi hỏi Admin, chỉ trình bày:
1. Vấn đề.
2. Các phương án khả thi.
3. Phương án đề xuất.
4. Rủi ro và ảnh hưởng.

Không tự thực hiện quyết định đang chờ duyệt.

### 8.4. Quy trình thực hiện

Mỗi giai đoạn:

1. Khảo sát code và trạng thái thực tế.
2. Chọn phương án đơn giản nhất.
3. Snapshot trước khi sửa.
4. Thực hiện thay đổi nhỏ, có thể kiểm tra.
5. Chạy verify và build.
6. Test chức năng liên quan.
7. Ghi kết quả PASS/FAIL và vấn đề còn tồn tại.

Nếu thất bại, tự phân tích và thử phương án sửa lỗi trong phạm vi an toàn. Không lặp lại những lần sửa không có bằng chứng.

### 8.5. Gate bắt buộc

- FULL/LITE build và hoạt động như trước.
- Elite targetSdk 36.
- Manifest không chứa quyền hoặc thành phần không cần thiết.
- AAB build và cài đặt thành công.
- Tất cả thư viện native đáp ứng 16KB.
- Các chức năng đọc sách, AI, TTS, FTP và video hoạt động.
- Không có lỗi nghiêm trọng trước khi submit Google Play.

Không PASS bằng suy đoán. Phải có kết quả kiểm tra thực tế.

### 8.6. Phạm vi ưu tiên

Ưu tiên theo thứ tự:

1. Đảm bảo FULL/LITE không bị ảnh hưởng.
2. Hoàn thành toolchain và build.
3. Hoàn thành chính sách Android/Google Play.
4. Hoàn thành 16KB và AAB.
5. Kiểm thử thiết bị thực tế.
6. Tinh chỉnh giao diện Elite nếu cần thiết.

Không tự ý bổ sung tính năng mới.

**Nguyên tắc cuối:** OpenCode chủ động giải quyết 80–90% công việc kỹ thuật thông thường. Admin chỉ tham gia khi có quyết định kiến trúc, dữ liệu, bảo mật hoặc rủi ro lớn.

## 9. Tài liệu liên quan

- Định nghĩa + quy tắc tách bạch: `elite/README.md` · Gap tổng hợp (G0): `HANDOVER-PLAY-RELEASE.md`.
- Trạng thái dự án: `STATE.md` · APK: `docs/apk-registry.md` · Build: `docs/kinh-nghiem-build-apk.md`.
