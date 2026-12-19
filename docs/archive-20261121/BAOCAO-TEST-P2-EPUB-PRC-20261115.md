# Báo cáo P2 — Test EPUB / PRC (reflow + định dạng)

- **Ngày**: 2026-11-15 → 2026-11-16 (host UTC), giờ máy Tab8C = host + 7h.
- **Máy**: Samsung/Boox Tab8C `9E0C3DC4` (KOReader V3.3.6 + push lẻ, PID 29178),
  thao tác trực tiếp **bởi người dùng ngồi cạnh máy** + đo bằng **log logcat**
  (`/sdcard/rot.log`). Theo `KEHOACH-TEST-PDF-EPUB-PRC-20261115.md` §2.
- **Phạm vi**: fixture EPUB + PRC tự sinh (ASCII, không sách thật). **Tính năng
  viết/vẽ chưa tồn tại** → các case đụng tới nét = `NOT_STARTED` (giống P1).

## 0. Kết luận tổng

- **EPUB mở bằng CreDocument (crengine)**, reflow hoạt động đầy đủ: đổi cỡ chữ,
  đổi font, đổi lề, khoảng cách chữ, xoay 90/180/270 — **không mất/méo nội dung**.
- **PRC (PalmDOC thuần `TEXtREAd`, compression=1) mở được bằng đúng tuyến cre**
  (`pdbfmt.cpp`) — engine = `CreDocument`. Cỡ chữ/font/xoay đều hoạt động.
- **Dữ liệu không đổi**: 2 file fixture md5 giữ nguyên trước/sau toàn bộ test.
  Chỉ `.sdr/metadata.epub.lua` (metadata riêng của fixture) thay đổi settings.
- **Không đủ bằng chứng cho "nét theo nội dung khi bố cục đổi"**: chưa có nét →
  mọi claim về anchor = `NOT_STARTED`, không suy diễn.
- **Giới hạn bằng chứng máy**: `screencap` trên Tab8C trả **frame cũ** (đã lặp lại
  nhiều lần, md5 không đổi dù log xác nhận widget mới) → ảnh chỉ kèm tham khảo;
  bằng chứng chính = **log + quan sát bằng mắt người dùng** (ghi rõ từng case).

## 1. Fixture & baseline

| Hạng mục | Giá trị |
|---|---|
| `fixture-p2.epub` | 4655 B, md5 `6585dc216ea35ed9c94c81ad67998a80` — 2 chapter, ảnh PNG 120×90, whitespace 500px, anchor `ANCHOR-TARGET-01/02`, token `FIXP2PARnn` |
| `fixture-p2.prc` | 2511 B, md5 `f2dfd83aa354e1b1cdab768c31209b0c` — PDB `TEXtREAd` compression=1 (PalmDOC raw), text HTML prefix, anchor `ANCHOR-PRC-01` |
| Generator | `testfix-p2-epub-prc-20261115/gen-fixture-epub-prc.py` (stdlib, deterministic — regen khớp md5) |
| Vị trí máy | `/sdcard/Download/testfix-p2-epub-prc-20261115/` (md5 khớp host khi push) |
| `.sdr` trước | `metadata.epub.lua` md5 `4cf5147fde200919a9b863dc99f164ba` (tạo 08:06) |
| `.sdr` sau | md5 `2b4ad0bd0ea9db1181f184b3b2fb813c` (+ `.old` `c002fcbf…`) — keys: `copt_font_size=34`, `font_face="Bokerlam San"`, `copt_word_expansion=0`, margins, **`highlights=0`** |
| Fixture md5 cuối | **giữ nguyên** (epub `6585dc21…`, prc `f2dfd83a…` — khớp host) |
| Rollback | Xóa `Download/testfix-p2-epub-prc-20261115/` (fixture + `.sdr` tự sinh). Không đụng sách thật/ghi chú người dùng. |

## 2. Bảng case

| # | Case | Kết quả | Bằng chứng (log/mắt/file) |
|---|---|---|---|
| 1 | Vẽ trên văn bản + reopen + anchor | `NOT_STARTED` | Tính năng viết chưa tồn tại (xác nhận trước khi test) |
| 2 | Đổi cỡ chữ tăng/giảm/(đặt lại) | `EXACT` (phần reflow nền) · nét: `NOT_STARTED` | `08:10 CreDocument: set font size 103→89→103→80` (UI 34, scale ≈2.35); người dùng: *"chữ có to và xuống dòng khác đi"*. **Hạn chế**: chưa chạy bước "đặt lại cỡ mặc định" (giữ cấu hình cho các case sau) |
| 3 | Đổi lề/width (+kết hợp cỡ chữ) | `EXACT` (phần bố cục) | `08:38:06 CreDocument: set page margins 47 36 47 72` + `set page info` repaint; người dùng: *"có dồn"*. Kết hợp với cỡ chữ 34 đang đặt từ case 2. **Bổ sung (ngoài kế hoạch, do người dùng tự test)**: `08:37 set word expansion 15→5→0→15→5` = khoảng cách chữ OK |
| 4 | Đổi font (font có sẵn) | `EXACT` | `08:23:38–49 set font face: Noto Sans Sinhala → Be Vietnam Pro → Bokerlam San`; người dùng: *"có đổi font thật, trang render đúng"* |
| 5 | Vị trí cuối trang (nét bị chuyển trang) | `NOT_STARTED` | Cần nét; chưa có |
| 6 | Vùng không có chữ (anchor nil/invalid) | `NOT_STARTED` | Cần nét; chưa có |
| 7 | Bố cục khác (scroll/một trang/hai cột) | `BLOCKED` | Người dùng không tìm thấy mục "chế độ cuộn" trong menu máy → **bỏ qua theo đồng ý**; page mode mặc định render OK (đã thấy khi đổi cỡ chữ/xoay) |
| 8 | PRC — engine/provider, lỗi mở, các case tương ứng | `EXACT` (1 fixture này) | `08:25:41 opening file …/fixture-p2.prc` → `CreDocument: set font face Noto Serif / set font size 52` → **engine = CreDocument (cre, tuyến PalmDOC qua `pdbfmt.cpp`)**. Cỡ chữ: `08:26:21 set font size 89` ✓ (người dùng xác nhận). Xoay: `onSetRotationMode 3/0/2/3/2` (08:26–08:31) ✓ — người dùng: dọc→ngang *"chữ bị rút lại ít chữ hơn"* (reflow theo chiều, không méo). Font: `08:32:52 set font face Noto Sans Vai` ✓ *"ok bình thường"*. **Không suy luận mọi PRC được hỗ trợ** |
| 9 | Vòng xoay 90/180/270 | `EXACT` | EPUB: `08:17:20 onSetRotationMode 3`, `08:17:36 …2`, `08:19:24 …0`; PRC thêm 3/2/0 (case 8). Người dùng test cả 3 chiều còn lại: *"có đổi hướng (không bị méo hay mất chữ), hoạt động tốt"*. Nội dung giữ nguyên theo xác nhận mắt |
| 10 | Không có text anchor → báo lỗi/hiện trạng thái | `NOT_STARTED` | Cần nét; chưa có |
| 11 | Giới hạn (đổi bố cục lúc vẽ, đóng app, đổi phiên bản, cỡ quá nhỏ/lớn) | `NOT_STARTED` (phần nét/đóng app chưa chạy) | — |
| 12 | Regression (đọc, bôi đen, từ điển, AI, TTS, bookmark…) | `PARTIAL = EXACT` cho phần đã test | Bôi đen: `08:36:53 ReaderHighlight … line/col` + `08:36:55 clear selection` → menu hiện ra bình thường, người dùng xác nhận *"ok"*. `.sdr` cuối `highlights=0` → **không tạo highlight mới, dữ liệu không đổi**. Chưa test từ điển/AI/TTS/bookmark → ghi `NOT_TESTED` (không tính PASS) |

**Đếm**: `EXACT` 6 (case 2,3,4,8,9,12-part) · `PARTIAL/NOT_TESTED` 1 (12 còn lại) ·
`BLOCKED` 1 (7) · `NOT_STARTED` 5 (1,5,6,10,11 — đều do chưa có tính năng viết).

## 3. Câu trả lời cho các câu hỏi kế hoạch

1. **Anchor theo nội dung trên EPUB khi bố cục đổi còn chính xác không?**
   → **Chưa trả lời được** — không có nét để kiểm. Reflex nền (reflow) đã chứng
   minh: nội dung giữ nguyên, chỉ đổi sắp xếp dòng/trang (log `goto page 1` +
   `set page info` repaint sau mỗi thay đổi; người dùng xác nhận không mất chữ).
2. **PRC mở được không, bằng engine nào?** → **Có, bằng `CreDocument` (cre)**.
   1/1 fixture mở được; không tuyên bố mọi PRC.
3. **Dữ liệu giữ nguyên?** → **Có**: md5 2 file fixture không đổi; `.sdr` chỉ
   đổi settings của chính fixture; `highlights=0` (không ghi chú nào bị tạo/sửa).
4. **Bằng chứng ảnh** → screencap Tab8C stale (nhiều capture cùng md5 dù log đã
   repaint) → ảnh không dùng làm chứng cứ chính; mọi case ghi rõ nguồn
   (log timestamp / quan sát mắt người dùng).

## 4. Hợp đồng dữ liệu sidecar (đề xuất, chờ kiểm chứng khi có prototype)

Giữ nguyên đề xuất KEHOACH §2: mỗi nét cần drawing id, document id, anchor
(XPointer/CFI/pos) + offset điểm, metadata bố cục lúc lưu, fingerprint nội dung.
**Dữ liệu phải giữ được khi anchor invalid**; đánh dấu "chưa ánh xạ được";
không tự đặt nét theo trang cũ, không xóa nét, không đổi nội dung sách.

## 5. Việc còn lại

- Các case nét (1,5,6,10,11 + phần còn lại của 12) chỉ chạy được **sau khi viết
  code tính năng viết** (prototype không gian riêng, có baseline — chưa push máy).
- Case 7 (scroll) mở lại nếu người dùng tìm thấy menu trong lần test sau.
