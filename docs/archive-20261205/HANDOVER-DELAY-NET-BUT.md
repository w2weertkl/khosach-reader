# HANDOVER — Giảm delay nét bút trên Tab8C (phần CODE chưa làm)

> Chuyển giao 2026-11-26. **Nghiên cứu đã xong** → đọc `docs/reference/KHAOSAT-DELAY-NET-BUT-20261126.md`
> trước khi code (evidence, số liệu, cách tái lập). File này = việc cần làm, thứ tự, rủi ro, cách test.
> Trạng thái: **CHƯA CODE**. Chưa plan chi tiết từng file → khi bắt đầu làm mục nào thì viết plan riêng cho mục đó.
>
> **CẬP NHẬT 2026-11-26 — ĐÃ DUYỆT THỨ TỰ MỚI: thi hành theo `HANDOVER-PEN-FAST-REFRESH.md`.**
> **P1 cũ (thêm `tab8c` vào `DeviceInfo.kt`) HOÃN/BỎ**: nó bật `hasEinkSupport=true` toàn cục
> (`Device.kt:17`) và cờ này bị cache lúc load module (`framebuffer_android.lua:9,148-188`) → đổi hành vi
> **mọi** lần refresh khi đọc sách, trong khi `OnyxEPDController` `getMode()="full-only"` chỉ gửi FULL
> (mode 98) chồng lên EAC đang `enable=true`. Thay bằng **fast refresh theo từng nét** (reflection
> `View.enterScribbleMode` / `setEpdTurbo` / region limit) sau cờ `pen_fast_refresh`, **mặc định tắt**.
> Bảng P1–P4 dưới đây giữ làm tham chiếu lịch sử, **không còn là thứ tự thi hành**.

## 0. Tóm tắt vấn đề

Nét bút KOReader (proto-viettrang) trên **Onyx Boox Tab8C** trễ hơn trình đọc gốc (NeoReader/kreader).
Paint cost app-side đã đo **1.8–7.4ms** (ADB-TEST V3.9) → **không phải bottleneck**.
Delay nằm ở 3 chỗ: **(1)** KOReader tự render+blit, không có lớp mực firmware như `onyxsdk-pen`;
**(2)** Tab8C không có EPD driver trong `DeviceInfo` → KOReader **không gửi waveform nào**, refresh do hệ thống Boox tự quyết;
**(3)** thiếu stroke prediction. Chi tiết + bằng chứng: `KHAOSAT-DELAY-NET-BUT-20261126.md`.

## 1. Thứ tự đề xuất cũ (ĐÃ BỊ THAY THẾ 26-11 — giữ để tham chiếu)

| # | Việc | Hiệu quả mong đợi | Rủi ro | Khó |
|---|---|---|---|---|
| **P1** | **Bật EPD cho Tab8C**: thêm entry `tab8c` vào `DeviceInfo.kt` → nhận `OnyxEPDController` (qualcomm) | KOReader **chủ động** gửi waveform (fast/DU cho nét) thay vì chờ system; mở đường cho P2 | `View.refreshScreen` reflection **có target thật** trên framework Tab8C (đã verify) nhưng giá trị `mode` chưa chắc khớp hằng số Qualcomm → **phải test trên máy**, sai = màn hình không refresh hoặc nhấp nháy | TB |
| **P2** | **Refresh theo vùng nét** (không blit nguyên màn): dùng `View.refreshScreen(x,y,w,h,mode)` cho đúng dirty-rect của nét, waveform fast (DU) khi đang viết, GC16 khi nhấc bút | Giảm trực tiếp thời gian panel update cho mỗi frame nét | Phụ thuộc P1; system EAC đang refresh song song (`org.koreader.launcher` refreshConfig **enable=true**) → có thể **double-refresh/nhấp nháy**; cần cách tắt/bỏ qua system refresh cho app (`preventSystemRefresh` gọi `View.setWaveformAndScheme` — **không tồn tại** trên framework Tab8C → catch exception, cần thay bằng API khác hoặc chấp nhận song song và đo) | Cao |
| **P3** | **Stroke prediction trong Lua**: extrapolate đoạn ngắn (1–2 mẫu) từ vận tốc 2–3 điểm cuối của nét LIVE, vẽ dự đoán rồi correction khi điểm thật tới | Mất cảm giác "nét đuổi theo đầu bút"; đã có sẵn dữ liệu (bút 482Hz, `inputadapter` có `v`) | Khác với "lookahead smoothing" **đang bị loại** ở `viewlayer.lua:273-278` (mục đích cũ = không méo nét) — **prediction là lớp khác**, vẫn phải giữ LIVE=RAW cho phần smoothing; sai cách = nét dự đoán overshoot khi đổi hướng | TB |
| **P4** | **Dùng `onyxsdk-pen` cho input** (như Notable): `TouchHelper` + `MotionEventPredictor` + `requestUnbufferedDispatch` | Bỏ ~1 khung gộp InputDispatcher + có prediction cấp SDK | Kotlin/Java side phải bắt pen callback rồi đẩy vào Lua (kiến trúc hiện tại input đi `AInputQueue` native) — **thay đổi lớn**, làm sau cùng; cần maven `repo.boox.com` + jetifier + jniLibs pickFirsts (xem KHAOSAT mục 6) | Rất cao |

**Khuyến nghị: làm P1 → đo lại → rồi P2/P3 song song.** P4 chỉ làm nếu P1–P3 chưa đạt.

## 2. Bắt buộc đọc trước khi sửa file nào

- `docs/reference/KHAOSAT-DELAY-NET-BUT-20261126.md` — toàn bộ evidence (file:line, dex strings, `dumpsys oec_service`).
- `AGENTS.md` — luật phiên, **Verify bắt buộc**, quy trình **gỡ + cài lại APK** sau khi fix.
- `ADB-TEST.md` V3.6–V3.9 — cách đo delay (`VT_PAINT` probe), bẫy `screencap` stale, tọa độ Tab8C.
- `proto-viettrang/README.md` + `HANDOVER-VIETTRANG-Q3-NHANLUC.md` (archive) — hợp đồng P3 **LIVE=RAW** cho nét bút:
  **đổi hợp đồng này cần duyệt riêng** (ghi ở `STATE.md` §Đợt khác).

## 3. Điều kiện tiên quyết / test trên máy thật

- Máy **Tab8C** (đang cài FULL theo `docs/apk-registry.md`), cable, `ADB=$HOME/bin/platform-tools/adb`.
- **P1/P2 phải đo trước khi tin**: sau mỗi lần sửa, chạy trên máy:
  1. `adb logcat -s EPD` — dòng `requested eink refresh, type: …` = reflection gọi `View.refreshScreen` **thành công** (P1 PASS);
     exception `NoSuchMethod`/`IllegalArgumentException` = mode sai → sửa hằng số, **không** bỏ qua.
  2. Mở menu KOReader (swipe từ trên) → màn hình phải refresh bình thường, **không nhấp nháy đôi** (double-refresh = system EAC song song → sang P2 xử lý).
  3. Viết nét bút thử: mực hiện ngay, không vệt ghosting nặng, nhấc bút không để lại vệt.
  4. `grep -c "Patching failed" ` sau boot = 0; `grep -aE 'attempt to|Failed to run script' keep.log` = 0 lỗi Lua.
- **Đo delay (nếu cần số cứng trước khi chốt P3)**: bút thật + `getevent -lt /dev/input/event3` (pen down/move)
  đối chiếu `logcat -v epoch` dòng refresh — phương pháp đầy đủ ở KHAOSAT mục 5.
  *(shell inject evdev bị SELinux deny — không thể giả lập bút bằng `sendevent`.)*

## 4. Ràng buộc kỹ thuật đã biết (không được phá)

1. **Hợp đồng P3: LIVE = RAW cho nét bút** (`viewlayer.lua`) — smoothing/thư pháp chỉ ở COMMIT.
   Prediction (P3 ở trên) là **lớp bổ sung**, không phải lý do để đổi LIVE sang smoothed.
2. **Không sửa `.env`/keystore/`.git`**, không `sudo`, không commit khi chưa xác nhận.
3. Bump **marker 2 nhánh FULL+LITE** trong `deploy/stage-apk.sh` + `verify-lite.lua` nếu sửa file trong bundle
   (luật mới ở `AGENTS.md`) → sau đó **gỡ + cài lại** APK trên máy debug (không dùng `install -r`).
4. Gate: `bash deploy/verify.sh --quick` (docs-only) hoặc `--full` (có sửa code) → exit 0, dán output thật.
5. Sau khi fix xong: **gỡ + cài lại APK** trên máy đang debug rồi mới test (quy tắc 2026-11-26).

## 5. Việc chưa chốt (hỏi chủ dự án nếu đụng)

- **Thứ tự P1–P4**: bảng ở mục 1 là đề xuất, chưa được duyệt.
- **P2 có cần tắt system EAC refresh cho KOReader không** (đòi hỏi broadcast/thiết bị level — chưa research).
- **P4 có đáng làm không** (thay đổi kiến trúc input lớn) — chỉ làm khi P1–P3 không đủ.
- Giá trị `mode` của `View.refreshScreen` trên Tab8C: **chưa xác định** (framework không lộ hằng số;
  `QualcommEPDController.kt` đang dùng hằng số Qualcomm `EINK_WAVEFORM_*`) → test thực nghiệm, xem mục 3.1.

## 6. Câu hỏi thường gặp khi tiếp nhận

- **"Tại sao không tối ưu Lua render trước?"** → đã đo 1.8–7.4ms (V3.9), không phải bottleneck.
- **"Tab8C có driver EPD không?"** → **Không**: `DeviceInfo.kt` không có `tab8c` → `FakeEPDController` →
  KOReader chưa từng gửi waveform (bằng chứng 3 nguồn, xem KHAOSAT mục 2).
- **"Có thể dùng onyxsdk-pen như Notable không?"** → được, SDK công khai trên `repo.boox.com`,
  nhưng kiến trúc input KOReader khác (native AInputQueue) → là P4, không phải bước đầu.
- **Chưa đo được pen-to-panel?** → đúng, cần bút thật (KHAOSAT mục 5); chưa có số thì **không chốt P3 xong**.
