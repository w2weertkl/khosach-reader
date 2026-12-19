# Báo cáo P1 — PDF trang cố định (đợt "trước khi sửa code")

2026-11-15 · Theo `KEHOACH-TEST-PDF-EPUB-PRC-20261115.md` §1 (Báo cáo P1).
**Phạm vi đã chạy: giai đoạn "Trước khi sửa code" + chốt WARN rotation.**
Các case Vẽ/lưu (P1 test 1–10) **NOT_STARTED** vì tính năng viết lên trang
**chưa được triển khai** (plan §3.2: không gọi PASS khi chưa có chức năng).
Không sửa code/data người dùng trong đợt này; không push/build/cài APK.

## 1. Phép đổi tọa độ thật + tolerance

### 1.1 Đường code (đọc mã — KHÔNG phải kết quả máy)

- `screenToPageTransform`/`pageToScreenTransform`
  (`readerview.lua:302-328`) → `getScrollPagePosition`/`getSinglePagePosition`
  (`readerview.lua:415-491`): đổi tọa độ theo `state.zoom`, `state.offset`,
  `state.visible_area` — **không dùng `state.rotation`**.
- `state.rotation` (`readerview.lua:87`, gán ở `:1047`) là relic của module
  `ReaderRotation` **đã gỡ trong KOReader #12658** → luôn = 0. Comment xác nhận:
  `document.lua:491` "We rotate our *Screen* bb on rotation (SetRotationMode),
  not the document".
- Xoay thật: `onSetRotationMode` → `Screen:setRotationMode` + `rotate()`
  (`readerview.lua:901-929`) → `SetDimensions`/`recalculate()` tính lại
  `state.zoom/offset/visible_area` theo màn hình mới. **Render và transform dùng
  chung `state`** → xoay ngụ ý được xử lý, không cần tham số rotation trong
  phép đổi tọa độ.
- `dc:setRotate(rotation)` trong `renderPage` (`document.lua:410-501`) chỉ chạy
  với `state.rotation` (=0) → codepath "hardly ever exercised" (comment #12658).

**Kết luận:** rotation đi qua metadata + render, không tham gia transform Lua.
Điều này **phải chứng minh trên máy thật** → đã làm (§3).

### 1.2 Vòng thử độc lập tại host — `test-roundtrip-transform.lua`

| Case | Vòng thử | Số liệu thật | Tolerance khai báo | Kết quả |
|---|---|---|---|---|
| P1-A | page → screen → page (single page) | max_err = **1.0** đơn vị trang (do `floor(x*zoom+0.001)`); 28/112 điểm ngoài vùng nhìn trả **NIL** (đúng) | < 1/zoom đơn vị trang | PASS |
| P1-B | screen → page → screen (chạm màn hình, tọa độ nguyên) | max_err = **0.0000000000 px** | < 1e-6 px | PASS |
| P1-C | rotation 0/90/180/270 trong transform Lua | rotation **không tham gia** (cùng kết quả mọi giá trị) | — | **WARN → đã chốt máy (§3): PASS** |
| P1-D | qua Dispatcher (`screenToPageTransform`/`pageToScreenTransform`) | không FAIL | như trên | PASS |
| P1-E | scroll mode, 2 trang + page_gap | điểm chạm biên dưới trang 1 (y=h) rơi vào **khoảng gap** → sang trang 2, y âm | — | QUAN SÁT (xem §5) |
| P1-F | biên: rect hoàn toàn ngoài vùng nhìn | trả **nil**, không sai tọa độ | — | PASS |

```
RESULT: 221 cases, 0 FAIL, 1 WARN          (WARN = P1-C, đã chốt §3)
ROUNDTRIP_TRANSFORM_VERIFY_OK   exit=0     (chạy lại 2026-11-15, docker alpine lua5.1)
```

## 2. Fixture — `fixture-p1.pdf` (6 trang, deterministic)

Sinh bằng `gen-fixture-pdf.py` (văn bản ASCII tự sinh, không lấy sách thật;
tmp → validate → rename). Validate trong script: đúng 6 trang, có `/PageLabels`
bắt đầu ở 5, có `/CropBox [60 60 535 782]`, ảnh scan, `/Rotate 0`.

| Trang | Tính chất (plan §1 yêu cầu) | Ảnh evidence trên máy |
|---|---|---|
| P1 | A4 595×842, Rotate 0, dấu tham chiếu (viền 36,36–559,806; crosshair 300,400 & 72,72) | `evidence-p1-trang1.png` (đồng hồ 20:32) |
| P2 | kích thước KHÁC (A5 420×595), crosshair REF-P2-CENTER | `evidence-p1-trang2.png` (20:35) |
| P3 | PageLabels bắt đầu ở 5 | `evidence-p1-trang2.png` (đầu P3) |
| P4 | ảnh scan toàn trang (DeviceGray, không text layer) | `evidence-p1-trang3.png` (20:35) |
| P5 | CropBox khác MediaBox + nội dung ngoài crop | `evidence-p1-trang4.png`, `evidence-p1-trang5-cropbox.png` (21:01) |
| P6 | vùng trắng lớn + ảnh nhỏ (60,520)–(180,610) + ít chữ | `evidence-p1-trang6-blank.png` (21:01) |

- Fixture **khớp md5 byte** ở 3 nơi: host `349881480d3989161a1ef96a5bc2dd06`,
  máy `Download/testfix-pdf-epub-20261115/fixture-p1.pdf` (cùng md5),
  regenerate chạy lại → **IDENTICAL** (cmp).
- Ảnh evidence đọc lại được, mở đúng fixture trên Tab8C (title "FIXTURE P1..P6"
  khớp nội dung sinh ra).

## 3. Chốt WARN rotation trên máy thật (P1-C) — **PASS**

**Phương pháp:** 2 ảnh screencap **cùng trang P6** ở 2 orientation (ảnh nhỏ P6
+ tiêu đề có tọa độ trang biết trước). Với từng ảnh, giải affine
`screen = off + scale × page` từ 4 anchor **chính xác tuyệt đối** của fixture:
ảnh nhỏ P6 (page x 60→180, from-top 232) và baseline tiêu đề (from-top 42).
Sau đó đổi tọa độ màn hình → trang của **6 dấu hiệu độc lập** (không dùng để
fit) và so giữa 2 orientation. Tool: `rot-check.py`, output thật:
`rot-check-output.txt` (`ROTATION_CONSISTENT_OK`, exit=0).

| Tham số | Portrait (`evidence-p1-trang6-blank.png`, clock 21:01) | Landscape (`evidence-p1-sau-xoay.png`, clock 21:12) |
|---|---|---|
| scale x | 3.5917 px/pt | 4.8083 px/pt |
| scale y | 3.5737 px/pt | 4.7895 px/pt |
| lệch sy/sx (độ toàn phần) | −0.50% | −0.39% |

Hai ảnh **khác zoom (3.59 vs 4.81 px/pt) và khác offset cuộn** → test mạnh:
phép đổi tọa độ phải tự thích ứng.

**Đối chiếu tọa độ trang thu được giữa 2 orientation** (tolerance khai báo: **≤ 2 pt**):

| Dấu hiệu độc lập | portrait (pt) | landscape (pt) | \|lech\| |
|---|---|---|---|
| phụ đề — top | 57.39 | 57.24 | **0.15** |
| phụ đề — left (page x=60) | 60.28 | 60.42 | **0.14** |
| phụ đề — right (`whitespace.`) | 316.43 | 316.85 | **0.42** |
| tiêu đề — top (độ cao F2) | 28.29 | 28.43 | **0.14** |
| tiêu đề — left (page x=60) | 61.67 | 61.46 | **0.21** |
| tiêu đề — right | 443.11 | 443.92 | **0.81** |

→ **max \|lech\| = 0.81 pt ≈ 3–4 px** (dưới tolerance 2 pt).

**Kiểm tra tuyệt đối** (không đối chiếu, so thẳng với fixture): phụ đề top →
57.39/57.42 (mong đợi 67 − capheight(F1,13)≈9 ≈ 58); tiêu đề left →
61.67/61.46 (mong đợi 60 + left bearing ≈1–2pt). **Khớp cả 2 orientation.**

**Bằng chứng đồng thời:**
- Log máy: `WindowManager: Display id=0 rotation changed to 3 from 0` lúc
  **11-15 21:12:22.432** (và quay lại `0 from 3` lúc 21:52:29) —
  `evidence-rotation-log.txt`.
- Ảnh landscape gắn đồng hồ **21:12** (chụp ngay sau khi xoay), portrait **21:01**
  (trước khi xoay) → khớp log.
- **Kết luận: phép đổi tọa độ dùng chung state với render, đứng yên trước/sau
  khi xoay 0↔3 (landscape) trên máy thật. WARN đóng lại.**

**Giới hạn của lần chốt này (trung thực):**
- Mới xoay 0 ↔ 3 (portrait ↔ landscape) trên máy; chế độ 1/2 (90°/180° còn lại)
  đi cùng một đường code `onSetRotationMode → recalculate` nhưng **chưa tách
  test riêng**.
- Đây là tiền đề (tọa độ trang), **chưa** phải test "nét vẽ giữ vị trí sau xoay"
  (case P1-4 của test trình tự — chờ tính năng).

## 4. Baseline & rollback

- **Baseline code:** `baseline-code-20261115.md5` (58 file: patches, plugins,
  settings template — sao từ `/tmp/opencode/pdfepub-baseline-20261115/code.md5`,
  18:29). **Recheck 2026-11-15:** chạy lại md5 → chỉ `STATE.md` đổi (do phiên
  này cập nhật nhật ký); **toàn bộ code deploy không đổi**.
- **Fixture:** md5 `349881480d3989161a1ef96a5bc2dd06` (host = máy = regen).
- **Trạng thái sách trên máy:** `.sdr/metadata.pdf.lua` của fixture:
  `text_wrap=0`, `rotation_mode=1`, `kopt_page_scroll=1`, **`annotations={}`**
  → **không có nét/annotation nào** (đúng: tính năng chưa có).
- **Ghi chú người dùng:** 4 file `notes/*.json` — 0 match `fixture`/`KHO-VE`
  (không bị đụng, không đọc nội dung).
- **Rollback:** đợt này không sửa code/data → không cần rollback; mọi file test
  nằm trong `testfix-pdf-epub-20261115/` (riêng biệt, không vào bundle APK).

## 5. Quan sát & giới hạn PDF cho prototype (chưa phải FAIL)

1. **Scroll mode + page gap (P1-E):** điểm chạm ở biên dưới trang (y = h) rơi
   vào khoảng gap → ánh xạ sang trang kế, y âm. **Prototype vẽ phải clamp/bỏ
   điểm này** — ghi vào yêu cầu thiết kế, không coi là lỗi transform.
2. **CropBox:** `OUTSIDE-CROP-MARK-30-30` (page x=50 < crop x₀=60) vẫn hiện
   trên máy (bị cắt bởi mép màn hình zoom, không bị clip ở x=15 ≈ page 60) →
   viewer **render MediaBox, không clip theo CropBox**. Prototype lưu tọa độ
   phải **chốt một hệ quy chiếu duy nhất** (MediaBox như viewer) để nét không
   lệch giữa các trang có crop khác nhau.
3. **Ảnh scan P4:** không text layer → nếu sau này muốn "vẽ theo chữ/anchor"
   thì trang scan không có anchor; với sidecar tọa độ trang thì không ảnh hưởng.
4. **Zoom/scroll đổi liên tục:** transform phụ thuộc `state.zoom/offset` —
   sidecar **bắt buộc lưu tọa độ trang gốc, không tọa độ màn hình** (đã đúng
   đề xuất trong plan §1).
5. **PageLabels:** fixture có PageLabels (validate trong gen script) nhưng
   **footer các ảnh evidence không hiển thị số trang** → chưa quan sát được
   "5..10" trên máy. Chưa kiểm chứng — cần case riêng (bật footer/skim) nếu coi
   đây là yêu cầu nghiệm thu.
6. **Auto-straighten / threshold / text-wrap:** chưa bật trong test; các tính
   năng này đổi geometry → **phải giới hạn/cảnh báo khi bật cùng chế độ vẽ**.

## 6. Bảng case tổng hợp

### Bảng A — "Trước khi sửa code" (plan §1) — ĐÃ CHẠY

| ID | Yêu cầu | Kết quả | Bằng chứng |
|---|---|---|---|
| A1 | Fixture đủ 6 tính chất (0°, size khác, label≠1, scan, crop khác, trắng/ảnh) | **PASS** | §2 + 6 ảnh evidence |
| A2 | Vòng thử độc lập transform, ghi tolerance | **PASS** — 221 cases, 0 FAIL | `test-roundtrip-transform.lua`, §1.2 |
| A3 | Kiểm xoay (host WARN → máy) | **PASS** — max 0.81 pt ≤ 2 pt | `rot-check.py`/`rot-check-output.txt`, `evidence-rotation-log.txt`, §3 |
| A4 | Ảnh scan, CropBox, trang trắng render đúng | **PASS** (+quan sát §5.2/5.3) | `evidence-p1-trang3/4/5/6` |
| A5 | Baseline trước test (md5 code + fixture + `.sdr` + note) | **PASS** | §4 |
| A6 | Kiểm tính năng reader ảnh hưởng (zoom/pan/scroll/chuyển trang) | **PASS + quan sát** (P1-E gap) | §1.2, §5.1 |

### Bảng B — Test trình tự P1 (vẽ nét) — CHƯA CHẠY

| Case (plan §1 "Test P1") | Trạng thái | Lý do |
|---|---|---|
| 1 Vẽ + lưu + mở lại · 2 force-stop/phiên mới · 3 zoom/pan tích lũy · 4 xoay 0/90/180/270 của NÉT · 5 trang/crop khác của NÉT · 6 ảnh nền · 7 môi trường lỗi (JSON hỏng…) · 8 giới hạn & hiệu năng · 9 regression highlight/từ điển/AI/TTS · 10 điều kiện PASS đầy đủ | **NOT_STARTED** | Tính năng viết lên trang **chưa triển khai** (chỉ có khảo sát + kế hoạch). Plan §3.2: không mock để gọi PASS. |

→ **Không kết luận "PDF hỗ trợ vẽ đầy đủ"**; reflow PDF (text-wrap/retext)
vốn ngoài phạm vi đợt này.

## 7. Đề xuất hợp đồng dữ liệu sidecar (chưa kiểm chứng bằng prototype)

Theo plan §1 "Hợp đồng dữ liệu đề xuất" — giữ nguyên, tóm tắt: sidecar **JSON
riêng theo document_id**, KHÔNG ghi đè `notes/<id>.json`; mỗi nét: stroke id,
`page_no`, điểm theo **tọa độ trang gốc**, width/color, timestamp, schema
version + content hash; ghi tmp → đọc lại → validate → rename; fail closed.
**Điểm phải lưu tọa độ trang gốc** — §1.2/§3 của báo cáo này chính là bằng chứng
tại sao (state đổi theo zoom/scroll/xoay).

## 8. Mục chưa đạt & quyết định cần chủ dự án

1. **Case vẽ (Bảng B) chưa chạy** — cần chốt (plan §5.1): cho phép viết code
   prototype ở **không gian riêng có baseline, không vào bundle APK** (khuyến
   nghị) hay chỉ làm tiếp test/fixture/report.
2. **UX còn treo** (chưa quyết định → chưa code): lật trang khi đang viết?,
   lưu tự động vs nút Lưu/Hủy?, chính sách reflow?, xuất PDF Ink (plan đã
   đặt ngoài phạm vi).
3. **Xoay 90°/180° còn lại (mode 1/2)** chưa tách test riêng — cùng code path,
   chấp nhận cho giai đoạn tiền đề nếu chủ dự án đồng ý.
4. **PageLabels trên footer** chưa quan sát được (§5.6).
5. Chưa chạy **P2 EPUB/PRC** (chưa được chọn trong phiên này).
6. Chưa **backup `testfix-pdf-epub-20261115/` sang SFTP** (chưa được duyệt —
   theo quy tắc backup cần đồng ý).

## 9. Bằng chứng — file thật (md5)

| File | md5 |
|---|---|
| `fixture-p1.pdf` | `349881480d3989161a1ef96a5bc2dd06` (host = máy = regen) |
| `test-roundtrip-transform.lua` | `9e9f8282843596d275456e616f56e340` |
| `gen-fixture-pdf.py` | `3c5d1d5166828b3fa106cc9e04924f11` |
| `rot-check.py` | `fe0c470110eb3d00193eddbc8e640bc8` |
| `evidence-p1-trang6-blank.png` (portrait, P6) | `7e36d2ab1f31827d543373c6d1253def` |
| `evidence-p1-sau-xoay.png` (landscape, P6) | `1efd674dca94920b062a6e60fcfe9a1e` |
| `evidence-p1-trang1..4, trang5-cropbox, rot90` | xem `md5sum` trong thư mục (đã ghi ở phiên) |

Các file còn lại cùng thư mục `testfix-pdf-epub-20261115/`:
`rot-check-output.txt` (output thật, exit=0), `evidence-rotation-log.txt`
(log rotation máy), `evidence-ocr-p6-portrait/landscape.tsv` (OCR tesseract 5.5),
`baseline-code-20261115.md5`.

**Gate host trước khi bàn giao** (chạy lại 2026-11-15):
`V1_SYNTAX_OK · MY_AI_VERIFY_OK · VLCPLAYER_VERIFY_OK · V1DEFAULTS_VERIFY_OK ·
AMBIENT_VERIFY_OK · RESULT: 225 passed, 0 failed · WRITENOTE_VERIFY_OK
(357 passed, 0 failed) · exit=0`.
