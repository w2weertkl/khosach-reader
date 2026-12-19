# ELITE — bản đặc biệt cho Google Play

> Tạo 2026-12-01 · **Trạng thái: E0→E4 ✅ · E5 đang test: Tab8C PASS · A54 Android 16: RECEIVER_* + E5.3 SAF/fork ĐÃ SỬA · E5.4 (SAF write + OTA guard + syncbox lưu vào tree + V3.0.7 refresh FileManager) PASS trên Lenovo/Samsung; P2 cache hoãn · E5.5 skeleton thư mục (A · cả 3 nhánh · giữ books-inbox) ĐÃ CODE + gate xanh, chờ Admin wipe/cài test mục 3 phiếu → `elite/E54-KETQUA-20261203.md` · `elite/E55-KETQUA-20261203.md` · `elite/PHIEU-E55-BOOTSTRAP-DIRS-20261203.md`** · **14/12: LOGO CHUẨN `finallogo` → `deploy/logo.png` + bump marker 3 nhánh `*-logo-20261214` + build 3/3 PASS (marker đối chiếu thật trong APK) · KẾ HOẠCH TIẾP THEO + 9 TỒN ĐỌNG (crash sync sách số lượng lớn · test chỉ 2 máy Lenovo+Tab8C): `elite/KEHOACH-TIEP-THEO-20261214.md`** · **14/12 P1 SYNC: fix "mạng không ổn định" (`put:1:network`) — `PART_SIZE 256KB` + `retries=3` có `co_yield` (không sleep) + timeout 2.5/3.5s, hỏi chuyên gia trước khi build (LEDGER) · ICON launcher = finallogo (main + flavor `elite/res`) · marker 3 nhánh `*-sync256-20261214` · build 3/3 PASS · `verify --full` exit 0 + syncbox 412 PASS** · Kế hoạch: `elite/KEHOACH-ELITE-20261201.md`
> Kết quả từng pha: `elite/E1a-…` · `E1b-…` · `E2b1-KHAOSAT-FILE-…` · `E2-KETQUA-20261202.md` · `E2b3a-KETQUA-20261202.md` · `E2b3b-KETQUA-20261202.md` · `E2b4-KETQUA-20261202.md` · `E32-KETQUA-20261203.md` · `E4-KETQUA-20261203.md` · `DEBUG-KETQUA-20261203.md` · `E55-KETQUA-20261203.md` · Gap G0: `HANDOVER-PLAY-RELEASE.md` · Nguyên tắc: plan **§8**.

## Định nghĩa (chốt với chủ dự án 2026-12-01)

**Elite = bản LITE được tinh chỉnh thêm** — đi **SÂU** vào tính năng hiện có
(đẹp / an toàn / hiệu quả), **KHÔNG mở rộng tính năng mới**, **ĐẶC BIỆT để upload Google Play**:

- **Nền tảng chuẩn Play**: `targetSdk 36` (Android 16) · **AAB** · **16KB page** · package `vn.khosach.reader`.
- Tinh chỉnh giao diện + tối ưu sâu tính năng đang có (danh sách ứng viên ở plan §E5).
- **FULL và LITE giữ nguyên** phân phối ngoài (web/SFTP) — Elite không thay thế 2 nhánh này.

## Quy tắc tách bạch (tránh nhầm lẫn phiên bản)

| | FULL | LITE | **ELITE** |
|---|---|---|---|
| Marker bundle | `V1.3.82-s2s3r-20261203` | `V2.0.57-lite-s2s3r-20261203` | `V3.0.16-elite-20261203` (E5.3 + E5.4 SAF write/OTA + syncbox tree + E5.5 skeleton thư mục + E6a fix FM + E6b fix race picker SAF + E6c shortcut "AI Học Tập" + **E6d chuẩn hoá path + chống trùng sách + chặn/ẩn `..` ở root + E6e ô ảo AI study trong thư viện + E6f sync UP đọc sách qua bridge**) |
| Tên APK | `KhoSach-V…` | `KhoSachLite-V…` | `KhoSachElite-V…` / APK test `*-elite-*` (đã build) |
| Package | `org.koreader.launcher` | `org.koreader.launcher` | **`vn.khosach.reader`** (chốt #1) |
| `targetSdk` / `minSdk` | 30 / 18 (giữ) | 30 / 18 (giữ) | **36 / 24** (chốt #2) |
| Quyền file | All-files (giữ) | All-files (giữ) | **SAF/MediaStore — không All-files** (chốt #3) |
| Kênh phân phối | web/SFTP | web/SFTP | **Google Play** |

- **Tài liệu của bản Elite chỉ nằm trong `elite/`** — không trộn vào `HANDOVER-*.md` ở gốc.
- **Pipeline Elite ĐÃ có** (làm xong E2): `stage-apk.sh` nhánh `ELITE=1` · `verify-lite.lua` nhận
  `-elite-` · `build-apk.sh elite` (`ANDROID_FLAVOR=Elite`) · gate 3 nhánh FULL/LITE/ELITE xanh.

## Cấu trúc

| File | Nội dung |
|---|---|
| `KEHOACH-ELITE-20261201.md` | Kế hoạch: yêu cầu CH Play kiểm lại 01/12 · thực trạng (file:dòng) · gap P0 · lộ trình E1–E6 · 6 quyết định đã chốt · rủi ro · **§8 nguyên tắc thực thi** |
| `PHIEU-E32-AAB-20261202.md` · `PHIEU-E4-16KB-20261203.md` | **Phiếu việc KẾ: E4 16KB** — pipeline AAB đã xong (E3.2 ✅) · các phiếu đã làm: `PHIEU-E2b3b-…`, `PHIEU-E2b4-…`, `PHIEU-E32-…` |
