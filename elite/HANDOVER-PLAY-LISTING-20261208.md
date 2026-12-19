# HANDOVER — ELITE lên CH Play: listing + Console (E6/E9)

> Ngày: 08/12/2026 · Người nhận: session/Admin làm E6 Console.
> Mọi asset kỹ thuật đã sẵn — việc còn lại là thao tác trên Play Console (cần tài khoản + người bấm).
> Nguồn sự thật: `docs/apk-registry.md` · `STATE.md` · `elite/DATA-SAFETY-20261208.md`.

---

## §1. Trạng thái build (đừng build lại nếu không cần)

| Mục | Giá trị |
|---|---|
| AAB upload Play | `koreader/koreader-android-universal-e6-elite-novlc-20261208.aab` — **192.566.611 B**, sha256 `be90e19fcf58c3a8b3742da1534bab5b59f6f5809f079ef481874b260b3c0217` |
| Ký | `jarsigner`, cert **CN=Kho Sach Elite** (`deploy/keystore/elite.keystore`, custody Admin — **mất key = mất app**) |
| Manifest | package `vn.khosach.reader` · versionCode **122625** · targetSdk **36** · minSdk 24 |
| Native | 8 `.so`/ABI × 2 ABI (arm64-v8a + armeabi-v7a) · **0 libvlc** · arm64 align 0x4000, 0 FAIL |
| Bundle trong AAB | ELITE `V3.0.73-elite-novlc-fops-20261207` (= bản APK debug đã test Tab8C) |
| Label/icon | **Kho Sách** + icon kologo (adaptive trong APK) |

Bản debug tương đương đã test: `deploy/apk/KhoSachElite-V3.0.73-elite-novlc-fops-debug-20261208.apk`
(sha `28e137d88518`) — Tab8C: đọc/lật trang/TTS nền/file ops/sync OK, `Patching failed`=0.

---

## §2. Tài sản listing (đã có sẵn — chỉ việc upload)

| Asset | File | Yêu cầu Play |
|---|---|---|
| Icon 512×512 | `elite/play-listing/icon-512.png` (kologo, nền teal) | PNG 32-bit, 512×512 ✅ |
| Feature graphic | `elite/play-listing/feature-graphic-1024x500.png` (kologo + "Kho Sách / Ứng dụng đọc sách cho Android", BeVietnamPro đủ dấu) | 1024×500 ✅ |
| Screenshot | **CHƯA CÓ** — cần chụp 2–8 ảnh (tối thiểu 2): QSL trang chủ + trang đọc sách trên Tab8C/Lenovo, JPEG/PNG | session sau chụp từ máy thật |
| Video promo | Không bắt buộc — bỏ qua | — |

---

## §3. Text listing (copy-paste lên Console)

### 3.1 Tên + mô tả ngắn (80 ký tự)

- Tên: **Kho Sách — Đọc EPUB PDF**
- Mô tả ngắn: `Đọc EPUB/PDF offline, TTS tiếng Việt, từ điển Anh–Việt, đồng bộ nhiều máy`

### 3.2 Mô tả đầy đủ (gợi ý — Admin duyệt lại trước khi đăng)

```
Kho Sách — ứng dụng đọc sách cho Android, xây trên nền tảng mã nguồn mở KOReader.

ĐỌC MỌI ĐỊNH DẠNG
• EPUB, PDF, MOBI, TXT… mở nhanh, nhớ vị trí đọc, highlight và ghi chú tay.
• Quản lý thư viện: lọc theo trạng thái, yêu thích, bộ sưu tập.

NGHE SÁCH TIẾNG VIỆT
• Đọc thành tiếng giọng Việt offline (không cần mạng), đọc tiếp cả khi tắt màn hình.

HỌC TẬP
• Từ điển Anh–Việt/Trung–Việt tra ngay trong trang sách.
• Trợ lý AI tóm tắt/giải thích đoạn văn (dùng khóa API của chính bạn).

ĐỒNG BỘ NHIỀU MÁY
• Sách, ghi chú và vị trí đọc đồng bộ giữa điện thoại và máy đọc sách của bạn.

RIÊNG TƯ
• Sách của bạn nằm trên máy bạn. Không quảng cáo, không theo dõi.
• Chi tiết: https://koreader.mdsboox.shop/privacy.html

Liên hệ: w2weertkl@gmail.com
```

### 3.3 Phân loại + rating (gợi ý)

- Category: **Books & Reference** · Tags: ebooks, epub, pdf, tts
- Content rating: trả lời trung thực (không có bạo lực/cờ bạc/tình dục trong app; sách do user tự có) → dự kiến **Everyone**
- News app? **Không**. COVID contact tracing? **Không**.

---

## §4. Data safety (copy từ `elite/DATA-SAFETY-20261208.md`)

- Thu thập: **Files & docs** (sách/ghi chú/vị trí — user bấm sync → server riêng, không chia sẻ) ·
  **API key Gemini** (user nhập → gửi Google khi gọi AI).
- **Không** thu thập: vị trí, danh bạ, ảnh/camera, sức khoẻ, ID quảng cáo.
- Mic: xử lý **on-device**, không upload.
- Mã hoá khi truyền: **có** (https; `usesCleartextTraffic=false`).
- Cho phép yêu cầu xoá: **có** (xoá nhóm sync / email `w2weertkl@gmail.com`).
- Privacy policy URL: **https://koreader.mdsboox.shop/privacy.html** (đã sống, HTTP 200).

---

## §5. Checklist Console (Admin bấm tay)

1. [ ] Tài khoản Play Console ($25) — ai đứng tên? (còn mở từ HANDOVER-PLAY-RELEASE)
2. [ ] Tạo app mới → package `vn.khosach.reader` → tên **Kho Sách — Đọc EPUB PDF**
3. [ ] App Signing: upload key = `elite.keystore` (backup offline — custody Admin)
4. [ ] Upload AAB §1 vào **closed test** (tài khoản mới: closed test ≥14 ngày trước production)
5. [ ] Điền Data safety (§4) + dán URL privacy
6. [ ] Content rating questionnaire → Everyone (dự kiến)
7. [ ] Listing: icon + feature (§2) + text (§3) + screenshots (chụp bổ sung)
8. [ ] Mô tả bản phát hành (release notes): `Bản đầu tiên trên Play: đọc EPUB/PDF offline, TTS Việt, từ điển, đồng bộ nhiều máy.`
9. [ ] Mời tester closed test (tối thiểu 12–14 người theo quy định mới) → chờ đủ 14 ngày
10. [ ] Lên production

---

## §6. Việc còn mở (không thuộc handover này)

- #4-phần-Samsung: edge-to-edge + predictive back (chờ port wireless A54) + nhóm tay E5-TEST-TAY.
- #8-phần-Lenovo: test AAB E6 trên máy phụ (Lenovo rớt USB giữa chừng — cắm lại rồi làm).
- Test 32-bit Moaan: không có máy — đã test bản ARM trên Tab8C thay thế (boot + mở sách OK).
- Quyết versionCode production: AAB hiện 122625; bản Play đầu tiên có thể giữ hoặc reset theo ý Admin
  (package mới nên Play chấp nhận mọi số, nhưng **chỉ được tăng** sau lần upload đầu).
