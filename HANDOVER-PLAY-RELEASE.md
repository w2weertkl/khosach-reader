# HANDOVER — Phát hành CH Play (Kho Sách LITE, package mới `vn.khosach.reader`)

> Ngày: 2026-11-24 · Trạng thái: **CHUẨN BỊ** (chưa code) · Bản đồ tài liệu: `docs/INDEX.md`.
> Quyết định G0 (2026-11-24): **LITE lên Play**, FULL giữ phân phối ngoài (web/SFTP);
> package mới **`vn.khosach.reader`**; phạm vi đợt này = khung + checklist, chưa spike kỹ thuật.
> ⚠️ **2026-12-01: kế hoạch chi tiết + kiểm lại toàn bộ yêu cầu Play (hạn 31/08/2026 đã qua) nằm ở
> `elite/KEHOACH-ELITE-20261201.md`** — file này giữ làm khảo sát gốc G0.

## 1. Mục tiêu

Chuyển dự án từ giai đoạn phát triển (cài APK tay qua SFTP/`adb`) sang **phát hành chính thức
trên CH Play**: app ký đúng, đúng định dạng/permission theo chính sách Play hiện hành
(target API 36 cho app mới từ 31/08/2026), có listing + data safety + privacy policy,
qua closed test rồi production. Kênh phân phối tay hiện tại **giữ nguyên cho bản FULL**.

## 2. Thực trạng kỹ thuật (đã verify từ code, 2026-11-24)

| Hạng mục | Hiện tại | Nguồn |
|---|---|---|
| `targetSdk` / `compileSdk` | **30** (Android 11) — kém yêu cầu app mới (36) **6 cấp** | `koreader/platform/android/luajit-launcher/build.gradle:2-4` |
| `minSdk` | 18 | cùng file |
| AGP / Kotlin / NDK | 8.4.2 / 1.9.24 / **r23c** (cũ, chưa đủ điều kiện 16KB page size) | cùng file + `app/build.gradle:6` |
| package | `org.koreader.launcher` (của upstream KOReader) | `app/build.gradle:16` |
| Output build | **chỉ APK** (`NativeActivity.apk`), chưa có AAB | `app/build.gradle:138-142`, `deploy/build-apk.sh` |
| Size | FULL **369MB**, LITE **159MB** | `docs/apk-registry.md` |
| Ký | keystore riêng `CN=Kho Sach` (tốt cho AV Lenovo, nhưng chưa phải quy trình Play App Signing) | `deploy/sign-apk.sh` |
| Quyền rủi ro Play | `MANAGE_EXTERNAL_STORAGE`, `QUERY_ALL_PACKAGES`, `WRITE_SETTINGS`, `RECORD_AUDIO`, `usesCleartextTraffic="true"`, `requestLegacyExternalStorage="true"` | `app/src/main/AndroidManifest.xml:11-37` |
| Flavor `rocks` (kênh Play của upstream) | tự update: `IN_APP_UPDATES=true` + `REQUEST_INSTALL_PACKAGES` — **vi phạm chính sách Play** | `app/build.gradle:96-100`, `app/src/rocks/AndroidManifest.xml:6` |
| Phụ thuộc All-files access | cài lại APK **bắt buộc** `appops ... MANAGE_EXTERNAL_STORAGE allow`, thiếu là app "không phản hồi" | `STATE.md` §1 |

## 3. Gap P0 — không sửa thì không nộp được

1. **targetSdk 30 → 36** (bắt buộc app mới từ 31/08/2026, gia hạn đến 01/11/2026 nếu đủ điều kiện).
   Nhảy 6 cấp: scoped storage cưỡng bức, runtime `POST_NOTIFICATIONS` (33+), khai
   `foregroundServiceType` (34+), photo/media permissions. Đi theo nấc 30→33→34→35→36.
2. **Bắt buộc AAB** — pipeline hiện chỉ build APK. Thêm `bundleRelease` + kiểm tra ký AAB
   bằng upload key, bật Play App Signing.
3. **16KB page size** (bắt buộc app target 35+ từ 01/11/2025): NDK r23c → **r28+**, rebuild toàn bộ
   native lib trong `koreader/base/`, kiểm từng `.so` (Analyze APK / `check_elf_alignment`).
4. **`MANAGE_EXTERNAL_STORAGE`**: Play chỉ duyệt cho file manager/backup/antivirus/document-management.
   App đọc sách có được xếp "document management" hay không là **rủi ro chính sách lớn nhất**.
   Phương án B bắt buộc: SAF/MediaStore + thư mục riêng của app, bỏ phụ thuộc `/sdcard/koreader`
   và bỏ bước `appops` thủ công (hiện là điểm chết — `STATE.md` §1).
5. **`QUERY_ALL_PACKAGES`**: diện hạn chế, cần khai báo lý do; không thật cần → gỡ.
6. **Đổi package → `vn.khosach.reader`**: đổi identity = user bản cũ phải migrate thủ công
   (gỡ + xoá `/sdcard/koreader` như quy trình FULL↔LITE hiện tại — `STATE.md` §2 mục 5).
7. **Gỡ cơ chế self-update khỏi bản Play** (`REQUEST_INSTALL_PACKAGES`, `DOWNLOAD_WITHOUT_NOTIFICATION`,
   `IN_APP_UPDATES` của flavor `rocks`): dùng Play In-App Updates hoặc bỏ hẳn.
8. **Size**: LITE 159MB vẫn lớn; xác nhận ngưỡng trong Play Console khi làm, chuẩn bị
   Play Asset Delivery hoặc tiếp tục cắt bundle LITE nếu cần.

## 4. Gap P1 — phải có trước khi review

- [ ] Play App Signing: chốt khóa `CN=Kho Sach` làm upload key hay tạo mới; **quy trình custody
      (backup offline, ai giữ, mất key = mất app)**.
- [ ] Data safety form + **URL chính sách quyền riêng tư** (app có INTERNET, mic voiceinput,
      sync server riêng `synccbox...workers.dev`, Gemini API trong `my_ai.koplugin`).
- [ ] Kiểm tra Gemini API key trong `deploy/plugins/my_ai.koplugin/` lưu thế nào — key nhúng trong
      app sẽ bị quét/lạm dụng → chuyển sang nhập key phía user hoặc proxy qua server mình.
- [ ] Tài khoản Play Console ($25), content rating, listing (adaptive icon, feature graphic,
      mô tả/chính sách), **closed test ≥14 ngày** (quy định tài khoản mới) trước production.
- [ ] TTS foreground service + wake lock (việc đang mở — `STATE.md` §2 mục 7): khi target 34+ phải khai
      `foregroundServiceType` đúng loại.
- [ ] `usesCleartextTraffic="true"`: rà soát còn endpoint http nào không (syncbox đã https);
      nếu còn thì đưa về https hoặc khai báo `networkSecurityConfig` hẹp.
- [ ] Versioning: scheme `baseVersionCode*10 + ABI` (`app/build.gradle:74-90`) — kiểm monotonic
      theo yêu cầu Play khi tách package mới (versionCode bắt đầu từ 1 được vì package mới).
- [ ] 64-bit: build arm64 hiện có — ok; xác nhận lại khi lên NDK mới + AAB.

## 5. Lộ trình

- **G0 – Quyết định** ✅ xong 2026-11-24: LITE lên Play · `vn.khosach.reader` · FULL ở lại web/SFTP.
  Còn mở: key custody, domain privacy policy, tài khoản Console ai đứng tên.
- **G1 – Kỹ thuật**: bump target theo nấc → NDK r28+ → build AAB → gỡ/luồn quyền (SAF fallback)
  → gỡ self-update bản Play → verify đầy đủ (`bash deploy/verify.sh --full`).
- **G2 – Console**: tài khoản, signing, data safety, rating, listing, closed test.
- **G3 – Phát hành**: production LITE; giữ kênh SFTP/web cho FULL; rollback theo `docs/apk-registry.md`.

## 6. Rủi ro lớn nhất

1. Nâng targetSdk 30→36 có thể **vỡ runtime Lua/native** (scoped storage, permission mới) — dự trù
   nhiều vòng test máy (Samsung A54 + Lenovo + Boox như `STATE.md` §2/`ADB-TEST.md`).
2. `MANAGE_EXTERNAL_STORAGE` bị từ chối → phải làm phương án B (SAF) mới được duyệt.
3. 16KB + NDK mới có thể bắt rebuild/cập nhật lib thirdparty cũ trong `koreader/base/`.

## 7. Tài liệu liên quan

- Trạng thái + việc mở: `STATE.md` · Nguồn sự thật APK: `docs/apk-registry.md`.
- Build/ký/stage: `docs/kinh-nghiem-build-apk.md` · Quyền/cài máy: `docs/kinh-nghiem-thiet-bi.md`.
- Đang mở: `HANDOVER-SYNCBOX-V2-20261121.md` · `HANDOVER-V34-DICTVOCAB.md` · `HANDOVER-TTS-BOOX.md`.
