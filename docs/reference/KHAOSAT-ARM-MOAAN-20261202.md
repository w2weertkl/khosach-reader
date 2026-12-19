# KHẢO SÁT — Build KOReader ARM 32-bit (`armeabi-v7a`) cho máy Moaan

> Ngày: **2026-12-02** · Người khảo sát: agent · Trạng thái: **KHẢO SÁT XONG — CHƯA BUILD**
> Đã chuẩn bị (an toàn, không đụng trạng thái chung): kill 2 build arm64 kẹt 5 ngày · tạo
> `koreader/build-arm` + `install-arm` · đặt sherpa/onnx **armeabi-v7a** vào `deploy/native/armeabi-v7a/`.
> **Đang chờ đợt ELITE kết thúc** (bundle đang stage = ELITE 02/12) rồi mới stage LITE + build P0.
> Bối cảnh: người dùng máy **Moaan** báo **không cài được APK hiện tại** của ta.
> Mọi kết luận dưới đây kiểm bằng file thật trong repo (APK, gradle, `make/android.mk`, NDK trong
> image `khosach-android:0.1`) + máy thật đang cắm (`9E0C3DC4` = Boox Tab8C) + tài liệu hãng/bên thứ ba.

---

## 0. TL;DR — chốt nhanh

| Câu hỏi | Kết luận |
|---|---|
| Vì sao không cài được? | **APK của ta chỉ có `lib/arm64-v8a`**. Moaan **InkPalm 5 / Mini 阅** dùng **Allwinner B300, 4× Cortex-A7 (32-bit)**, Android **8.1** → Android từ chối cài: `INSTALL_FAILED_NO_MATCHING_ABIS`. |
| Có phải "port" KOReader sang ARM? | **Không.** Upstream KOReader có sẵn target `android-arm`; repo ta cũng đã có flavor Gradle `arm` + NDK r23c có `armv7a-linux-androideabi18-clang`. Đây là **bật thêm 1 biến thể build**, không phải viết lại. |
| Build được ngay không? | **Được** phần lõi đọc sách (bundle/sách/plugin thuần Lua/JNI). **Thiếu** phần native TTS/ASR: `deploy/native/` chỉ có `arm64-v8a`, và **source `ttsworker.c` đã thất lạc** (không có trong git lẫn snapshot). |
| Chặn lớn nhất | ① build dir `build/`+`install/` dùng chung 2 ABI (cache CMake/ninja theo arch) ② `build-apk.sh` hardcode `arm64` ③ TTS/ASR arm ④ `asr.lua` hardcode `sizeof` 64-bit ⑤ chưa có máy Moaan thật. |
| Test được không cần máy Moaan? | **Được một phần:** Tab8C có `arm64-v8a,armeabi-v7a,armeabi` → cài & chạy bản ARM 32-bit để smoke test (bundle, patch, plugin, render). Hiệu năng/e-ink vẫn phải test trên máy Moaan thật. |
| Đề xuất | **P0:** build **ARM LITE (~130 MB, tạm bỏ Piper/ASR)** để user cài & đọc được ngay → **P1:** thêm arm sherpa/onnx + viết lại `ttsworker.c` (~150 dòng) → **P2:** e-ink InkPalm 5 (nếu bóng ma). |
| Cần chủ dự án chốt | 5 quyết định ở §6 (nhánh FULL/LITE, TTS, model Moaan cụ thể, kênh phát hành, cách test). |

---

## 1. Chẩn đoán "không cài được APK"

### 1.1. Bằng chứng từ APK của ta

```
$ unzip -l deploy/apk/KhoSach-V3.3.52-s2s3r-20261201.apk | awk '{print $4}' | grep '^lib/' | cut -d/ -f1-2 | sort -u
lib/arm64-v8a
$ unzip -l deploy/apk/KhoSachLite-V2.0.27-lite-s2s3r-20261201.apk | ... # y hệt: lib/arm64-v8a
$ aapt dump badging ...  →  package org.koreader.launcher · sdkVersion 18 · versionCode 122622
```

→ APK **không có một byte native 32-bit nào**. Trên máy chỉ có ABI 32-bit, Android không có gì để nạp
→ cài đặt thất bại ngay ở bước kiểm ABI (`INSTALL_FAILED_NO_MATCHING_ABIS`), **không liên quan tới
chữ ký hay quyền**.

### 1.2. Máy Moaan — không phải model nào cũng 32-bit (phải hỏi đúng model)

| Model | SoC | ABI | Android | Ghi chú |
|---|---|---|---|---|
| **InkPalm 5 / Mini 阅 (EPD105)** | **Allwinner B300, 4× Cortex-A7** | **armeabi-v7a, armeabi** | **8.1 (API 27)** | 1 GB RAM / 32 GB — **đúng ca "không cài được"** |
| InkPalm Plus | Rockchip RK3566 (A55) | arm64-v8a (+ a32) | 11 | cài được bản arm64 hiện tại |
| Mix7 / W7 | RK3566 / Allwinner | arm64-v8a | 11 | Mix7/W7 **đã có** trong `DeviceInfo.kt` của ta |

Nguồn: `qwerty12/inkPalm-5-EPD105-root` ("Allwinner **32-bit** ARM B300"), ifixit/liliputing (specs),
và bài `hackintosh.club/d/10000104` — **chạy KOReader bản Android chuẩn (`org.koreader.launcher`) trên
InkPalm 5**, tức bản ARM của upstream **chạy được trên máy này**.

> ⚠️ Hệ quả: nếu máy của người dùng là **InkPalm Plus / Mix7 / W7 (arm64)** thì nguyên nhân **khác**
> (xung đột chữ ký với KOReader official, thiếu dung lượng, ROM chặn cài…) → **đừng build ARM**.
> Phải xác nhận model/ABI trước (§1.4).

### 1.3. Bảng phân biệt lỗi cài (để không đoán sai)

| Triệu chứng / mã lỗi | Nguyên nhân | Cách xử lý |
|---|---|---|
| `INSTALL_FAILED_NO_MATCHING_ABIS` | máy 32-bit, APK arm64 | đúng ca này → build ARM (§4) |
| `INSTALL_FAILED_UPDATE_INCOMPATIBLE` | đã có `org.koreader.launcher` (KOReader official / bản cũ khác khoá) | gỡ app cũ trước (`pm uninstall org.koreader.launcher`) |
| `INSTALL_FAILED_INSUFFICIENT_STORAGE` | FULL 369 MB + bundle giải nén ~250 MB | dùng LITE; dọn `/sdcard` |
| `INSTALL_FAILED_VERSION_DOWNGRADE` | cài bản `versionCode` thấp hơn bản đang có (ARM = `122621` < ARM64 = `122622`) | gỡ rồi cài |
| "App not installed" / parse error | tải thiếu (369 MB), ROM chặn installer lạ | tải lại + bật "Unknown sources" cho file manager |

### 1.4. 3 lệnh nhờ người dùng gửi (1 phút, quyết định đúng hướng)

```bash
adb shell getprop ro.product.cpu.abilist     # ví dụ: armeabi-v7a,armeabi
adb shell getprop ro.product.model           # ví dụ: EPD105 / moaanmix7
adb shell getprop ro.build.version.sdk       # 27 = Android 8.1
# hoặc không có adb: Settings → Giới thiệu máy → chụp màn hình + ảnh chụp lỗi khi cài
```

---

## 2. Hiện trạng pipeline — cái gì đã sẵn sàng (không phải làm lại)

| Hạng mục | Trạng thái | Bằng chứng |
|---|---|---|
| Upstream hỗ trợ ARM | ✅ | `kodev` dòng 134 `android-arm`; `doc/Building_targets.md` §Android |
| `make` build ARM | ✅ | `base/Makefile.defs:160-181` → `ANDROID_ARCH=arm` ⇒ `CHOST=armv7a-linux-androideabi18`, `NDKABI=18` |
| NDK trong image | ✅ | `/opt/android-ndk-r23c/.../bin/armv7a-linux-androideabi18-clang` — đã thử compile: `ELF 32-bit LSB shared object, ARM, EABI5` |
| Gradle flavor `arm` | ✅ | `app/build.gradle`: `abiFilters "armeabi-v7a"`, `versionCode = base*10+1` |
| Task Gradle theo arch | ✅ | `make/android.mk:144` `assemble$(ANDROID_ARCH)…Release` (log thật: `assembleArm64RocksRelease`) |
| VLC cho 32-bit | ✅ | `libvlc-all-3.6.4.aar` có `jni/armeabi-v7a/{libvlc,libvlcjni,libc++_shared}.so` |
| Bundle deploy | ✅ (arch độc lập) | `deploy/stage-apk.sh` chỉ copy Lua/font/dict/…; marker dùng chung |
| sherpa-onnx 1.13.8 arm | ✅ **đã đặt sẵn** | `deploy/native/armeabi-v7a/{libsherpa-onnx-c-api.so 3.2MB, libonnxruntime.so 15.4MB}` lấy từ release `sherpa-onnx-v1.13.8-android.tar.bz2`; `strings` = `1.13.8`, ELF32 ARM, không cần `libc++_shared` · sha256 `2294b9cc…d33f` / `7a8f17a7…f7744` |
| Máy test 32-bit | ✅ | Tab8C `9E0C3DC4`: `ro.product.cpu.abilist = arm64-v8a,armeabi-v7a,armeabi` |
| Gate verify | ✅ (không đụng ABI) | `deploy/verify.sh` chỉ kiểm bundle + syntax → chạy y nguyên cho bản ARM |

---

## 3. Việc phải làm (gap) — ước lượng

| # | Việc | File | Công |
|---|---|---|---|
| G1 | `build-apk.sh` nhận `ARCH=arm`: `ANDROID_ARCH`, glob APK, ngưỡng size | `deploy/build-apk.sh` | 30–60' |
| G2 | Build dir riêng `build-arm/` + `install-arm/` (tránh trộn cache CMake/ninja giữa 2 ABI) — **đã tạo**; **không pre-seed source**: stamp/ninja của `ExternalProject` gắn với từng `OUTPUT_DIR`, copy `source/` không được coi là "đã tải" → để build tự tải lại ~590 MB (nhanh hơn sửa trạng thái nửa vời) | (không sửa code) | 5' |
| G3 | Kiểm ABI sau build: `unzip -l` có đúng `lib/armeabi-v7a`, `readelf -h` = ELF32/ARM, **0** file arm64 | `deploy/build-apk.sh` | 30' |
| G4 | ~~Drop lib sherpa/onnx arm~~ **XONG 02/12** — `deploy/native/armeabi-v7a/` (2 .so, sha256 ghi ở §2) | `deploy/native/armeabi-v7a/` | ✅ |
| G5 | **Viết lại `ttsworker.c`** (source đã mất) — 8 hàm theo `CDEF` trong `tts_piper.lua:77-83`; build arm + arm64 | `deploy/native/src/ttsworker.c` (mới) | 2–3h |
| G6 | `asr.lua` hardcode `sizeof(RecognizerConfig)==608` (64-bit) → hỏng trên 32-bit; đổi sang kiểm theo `ffi.abi("32bit")` | `deploy/plugins/voiceinput.koplugin/asr.lua` | 30' |
| G7 | Marker/registry: thêm dòng "biến thể ABI ARM" + `.sha256`; ghi rõ versionCode khác arm64 | `docs/apk-registry.md` | 30' |
| G8 | Tài liệu quy trình: mục ARM trong `docs/kinh-nghiem-build-apk.md` + 1 mục trong `AGENTS.md` khi đã chốt | 2 file | 30' |
| G9 | Test Tab8C 32-bit + checklist gửi người dùng Moaan | `ADB-TEST.md` | 1h |
| G10 | (P2) e-ink InkPalm 5: chưa có trong `DeviceInfo.kt` → rơi vào `FakeEPDController`; máy nhận broadcast `android.eink.force.refresh` → thêm detection/broadcast | `device/DeviceInfo.kt`, patch mới | 2–4h (cần máy thật) |

**Không phải làm:** port Lua, sửa patch, sửa plugin thuần Lua, sửa manifest, sửa `minSdk` (đã 18),
sửa ký (v1+v2 đủ cho Android 8.1) — bundle và Kotlin dùng chung 100%.

---

## 4. Thiết kế build đề xuất (lệnh cụ thể, chưa chạy)

```bash
# 0) chốt nhánh nội dung trước (ARM nên LITE: 1 GB RAM, 32 GB)
LITE=1 bash deploy/stage-apk.sh            # marker V2.0.51-lite-s2s3r-20261201

# 1) build native ARM — THƯ MỤC RIÊNG (đã tạo sẵn, ĐỪNG dùng build/install của arm64;
#    build sẽ tự tải lại source ~590 MB vào build-arm/thirdparty/*/source)
docker run --rm --user "$(id -u):$(id -g)" \
  -v "$PWD/koreader":/src -v "$PWD/deploy":/deploy \
  -v /data/reader-cache/gradle-home:/home/kobuild \
  -w /src -e HOME=/home/kobuild -e GRADLE_USER_HOME=/home/kobuild/.gradle \
  -e JAVA_HOME=/usr/lib/jvm/java-17-openjdk-amd64 \
  -e ANDROID_NDK_HOME=/opt/android-ndk-r23c \
  -e ANDROID_HOME=/opt/android-sdk-linux -e ANDROID_SDK_ROOT=/opt/android-sdk-linux \
  khosach-android:0.1 bash -c '
    export PATH=$ANDROID_HOME/build-tools/34.0.0:$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$ANDROID_NDK_HOME:$PATH
    git config --global --add safe.directory "*"
    make TARGET=android ANDROID_ARCH=arm OUTPUT_DIR=build-arm INSTALL_DIR=install-arm update' \
  > /tmp/opencode/build-arm-$(date +%Y%m%d-%H%M%S).log 2>&1
# → APK: koreader/koreader-android-arm-<version>.apk

# 2) kiểm ABI (bắt buộc)
unzip -l koreader/koreader-android-arm-*.apk | grep -o 'lib/[^/]*' | sort -u   # chỉ armeabi-v7a
unzip -p ... lib/armeabi-v7a/libsherpa-onnx-c-api.so | file -                  # ELF 32-bit ARM

# 3) ký
bash deploy/sign-apk.sh /data/reader/koreader/koreader-android-arm-<version>.apk
```

Điểm cần chú ý (đã kiểm trong code):

- `versionCode` ARM = `122621` (arm64 = `122622`) → **không update đè chéo ABI được**, phải gỡ cài lại.
- Cùng `applicationId` `org.koreader.launcher` → **không cài song song** với bản arm64/KOReader official.
- `ANDROID_ASSETS`/bundle dùng chung → marker y hệt bản arm64 ⇒ máy đổi ABI **không phải giải nén lại** bundle.
- `deploy/native/<abi>` được copy tự động (`make/android.mk:113-115`); thiếu thư mục = build không có lib đó (không fail).
- Disk: `/data` còn **108 GB** — build ARM thêm ~3.5–4 GB (build-arm) + ~1 GB (install-arm). OK.
- Thời gian: arm64 incremental 2–4 phút; **ARM lần đầu = build lại toàn bộ thirdparty + tải 590 MB source** →
  ước **1–2 giờ** trên 8 core (02/12 đã giải phóng thêm 2 core bằng cách kill 2 build kẹt).

---

## 5. Kế hoạch test

### 5.1. Smoke test trên Tab8C (máy đang cắm, chạy được 32-bit)

```bash
A=/home/ad/bin/platform-tools/adb
$A -s 9E0C3DC4 uninstall org.koreader.launcher      # bắt buộc: versionCode ARM thấp hơn + xoá filesDir cũ
$A -s 9E0C3DC4 install /data/reader/deploy/apk/KhoSachLite-…-arm.apk
$A -s 9E0C3DC4 shell pm enable org.koreader.launcher   # Tab8C từng bị enabled=3 sau cài
$A -s 9E0C3DC4 shell appops set org.koreader.launcher MANAGE_EXTERNAL_STORAGE allow  # chỉ để test headless
```
Kiểm: marker đúng · `Patching failed` = 0 · mở EPUB/PDF · từ điển · viết tay · sync · 0 FATAL.
Sau test **cài lại bản arm64** cho Tab8C (gỡ trước).

### 5.2. Trên máy Moaan thật (người dùng)

- ① máy là InkPalm 5 ⇒ cài bản ARM; ② `Patching failed` = 0; ③ mở sách 10' xem bóng ma/nháy;
④ TTS (nếu P1) đo độ trễ; ⑤ báo `getprop` nếu vẫn lỗi.

### 5.3. Kỳ vọng hiệu năng (Cortex-A7 1.8 GHz, 1 GB RAM)

- KOReader core: upstream vẫn ship arm cho nhóm máy này → dùng được; bật "nhanh" nên tắt hiệu ứng.
- Piper medium (74 MB) trên A7: **chưa đo** — dự kiến chậm hơn arm64 đáng kể; nếu RTF > 1 thì P1 chỉ
  giữ ASR + TTS hệ thống, hoặc hạ model.

---

## 6. Quyết định cần chốt

1. **Nhánh nội dung cho ARM:** LITE (khuyến nghị) · FULL · ELITE?
2. **TTS/ASR trên ARM:** P0 bỏ tạm (nhẹ, user đọc được ngay) hay chờ đủ Piper/ASR rồi phát hành?
   (Nếu chờ: +2–3h viết lại `ttsworker.c`; không có nó thì `tts_piper` báo `load_worker_failed`.)
3. **Model Moaan của người dùng** là gì? (InkPalm 5 32-bit hay Plus/Mix7/W7 arm64 — quyết định có build không.)
4. **Kênh phát hành:** thêm nút "ARM (máy 32-bit)" ở trang tải `koreader-web/site/download/`, tên file
   `KhoSachLite-<ver>-arm.apk`, kèm ghi chú "chỉ cho máy 32-bit"?
5. **Test:** có lấy được máy Moaan (hoặc adb từ xa) không, hay chỉ dựa vào người dùng?

---

## 7. Pha thực hiện

| Pha | Nội dung | Thời gian | Kết quả |
|---|---|---|---|
| **P0** | G1+G2+G3 + stage LITE + build ARM (không TTS/ASR) + ký + smoke Tab8C | ~2–3h (phần lớn là máy chạy) | APK ARM ~130 MB, cài được trên InkPalm 5 |
| **P1** | G4+G5+G6: sherpa/onnx arm + `ttsworker.c` + fix `asr.lua` → build lại | ~4h | Ngang tính năng bản arm64 (trừ VLC nếu LITE) |
| **P2** | G10: nhận diện InkPalm 5 + refresh e-ink; đo hiệu năng; registry/docs | 1–2 ngày (cần máy) | Trải nghiệm e-ink đúng |

> Trong lúc chờ P0: có thể hướng dẫn người dùng cài **KOReader official bản ARM** (đã có người chạy
> được trên InkPalm 5) để đọc ngay — nhưng **phải gỡ** trước khi cài bản của ta (khác chữ ký).

---

## 8. Nguồn

- `qwerty12/inkPalm-5-EPD105-root` — "Allwinner **32-bit** ARM B300 CPU and 1GB RAM running Android 8.1".
- ifixit `Moaan_InkPalm_5`, liliputing (InkPalm 5 vs Plus) — B300 Cortex-A7 vs RK3566.
- `hackintosh.club/d/10000104` — KOReader trên InkPalm 5 + broadcast `android.eink.force.refresh`.
- Repo: `koreader/make/android.mk`, `koreader/base/Makefile.defs`, `koreader/platform/android/luajit-launcher/app/build.gradle`,
  `deploy/build-apk.sh`, `deploy/native/*`, `deploy/plugins/{tts,voiceinput}.*`.
- sherpa-onnx release v1.13.8 (`sherpa-onnx-v1.13.8-android.tar.bz2`, 44 MB) — `jniLibs/armeabi-v7a/*` đã kiểm ELF32.

---

## 9. KẾT QUẢ THỰC THI — 2026-12-02 (P0 + P1 gộp, **Option A**: không đụng file bundle)

**Quyết định đã áp dụng:** bundle ARM **giống hệt** bundle LITE arm64 → **không bump marker**, không sửa
`asr.lua`/`verify-voiceinput.lua`/`verify-lite.lua`, không thay `arm64/libttsworker.so`.

| Hạng mục | Kết quả (đo thật) |
|---|---|
| Build | `ARCH=arm bash deploy/build-apk.sh lite` · **11 phút** (03:49:15 → 04:00:30) · `BUILD_EXIT=0` · 0 dòng `^e: ` · task `assembleArmRocksRelease` |
| APK | `deploy/apk/KhoSachLite-V2.0.27-lite-s2s3r-20261201-arm.apk` · **157.598.907 B (150 MB)** · sha256 `1d0fad6a1d73…c9cdc` · created 02/12 |
| ABI | `native-code: 'armeabi-v7a'` · 8 `.so` (monolibtic 12.87 · onnx 14.65 · sherpa 3.05 · sdcv 0.56 · luajit 0.46 · ioctl · launcher · ttsworker) · **0 arm64** |
| Manifest | `org.koreader.launcher` · `versionCode 122621` · `sdkVersion 18` · `targetSdk 30` · marker `V2.0.51-lite-s2s3r-20261201` (trùng LITE arm64) |
| Ký | `CN=Kho Sach` (v1+v2+v3 đều true) |
| Shim `libttsworker.so` | source `deploy/native/src/ttsworker.c` (mới) + `build-ttsworker.sh` · **host-test mock 26/26 OK** · arm: 6.668 B stripped, `NEEDED libsherpa-onnx-c-api.so/libdl/libc`, 7/7 export |
| Đối chiếu binary arm64 gốc | `submit_ex`: speed ≤0→1.0, **sid đi thẳng** (không hardcode) · `status`: id<1→-1, bảng 64 slot · `clear`: status 3 + free · `pending`: đếm trong lock → **khớp** (bản mới thêm cờ `in_flight` chống UAF) |
| Test 32-bit **trên máy** (Tab8C, `primaryCpuAbi=armeabi-v7a`) | harness thật (sherpa + model csa): `sizeof(Config)=244` · `create_tts sr=22050` · `status=1` sau ~1,7–2,0 s · wav **1,80 s** (39.624 frames, peak 16.786, RMS 2.571 = tiếng thật) · `clear()` → status **3** → **DONE PASS** |
| Smoke APK 32-bit | boot OK (`loading koreader-monolibtic`) · `copied=462 skipped=1` · **`Patching failed`=0** · `Error when loading`=0 · không FATAL/ANR · `.deploy-version=V2.0.51…` · `.lite` có · model csa 74 MB có trong `/sdcard/koreader/data/tts/vi/` |
| Trả máy | Tab8C về **arm64 FULL V3.3.52** (`versionCode 122622`, marker `V1.3.76…`, `Patching failed`=0, `.lite` đã xoá) |
| Chứng minh không ảnh hưởng arm64 | `bash deploy/build-apk.sh lite` (không env) → **PASS 152 MB**, `ABI_OK: arm64-v8a (8 .so, ELF 64-bit.*aarch64)`; sha256 3 `.so` arm64 **không đổi** (`33847ad4…/c85e2382…/e92e41a4…`) |
| Gate cuối | `stage-apk.sh` (FULL) → `verify.sh --full` **exit 0** (FULL 46/0 · LITE 53/0 · V-PROTOTYPE 370 · `CHECK_DOCS_OK`) |

**Chưa làm (đưa sang release sau, khi phải bump marker vì việc khác):**
1. **ASR 32-bit** (nhập giọng nói): `asr.lua` guard `sizeof(...)==608` là 64-bit → trên 32-bit phải dùng giá trị
   dump từ chính CDEF của file (đo bằng clang `-fdump-record-layouts` cho armv7a) + thêm nhánh trong
   `verify-voiceinput.lua` + bump marker **cả 2 nhánh**. Hiện plugin báo lỗi nhẹ, **không crash app**.
2. Đo **RTF trên Cortex-A7** (InkPalm 5 thật): nếu >1 thì chỉnh `num_threads` (1 dòng Lua, push được, không build lại).
3. Test người dùng Moaan thật (máy ảo không thay được cảm giác e-ink).

**Ghi chú vận hành:** khi chuyển máy FULL→LITE, file bundle cũ **không bị xoá** (vd `plugins/vlcplayer.koplugin`
còn lại trên `/sdcard/koreader`) — cơ chế có từ trước, không phải lỗi của bản ARM. Máy mới cài LITE thì không có.

## 10. Test tay chủ dự án — 02/12 (Tab8C chạy 32-bit) → **ĐÓNG ĐỢT**

| Hạng mục | Kết quả |
|---|---|
| Khởi động app | OK, không crash |
| TTS Piper | Khởi động **khá chậm nhưng chấp nhận** · đọc hết dòng · **lật trang qua OK** |
| Viết / vẽ | OK |
| Âm thanh nền | OK |
| Syncbox | OK — tải được 1 file từ "Trang tổng" về máy |

Chi tiết sản phẩm/giới hạn/rollback: **`docs/reference/KETQUA-ARM-MOAAN-20261202.md`**.
Chờ báo cáo lỗi từ người dùng để fix (lưu ý: sửa file bundle ⇒ bump marker **cả 2 nhánh**).

