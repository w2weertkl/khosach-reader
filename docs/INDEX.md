# INDEX tài liệu dự án koreader — đọc 1 dòng là biết cần mở file nào

> Cập nhật 2026-11-27 (mục C: bàn giao nét bút). **Quy tắc: đọc đúng file theo mục đích, đừng mở
> cả kho.** `AGENTS.md` + `STATE.md` đã được nạp tự động — chỉ mở thêm khi bảng dưới ghi cần.
> Path gốc project: `/home/ad/reader` (symlink → `/data/reader`).

## A. Nạp tự động mỗi phiên (không cần mở tay)

| File | Nội dung | Khi nào sửa |
|---|---|---|
| `AGENTS.md` | Router: luật + Verify/Build (script) + top bẫy + bản đồ | Đổi quy trình/gate/bẫy mới |
| `STATE.md` | Trạng thái hiện tại + việc mở + blocker + **2 nhật ký cuối** (lịch sử: `docs/NHAT-KY-20261121-20261130.md`) | Cuối mỗi phiên |

**Nguồn sự thật duy nhất:** `docs/apk-registry.md` (bản phát hành, đang cài từng máy, rollback, sha/marker).
AGENTS/STATE **không** lặp lại bảng APK.

## A2. Công cụ (script — đừng chép lệnh tay)

| Lệnh | Việc |
|---|---|
| `bash deploy/verify.sh --full` | Gate 9 bộ + verify-lite + `check-docs` (thêm `--quick` khi chỉ sửa docs) |
| `bash deploy/build-apk.sh full|lite [--sign]` | `df` check → stage → build → kiểm PASS → (tuỳ chọn) ký |
| `bash deploy/check-docs.sh [--hash]` | Tham chiếu .md · manifest · marker ↔ stage-apk.sh ↔ STATE · registry APK |
| `bash deploy/stage-apk.sh` (`LITE=1 …`) | Stage bundle FULL/LITE trước khi build/verify |

## B. Chuyên đề kỹ thuật (mở theo mảng đang làm)

| File | Dùng khi |
|---|---|
| `docs/kinh-nghiem-build-apk.md` | Build/ký/stage/V-PACK, lỗi gradle, `?`, symlink `build/` |
| `docs/kinh-nghiem-lua-patch.md` | Sửa patch/plugin, crash do `_`, `lfs.dir`, plugin trùng 2 nơi, mặc định V1 |
| `docs/kinh-nghiem-tts.md` | Sửa TTS (gap, RTF, audit H1/H2), đóng gói model |
| `docs/kinh-nghiem-thiet-bi.md` | Cài APK lên máy, AV cảnh báo, Lenovo, quyền All-files |
| `ADB-TEST.md` (85 KB) | **Chỉ khi test máy thật**: logcat, tọa độ, dumpsys, lịch sử version bug |
| `docs/NGHIEN-CUU-SKILL-OPENCODE-20261219.md` | **Skill OpenCode — chờ duyệt**: chi phí đo 1.783 token/step, đề xuất `bump-marker`/`snapshot`/`release-apk`/`lua-patch` + policy deny |

## C. Đợt đang mở / chưa làm (đọc trước khi code)

> **HANDOVER đã đóng** (DELAY-NET-BUT · KE-SACH ×2 · PEN-FAST · QSL-MENU · QSL-LAYOUT · QSL12) đã
> chuyển sang **`docs/archive-20261205/`** (05/12, plan TIET-KIEM-TAI-NGUYEN) — tìm ở đó, đừng mở root.

| File | Trạng thái |
|---|---|
| `HANDOVER-SYNCBOX-V2-20261121.md` | **ĐANG LÀM** — v2.4.0 chờ deploy, test 2 máy |
| `HANDOVER-V34-DICTVOCAB.md` | **CHƯA CODE** — "Lưu từ đã tra" (Anh–Việt/Trung–Việt) |
| `HANDOVER-TTS-BOOX.md` | **CHƯA LÀM** — TTS kiểu NeoReader (tách riêng) |
| `HANDOVER-PLAY-RELEASE.md` | **CHUẨN BỊ** — phát hành CH Play: LITE + package `vn.khosach.reader` (G0 xong 24/11) |
| `elite/README.md` + `elite/KEHOACH-ELITE-20261201.md` | **ELITE 01/12 — ĐÃ CHỐT 6 QUYẾT ĐỊNH, chờ E1** — bản LITE tinh chỉnh sâu lên CH Play: yêu cầu Play kiểm lại 01/12 (target 36/AAB/16KB), thực trạng file:dòng, lộ trình **E0✅→E6 (thêm E2b SAF)**, §6 = 6 quyết định đã chốt, **§8 nguyên tắc thực thi** |
| `HANDOVER-DELAY-NET-BUT.md` | (CŨ) giảm delay nét bút Tab8C — thứ tự P1–P4 **đã bị thay thế 26/11**; đọc bản mới bên dưới |
| `HANDOVER-PEN-FAST-REFRESH.md` | **BÀN GIAO 27/11** — đã phát hành V3.3.51/V2.0.26; chốt không phá, điểm vào mã nguồn, việc còn lại chia **S1–S5** |
| `docs/reference/PLAN-S2-RAWDRAW-20261127.md` | **SPIKE A FAIL 27/11** — plan "hết delay bằng mực firmware": 3 đường A/B/C, hiddenapi bóc từ `framework.jar`; §9 = kết quả spike (0 lỗi nhưng không có mực) → chờ chốt **C** hay đóng đợt |
| `docs/reference/KHAOSAT-READQUEST-20261129.md` | **KHẢO SÁT XONG 29/11 — CHƯA SỬA CODE** — plugin ReadQuest v3.4.0 (GPL, release không có trong git): 19 màn, 1 bug P0 `dateTimestamp`, updater phải bỏ, thiếu dedupe; chờ chốt 6 quyết định §9 |
| `docs/reference/KHAOSAT-ARM-MOAAN-20261202.md` | **ĐÃ BUILD 02/12** — máy Moaan InkPalm 5 (Allwinner B300 **32-bit**, Android 8.1): APK arm64 không cài được (`NO_MATCHING_ABIS`) → đã build **ARM LITE 150 MB** (`registry §1c`, versionCode 122621, `armeabi-v7a`) + viết lại `ttsworker.c` (Piper chạy trên 32-bit, đã test thật trên máy); **§9 = kết quả đo**; còn: ASR 32-bit (chờ release bump marker), test máy Moaan thật |
| `docs/reference/KETQUA-ARM-MOAAN-20261202.md` | **ĐÓNG ĐỢT 02/12 — test tay Tab8C PASS** (khởi động/TTS+lật trang/viết/âm thanh/sync OK; Piper khởi động chậm, chấp nhận) — sản phẩm, giới hạn, trạng thái máy test, việc còn lại (chờ báo cáo lỗi + ASR), rollback; **không bump marker, `elite/` không bị đụng** |
| `docs/reference/PLAN-QUAN-LY-SACH-20261202.md` | **KẾ HOẠCH SƠ BỘ 02/12, CHƯA CODE** — Giao diện "Quản lý sách": cột trái (lọc + lịch 30 ngày) + phải (lưới bìa Newsstand/gáy xỏ kim), nhắc việc 3 đường nhập, layout thích ứng; **chốt nền tảng 2 ô mô-đun** (lịch/Sắp tới/bảng giá/cờ tướng qua API chung); **Giai đoạn 0b** (khảo sát 6 mục + 18 icon + A54) chờ elite xong → build agent làm, rồi DỪNG |
| `HANDOVER-QSL-LAYOUT-20261204.md` | **QSL9c TEST MÁY PASS 04/12** — cột trái **3 khối 1/3** (576 dọc / 420 ngang) + chữ ô lọc dàn đều canh giữa · **9 sách** (cột trái 400, FileChooser `right_w=874`, paint offset + forward `Event("Gesture")` + trả full-screen) · font đồng hồ/thời tiết to theo khối; **§7 = code + 4 bẫy máy + test checklist**; marker `V3.0.33`/`V2.0.75`/`V1.3.100` |
| `HANDOVER-QSL12-LUOI-CHAM-20261205.md` | **QSL12→QSL14 TEST MÁY PASS 05/12** — lưới chấm tròn 5 lớp (Ø16/14/12/10/6, nhịp 24) + đồng bộ tròn; **QSL13**: sửa crash boot `Color-cdata ~= nil` (bẫy `__eq` LuaJIT) + stub host gắt; **QSL14**: vòng đời đọc sách (tự đóng/mở lại trang chủ) + luồng tap header + tìm kiếm lá chắn (§9); **QSL15**: lọc thật 6 preset (§10); marker `V3.0.46`/`V2.0.88`/`V1.3.113` · QSL 130/0 |
| `HANDOVER-QSL16-LICH-20261205.md` | **F2-LỊCH (đang làm 05/12)** — Lịch là mô-đun thay được (`panels/lich/`, chỉ dùng ctx); kế hoạch: banner 7 kỳ quan line-art + tháng/năm/hàng thứ/số ngày + ghi chú 3 đường (gõ/pen/voice); API nền tảng thêm `ctx.image`/`ctx.text_input`/`ctx.pen.open` |
| `HANDOVER-QSL17-20261206.md` | **QSL17 TEST MÁY PASS 06/12** — ô 3 mô-đun (Lịch) + nút góc + Thêm radio · bỏ banner kỳ quan · dialog trễ 0.5s + guard 1.5s · fix gốc ô trắng (budget paint 100→500ms + giữ content); marker `V3.0.48`/`V2.0.90`/`V1.3.115` · QSL 179/0 |
| `HANDOVER-QSL19-20261206.md` | **QSL18+QSL19 TEST 2 MÁY PASS, CHỐT A54 06/12** — nút xoay 4 chiều + nhớ chiều + sách theo trang chủ · Lịch nhiều dòng/to 26 Bold/bút chì · Samsung auto-layout 2×4 + header DROP30/icon72/hit đáy icon + chấm header · guard ghi chú + log choice; marker `V3.0.58`/`V2.0.100`/`V1.3.125` · QSL 224/0 |
| `HANDOVER-QSL20-GAY-20261207.md` | **QSL20 MỐC NGHIỆM THU 07/12** — gáy xuyên thấu 1/12 full khung mọi ô sách + chấm khâu Ø3 mép phải đen đậm (P2 góc trái vuông, bỏ TL/BL) · 8 bẫy thật (§2: layout focus, ffi dimRect, vẽ chồng…) · marker `V3.0.65`/`V2.0.107`/`V1.3.132` · QSL 236/0 |
| `docs/reference/DACTAC-API-SLOT-V1.md` | **BƯỚC 0 — XONG 04/12, CHƯA CODE** — Đặc tả API ô mô-đun v1 (manifest/vòng đời/ctx/pen-audio/cô lập lỗi/khóa api + phụ lục 3 mô-đun lich/bang-gia-ck/co-tuong) + §KHAOSAT-API-SLOT (3.1–3.7 có bằng chứng file:dòng) + ma trận 4 tỉ lệ + overlay-diff mẫu Tab8C (`overlay-slot-tab8c-mau1.png`) |
| `docs/reference/PLAN-LAT-TRANG-20261203.md` | **KẾ HOẠCH SƠ BỘ 03/12, CHƯA CODE** — Hiệu ứng lật trang kiểu sách thật: toggle Play > Thêm > Lật trang (mặc định TẮT, panel chưa có hàng Thêm); KOReader chưa có animation (flipping = lướt nhanh); spike P0 `paintTo` offscreen + frame curl + refresh `fast/a2`, gate thiết bị (A54 full / Tab8C giảm frame / Moaan fallback) |
| `docs/reference/PLAN-STUDY-TAP-PHRASE-20261202.md` | **KHẢO SÁT + KẾ HOẠCH SƠ BỘ 02/12, CHƯA CODE** — Cách B: cụm ngoại ngữ trong kết quả Học Anh/Trung gạch chân inline + chạm để đọc từng cụm (marker prompt → parser → widget underline + tap → `readAloud` per-phrase en/zh). Rủi ro tọa độ e-ink, marker lỡ, model Piper en/zh; 3 câu hỏi chờ chốt |
| `docs/reference/KHAOSAT-KE-SACH-20261129.md` | **KỆ SÁCH 29/11 — CODE XONG, GATE 2 nhánh exit 0** — patch `2-04-bookshelf` (gáy/kệ/ribbon/placeholder font/lưới động/ẩn chrome/theme) + sửa `2-percent-badge` + `2--rounded-covers` + `1-00-v1-defaults`; marker `V1.3.73-bookshelf-20261129`/`V2.0.48-lite-bookshelf-20261129`; **kệ gỗ nâu + kệ 20dp/bóng 8 dải đã áp dụng**; **§8 = preview render + 7 điểm lệch mockup, đã chốt**; **kèm `docs/reference/preview-ke-sach-20261129/`** (ảnh render Tab8C/A54/zoom kệ/so mockup) |
| `HANDOVER-KE-SACH-20261130.md` | **BÀN GIAO 30/11 (kệ sách)** — việc đầu tiên: sửa **thứ tự blit** (kệ trước/sách sau), chọn B1/B2, tích hợp `blitFrom`; kèm bẫy `natsort`, CBB xám, marker trùng; trạng thái gate + APK `V3.3.73` |
| `docs/reference/DACTAC-SPRITE-KE-SACH-20261130.md` | **ĐẶC TẢ asset 3D kệ sách cho Photoshop** — PNG xám 8-bit + alpha, canvas 405×507, toạ độ từng lớp, bảng 12 mức xám, dither Bayer 4×4, validator + asset mẫu; kèm `preview-ke-sach-20261129/assets-spec/` |
| `docs/reference/preview-ke-sach-20261129/` | Ảnh preview kệ sách (host render từ patch): `preview-tab8c.jpg` 3×3 · `preview-a54.jpg` 3×4 · `preview-shelf-strip.jpg` · `preview-vs-mockup.jpg` · `mockup.webp` · `render.py`/`extract_covers.py` |
| `HANDOVER-KE-SACH-20261129.md` | **BÀN GIAO đợt kệ sách** — đã xong · gate phải chạy lại · chưa làm (preview, audit JSON còn 2 mục, build, test máy, 30 sách) · bẫy + lệnh chuẩn |

## D. Tham chiếu kỹ thuật (đã xong, cần khi đụng lại)

| File | Ghi chú |
|---|---|
| `docs/reference/HANDOVER-LITE-APK.md` | Quy trình build/kiểm nhánh LITE + bẫy (PHẦN 1 = lịch sử crash fix) |
| `docs/reference/HANDOVER-V35-VIET.md` | Hợp đồng "Viết" M1/M2 xong; **M3/M4 treo, plan riêng** |
| `docs/reference/HANDOVER-TTS-AUDIT.md` | Audit TTS 2026-11-19 (đã xử lý; hồ sơ H1/H2/N1/N5/N8) |
| `docs/reference/HANDOVER-AIPROMPT-GIOITHIEU.md` | Prompt AI + About nhà tài trợ — **đã XONG 11-17** (admin test PASS) |
| `docs/reference/KHAOSAT-DELAY-NET-BUT-20261126.md` | Nghiên cứu delay nét bút Tab8C vs trình đọc gốc — 4 nguyên nhân + evidence (26/11) |
| `docs/reference/baseline-tab8c-20261126/README.md` | Baseline Tab8C trước fast refresh: identity, EAC dump, marker, logcat (26/11) |
| `docs/reference/PROBE-EPD-TAB8C.md` | Probe API `android.view.View` trên Tab8C + xác nhận `SCHEME_SCRIBBLE=3`, `NORMAL=1`, turbo 100/0; **§5 (27/11)** bóc `framework.jar` → hiddenapi `SDK` vs `BLOCKED` |
| `docs/reference/KETQUA-PEN-FAST-20261127.md` | Kết quả đo V1.3.51→V1.3.67: paint/events/store, lỗi đã sửa, số liệu linger/prediction (27/11) |
| `deploy/syncbox-worker/README.md` | Server syncbox: deploy, D1/R2, lifecycle 48h, rate limit |
| `/home/ad/.opencode/plan/koreader-syncbox-uuid.md` | Kế hoạch syncbox đầy đủ (ngoài project) |

## E. Lịch sử — `docs/archive-20261121/` (KHÔNG đọc trừ khi cần chứng minh)

25 tài liệu đã đóng/lỗi thời + 2 file lạc (`AGENTS.MD` bản nháp 11-07, `HUONG-DAN-TEST-M3.md.save`)
+ `MANIFEST.sha256` (sha256 + size + path cũ, dùng để phục hồi) + `NHAT-KY-2026-11.md`
(nhật ký phiên cũ tách khỏi STATE) + 2 bản `.bak-20261121` của AGENTS/STATE trước khi tinh gọn.

Mapping path cũ → mới (theo đúng thứ tự trong MANIFEST):

| Path cũ (gốc project) | Path mới |
|---|---|
| `AUDIT-multimedia-20261109.md` | `docs/archive-20261121/` |
| `BAOCAO-TEST-P1-PDF-20261115.md` | `docs/archive-20261121/` |
| `BAOCAO-TEST-P2-EPUB-PRC-20261115.md` | `docs/archive-20261121/` |
| `HANDOVER-TTS-GIONGNAM-DEBUG.md` | `docs/archive-20261121/` |
| `HANDOVER-V31.md` · `HANDOVER-V32.md` | `docs/archive-20261121/` |
| `HANDOVER-V33-FLASHCARD.md` (LỖI THỜI) | `docs/archive-20261121/` |
| `HANDOVER-V35-M3-BUGS.md` · `HANDOVER-V35-M3-TIEP.md` | `docs/archive-20261121/` |
| `HANDOVER-VIETTRANG-CONET.md` · `HANDOVER-VIETTRANG-P3-SMOOTHING.md` · `HANDOVER-VIETTRANG-Q3-NHANLUC.md` | `docs/archive-20261121/` |
| `HUONG-DAN-TEST-M3.md` | `docs/archive-20261121/` |
| `KEHOACH-AI-FLASHCARD.md` + `flashcard-preview.html` (LỖI THỜI) | `docs/archive-20261121/` |
| `KEHOACH-TEST-PDF-EPUB-PRC-20261115.md` | `docs/archive-20261121/` |
| `KEHOACH-TTS-SMOOTH-20261119.md` · `KEHOACH-V31-TTS.md` | `docs/archive-20261121/` |
| `KEHOACH-V35-BOOX-TTS-CANVAS…` · `KEHOACH-V35-CANVAS…` · `KEHOACH-V35-HOANTAT…` | `docs/archive-20261121/` |
| `KHAOSAT-VIET-TREN-TRANG-20261115.md` · `TIETHUAT-VIET-TREN-TRANG-20261116.md` | `docs/archive-20261121/` |
| `planv2.md` · `planv3.md` · `plandv3.md` | `docs/archive-20261121/` |

Phục hồi 1 file: `mv docs/archive-20261121/<file> .` · Kiểm toàn vẹn: `sha256sum -c docs/archive-20261121/MANIFEST.sha256`
(manifest dùng format `sha256 | size | old -> new`, nên đối chiếu bằng script/awk nếu cần).
