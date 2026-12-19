# Image phụ cho dự án Kho Sách — pha E1a (Elite, KEHOACH-ELITE-20261201 §5.1).
# Base: image koandroid pull sẵn (không pull mới). Chỉ THÊM SDK Platform 36 + Build-Tools 36.0.0;
# GIỮ NGUYÊN NDK r23c, build-tools 34.0.0, cmdline-tools 11.0, uber-apk-signer (NDK r28 để pha E4).
#
# Bẫy đã gặp: base image chạy bằng user `ko` (uid 1001) → /opt/android-sdk-linux KHÔNG ghi được
# ("Failed to read or create install properties file"). sdkmanager cũng không nằm trên PATH.
# → gọi bằng đường dẫn tuyệt đối + sudo (image có sudo passwordless cho user ko).
FROM koreader/koandroid:0.9.1-22.04

ENV ANDROID_SDK_ROOT=/opt/android-sdk-linux \
    ANDROID_HOME=/opt/android-sdk-linux

RUN set -eux; \
    SDKM=/opt/android-sdk-linux/cmdline-tools/latest/bin/sdkmanager; \
    yes | sudo -n "$SDKM" --sdk_root=/opt/android-sdk-linux --licenses >/dev/null || true; \
    sudo -n "$SDKM" --sdk_root=/opt/android-sdk-linux --install \
        "platforms;android-36" \
        "build-tools;36.0.0"; \
    sudo -n "$SDKM" --sdk_root=/opt/android-sdk-linux --list_installed

# Kiểm bắt buộc sau khi cài (fail sớm nếu image thiếu SDK 36 / mất thứ cũ).
RUN set -eux; \
    test -d /opt/android-sdk-linux/platforms/android-36; \
    test -d /opt/android-sdk-linux/build-tools/36.0.0; \
    test -d /opt/android-ndk-r23c; \
    test -d /opt/android-sdk-linux/build-tools/34.0.0; \
    test -x /usr/local/bin/uber-apk-signer; \
    echo KHOSACH_ANDROID_0_1_OK
