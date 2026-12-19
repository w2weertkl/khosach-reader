# Baseline Tab8C — trước khi làm fast refresh nét bút (2026-11-26)

> Dump máy **thật** trước khi sửa code, làm mốc so sánh cho giai đoạn 2/3
> (`HANDOVER-PEN-FAST-REFRESH.md` §4). Không chứa secret.
> Thiết bị: Onyx Boox **Tab8C**, adb serial `9E0C3DC4`.

## 1. Nhận dạng máy

| Trường | Giá trị |
|---|---|
| `ro.product.manufacturer` / `brand` | `ONYX` / `ONYX` |
| `ro.product.model` | `Tab8C` |
| `ro.product.device` / `name` | `BOOX` / `BOOX` (dùng chung mọi Boox → không dùng để detect) |
| `ro.hardware` | `qcom` |
| `ro.build.version.sdk` | `30` |
| `ro.build.display.id` | `D60_SMT_V02_2022_0309` |

→ Gate `PenRefreshGate` chỉ được match `manufacturer|brand == onyx && model == tab8c`.

## 2. APK đang cài — trước và sau khi cài lại

| | Trước (bản cũ) | Sau (đã cài lại) |
|---|---|---|
| APK | V3.3.35-ownersyncfix2 (không còn file local) | `KhoSach-V3.3.49-s2s3-20261126.apk` (sha `4e5466eb0d32…`) |
| `versionName` | `v2026.07.2-316-g904011670_2026-11-07` | không đổi (cùng base KOReader) |
| `versionCode` | 122622 (minSdk 18 / targetSdk 30) | 122622 |
| Marker trên máy (`/sdcard/koreader/deploy-version.txt`) | **`V1.3.35-ownersyncfix2-20261121`** | **`V1.3.49-s2s3-20261126`** |
| Log Assets | — | `deploy bundle installed: V1.3.49-s2s3-20261126 (copied=477 skipped=1)` |
| `Patching failed` | — | **0** |
| Quyền lưu trữ | — | `MANAGE_EXTERNAL_STORAGE: allow` |

Ghi chú: **không có APK nào chứa bundle `V1.3.50`** — `V1.3.50` mới chỉ là marker bundle đang stage,
chưa build. Cài `V3.3.49` là đúng mốc vì **8 file viettrang trong APK trùng CRC32 100% với code hiện tại**
(`main.lua` `78C3C6A2` · `inputadapter.lua` `2F0BCE67` · `viewlayer.lua` `1BD3CB22` · …).

### 2.1 ⚠️ Tác dụng phụ của `uninstall`: mất `EACAppConfig` của KOReader

`dumpsys oec_service` trước khi gỡ có `EACAppConfig:org.koreader.launcher` (**1** entry);
sau khi gỡ + cài lại: **0 entry** — hệ thống xoá cấu hình EAC theo package và **chưa tạo lại**
dù app đã mở (kiểm sau 42 giây, app đang `mResumedActivity`). Hệ quả:

- Không còn `refreshConfig enable=true / refresh_mode_3 new_speed / updateMode 2 / turbo 5 / antiFlicker 21`
  như mốc KHAOSAT — hành vi refresh hiện do **default của hệ thống** (chưa rõ giá trị).
- So sánh "byte-identical" ở giai đoạn 2 chỉ có nghĩa **sau khi** EAC config được tạo lại.
- Cách khôi phục: **khởi động lại Tab8C** (EAC service quét lại app đã cài) rồi dump lại;
  nếu vẫn thiếu → mở Onyx Settings → "Tối ưu ứng dụng" cho KOReader để hệ thống sinh entry.

⛔ Đừng coi đây là lỗi APK: `Patching failed`=0, bundle giải nén đủ 477 file, app chạy bình thường.

### 2.2 Bản test giai đoạn 1 — `V1.3.51-penfast1-20261126` (chưa phát hành)

| Kiểm | Kết quả |
|---|---|
| Build | `build-apk.sh full` **PASS**, 352 MB, ký `CN=Kho Sach` |
| sha256 (đầy đủ) | xem `09-penfast1-apk.sha256` |
| Bundle sau cài | `deploy bundle installed: V1.3.51-penfast1-20261126 (copied=478 skipped=1)` |
| `Patching failed` | **0** |
| Cờ TẮT (mặc định) | log: `PenRefresh: disabled: pen_fast_refresh is off` (1 dòng, không enter/exit) |
| Cờ BẬT (Noop) | log: `PenRefresh: enabled: impl=1 controller=noop (phase 1 = noop)` |

⚠️ **Hai tác dụng phụ khi cài lại (gặp thật, cần xử lý tay):**
1. Package bị **disable** sau uninstall/install (`enabled=3`, có trong `pm list packages -d`) → app báo
   *"Activity class does not exist"*; sửa bằng `adb shell pm enable org.koreader.launcher`.
   Nếu app bị đưa xuống nền giữa lúc giải nén bundle, Onyx auto-freeze có thể disable lại → marker kẹt bản cũ;
   **giữ app ở foreground** tới khi log có `deploy bundle installed`.
2. `EACAppConfig:org.koreader.launcher` vẫn **0** sau **reboot + mở app** → hệ thống **không** tự tạo lại
   (khác giả thuyết ban đầu). Muốn có lại phải vào Onyx *Tối ưu ứng dụng* của KOReader (chưa làm).

File test trên máy: `/sdcard/ebooks/penfast-test.txt` (xoá khi kết thúc đợt test).

## 3. Config EAC (`dumpsys oec_service`) — mốc "không được đổi"

`org.koreader.launcher` (system quản lý refresh):

```
refreshConfig: enable=true, refreshModeIndex=refresh_mode_3, refreshModeAlias=new_speed,
               updateMode=2, turbo=5, antiFlicker=21, gcInterval=20, animationDuration=50
supportEAC=true
```

`com.onyx.kreader` (app tự lái):

```
refreshConfig: enable=false, refreshModeIndex=refresh_mode_4,
               updateMode=0, turbo=0, antiFlicker=10, gcInterval=20, animationDuration=50
supportEAC=false
```

→ Khớp 100% bảng trong `KHAOSAT-DELAY-NET-BUT-20261126.md` §2. Sau mỗi lần thử fast refresh,
dump lại **hai dòng này** và so byte-identical (trừ timestamp nếu có).

## 4. Bằng chứng KOReader chưa từng gửi waveform

| Kiểm tra | Kết quả |
|---|---|
| `logcat -d -b all | grep -c "requested eink refresh"` | **0** |
| `TestActivity` | "Unsupported device" (ghi nhận từ KHAOSAT §2) |
| `DeviceInfo.ID` cho Tab8C | `Id.NONE` → `FakeEPDController` |

## 5. File trong thư mục này

| File | Nội dung |
|---|---|
| `00-device-identity.txt` | `getprop` 8 trường nhận dạng |
| `01-oec-service-koreader.txt` | 2 dòng `EACAppConfig` (koreader + kreader) |
| `02-oec-service-full.txt` | toàn bộ `dumpsys oec_service` (173 KB, đối chiếu sau) |
| `03-package-version.txt` | versionName/Code, firstInstall/lastUpdate (trước khi cài lại) |
| `03-package-version-after-install.txt` | như trên, sau khi cài lại |
| `04-device-marker.txt` | marker bundle đang chạy (`V1.3.49-s2s3-20261126`) |
| `04-device-marker-before-install.txt` | marker cũ (`V1.3.35-ownersyncfix2-20261121`) |
| `05-eink-refresh-count.txt` | số dòng `requested eink refresh` (0) |
| `05-eink-log-sample.txt` | 20 dòng logcat gần nhất chứa `epd/onyx_pen/rawdraw` |
| `06-bundle-count.txt` / `06-bundle-marker.txt` | bundle staged (478 file / `V1.3.50-…`) |
| `02b-oec-service-after-install-full.txt` | `dumpsys oec_service` sau cài lại (koreader **không còn** entry) |
| `07-oec-service-after-install.txt` | 2 dòng EAC sau cài lại (chỉ còn kreader) |
| `08-install-verified.txt` | marker/bundle log/`Patching failed`/appops/EAC entry trước-sau |

## 6. Còn thiếu (chờ chủ dự án)

1. **Vẽ thử bằng bút trên bản test `V1.3.51`** (cờ `pen_fast_refresh` đang BẬT trên máy): vẽ 3 nét,
   mở/đóng menu, đổi trang → kiểm log `viettrang-pen: enter/exit` cân bằng + `PenRefresh` enter/exit.
2. **EAC config**: reboot **không** tạo lại entry (đã thử). Quyết định: (a) chấp nhận baseline = không có
   `EACAppConfig` (đơn giản, không đụng hệ thống), hoặc (b) mở Onyx *Tối ưu ứng dụng* cho KOReader để sinh lại.
3. Phiên đo camera **240fps** (bút thật): nét ngang chậm + nhanh, 10 lần/kiểu, cả koreader và kreader.
4. Điền bảng checklist hồi quy (`HANDOVER-PEN-FAST-REFRESH.md` §7) trước khi sửa tiếp giai đoạn 2.
