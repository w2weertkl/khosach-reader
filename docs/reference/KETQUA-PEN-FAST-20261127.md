# KẾT QUẢ — Tăng tốc nét bút Tab8C, đợt 2026-11-27

> Hồ sơ đo + quyết định sau một ngày thử trên máy thật. **Bàn giao + việc còn lại: `HANDOVER-PEN-FAST-REFRESH.md` (S1–S5).**
> Bằng chứng API: `docs/reference/PROBE-EPD-TAB8C.md`. Baseline trước khi sửa: `docs/reference/baseline-tab8c-20261126/`.
> Máy: Boox **Tab8C**, `adb -s 9E0C3DC4`, KOReader `org.koreader.launcher`.

## 1. Chuỗi bản thử (mỗi bản 1 thay đổi)

| Bản | Thay đổi | Kết quả trên máy |
|---|---|---|
| V1.3.51 | scheme SCRIBBLE + turbo 100/0 theo từng nét | viết chậm **mực hiện ngay**, không nháy/ghost; viết rất nhanh còn trễ |
| V1.3.52 | thêm `handwritingRepaint` **mỗi frame** | **tệ hơn** (trễ cả chậm/nhanh, nét 2 không hiện ngay) → revert |
| V1.3.53 | build lỗi cú pháp plugin (comment dính `local function`) | app báo `Error when loading … '<eof>' expected` → phát hiện **gate mù viettrang** |
| V1.3.54 | sửa cú pháp + **thêm viettrang vào syntax-check `verify.sh`** | plugin load lại bình thường |
| V1.3.55 | gộp lưu file sau commit (0.5s) | hết khựng giữa nét 2, nhưng còn khựng khi timer rơi vào nét sau |
| V1.3.56 | chỉ lưu khi **không có nét đang vẽ** + 0.5s idle | hết khựng giữa nét |
| V1.3.57/58 | palm/ear rejection: nuốt gesture ngón khi bút hạ + 0.22s sau; bỏ auto-start nét từ `pan` | hết loạn cảm ứng khi tì tay |
| V1.3.60–62 | log chẩn đoán `pen-stroke` (events/points/maxgap/palm/paint) | xác định: **không mất sự kiện bút**, `palm=0` |
| V1.3.63 | sửa `ffi/util.gettime()` (trước dùng sai `gettimeofday` → mốc 1 giây) | 0.22s và paint ms đo đúng |
| V1.3.64 | **cache toạ độ màn của nét** (chỉ transform điểm mới) + invalidate khi trang/zoom/pan/scroll | `paint_avg` 1–4ms, `paint_max` ≤6ms trên trang mới |
| V1.3.65 | **linger 1.5s** (không toggle scheme giữa nét) + bật prediction | delay **7/20 → 4–5/20**, cảm giác bám bút, không kẹt |
| V1.3.66 | default-ON riêng Tab8C (fast refresh + prediction) | phát hành V3.3.50 / V2.0.25 |
| V1.3.67 | đổi tên menu **Nét nhanh / Dự đoán nét bút**, ẩn mục trên máy khác | phát hành V3.3.51 / V2.0.26 |

## 2. Số liệu đo (máy thật)

### 2.1 Trang mới, 20 nét nhanh (V1.3.64)

| Chỉ số | Giá trị |
|---|---|
| `viettrang-pen: enter` / `exit` | **20 / 20** |
| `pen-stroke` | **20** (tất cả `pen_up`, không abort/cancel) |
| `paint_avg` / `paint_max` | **1.2–3.9ms / 1.7–5.9ms** |
| `events` mỗi nét | 137–184 |
| `points` mỗi nét | 98–158 |
| `palm` | **0** (không có gesture ngón nào lọt vào app khi bút hạ) |
| `save failed` | **0** |
| Cảm nhận chủ dự án | **7/20 nét bị delay** (hiện chậm, **không mất nét**) |

### 2.2 Trang cũ đã tích 293 nét (V1.3.62, trước cache)

| Chỉ số | Giá trị |
|---|---|
| `paint_avg` | 5–20ms (có nét 19.7ms) |
| `paint_max` | **34–66ms** (có frame 66.5ms) |
| Hệ quả | frame bị rơi → nhiều nét không hiện lên panel |

⇒ **Cache toạ độ có tác dụng rõ**: cùng kiểu viết, `paint_max` từ 30–66ms xuống ≤6ms trên trang mới. Chi phí render trước đây tăng theo **tổng số nét trên trang** vì mỗi frame transform lại toàn bộ điểm.

### 2.3 A/B fast refresh (bản V1.3.63, trang đã tích nhiều nét)

| Trạng thái | Nét không hiện |
|---|---|
| Bật `pen_fast_refresh` | ~7/20 |
| Tắt `pen_fast_refresh` | ~7/20 |

⇒ Không phải do scheme/turbo. Về sau xác định: trang test quá tải (293 nét/5,15MB) + frame rơi, không phải mất dữ liệu.

### 2.4 Linger 1.5s + prediction (V1.3.65)

| Chỉ số | Giá trị |
|---|---|
| `pen_up` | 26 |
| `PenRefresh: enter controller` / `exit controller` | **3 / 3** (linger tránh **23** lần toggle scheme) |
| `paint_avg` / `paint_max` | 1.3–4.9ms / ≤7.9ms |
| Cảm nhận chủ dự án | delay **7/20 → 4–5/20**; prediction cho **cảm giác bám bút**; không kẹt fast mode; tì tay nét cuối hơi delay |

⇒ Linger hoạt động đúng (gần như cả phiên viết chỉ 1 lần vào/ra fast mode). **Delay còn lại không phải do
toggle scheme**; nằm ở pipeline update/panel (blit toàn màn + waveform hệ thống). Prediction bù được một phần.

### 2.5 Camera 240fps — S3, chưa đo

Chưa có số **pen-to-ink** khách quan; mới có cảm nhận 7/20 (trước) → 4–5/20 (sau). Phương pháp S3:
quay 240fps, cùng sách/trang/tốc độ, 20 nét/lần, lặp 3 lần cho 4 tổ hợp **fast ON/OFF × prediction ON/OFF**;
đếm frame từ đầu bút chạm màn → pixel mực đầu tiên; ghi p50/p90.

| Tổ hợp | p50 (ms) | p90 (ms) | Ghi chú |
|---|---|---|---|
| fast OFF / prediction OFF (baseline) |  |  |  |
| fast ON / prediction OFF |  |  |  |
| fast OFF / prediction ON |  |  |  |
| fast ON / prediction ON (bản phát hành) |  |  |  |

**Dữ liệu LOG thay thế (KHÔNG phải camera — V3.3.51 thật trên Tab8C, 27/11 13:51, 2 nét trên trang đã có nét):**

| Nét | ms | events | points | maxgap | palm | paint_avg | paint_max |
|---|---|---|---|---|---|---|---|
| 1 | 628 | 315 | 281 | 82ms | 0 | 15.1ms | 37.4ms |
| 2 | 1257 | 645 | 456 | 74ms | 0 | 14.4ms | 16.9ms |

Log cùng phiên xác nhận: `PenRefresh: linger: fast mode kept for 1500ms` + `reflect enter scheme=true`
(2 nét chỉ 1–2 lần vào fast mode = linger đúng), `Patching failed` = 0, `Error when loading` = 0.
⇒ `paint_*`/`maxgap`/`palm` đo được từ log; **pen-to-ink vẫn phải đo bằng camera 240fps (S3)** — bảng trên còn trống.

## 3. Dữ liệu có mất không? **Không**

- Log 47 nét → **47 `enter` + 47 `pen_up`**.
- Store sách test cũ: **293 nét / 60.279 điểm**, file 5.150.425 B.
- Sách test mới (V1.3.64): 20 nét → 20 nét trong store, không lỗi ghi.
- “Mất nét” ở các bản trước = **không hiện lên panel**, dữ liệu vẫn còn (lật trang/repaint sau sẽ hiện).

## 4. Vấn đề còn lại (chấp nhận tạm)

1. **Delay khi viết dồn dập**: sau linger + prediction còn **~4–5/20 nét** hiện chậm (trước 7/20).
   Render Lua ≤8ms; phần còn lại nằm ở **pipeline update/panel** (blit toàn màn + waveform hệ thống).
2. `maxgap` trong log có nét 0,5–1,1s — **có thể là thời gian giữ bút trên màn trước khi kéo**, chưa đủ kết luận là nghẽn; cần đo riêng nếu muốn.
3. **Trần file 5MiB/sách** (`Pagestore.LIMITS.max_file_bytes`): sách test cũ đã 5,15MB → sát trần; trang thật bình thường không tới mức này, nhưng cần biết.
4. Bất thường chưa giải thích: giữa 2 lần pull, trang 15 giảm 24 → 19 nét (có thể do erase/tai chạm hoặc thứ tự ghi; **không tái diễn** ở sách mới). Theo dõi nếu gặp lại.
5. `EACAppConfig:org.koreader.launcher` **vẫn 0** sau cài lại + reboot (xem baseline §2.1); hệ thống **không có** setting palm rejection chuẩn.

## 5. Môi trường / vận hành (bẫy đã gặp)

- **`uninstall` xoá EAC config** của app; reboot **không** tạo lại.
- Sau `uninstall` + `install`, package có thể bị **Onyx auto-freeze disable** (`enabled=3`) giữa lúc giải nén bundle →
  app báo “Activity class does not exist”, marker kẹt bản cũ. Xử lý: `adb shell pm enable org.koreader.launcher`,
  mở lại app và **giữ foreground** tới khi log có `deploy bundle installed`.
- `verify.sh` trước đây **không syntax-check viettrang** → đã thêm `$KO_STAGE/plugins/viettrang.koplugin/*.lua`.
- Mỗi lần đổi file bundle phải bump marker 4 chỗ + `stage-apk.sh` + `verify.sh --full` + `check-docs.sh`.

## 6. Hướng pha kế (đề xuất, cần chốt)

| Hướng | Việc | Kỳ vọng | Rủi ro/chi phí |
|---|---|---|---|
| **A. Linger** | Giữ fast mode ~1–2s sau nét thay vì bật/tắt mỗi nét | Giảm số lần đổi scheme → ít stall panel hơn | Thấp; đổi 1 hằng + logic exit |
| **B. Prediction** (đã code, đang TẮT) | Bật `viettrang_pen_prediction` | Bù cảm giác trễ khi viết nhanh, không đụng panel | Thấp; overshoot nhẹ ở góc gấp |
| **C. Raw drawing firmware** (P4b) | `TouchHelper.openDrawing`/`setRawDrawingEnabled` + lưu bitmap theo lực | Đúng cơ chế NeoReader: mực do firmware, gần như không trễ | **Cao**: kiến trúc, SDK, 2 nguồn vẽ |
| **D. Chấp nhận** | Giữ V1.3.64, tắt thử nghiệm, quay lại việc khác | Ổn định, không rủi ro | Delay khi viết dồn dập vẫn còn |

**Khuyến nghị (đã thử A+B 27/11):** linger + prediction đưa delay từ 7/20 xuống **4–5/20**, cảm giác bám bút,
không kẹt fast mode. Phần còn lại là pipeline panel → nếu cần hết hẳn thì sang **C (raw drawing firmware)**;
nếu chấp nhận thì dừng ở V1.3.65.

## 7. Trạng thái mã nguồn

- Cờ `pen_fast_refresh`: **mặc định theo máy** — Tab8C BẬT, máy khác TẮT; gate `onyx + tab8c`, lỗi → Noop.
- File: `device/pen/*` (Kotlin), `LuaInterface.kt`, `MainActivity.kt`, `assets/android.lua`,
  `viettrang.koplugin/{penrefresh,main,inputadapter,viewlayer}.lua`, `stage-apk.sh`, `verify.sh`, `verify-lite.lua`.
- **Phát hành 27/11**: FULL `KhoSach-V3.3.51-penfast-20261127.apk` (bundle `V1.3.67-penfast-20261127`,
  sha `64bac917a375…`) · LITE `KhoSachLite-V2.0.26-penfast-20261127.apk` (bundle
  `V2.0.42-lite-penfast-20261127`, sha `16001311fd71…`) — ký `CN=Kho Sach`, backup SFTP.
  Default-ON riêng Tab8C cho **Nét nhanh** + **Dự đoán nét bút** (máy khác OFF; mục "Nét nhanh" ẩn trên máy khác).
- APK test trong ngày: `V1.3.65-penfast15` (sha `87678e49…`) — bản đo linger/prediction;
  bản phát hành V1.3.67 thêm default-ON Tab8C + đổi nhãn menu.
- Test book trên máy: `/sdcard/ebooks/penfast-test.txt`, `penfast-test2.txt` — **đã dọn 27/11**
  (cùng 4 sidecar test).

**Cập nhật 27/11 — đã thử đường A (spike): FAIL.** Bơm điểm vào `View.startStroke/addStrokePoint/
finishStroke` (kèm scheme 3 + turbo 100 + PenState 1 + region) → API **gọi được hết** (0 lỗi hidden API),
`setEpdTurbo` chạm hardware (`HWEpdcManager: ET 100`), nhưng **firmware KHÔNG vẽ mực** — chủ dự án nhìn
trực tiếp 22 vòng + 1 vòng 30s: không có đường chéo. ⇒ Đường A **dừng**; còn **C** (thêm AAR `onyxsdk-pen`)
hoặc chấp nhận 4–5/20. Chi tiết: `docs/reference/PLAN-S2-RAWDRAW-20261127.md` §9.

**Cập nhật 27/11 — spike C (onyxsdk-pen) — C1 PASS nhưng cần hidden API.** Thêm AAR + cờ
`penRawDrawProbe`: điểm về SDK (`raw BEGIN … pressure`) và **MotionEvent vẫn tới app** (dữ liệu không
mất) — nhưng firmware **chỉ vẽ mực khi `hidden_api_policy=1`** (policy stock chặn
`ViewUpdateHelper.getEpdToViewMatrix()` → `pointMatrix: null` → không có điểm). Với policy=1: chủ dự
án **"viết rất mượt"** (2 cửa sổ SF, `denied=0`). Path APP nhận điểm nhưng không hiện mực.
Đã revert policy=0 + cài lại release V3.3.51. Chi tiết: `PLAN-S2-RAWDRAW-20261127.md` §10.
