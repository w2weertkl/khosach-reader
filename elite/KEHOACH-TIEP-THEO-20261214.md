# KẾ HOẠCH TIẾP THEO + RÀ SOÁT TỒN ĐỌNG — 2026-12-14

> Phiên: **tinh chỉnh logo + build + kế hoạch test** · Plan gốc: `elite/KEHOACH-ELITE-20261201.md` §8 (nguyên tắc).
> **Chỉ còn 2 máy test: Lenovo TB331FC (Android 13, wireless) + BoOX Tab8C (Android 11, USB)** — mọi việc
> test phải nằm trong khả năng của 2 máy này, việc làm được trên máy khác ghi rõ "không test được" thay vì đoán.

---

## 1. Logo chuẩn ĐÃ CHỐT + vào dự án (xong 14/12)

| Hạng mục | Kết quả thật |
|---|---|
| Nguồn | `sftp:/home/admin/backup/finallogo.jpg` — Admin làm, **512×512 JPEG** |
| Vào dự án | → `deploy/logo.png` (PNG 512×512, đổi định dạng cho splash đọc; **pixel IDENTICAL** với bản gốc, sha `ee60c69770b44d35…`) |
| Backup | `deploy/logo.png.bak-20261214` (bản 500×500 cũ) |
| Nội dung | Minh họa tablet + sách mở + bút + sparkle AI, nền navy — chữ "Học Tập Là Công Việc Suốt Đời · Kho Sách Reader" |
| Dùng ở đâu | `deploy/stage-apk.sh:291` (bundle → `logo.png`) · `deploy/push.sh:18` (push `/sdcard/koreader/logo.png`) · splash `2-00-brand-splash.lua` đọc từ data dir, 36% màn |

**Marker BẮT BUỘC bump (logo nằm trong bundle — marker cũ = máy âm thầm giữ logo cũ):**

| Nhánh | Marker cũ | **Marker mới 14/12** |
|---|---|---|
| FULL | `V1.3.138-fops-20261207` | **`V1.3.139-logo-20261214`** |
| LITE | `V2.0.113-lite-fops-20261207` | **`V2.0.114-lite-logo-20261214`** |
| ELITE | `V3.0.73-elite-novlc-fops-20261207` | **`V3.0.74-elite-logo-20261214`** |

- Sửa **cùng lúc** `stage-apk.sh` (3 dòng VERSION) + **`verify/verify-lite.lua` (3 assert exact — bẫy AGENTS,
  đã backup `verify-lite.lua.bak-20261214`)**.
- Gate: `stage` FULL (511 file) + `verify --quick` **exit 0** (`FULL_VERIFY_OK`, verify-lite 54/0 với marker mới).
- Build 3 nhánh chạy nền 14/12 → kết quả ghi ở mục 4.
- Logo/branding sau này còn: **label APK vẫn "KOReader"** (xem tồn đọng #7).

---

## 2. PHIẾU LỖI — Sync số lượng sách lớn gây lỗi + crash, không sync được

### 2.1 Báo cáo (nguyên văn từ Admin, 14/12)
> "1 vấn đề được báo cáo từ người dùng test là khi sync số lượng sách lớn gây lỗi và crash k sync được."

**Dữ kiện thật**: chỉ có nguyên văn trên — **CHƯA có log, chưa có số lượng cụ thể, chưa rõ pull hay push**.
→ Mọi nhận định dưới đây là **GIẢ ĐỊNH (chưa xác minh)**, phải kiểm bằng log thật (§8.5 không suy đoán).

### 2.2 Đầu mối code đã rà (syncbox `deploy/plugins/syncbox.koplugin/`)

| # | Vị trí | Đáng ngờ | Vì sao |
|---|---|---|---|
| S1 | `main.lua:1509 _ebooks_scan` → `sb_util.lua:241 partial_md5` | **Cao** | Mỗi lần pull/push (`_owner_pull:1788`, `_owner_push:2029`) quét **toàn bộ** thư mục sách + gọi JNI `partialMD5` **từng file** — sách lớn (trăm cuốn) = hàng trăm IO+JNI đồng bộ trên luồng chính → block UI → ANR/"crash". |
| S2 | `main.lua:1872` vòng lặp `api:get_file` (pull) | **Cao** | Download tuần tự từng cuốn; timeout `download_block=2s / download_total=4s` (`main.lua:321-322`, mục đích "≤4s không chặn UI 5s") — nếu áp cho file sách to/slow → **lỗi giữa chừng, sync không xong**. |
| S3 | `main.lua:1048,1517,1575 Util.list_entries` (bridge `safListDir`) | Trung bình | Liệt kê tree qua JNI nhiều lần với thư mục lớn — E5.3 đã từng dính JNI/fork; lỗi bridge → list rỗng/raise. |
| S4 | Ghi `dest` qua SAF bridge (E5.4 `safWriteFile`) nhiều file liên tiếp | Trung bình | Quyền tree + `syncbox/{tmp,pending}` skeleton (E5.5) — nếu chưa wipe/test mục 3 → ghi lỗi dồn dập. |
| S5 | Memory Lua (bảng `have` + manifest + danh sách kết quả) | Thấp | Chỉ crash nếu quy mô **nghìn**+ sách; kiểm bằng log OOM. |

### 2.3 Quy trình điều tra (phiếu cho session sửa — làm theo thứ tự)

1. **Thu log thật** (không đoán): trên máy repro → `adb logcat -c` → chạy sync N sách →
   `adb logcat -d -b crash` + `grep -E 'FATAL|ANR|syncbox|safWrite|safListDir|lua'` + file crash của app.
   *Nếu tester không ở 2 máy này → xin log/ảnh màn hình lỗi từ Admin trước khi code.*
2. **Tái hiện có bậc thang** (biết được ngưỡng): N = **10 → 50 → 100 → 200** sách, mỗi lượt ghi:
   thời gian, UI có đơ không, lỗi cụ thể. Tách 2 hướng: **pull (tải từ cloud)** và **push (upload lên)**.
3. Chẩn đoán theo S1–S5 (đối chiếu log với từng giả định — giả nào đúng chỉ khi log chỉ ra).
4. Sửa trong phạm vi `syncbox.koplugin/*.lua` (hoặc sb_util) — **không đụng FULL/LITE ngoài phạm vi**.
5. **Gate**: `verify --full` exit 0 (syncbox verify 412+ case) · build · **test lại đúng N đã crash trên 2 máy**
   (Lenovo pull/push · Tab8C pull) · `Patching failed`=0 · ghi `elite/SYNC-KETQUA-<date>.md`.

---

## 3. KẾ HOẠCH TEST TIẾP THEO — 2 MÁY

### 3.1 Ma trận test (ai làm gì, máy nào)

| # | Bài test | Máy | Ghi chú |
|---|---|---|---|
| T1 | **Logo mới trên splash** (cài APK build 14/12 → mở app → thấy minh họa finallogo, không méo/NaN) | CẢ 2 | Marker mới → máy phải extract lại (bằng chứng: bootstrap `copied>0`) |
| T2 | **Đọc sách**: mở sách · lật trang · highlight còn sau thoát | CẢ 2 | |
| T3 | **⭐ Sync số lượng lớn — repro lỗi** (§2): 10/50/100 sách, pull + push | Lenovo (chính) + Tab8C | **ƯU TIÊN CAO NHẤT** — lấy log → giao fix |
| T4 | Sync bình thường 1–5 sách (hồi quy, không bị lỗi vì fix) | CẢ 2 | |
| T5 | QSL home · FileManager · bìa mosaic · % đọc | CẢ 2 | |
| T6 | TTS · AI (key) · Dict · FTP · Ambient · About | Tab8C | E5-TEST-TAY nhóm 1 còn sót mục nào thì làm nốt ở đây |
| T7 | FULL sideload hồi quy (Tab8C đang có FULL) | Tab8C | |
| T8 | E5.5 **mục 3 phiếu** (wipe + cài → kiểm skeleton `ai-notes/notes/pagestrokes/syncbox/{tmp,pending}`) | Lenovo | vẫn "chờ Admin" từ 03/12 |
| T9 | **Cài mới tinh** (uninstall → install → picker grant → boot) | Lenovo | đã làm 1 lần 07/12, làm lại với bản logo |

### 3.2 Hạn chế của2 máy — GHI NHẬN THẲNG (không test được, không được đoán PASS)

- **Android 14+**: không còn máy nào (A54 đã ngắt). Gate "bắt buộc qua Android 14+" (`KEHOACH §4`) **đã PASS
  có bằng chứng 03/12** (RECEIVER_* fix, A54 Android 16) → các behavior mới hơn **chưa test được** → ghi risk,
  nếu cần thì xin Admin cho mượn máy ngắn hạn.
- **InkPalm 5 (arm32)**: nợ runtime test từ E4 → **HOÃN** (không có máy) — lib arm32 đã đo `0x4000`, rủi ro thấp.
- **Edge-to-edge/predictive-back (API 36)**: Lenovo 13 / Tab8C 11 → **không enforce** → không test được ở 2 máy.
- **Spike root video**: VLC đã **cắt khỏi ELITE 07/12** → chỉ còn ý nghĩa với FULL (Tab8C) → ưu tiên thấp.

---

## 4. RÀ SOÁT TỒN ĐỌNG (nguồn: README · KEHOACH §5 · E5-KETQUA-07/12 · phiếu E55)

| # | Tồn đọng | Nguồn | Trạng thái / Quyết định đề xuất |
|---|---|---|---|
| 1 | **Crash sync sách số lượng lớn** (mới) | báo cáo 14/12 | **P1 — phiếu §2**, làm ngay |
| 2 | Logo chuẩn + build + test T1 | phiên này | P0 (đang làm) |
| 3 | E5.5 **mục 3** — wipe/cài test skeleton thư mục | `PHIEU-E55…` · README | Còn chờ → gộp vào T8 |
| 4 | **P2 cache** (E5.4 hoãn) | `E54-KETQUA` | Giữ HOÃN (không chặn Play) |
| 5 | **Nhóm tay E5-TEST-TAY** (AI/TTS/FTP/Dict/About/Ambient…) | `E5-TEST-TAY-20261203.md` | Làm nốt trên Tab8C (T6) — Tab8C đã PASS phần lớn 03/12, còn sót mục nào ghi rõ |
| 6 | Samsung A54 / edge-to-edge / spike root video / InkPalm arm32 | E5 checklist | **NGỪNG/hoãn** do hết máy — đã ghi §3.2 |
| 7 | **Label APK vẫn "KOReader"** (chưa "Kho Sách") | KEHOACH dòng 172 | **Đề xuất làm sau khi logo PASS test** (đổi `app_name` 3 nhánh — cần Admin duyệt tên hiển thị chính xác) |
| 8 | **E6 Play Console** — listing/data safety đã soạn (`HANDOVER-PLAY-LISTING-20261208.md`, `DATA-SAFETY-20261208.md`), còn: closed test ≥14 ngày, tài khoản, App Signing | KEHOACH §5 E6 | Admin thao tác chính · agent soạn nội dung — **không vướng 2 máy** |
| 9 | Chụp **ảnh listing Play** mới (đổi logo → ảnh cũ trong `elite/play-listing/` có thể lệch) | E6 | Sau khi logo PASS |

**Thứ tự đề xuất**: **P0** (logo build test T1, xong) → **P1** (sync crash: log → repro → fix → gate) →
**P2** (test matrix §3.1 còn lại + E5.5 mục 3) → **P3** (label "Kho Sách" — chờ Admin duyệt tên) →
**P4** (Play: listing mới + closed test).

---

## 5. Gate chung cho mọi việc ở kế hoạch này (§8)

- `bash deploy/stage-apk.sh` → `bash deploy/verify.sh --full` **exit 0** (gồm check-docs) trước mọi build/cài.
- Test **thật trên máy**, dán output/log — **không PASS bằng suy đoán**; không có máy thì ghi "chưa test được".
- Vấn đề cần thao tác tay/wifi/mật khẩu → thử tối đa 3 cách rồi **hỏi Admin**.
- Kết quả ghi `elite/*-KETQUA-<date>.md` + STATE (2 entry) + snapshot SFTP.
