# Kinh nghiệm BUILD / KÝ / ĐÓNG GÓI APK (koreader)

> Tách từ `AGENTS.md` ngày 2026-11-21 (giữ nguyên nội dung + bổ sung bẫy mới).
> Đọc file này khi: build APK, ký release, stage bundle, V-PACK.

## Khi nào cần build

Chỉ cần khi sửa Kotlin/manifest/`android.lua`/`android.mk`. Patch/plugin/dict/fonts/logo
**không cần build** (push bằng `deploy/push.sh`, hoặc `deploy/stage-apk.sh` rồi build để đóng gói APK).

## Lệnh chuẩn (đã chạy PASS 2026-11-21, LITE 1m54s)

**Phải `cd koreader/` TRƯỚC** (make nằm trong `koreader/`, không phải thư mục dự án — chạy sai chỗ
→ `No rule to make target 'update'`). Môi trường hiện tại: project ở `/data/reader`,
`/home/ad/reader` là symlink → `$PWD` vẫn dùng được.

```bash
cd /home/ad/reader/koreader
docker run --rm --user $(id -u):$(id -g) \
  -v "$PWD":/src -v "$PWD/../deploy":/deploy \
  -v /data/reader-cache/gradle-home:/home/kobuild \
  -w /src -e HOME=/home/kobuild -e GRADLE_USER_HOME=/home/kobuild/.gradle \
  -e JAVA_HOME=/usr/lib/jvm/java-17-openjdk-amd64 \
  -e ANDROID_NDK_HOME=/opt/android-ndk-r23c \
  -e ANDROID_HOME=/opt/android-sdk-linux -e ANDROID_SDK_ROOT=/opt/android-sdk-linux \
  khosach-android:0.1 bash -c '
    export PATH=$ANDROID_HOME/build-tools/34.0.0:$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$ANDROID_NDK_HOME:$PATH
    git config --global --add safe.directory "*"
    make TARGET=android ANDROID_ARCH=arm64 OUTPUT_DIR=build INSTALL_DIR=install update' \
  > /tmp/opencode/<ten>.log 2>&1
echo "BUILD_EXIT=$?" >> /tmp/opencode/<ten>.log
```

**Điều kiện PASS (đọc log, không đoán):** `BUILD_EXIT=0` · `grep -c '^e: '` = 0 (lỗi Kotlin) ·
không có `could not execute zipalign` / `uber-apk-signer not found` · APK > 300MB (FULL) / > 100MB (LITE).

## Bẫy đã gặp (đừng lặp lại)

- ⚠️ **Toolchain 2026-12-02 (pha E1b)**: `luajit-launcher/build.gradle` giờ là AGP **8.9.1** +
  `compileSdk 36` (targetSdk vẫn **30**, minSdk 18, Kotlin 1.9.24, NDK r23c) và wrapper
  **Gradle 8.11.1**. AGP 8.9.1 **tối thiểu Build-Tools 35.0.0** (dưới mức bị bỏ qua, vẫn thử tự cài
  → fail `The SDK directory is not writable` vì image chạy `--user host`) → build.gradle đã ghim
  `buildToolsVersion '36.0.0'` (image `khosach-android:0.1` có sẵn 36.0.0). **Đừng gỡ dòng này** trừ
  khi image có thêm `build-tools;35.0.0`+.
- ⚠️ **BẮT BUỘC `-e GRADLE_USER_HOME=/home/kobuild/.gradle`.** Docker chạy `--user $(id -u)` nhưng
  uid 1000 không có trong `/etc/passwd` của image → Java `user.home = "?"` → gradle tạo `?/.gradle`
  ngay trong `/src` (đây là nguồn gốc thư mục `?` bí ẩn) và **fail** nếu `?` trỏ đường dẫn host (dangling):
  `Could not create parent directory for lock file /src/?/.gradle/...`.
- ⚠️ **`build/` và `install/` PHẢI là thư mục thật, KHÔNG được là symlink.** `base/Makefile` có rule
  `$(OUTPUT_DIR)/: mkdir -p $@` → build fail ngay: `mkdir: cannot create directory 'build': File exists`.
- ⚠️ **Kiểm `df -h /` trước khi build** (cần ≥2GB trống): ổ đầy → APK bị cắt còn ~39MB + log
  `could not execute zipalign` + `uber-apk-signer not found` (đã gặp 2026-11-21).
- `gradle.properties` đã có `org.gradle.jvmargs=-Xmx4g` (jetify AAR 87MB chết heap nếu thiếu) — đừng gỡ.
- **KHÔNG** dùng `BASH_ENV=/home/ko/.bashrc` (fail khi `--user` host).
- Cache gradle KHÔNG nằm trong `/tmp` (tmpfs, mất sau reboot) — đã chuyển sang
  `/data/reader-cache/gradle-home` và mount như trên.

## Stage bundle (BẮT BUỘC trước khi build)

- `bash deploy/stage-apk.sh` → FULL, marker `V1.3.48-poshl2-20261121`, 478 file.
- `LITE=1 bash deploy/stage-apk.sh` → LITE, marker `V2.0.23-lite-poshl2-20261121`, 463 file + `.lite`.
- Đích: `koreader/platform/android/deploy-bundle/` (**đúng chỗ này**, KHÔNG trong `luajit-launcher/`).
- Bundle → `android.mk` pack → `assets/module/koreader-deploy.7z` → `Assets.kt extractDeploy` ghi ra
  `/sdcard/koreader` (skip `settings.reader.lua` nếu đã có, force file khác, xóa `.patches_disabled`).
- **Sửa gì trong `deploy/` → chạy lại `stage-apk.sh` TRƯỚC khi build.**
- verify-lite đọc `deploy-version.txt` để tự nhận nhánh (có `-lite-` → LITE) → phải stage trước khi test.

## Ký release (BẮT BUỘC trước khi xuất)

```bash
bash deploy/sign-apk.sh /đường/dẫn/tuyệt/đối.apk        # ký đè tại chỗ
bash deploy/sign-apk.sh in.apk out.apk                  # ký ra file khác
```
- ⚠️ Script tự `cd "$(dirname "$0")"` → **phải truyền đường dẫn TUYỆT ĐỐI**, nếu không sẽ báo
  "không thấy APK" (đã gặp 2026-11-21).
- Build mặc định ký `CN=Android Debug` → bị AV cảnh báo khi sideload (xem `kinh-nghiem-thiet-bi.md`).
- Keystore `deploy/keystore/khosach.keystore` (**secret**, gitignore; password trong `khosach.pass`
  chmod 600 — không ghi vào MD). Script tự chặn nếu vẫn còn `CN=Android Debug`.
- Kiểm: `apksigner verify --print-certs <apk>` → phải `CN=Kho Sach`.

## V-PACK (sau build)

Python zipfile kiểm trong APK: `assets/module/deploy-version.txt` (marker) + `assets/module/koreader-deploy.7z`
+ `classes.dex`. Kèm `sha256sum` và ghi `.sha256` cạnh APK.

## Tên file / version

- Build ra `koreader/koreader-android-arm64-<git describe>_<date>.apk`; tên `KhoSach-V3.3.x` là **đổi tay**.
- Marker lấy từ `deploy/stage-apk.sh` (`VERSION=...`). Muốn phát hành version mới → bump ở đó
  + cập nhật `STATE.md`/`AGENTS.md` cùng lúc.
- Build không tái tạo bit-for-bit (timestamp/chữ ký) → **không dùng sha256 để so bản cũ/mới**.

## Build ARM 32-bit (`armeabi-v7a`) — bản cho máy e-ink cũ (từ 2026-12-02)

Dùng khi cần bản cho máy 32-bit (vd **Moaan InkPalm 5**: Allwinner B300 Cortex-A7, Android 8.1).
APK arm64 cài vào máy này báo `INSTALL_FAILED_NO_MATCHING_ABIS`.

```bash
ARCH=arm LOG=/tmp/opencode/build-arm.log bash deploy/build-apk.sh lite    # ✅ dùng script, đừng make tay
# → koreader/koreader-android-arm-<version>.apk  (đổi tên KhoSachLite-…-arm.apk rồi ký + ghi registry §1c)
```

- `ARCH=arm` tự dùng **`build-arm/` + `install-arm/`** (tách cache CMake/ninja khỏi arm64). `ARCH` không set =
  `arm64` + `build/` + `install/` **y như trước** (không đổi hành vi cũ).
- Lần đầu build ARM phải tải lại source thirdparty (~590 MB vào `build-arm/thirdparty/*/source`) rồi compile
  toàn bộ; đo 02/12: **11 phút** (8 core). Các lần sau incremental như arm64.
- Script tự kiểm ABI thật trong APK (`lib/<abi>` + `file` từng `.so`) và in `ABI_OK: …`; sai ABI = FAIL.
- TTS Piper: `libttsworker.so` build bằng `bash deploy/native/build-ttsworker.sh [armeabi-v7a|arm64-v8a|host-test]`
  (nguồn `deploy/native/src/ttsworker.c`). Mặc định **không ghi đè** `arm64-v8a/libttsworker.so`
  (bản đang phục vụ) — chỉ ghi `/tmp`; muốn thay thật thì thêm `--inplace` sau khi đã duyệt.
- `make/android.mk` tự copy `deploy/native/$(ABI)/*.so` → chỉ cần đặt đúng thư mục, **không sửa gradle**.

**Bẫy riêng của nhánh ARM (đã vấp / đã tránh):**
1. **Biến môi trường trong `docker run … bash -c '…'`**: chuỗi lệnh nằm trong **nháy đơn** → `$ARCH`
   được expand **trong container**. Thiếu `-e "ARCH=$ARCH" -e "BUILD_DIR=…" -e "INSTALL_DIR=…"` là
   `make ANDROID_ARCH=` rỗng. Đã sửa 02/12 — đừng bỏ 3 dòng `-e` đó.
2. **`versionCode` khác nhau giữa 2 ABI**: arm = `base*10+1` (02/12: **122621**), arm64 = `+2` (**122622**)
   → cài chéo ABI là **downgrade**, Android từ chối; phải **gỡ app trước**. Cùng `applicationId` nên
   không cài song song được.
3. **`pm enable` phải kèm `--user 0`**: sau `adb install`, package ở `enabled=3` (DISABLED_UNTIL_USED);
   `pm enable org.koreader.launcher` báo OK **nhưng không đổi**, phải `pm enable --user 0 …` → `enabled=1`,
   nếu không `am start` báo *"Activity class does not exist"* (Tab8C 02/12).
4. **Máy 32-bit thật để test**: thiết bị arm64 có `armeabi-v7a` trong `ro.product.cpu.abilist` vẫn cài & chạy
   được APK 32-bit (`primaryCpuAbi=armeabi-v7a`) → smoke được trước khi gửi người dùng.
5. **Test TTS không cần UI**: build harness armv7a (`ttsdev`) link `libttsworker.so` + sherpa + model thật,
   push `/data/local/tmp`, chạy bằng `adb shell` → kiểm `status=1`, kích thước/RMS file wav. Cách này đã
   xác nhận Piper chạy trên 32-bit (02/12) mà không phải bấm menu.
6. **Đổi máy FULL→LITE**: bundle mới **không xoá file thừa** của bundle cũ trên `/sdcard/koreader`
   (vd `plugins/vlcplayer.koplugin`). Muốn sạch thì xoá tay — hoặc cài trên máy mới.

