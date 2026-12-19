# ADB-TEST — Kinh nghiệm test bằng ADB (KOReader)

> File MỞ RỘNG cho các version: thêm mục `## [version] — <ngày>` ở CUỐN CÙNG, đừng sửa
> phần đầu (phần đầu = quy tắc chung, đúc kết từ V2 2026-11-11).
> Đọc file này TRƯỚC khi test máy. Chuỗi lệnh nằm trong `AGENTS.md` (Verify/build).

## 1. Kết nối & chuẩn bị (mọi phiên)

```bash
ADB=~/bin/platform-tools/adb
$ADB connect 192.168.1.17:36411     # WiFi adb — mất khi máy reset/đóng adb → connect lại
$ADB devices                        # phải thấy "device" (không phải offline/unauthorized)
$ADB shell svc power stayon usb     # màn hình không tự tắt khi test
$ADB shell input keyevent KEYCODE_WAKEUP
$ADB shell input swipe 540 2200 540 700
$ADB shell wm dismiss-keyguard
$ADB shell dumpsys window | grep mCurrentFocus   # BIẾT ĐANG Ở MÀN NÀO — bước 0 mọi test
```

- **Quy tắc vàng #1:** trước MỖI bước quan trọng → `mCurrentFocus` + `screencap -p` xác nhận
  trạng thái. **Không bắn chuỗi tap dài khi trạng thái đầu chưa chắc** (V2 mất nhiều vòng vì lỗi này).
- Verify visual: `$ADB exec-out screencap -p > /tmp/opencode/xxx.png` rồi xem ảnh.
- Không launch KOReader khi màn hình tắt (NativeActivity treo/crash giả).
- Trước khi cài APK đè: ghi baseline `md5sum` file user-data
  (`/sdcard/koreader/settings.reader.lua`, `plugins/my_ai.koplugin/{settings,prompts_user}.lua`).

## 2. BẪY LỚN NHẤT — TỌA ĐỘ PHỤ THUỘC TRẠNG THÁI (V2 gặp liên tục)

Cùng 1 tọa độ trỏ ĐỦ4 chỗ tùy trạng thái menu/màn hình. Lỗi kinh điển của V2:
- Mở menu rồi bấm **title lần nữa = ĐÓNG menu** → tap "Thoát"/item trúng nền (test FAIL giả).
- Menu **nhớ tab cuối** (sau khi test tab ▶ thì lần mở sau VẪN ở ▶) → tap theo ảnh cũ lạc tab.
- Sau khi **cài APK mới / force-stop** → app mở **History** (start_with=history) → toàn bộ
  tọa độ FileManager sai → lạc vào folder/tile (từng lạc vào Download, mở nhầm sách).
- Tap ☰ trong History (60,140) mở **dialog lọc**, KHÔNG phải menu.

**Quy trình điều hướng chuẩn (từ mọi trạng thái), mỗi bước ≥1 screenshot xác nhận:**

| # | Tình huống | Tap | Dấu hiệu đúng |
|---|---|---|---|
| 0 | App vừa mở/cài lại | ảnh History? | nếu History → **X (885,115)** → "Thư mục chính" |
| 1 | Ở folder lạ | home icon (40,115) | title = "Thư mục chính" |
| 2 | Mở menu | title (540,115) | thấy dãy icon tab + list item |
| 3 | Cần tab Chức năng | ▶ (1015,143) | list = "Xem live…/Âm thanh/Hẹn giờ ngủ" |
| 4 | Cần tab main (Thoát) | ☰ (734,143) | list = "Lịch sử…/Thoát" |
| 5 | Vào Âm thanh | (157,510) | panel "Âm thanh trí tuệ" 10 dòng |
| 6 | Thoát app | ☰→(123,785) | `pidof org.koreader.launcher` rỗng |

**Bảng tọa độ native (SM-A546E, 1080×2400, hệ scale ≈1.171 từ ảnh 922×2048):**

- Header: home (40,115) · title/menu toggle (540,115) · X History (885,115) · ☰ History=lọc (60,140) **tránh**.
- Tab icons (y=143): panel (64) · gear (198) · tools (331) · search (466) · book (601) · ☰main (734) · ▶Chức năng (1015).
- Tab ▶: Xem live (246,233) · Âm thanh (157,510) · Hẹn giờ (157,599) · Hướng dẫn (157,689).
- Tab ☰main: Thoát (123,785).
- Panel Âm thanh: Mưa (539,895) · Rừng (539,978) · Biển (539,1063) · Suối (539,1149) ·
  Lò sưởi (539,1232) · Âm lượng (539,1315) · Hẹn giờ (539,1400) · Tải (369,1485) ·
  Lưu (781,1485) · Nguồn (539,1570) · Dừng (328,1652) · Đóng (740,1652).
- SpinWidget: ▲ (539,1211) · ▼ (539,1407) · Áp dụng (700,1549).
- Dialog hẹn giờ: 15' (146,1232) · Tắt hẹn giờ (313,1316) · Đóng (740,1316).
- InputDialog preset: ô input (539,992) · Lưu (750,1091).
- Bàn phím ảo KOReader (y: số 1835 · qwerty 1934 · asd 2059 · zxc 2187):
  a81 s186 d290 f395 g499 h603 j708 k813 l917 · z≈188 x≈316 c≈444 v≈571 b≈699 n≈829 m≈957
  (dòng zxc ~ước tính — tap phím → **screenshot xác nhận ký tự vào ô** trước khi bấm Lưu).

## 3. Bắt lỗi & log (đọc trước khi kết luận "crash")

- **`crashReport()` tự `logcat -c` sau khi dump → mất sạch log.** TRƯỚC khi reproduce, chạy nền:
  ```bash
  $ADB shell "rm -f /sdcard/keep.log; nohup logcat -v time -f /sdcard/keep.log -r 2048 -n 3 >/dev/null 2>&1 &"
  # đọc lỗi thật:
  $ADB shell "grep 'E/NativeThread' /sdcard/keep.log | tail" | tr -d '\r'
  ```
- **Bẫy false positive (V2 gặp):** `grep "Failed to run script"` match chính **lệnh grep của
  bạn** trong keep.log (adbd log) → luôn loại `grep -v adbd` hoặc lọc theo `E/NativeThread`.
- Sau cài APK mới: kiểm marker `cat /sdcard/koreader/deploy-version.txt` == VERSION đã stage
  (khác → bundle chưa extract lại). Boot sạch = `logcat -d | grep -c 'Patching failed'` = 0.
- Kết luận "crash" cần: ảnh màn + `E/NativeThread` trong keep.log (đừng tin correlation A/B
  khi chưa có log thật — V1 từng kết luận sai).

## 4. Trạng thái OBJECTIVE (không tin mắt, tin hệ thống)

- **Audio đang chạy thật hay không** (V2 dùng để chứng minh mixer/background/quit):
  ```bash
  PID=$($ADB shell pidof org.koreader.launcher | tr -d '\r')
  $ADB shell "dumpsys audio | grep 'state:started'" | grep "/$PID" | grep -c MediaPlayer
  # ↑ KHÔNG grep "koreader": dòng AudioPlaybackConfiguration không chứa tên package
  #   (false negative đã gặp) — pattern đúng là "u/pid:<uid>/<PID>".
  ```
- Quit thật = `pidof` rỗng + count audio = 0.
- Live/VLC: `dumpsys window | grep mCurrentFocus` → `VideoPlayerActivity`.
- RAM: `dumpsys meminfo org.koreader.launcher | head -12`.
- Nội dung file trên máy: `adb shell cat /sdcard/koreader/...` (preset/CREDITS/markers).

## 5. Gõ text vào InputDialog của KOReader

- `adb shell input text "..."` **KHÔNG vào** ô input (KOReader không nhận keyevents thô đó).
- Cách đúng: tap ô input (539,992) → **bàn phím ảo KOReader hiện** → tap từng phím theo bảng §2
  → screenshot xác nhận ký tự → bấm nút Lưu/Lưu cấu hình.
- (V2: gõ "Demo" được "delo/deno" vì tap nhầm hàng — vô hại với tên preset, nhưng bài học:
  tap phím xong PHẢI nhìn ảnh.)

## [V2] — 2026-11-11 — đúc kết từ4 bug + ~20 lượt test

1. Bug `lfs.dir`/JNI `env[0]`/`_` shadow/`},,` — xem AGENTS mục pitfalls (test host lọt,
   máy mới lộ → luôn có logcat nền + verify host không thay được thiết bị thật).
2. Đã gặp & cách xử lý: lạc menu (§2) · text không vào ô (§5) · false positive log (§3) ·
   `grep koreader` audio false negative (§4) · install xong app mở History (§2 bước0) ·
   menu toggle đóng (§2).
3. Build APK: PHẢI `cd koreader/` trước lệnh docker (sai → `No rule to make target 'update'`).

## [V3.3.2] — 2026-11-13 — "sửa file /sdcard mà code vẫn chạy bản cũ"

1. **Triệu chứng:** đã sửa `plugins/tts.koplugin/main.lua` trên `/sdcard` (md5 khớp 100%), nhưng log
   vẫn chạy code cũ — crash ngay khi đọc hết (AI ▶ Đọc), log `package.loadlib: … [ui/manager]`.
2. **Nguyên nhân (đo được, không đoán):** APK có `assets/module/koreader-deploy.7z`;
   `Assets.bootstrap()` giải nén **mọi** `.7z` vào `filesDir` (thư mục làm việc) khi revision đổi →
   `filesDir/plugins/<plugin>` = bản CŨ; `extractDeploy()` copy cùng bundle sang `/sdcard` = bản MỚI.
   `PluginLoader` quét **cả hai** root, sort theo path → `/storage/...` trước, `plugins/...` sau →
   bản CŨ load SAU và đè `ui.tts`.
   - Dấu hiệu log: `Looking for plugins in directory: plugins` **và** `.../koreader/plugins/`;
     mỗi plugin `registered to main menu` **2 lần**.
   - Probe bằng patch tạm (`require("libs/libkoreader-lfs")`): `lfs.currentdir()` =
     `/data/data/org.koreader.launcher/files`; tts CWD **33841 B** vs DATA **34181 B**;
     33841 B = đúng file trong APK V3.3.0 (đã giải nén 7z đối chiếu).
3. **Fix:** `patches/1-01-plugin-dedupe.lua` (priority 1 — trước khi load plugin) xoá bản CWD của
   4 plugin dự án khi bản datadir tồn tại + `Assets.bootstrap()` bỏ qua `koreader-deploy.7z` +
   `extractDeploy()` dọn bản cũ trong filesDir.
4. **Bài học:**
   - **md5 file trên /sdcard KHÔNG chứng minh code đang chạy** → kiểm `lfs.currentdir()`, 2 root
     plugin, số lần "registered to main menu".
   - `package.loadlib: … [tên]` là dòng của **searcher monolibtic** khi require không tìm thấy module
     Lua — KHÔNG phải stack trace, đừng suy ra thủ phạm từ nó.
5. **Thao tác test nhanh (đã dùng):**
   - Mở sách: `am start -a android.intent.action.VIEW -d file:///sdcard/Download/<book>.epub
     -t application/epub+zip -n org.koreader.launcher/.MainActivity` (không cần mò file manager).
   - Bôi đen: `input motionevent DOWN x y` → `sleep 1` → `MOVE`… → `UP` (swipe thường KHÔNG ăn).
   - Lấy tọa độ nút: `tesseract <png> - -l vie --psm 11 tsv` (đừng đoán theo ảnh — lệch 1 hàng là
     bấm nhầm "Xem HTML" thay vì "AI: Giải thích").
   - Đọc `keep.log`: luôn `grep -v adbd` — lệnh grep của chính mình cũng bị ghi vào log (false positive).
   - Xác nhận đọc hết: log `tts: reading end — đóng backend, báo Đọc xong` + `pidof` còn + audio=0.

## [V3.3.5] — 2026-11-13 — điều hướng menu FileManager khi kiểm "mục menu đã biến mất"

1. **Menu FileManager LÀ DANH SÁCH CÓ TRANG** ("Trang X trong tổng số Y trang") — **vuốt KHÔNG
   cuộn mà ĐÓNG menu** (trở về grid) → dễ kết luận nhầm "menu mất". Sang trang: bấm mũi tên
   **phải footer (860,1145)**; mũi tên trái (785,1145) vô hại ở trang đầu; **(940,1145) = ngoài
   menu → đóng**.
2. **Không cần xem ảnh cũng biết trạng thái:** so kích thước png — grid thuần = 103484 B · tab
   tools p1 ≈166 k · p2 ≈125 k · submenu "Công cụ khác" p1 ≈162 k — lệch là trạng thái đổi.
3. **Menu nhớ tab cuối**: tap tab đang mở lần nữa = ĐÓNG (mục "Mở menu" ở bảng §2 phải chụp ảnh
   sau MỖI tap); tap **(540,115)** = toggle title → cũng đóng menu.
4. **Mục `my_ai` (sorting_hint=more_tools) nằm tab Chức năng → "Công cụ khác ▸"** (không ở tab ⚙):
   trang 1 kết thúc "AI Gemini: chọn model", trang 2 = "AI: Prompt của tôi" + "AI Gemini: cài đặt
   API Key". **"Ôn flashcard" đã KHÔNG còn ở đó = đúng bản V3.3.5** (gỡ flashcard).
5. Kết luận "app không crash" cần 3 mảnh: `pidof org.koreader.launcher` ≠ rỗng ·
   `grep -c 'FATAL EXCEPTION'` = 0 · `grep -c 'Patching failed'` = 0.

## [V3.4] — 2026-11-15 — canvas "Viết" trên BoOX Tab 8C (test fix B-1/B-2/B-3 + 5 độ dày)

1. **Ảnh screencap trên Boox LUÔN CÓ THỂ LÀ FRAME CŨ** — kể cả sau khi "ép refresh".
   Chụp liên tiếp ra **cùng md5 = cùng frame cũ**, và frame cũ có thể là trạng thái từ **phút
   trước** (đã thấy: frame "menu highlight" hiển thị trong khi app đang ở canvas, và ngược lại).
   → **Bằng chứng CHÍNH = log + file (md5/JSON)**: xác định widget nào nhận input bằng
   `logcat -d | grep 'KOReader' | grep -E 'show widget|close widget|setDirty.*from widget'`.
   Ảnh chỉ dùng kèm (đúng frame thì mới tin).
2. **`input keyevent 82` KHÔNG phải lệnh refresh** — trên KOReader Android nó **mở
   ConfigDialog/menu** → mọi tap kế tiếp sẽ rơi vào setting (đã lỡ đổi nhầm **"2 cột"** của sách).
   Đóng: `keyevent 4`. **Cách mở menu đáng tin: vuốt xuống từ mép trên** —
   `input swipe 700 2 700 700 300` → log `show widget: ConfigDialog`.
3. **Bẫy tap vùng trang:** 1/3 bên phải màn = **trang sau** (`goto relative screen: 1`), 1/3 trái =
   trang trước. Tap lên vùng KHÔNG có highlight → lật trang chứ không mở dialog → luôn đọc
   `Contact:handleDoubleTap: single tap detected @ x y` + `goto page N` để biết tap đã đi đâu.
4. **Log chứng minh nút menu highlight có mặt/ẩn** (cần `debug_verbose`): mỗi nút ĐƯỢC THÊM vào
   menu in ra `ReaderHighlight 12_2_view_drawing: line 8, col 2` (in SAU khi
   `show_in_highlight_dialog_func()` trả true) → **không có dòng = nút bị ẩn**. Đây là bằng
   chứng chắc hơn ảnh (ảnh dễ stale).
5. **Biết chắc bản code nào đang chạy:** `RD loaded plugin writenote at
   /storage/emulated/0/koreader/plugins//writenote.koplugin` (không phải filesDir) + `md5`
   host==máy + feature phải xuất hiện (vd. nhãn `Nét: 7` chỉ có ở bản mới).
6. **Setting của SÁCH nằm trong `.sdr`**: `grep -o 'visible_pages[^,}]*' '<book>.sdr/metadata.*.lua'`
   (=1 cột, =2 là 2 cột); file `.old` cạnh nó giữ **giá trị TRƯỚC** → dùng làm bằng chứng đã đổi.
   Khôi phục phải **qua UI** (menu → "2 cột: tắt"), không `sed` khi app đang chạy.
7. Điều hướng menu KOReader trên Tab8C (đã dùng): vuốt mép trên → menu → tab 🔨 = "Công cụ khác"
   (tap **(610,65)**) → danh sách **2 trang**, **vuốt trong list = ĐÓNG menu** (không cuộn);
   tọa độ lấy từ ảnh frame MỚI (vừa `show widget`) chứ đừng đoán.

## [V3.5] — 2026-11-15 — Tab 8C: TTS fallback + "Xem bản vẽ" (A/C test máy)

1. **`adb shell screencap -p` trên Tab8C TRẢ VỀ FRAME CŨ — kể cả 2 lần liên tiếp cùng md5, và
   `input keyevent 120` (screenshot hệ thống) cũng có thể cũ.** Đã gặp: menu đã `close widget` mà ảnh vẫn
   hiện menu; panel TTS đã `show widget` mà ảnh vẫn hiện menu → **KHÔNG được kết luận trạng thái từ ảnh**.
   **Bằng chứng đáng tin = log + file:** `grep -a 'KOReader' /sdcard/keep.log` (`show widget`/`close widget`/
   `single tap detected @ x y`/`tts:`) + `dumpsys audio` (player/audio) + `md5sum` file setting.
   Cách chắc để biết widget nào nhận tap: **tap rồi đọc log** — `close widget: <id>` = ngoài dialog (TapClose),
   im lặng = trong dialog nhưng không trúng nút, `show widget` mới = trúng nút có callback.
2. **Thủ thuật dò tọa độ nút (dùng khi ảnh stale):** bấm từ từ, mỗi tap cách nhau ~1-2s, sau mỗi tap grep log.
   Ví dụ panel TTS Tab8C (1404×1872, panel `region 70 616 1263 640`): **(150,900)= "▶ Đọc trang hiện tại"** ·
   **(150,1100)= "Ngôn ngữ"** · **(150,1240)= "Backend"** (trạng thái đang đọc, 6 hàng) · y=1036 là khe giữa
   2 hàng (im lặng). Menu: vuốt mép trên `input swipe 700 2 700 700 300` → tab ▶ Chức năng **(1316,65)** →
   mục TTS **(300,785)** → `tts: menu callback fired` là dấu hiệu đúng (tab nhớ phiên nên có thể tự đúng).
3. **`logcat`/`keep.log` XOAY vòng**: `keep.log` 2MB×3 → sau ~1h là mất dòng cũ; grep phải đọc cả
   `keep.log.1/.2/.3` (`grep -a 'tts:' /sdcard/keep.log.1`). Muốn đếm gì đó theo thời gian thì **ghi mốc
   (`wc -l`) NGAY trước khi test**.
4. **Đọc log TTS:** giai đoạn engine chết KHÔNG có dòng nào → đừng kết luận "code không chạy"; sau khi fix,
   dòng cần thấy theo thứ tự: `tts: reading start … backend=system` → `tts: system stuck Xs > limit Ys` →
   `tts: system TTS không phát được — tự chuyển Piper` → `tts_piper: ready` → `tts: fallback → piper … page=N
   chunk=M` → `tts: page+ N→N+1`. **Có tiếng thật hay không** = `dumpsys audio | grep 'new player piid'`
   (lọc tiếp `uid/pid:10121/<PID KOReader>`); TTS của **Google** chạy ở process Google TTS nên **KHÔNG** lọc
   theo PID KOReader khi mới bắt đầu.
5. **`G_reader_settings` flush khi `ReaderUI:onClose`/quit** — đổi setting qua UI mà chưa đóng sách thì file
   `/sdcard/koreader/settings.reader.lua` vẫn là giá trị CŨ (đã thấy `tts_backend` chưa đổi dù UI đã chọn).
   Muốn chắc: đóng sách hoặc thoát app hẳn rồi `grep` lại file.
6. **Đường dẫn file setting thật:** `/sdcard/koreader/settings.reader.lua` (**KHÔNG** phải `settings/reader_*.lua`
   — thư mục `settings/` chỉ có menu order/gestures/…).
7. **App mất hút / `am start` "Error type 3":** package bị **disable** (`pm list packages -d`,
   `dumpsys … | grep enabled` → `enabled=3`) → `pm enable org.koreader.launcher` rồi start lại (đã gặp 2 lần:
   sau cài APK và 2026-11-15 giữa phiên — không phải APK hỏng).
8. **`adb exec-out screencap -p` trên Tab8C dính tiền tố text `capture from screenshot!\n`** trước byte PNG →
   file "data", tesseract fail lạ (`failed to open … for filename capture from screenshot!`). Dùng
   `adb shell screencap -p /sdcard/shot.png` + `adb pull` (sạch, 1404×1872).
9. **toybox grep KHÔNG hỗ trợ `\|` (BRE alternation)** — `grep 'a\|b'` trả 0 match SAI cả khi có kết quả →
   tách 2 grep riêng hoặc `grep -E 'a|b'`. (Đã suýt kết luận `tts_backend` không tồn tại trong file.)
10. **`logcat -v time -f /sdcard/x.log` KHÔNG `-r` = file 1 file cho test ngắn** (không lo xoay vòng); ngược lại
    `keep.log -r 2048 -n 3` với debug_verbose + log nguyên EV_ABS mỗi touch full → **2MB cạn trong 20-60s khi
    vẽ/đọc** — test xong PHẢI grep NGAY, để 1 phút là mất dòng cũ (đã mất trọn log test TTS 09:2x-09:4x).
11. **Tọa độ Tab8C đã xác minh (1404×1872):** menu TTS item **(300,785)** ✓ · panel idle: **(150,900)** "▶ Đọc
    trang hiện tại" · **(150,1240)** "Backend: …" (cùng toạ độ lúc đang đọc) · hộp "Backend TTS" (3 nút, y≈950):
    **Tự động (240,950)** · Hệ thống máy (675,950) · Nhúng (Piper) (1118,950) — lấy bằng `tesseract … tsv`, ĐỪNG
    đoán · dòng footer "Tự động: hệ thống máy nếu có voice…" trong hộp đó là nút **CHỈ ĐÓNG**, bấm vào =
    không đổi backend (bẫy dễ nhầm với ô "Tự động" thật).
12. **Chứng minh mode backend lúc test:** đọc `/sdcard/koreader/settings.reader.lua` (flush auto-save 15') +
    OCR dòng panel `Backend: <label>` — SUY DIỄN từ log `backend=system` KHÔNG được (auto cũng mở system).

## [V3.6] — 2026-11-16 — Prototype "Viết trên trang" (viettrang): push + test tay Tab8C — ALL PASS

1. **`screencap` Tab8C bị ĐÓNG BĂNG theo loại refresh:** frame chỉ cập nhật khi KOReader
   `flashui`/`full` (vd. menu mở lần đầu `is_fresh`), còn `fast`/`partial`/`ui` (switch tab,
   repaint body) **không** đi vào buffer Android → screencap giữ frame CŨ hàng chục phút.
   **Cách判 stale:** so **giờ trong footer ảnh** với `adb shell date` (md5 khác nhau vẫn có thể
   là frame cũ — footer mới là bằng chứng); ảnh "mới" nhưng nội dung tab/list chưa đổi = lag ≥1 frame.
   → Đừng kết luận trạng thái menu từ ảnh; dùng log (mục 2).
2. **Chứng minh chuyển tab menu bằng LOG (không cần ảnh):** tap tab → `widgetInvert … @ x 16` +
   `_refresh fast region <tab cell>` rồi `FocusManager: Move focus position to: <n>, 1`
   (= `moveFocusTo(cur_tab, 1)` trong `TouchMenu:updateItems` → **cur_tab đã đổi**) +
   `Enqueued ui update for region 0 0 1872 1318` (body repaint). Thứ tự này = switch THẬT;
   nếu thiếu dòng cuối → tab chưa đổi.
3. **Menu từ xa đã dùng:** `input swipe 700 2 700 700 300` (mở) · `input keyevent 4` (đóng) ·
   tab 🔨 tools ở **(600,65)** (tap trúng sẽ `widgetInvert` vùng `525 16 170 94`) ·
   submenu chứa item `sorting_hint="more_tools"` = **"Công cụ khác"** (dịch từ `msgid "More tools"`
   — `l10n/vi/koreader.po:12942`), nằm trong tab 🔨, list2 trang (footer `>` = trang sau).
   **Bẫy:** tap lần1 có thể kèm `close widget: ConfigDialog` (đóng menu) → mở lại, khônganic.
4. **Bằng chứng plugin của phiên này:** `Plugin loaded viettrang` (boot) +
   `RD loaded plugin viettrang at /storage/emulated/0/koreader/plugins//viettrang.koplugin`
   (per-ReaderUI, đúng datadir — KHÔNG phải filesDir → không đụng dedupe) · md5 host↔máy6/6 khớp ·
   `grep -aE 'attempt to|Failed to run script' | grep -v 'register|adbd'` = **rỗng** (0 lỗi Lua;
  9 match `attempt to` thuần = JNI `register native methods`, false positive).
5. **Điều hướng mở fixture test:** Thư mục chính → tile **Download (1164,1490)** → tile folder
   `testfix-pdf-epub-20261115` **(700,975)** → tile `fixture-p1.pdf` **(700,455)**;
   bằng chứng mở sách = log `DocSettings: …/fixture-p1.sdr/metadata.pdf.lua` + `CoverImage: onReaderReady`.
6. **Quy trình test của phiên:** bắt logcat nền trước (`keep.log -r 2048 -n 3`), `wc -l` làm MỐC
   (dòng 4352) → test tay → grep ngay (logcat xoay vòng nhanh khi verbose). Kết quả test tay:
   **ALL PASS** — nút bút · bật/tắt viết · vẽ ngón + bút · undo/clear · reopen giữ nét ·
   **xoay máy: nét gần đúng, méo nhẹ trong tolerance chấp nhận**.

## [V3.7] — 2026-11-16 — P2b (tẩy + thanh cỡ) test tay + P2c (thu gọn thanh) — root cause "chữ hướng dẫn đầy màn hình"

1. **Push P2b (6 file) + test tay:** md5 6/6 khớp (bản cũ backup `.bak-20261116` ngay trong
   thư mục plugin — pluginloader chỉ đọc `*.koplugin/` nên `.bak` vô hại) · baseline
   pagestrokes md5 trước/sau ghi lại → **3 nét P1 giữ nguyên** sau smoke test (57/90/75 điểm).
   Smoke từ xa bằng `input tap`/`motionevent`: bấm nút bút (1372,904) → notification ·
   ô cỡ 4 (1266,904) → JSON `width:7` · xoá (1372,968) + ô tẩy 3 (1218,904) → đúng nét
   width-7 biến mất · tắt bút → tap (1372,968) = **tap_FORWARD** (trang cuối → dialog
   `end_document`) = bằng chứng vùng nút tẩy đã biến mất. **Tọa độ Tab8C (1404×1872,
   cluster P2b):** pen (1344,876,56,56) · erase (1344,940,56,56) · thanh 5 ô y=882,
   x=1100/1148/1196/1244/1292 (ô 44px, gap 4) — hit_ui inclusive trái/trên.
2. **Test tay chủ dự án: PASS** — vẽ bút+ngón **cả EPUB lẫn PDF**, reopen đúng vị trí ·
   11 mục checklist OK. **1 hiện tượng nhỏ:** lúc muốn xoá thấy *"chữ kiểu như hướng dẫn
   đầy màn hình lặp đi lặp lại"*, không tái hiện được nữa.
3. **Root cause (không đoán — đọc source):** `notification.lua:65` — `Notification._shown_list`
   **xếp chồng** toast (mới đẩy xuống dưới, `height = notif_height × (idx-1)`, timeout 2s)
   → burst toast trong 2s = **nhiều dòng chữ hướng dẫn chồng nhau**. Nguồn burst = toast
   đổi mode ("CHẾ ĐỘ XOÁ: chà lên nét để xoá…") + toast đổi cỡ ("Độ dày nét: N") khi bấm
   nhanh/loop thử. **Fix P2c:** bỏ 2 loại toast (feedback thị giác chip/nút/thanh thay thế);
   giữ toast bật/tắt bút + "Đã xoá N nét." + lỗi. → **Không còn burst text.**
4. **P2c (thanh thu gọn):** code mode+viewlayer+adapter+main (chip 1 ô, kind "bar",
   `Mode.pickSize/toggleBar`) · verify **218/218** · push 4 file md5 4/4 · restart →
   boot sạch (`Patching failed=0`, `RD loaded plugin viettrang` đúng datadir).
   **Bẫy mới:** giữa phiên ADB **mất kết nối** (`no devices`) dù máy đang test — restart
   `adb kill-server` + start-server không cứu → chờ user cắm lại cáp (USB là đường duy
   nhất của Tab8C, không có wireless debug).
   **TEST TAY P2c (2026-11-16 22:4x, chủ dự án): PASS 6/6** — bật bút→5 ô · bấm ô→1 chip ·
   chip→mở 5 ô · tẩy 5 vòng→chip vòng · tắt/bật reset thanh · đổi cỡ/mode nhanh
   **không còn toast chữ** + vẽ/xoá/undo OK. Log sạch (`Patching failed=0`, 0 lỗi Lua).
   → P2c ĐÓNG, không còn việc treo.
5. **Bằng chứng log giữ lại được:** keep.log xoay vòng **nhanh hơn bình thường** khi test
   vẽ (EV_ABS full + verbose) — log PID test trước **mất hẳn** sau ~1h; hiện tượng thoáng
   qua không còn dòng nào để đối chiếu → **mọi nhận định phải chụp log NGAY sau mỗi lượt test.**
6. **PROBE PRESSURE (Q3 khảo sát, 2026-11-16 22:3x–22:4x — ĐO ĐƯỢC, chủ dự án đã đồng ý):**
   - **Bằng chứng 2 lớp độc lập:** ① kernel `getevent -lt /dev/input/event3`
     (`onyx_emp_Wacom I2C Digitizer`): 934 mẫu `ABS_PRESSURE` **min=0 max=4095**
     (full range) + `BTN_TOOL_BRUSH/TOUCH` DOWN/UP đúng; ② **MotionEvent qua probe Lua**:
     `AMotionEvent_getPressure` = **0.0325 / 0.4945 / 0.6337 / 1.0000** (đổi theo lực,
     Android normalize 0–1) · `touch_major=0` (EMR pen không có — bình thường).
     → **Tab8C CÓ data áp lực bút thật → Q3 pressure khả thi** (2 sửa core nhỏ + build
     APK — duyệt riêng; `AMotionEvent_getPressure/getTouchMajor` đã có sẵn ffi cdef
     `android.lua:628–659`). Đợt sau: cắm máy → push `probe-pressure.lua` → đo lại nhanh.
   - **Cơ chế probe (bài học ADB):** KHÔNG thể bọc `android.lib.X` — namespace `ffi.load`
     là **userdata**, gán field → lỗi `missing declaration for symbol` (đo host bằng luajit:
     `ns._x = fn` fail; ĐỌC symbol qua `__index` thì chạy). Đúng cách: user-patch
     `2-99-pressure-probe.lua` bọc **`input.waitForEvent` của `ffi/input_android` qua
     `debug.getupvalue` tìm local `motionEventHandler` + `debug.setupvalue`** (wrapper
     gọi handler gốc nguyên vẹn + đọc cảm biến) — log `VT_PROBE armed v2` = gắn thành công;
     log bằng `logger.info` (KHÔNG `android.LOGI` — không thấy trong logcat).
   - `getevent -lp` toàn thiết bị: event3 = Wacom pen (PRESSURE/TILT), event4 = touch
     `cyttsp5_mt` (`ABS_MT_PRESSURE 0–255`) — có thể dùng lại mà không cần restart.
   - Probe ĐÃ XOÁ khỏi máy sau đo (xác nhận `grep 2-99` = 0). File gốc:
     `proto-viettrang/probe-pressure.lua` (không vào deploy/APK).

## [V3.8] — 2026-11-16/17 — P3 "làm mềm nét cọ": push + test máy + PERF FIX (live-raw)

1. **Push P3:** backup `.bak-20261116-p2c` (6 file — KHÔNG đè `.bak-20261116` bản P2b)
   → push 3 file (`smoothing.lua` mới · `viewlayer.lua` · `inputadapter.lua`) md5 **3/3 khớp**
   · restart boot sạch (`Patching failed=0`, **0 lỗi Lua** — `grep Failed to run script|attempt to`
   = 0, các match `handler:` chỉ là tên hàm wifi `print_bss_handler` false positive).
2. **Báo cáo test đầu (chủ dự án):** nét mượt hơn thấy rõ ✔ nhưng **viết nhanh bị DELAY**
   — root cause: nét LIVE phải smooth O(n)+circle MỖI frame (cache key = #pts đổi mỗi frame).
   **Fix theo hướng chủ dự án đề xuất (đúng kiến trúc BOOX): LIVE = RAW như bản cũ**
   (không RDP/CR/circle — phản hồi y hệt bản cũ), **COMMIT = smooth 1 lần + cache**
   ("settle" sang mượt NGAY khi nhấc bút) · circle bo tròn CHỈ khi w≥5 (r≥2; w≤3 nét
   mảnh cap 1px không phân biệt → bỏ cho nhẹ). Hợp đồng H1 "live==committed" **được chủ
   dự án duyệt thay thế** (2026-11-16). Push lại `viewlayer.lua` md5 khớp + restart.
3. **Test lại (chủ dự án): "phản hồi rất tốt y chang như Boox"** ✔ · settle mượt khi lift ✔ ·
   Gate cuối: **V-PROTOTYPE 257 PASS, 0 FAIL `PROTOTYPE_EXIT=0`** (218→257 = +39 P3) ·
   `V1_SYNTAX_OK` + 6 verify (225+357) `GATE_EXIT=0` · baseline **968/968** (diff chỉ
   `font-test-sample-default.template` upstream đã biết).
4. **Q3 "nhận biết lực" = NHIỆM VỤ TIẾP THEO** (chủ dự án chốt 2026-11-17) — khảo sát
   ĐÃ XONG (V3.7 mục 6: MotionEvent pressure 0.0325→1.0000 + kernel Wacom 0–4095) →
   handover riêng **`docs/archive-20261121/HANDOVER-VIETTRANG-Q3-NHANLUC.md`**. Probe upvalue-hook + getevent
   method đã ghi V3.7 mục 6 (ffi namespace KHÔNG cho gán field — dùng debug.getupvalue).

## [V3.9] — 2026-11-17 — Q3 NHẬN LỰC: đo delay · push · APK V3.3.8 (install + 2 BUG version)

1. **ĐO delay `stroke_points_screen` (probe VT_PAINT — phương pháp dùng lại được):**
   copy `viewlayer.lua` ra file tạm → thêm timing fail-open (`paintTo` bọc t0/t1 +
   `stroke_points_screen` tích lũy `Viewlayer._vt_sps`, log `logger.info VT_PAINT
   total/sps/rest/strokes/pts`) → push → đo → **restore file gốc (md5 host==máy) + restart**.
   - **BÀI HỌC ĐỒNG HÓA:** `UIManager:getElapsedTimeSinceBoot()` = `self._now` = **tick UI
     CUỐI, không phải đồng hồ sống** → t1−t0 = 0.00 (log `total=0.00` lần đầu). Dùng
     **`os.clock()`** (CPU µs — bionic CLOCKS_PER_SEC=1e6) cho đo intra-frame.
   - Số thật Tab8C (sách 172 nét): trang 81 nét sps **2.4–3.2ms**/paint · vẽ mỗi move
     sps **1.8–2.5ms** (total 19–28ms — `rest`=stamp ~18ms là phần lớn, pre-existing) ·
     trang 21 nét sps 0.56ms · trang 0 nét 0.31ms · lượt vẽ chủ dự án **5.3–7.4ms/paint,
     sps 0.8–1.6ms** → "không thấy delay đáng kể" (chủ dự án duyệt).
2. **Bóc APK hệ thống khi `adb pull` fail im lặng (exit1, không thông báo):** dùng
   `adb exec-out cat /system/app/.../x.apk > local` (kreader2 =106MB) → python zipfile
   trích dex → `strings -a` dò method/class name (dex giữ string table). Dùng cho khảo
   sát NeoReader TTS/pressure → `HANDOVER-TTS-BOOX.md` + handover Q3.
3. **Push Q3 (plugin):** backup `.bak-20261117-q3` (5 file cũ; `taper.lua` = mới) → push
   6 file md5 **6/6 khớp** (đợt speed) + 4 file bản lực md5 **4/4 khớp** (taper/inputadapter/
   viewlayer/pagestore) · `smoothing`+`main` giữ md5 cũ ✔.
4. **APK V1.3.17-pressure — install + bootstrap (đúng thiết kế):**
   - `Assets.isNewBundle()` (`Assets.kt:112`) so `assets/module/version.txt` với
     `filesDir/git-rev` — **KHỚP → "Skip installation" → core CŨ giữ nguyên → pressure
     chết**. → bump `VERSION` khi build (`make/android.mk:98` ghi `$(VERSION)_$(DIST)`).
   - **BUG #1 — bump làm CRASH:** VERSION `..._2026-11-07_q3` → version.txt
     `..._2026-11-07_q3_android` → `Version:getCurrentPlatform()` (`version.lua:44`)
     = `rev:match("_([a-z][^_]*)")` bắt **`q3`** trước `_android` → platform="q3" →
     `device.lua:26 Could not find hardware abstraction` → **app chết** (`Process … has died`).
     **FIX: suffix bằng GẤT NỐI** `...-2026-11-07-q3` (regex chỉ bám `_`, `-q3` không khớp
     → bắt `_android` ✔). BÀI HỌC: bump version PHẢI đọc consumer của version.txt
     (ít nhất `getCurrentPlatform` + `getNormalizedVersion`).
   - Evidence bootstrap đúng (sau fix): `Found new package revision …-q3_android` →
     `Uncompressing module/koreader.7z` → `update installed in2901 ms` →
     `deploy bundle: 'V1.3.14-…' -> 'V1.3.17-pressure-20261117' (copied=450 skipped=1)` →
     patches applied → boot sạch `Patching failed=0`.
   - **V-PACK trước khi cài:** marker `V1.3.17-pressure-20261117` · `koreader.7z` chứa
     `frontend/device/input.lua` + `ffi/input_android.lua` **md5 khớp host** · deploy
     bundle 451 file `BUNDLE_IDENTICAL_OK` · 0 file user-data · sign `CN=Kho Sach`.
5. **Kéo sidecar đo speed thật:** `adb pull /sdcard/koreader/pagestrokes` (pull THƯ MỤC
   tạo thư mục con → glob `after/*.json` trống = suýt kết luận sai "không có v" — luôn
   `find` lại đường dẫn thật). Số đo: 42 nét có `v`, p25=992 · p50=1540 · p90=3609 px/s →
   hằng `V_SLOW=1000/V_FAST=4000` (V_FAST cũ=900 sai → nét kẹp PMIN → "quá mảnh").
6. **Q3 TEST MÁY OK (2026-11-17, chủ dự án: "đã test ok") — đóng pha:** APK V3.3.8
   install + bootstrap core mới (`update installed in2792ms`) + boot sạch ·
   **sidecar có 5.089 điểm `p` (lực thật, sample 0.031→0.152)** · test tay: LIVE thấy
   lực NGAY · settle mượt · nét mảnh thấy được. Gate cuối: V-PROTOTYPE **304/0 exit=0** ·
   6 verify `GATE_EXIT=0` (225+357) · baseline diff = APK+2 · stage VERSION · input.lua
   core · font upstream (đều giải thích được).

## [V3.10] — 2026-11-17 — BỘ TEST CHỨC NĂNG (playbook đầy đủ) + QUY TẮC NHỜ ADMIN

> Mục đích: ghi **cách test TỪNG chức năng** một lần, đầy đủ — agent sau copy-paste được
> ngay, khỏi mò lại (mỗi lần mò = token + thời gian). Đọc cùng §1–§5 phần đầu file.

### A. AI TEST NÀO? (bảng quyết định — xong bảng này là biết cách làm)

| Chức năng | Tự test bằng adb được? | Bắt buộc tay Admin? |
|---|---|---|
| Push plugin/patch · boot sạch · md5 | ✅ toàn bộ | — |
| Viết trên trang — **smoke NGÓN** (bật/tắt bút, vẽ, tẩy, undo, JSON) | ✅ toàn bộ | — |
| **Bút stylus** (vẽ, undo, reopen) · **cảm giác** (mượt/độ trễ) · **LỰC Q3** (nhấn/nhả) | ❌ `input` không inject được stylus (đã2 lần) | ✅ |
| Lật trang/bôi đen/đọc sách khi tắt viết | ✅ | — |
| TTS (log + audio) | ✅ | nghe tiếng thật (optional) |
| AI Gemini (Tóm tắt…) | ❌ cần API key + bôi đen thật | ✅ lần đầu nhập key |
| VLC / Xem live / camera RTSP | ❌ cần file/link thật + cảm nhận | ✅ |
| Cảm nhận giao diện, chọn độ dày "vừa mắt" | ❌ | ✅ |

### B. ⭐ QUY TẮC VƯỚNG → DỪNG NGAY, BÁO ADMIN (tiết kiệm token + thời gian)

**Báo Admin test tay NGAY khi gặp bất kỳ cái nào:**
1. Cần **bút stylus** hoặc **cảm giác người dùng** (mượt? trễ? lực? "y chang Boox"?)
   — adb **không** làm được, đừng cố (đã2 lần uổng công);
2. Cần **nhập API key / mật khẩu / đồng ý rủi ro** (cài APK, xoá dữ liệu);
3. **Điều hướng UI lạ từ xa >2 vòng** mà chưa đúng (ảnh screencap trên Tab8C hay STALE —
   §V3.4/V3.6 — mò tọa độ = token bay màu + dễ kết luận sai);
4. Test cần **trạng thái đầu chưa chắc** (mở app chưa? trang nào? đang bật viết?).

**Cách báo cho Admin (gộp 1 lần, 1-2 phút là xong):**
- List **việc Admin làm** từng bước, ví dụ:
  *"Mở sách X → bật bút → vẽ2 nét (1 chậm,1 nhanh) → bấm nút tẩy chà2 nét → bấm Undo →
  thoát vào lại → báo mình cảm nhận; mình canh log song song."*
- Trong lúc Admin làm: **grep NGAY** (log xoay vòng — §V3.7 mục5) + pull JSON làm bằng chứng.
- **KHÔNG** remote-mò menu nhiều vòng, **KHÔNG** suy diễn từ ảnh stale, **KHÔNG** lặp lại
  test Admin đã báo "OK" — nhận kết quả + ghi nhận là xong.

### C. CHUẨN BỊ MỖI PHIÊN (copy-paste)

```bash
ADB=~/bin/platform-tools/adb
$ADB devices                                    # phải "device"
$ADB shell svc power stayon usb
$ADB shell input keyevent KEYCODE_WAKEUP; $ADB shell wm dismiss-keyguard
$ADB shell dumpsys window | grep mCurrentFocus  # BIẾT ĐANG Ở MÀN NÀO (bước0)
# log nền (1 trong2 cách — đọc NGAY sau mỗi lượt test, §V3.7-5/V3.5-10):
$ADB shell "rm -f /sdcard/keep.log; nohup logcat -v time -f /sdcard/keep.log -r 2048 -n 3 >/dev/null 2>&1 &"
$ADB shell "nohup logcat -v time -f /sdcard/vt.log >/dev/null 2>&1 &"   # file1, test ngắn
```

### D. TEST TỪNG CHỨC NĂNG

**D1 — Push plugin/patch + restart (mọi đợt code):**
```bash
# backup CŨ (kèm ngày, KHÔNG đè backup cũ) → push → md5 host↔máy
$ADB shell "cp $D/file.lua $D/file.lua.bak-$(date +%Y%m%d)"
$ADB push <host> $D/file.lua && md5sum <host> && $ADB shell "md5sum $D/file.lua"
$ADB shell am force-stop org.koreader.launcher; sleep 2
$ADB shell "am start -a android.intent.action.VIEW -d 'file:///sdcard/Books/<tên.sách>.epub' \
  -t 'application/epub+zip' -n org.koreader.launcher/.MainActivity"   # space→%20, giữ nguyên UTF-8
# boot sạch = đủ3 mảnh (§V3.5-5):
$ADB shell 'logcat -d | grep -c "Patching failed"'        # =0
$ADB shell 'logcat -d | grep -a "Plugin loaded viettrang" | tail -1'
$ADB shell 'logcat -d | grep -aE "Failed to run script|attempt to index" | grep -v adbd | grep -v register'  # =rỗng
$ADB shell pidof org.koreader.launcher                    # ≠ rỗng
```

**D2 — Smoke "Viết trên trang" bằng NGÓN (adb, không cần Admin):**
```bash
# Tọa độ Tab8C (1404×1872) cụm nút (§V3.7-1):
$ADB shell input tap 1372 904      # nút BÚT (bật/tắt — viết: notification "BẬT VIẾT")
$ADB shell input tap 1372 968      # nút TẨY (chỉ khi đang viết)
# ô cỡ y=882, x=1100/1148/1196/1244/1292 (chỉ khi viết, thanh mở rộng)
# VẼ (ngón → touch zone → nét sống):        $ADB shell input swipe 300 1650 1100 1650 800
# TẨY: bật tẩy → swipe qua nét → bật tẩy lại
# Kiểm trạng thái viết: tap (1200,900) → nếu KHÔNG có "goto relative screen" = đang NUỐT = viết BẬT
```
- Vùng vẽ test: **pull sidecar trước → tìm bbox còn trống** (đừng vẽ đè nét Admin — §Q3:
  p42 y>1560 trống).
- **JSON sidecar** (bằng chứng chính — count/field/bbox):
```bash
$ADB pull /sdcard/koreader/pagestrokes /tmp/opencode/vt-sidecars/after   # pull THƯ MỤC → glob nhớ **/recursive
python3 -c "
import json,glob
for f in glob.glob('/tmp/opencode/vt-sidecars/after/**/*.json',recursive=True):
    d=json.load(open(f))
    for pg,ss in d['pages'].items():
        for s in ss:
            ps=s['points']
            np=sum(1 for p in ps if 'p' in p); nv=sum(1 for p in ps if 'v' in p)
            if np or nv: print(f,pg,len(ps),'p=',np,'v=',nv)"
# sau khi tẩy: count phải TRỞ VỀ như trước (net-zero — đã làm Q3:172→172)
```

**D3 — Bút stylus / LỰC Q3 / cảm giác → ADMIN (checklist đưa Admin):**
1. Bật bút → vẽ **CHẬM** vs **NHANH** (cùng cỡ) → lift: chậm phải ĐẠM, nhanh MẢNH.
2. Nhấn **MẠNH** vs **NHẸ** (cùng tốc độ) → lực đổi width **NGAY khi kéo** (live Q-B') —
   nếu "chờ nhấc tay mới thấy" = regression hợp đồng.
3. Nhả **rất nhẹ** → nét mảnh nhất vẫn THẤY ĐƯỢC (PMIN=0.5; chưa vừa → báo chỉnh hằng số).
4. Nhấc tay → nét **settle mượt** (P3) + giữ nguyên độ dày.
5. Viết nhanh liên tục → **không delay** (lỗi P3 đã fix — tái phát = báo ngay).
6. Undo · Tẩy · thoát vào lại → nét giữ nguyên · **xoay máy** → nét gần đúng (méo nhẹ = OK).
- Mình canh song song: `grep -a 'VT_PAINT'` (nếu còn probe) + pull JSON kiểm field `p`
  (Q3: sample `0.031→0.152`, 5.089 điểm) + `Patching failed`=0.

**D4 — Cài APK + kiểm bootstrap (sau build):**
```bash
$ADB install -r deploy/apk/KhoSach-*.apk                 # ~9s (274MB)
$ADB shell am force-stop org.koreader.launcher; sleep2; <am start VIEW sách>
# PHẢI thấy đủ3 dòng (không có = core CŨ bị skip — §V3.9-4):
$ADB shell 'logcat -d | grep -aE "Found new package|Skip installation|update installed|deploy bundle" | tail -5'
#   Found new package revision …   → Uncompressing module/koreader.7z → update installed in Xms
#   deploy bundle: 'V…' -> 'V…' (copied=… skipped=1)
# + boot sạch đủ3 mảnh như D1 + version.txt trong APK phải KHÁC git-rev máy (nếu giống → skip!)
```

**D5 — TTS (từ xa — không cần Admin nếu chỉ chẩn đoán):**
```bash
$ADB shell 'logcat -d | grep -a "tts:" | tail -15'        # reading start/backend/stuck/fallback/page+
$ADB shell 'dumpsys audio | grep "state:started"'          # player thật (lọc uid/pid KOReader §V3.5-4)
# backend hiện hành: grep /sdcard/koreader/settings.reader.lua (flush khi ĐÓNG sách §V3.5-5)
# ĐỌC TIẾNG VIỆT thật → cần Admin nghe (Piper = OK đã test; Google vi = lỗi môi trường)
```

**D6 — AI Gemini:** cần Admin **nhập API key1 lần** (menu → AI → cài đặt API Key — bàn phím
ảo KOReader theo §2, KHÔNG dùng `input text`); sau đó test từng nút bôi đen = Admin thao tác,
mình grep log callback + lỗi.

**D7 — Bằng chứng KHÔNG được dùng ảnh làm chính:** screencap Tab8C hay STALE (§V3.4/V3.6) —
chỉ tin: log (`show widget/goto page/VT_PAINT/tts:`) + file (JSON/md5) + **lời Admin**.

### E. BẢNG TỌA ĐỘ & RECIPE NHANH (tập trung một chỗ)

| Việc | Lệnh/tọa độ |
|---|---|
| Mở sách | `am start -a android.intent.action.VIEW -d 'file:///sdcard/Books/…' -t 'application/epub+zip' -n org.koreader.launcher/.MainActivity` |
| Lật trang (tắt viết) | tap phải (1200,900)=sau · tap trái (200,900)=trước; chứng minh: `goto relative screen ±1` |
| Menu KOReader | `input swipe 700 2 700 700 300` (mở) · `keyevent 4` (đóng) — tab 🔨 (610,65) = "Công cụ khác" |
| Cụm nút viết (Tab8C) | pen (1372,904) · erase (1372,968) · ô cỡ y=882 x=1100…1292 |
| Fixture P1 | home (40,115) → Download (1164,1490) → folder (700,975) → fixture-p1.pdf (700,455) |
| Kiểm app sống | `pidof org.koreader.launcher` + `grep -c 'Patching failed'`=0 + 0 `Failed to run script` |
| Bàn phím ảo KOReader | y: số1835 · qwerty1934 · asd2059 · zxc2187 (§2) — **tap phím → screenshot xác nhận ký tự** |

## [V3.11] — 2026-11-17 — TTS anti-ANR + giảm 5→3 giọng · AI prompt "hỏi ngoài sách" · About nhà tài trợ (root cause patch menu)

> Phiên 32 (TTS) + đợt prompt/About. Đọc kèm §1–§5 + [V3.10].

### 1. TTS — ANR đổi giọng (ROOT CAUSE đã chốt, KHÔNG điều tra lại)

- **Root cause:** `SherpaOnnxCreateOfflineTts` (model Piper 77MB) block main 5–6s.
  Code CŨ: đổi giọng = `close_backend()` + reopen · `stop_reading()`/`reading end`
  LUÔN close → mỗi lần bấm Đọc = reopen 6s → tap trong lúc chờ = **ANR
  `Input dispatching timed out … Waited 5001ms`** (2 ANR 09:57 + 3 ANR 10:53 của admin).
  Bằng chứng: `voice → sid=3` → `ffi.load` → `ready` cách nhau 5.7s đúng cửa sổ ANR · CPU chỉ 5.3%.
- **Fix (đã push + test máy OK):** ① đổi giọng **LIVE** = `be.sid = sid` per-job qua
  `submit_ex` (log `tts: voice → sid=N (live, không reload)`) — KHÔNG close/reopen;
  ② `stop_reading`/`reading end` **giữ backend** (log `reading end — giữ backend`);
  ③ `onCloseDocument → close_backend()` (log `tts: CloseDocument — đóng backend` —
  event propagate từ ReaderUI, user plugin đăng ký TRƯỚC builtin nên chạy đầu tiên).
- **Giới hạn ĐÃ CHẤP NHẬN (2026-11-17):** cold open (restart/đổi ngôn ngữ/đóng sách)
  vẫn block ~5–6s — **không tap trong lúc mở lần đầu**; chế độ "Tự động" KHÔNG fallback
  sang Piper khi system im lặng (system im → chấp nhận, dùng Piper trực tiếp nếu muốn).
- **Giảm giọng 5→3 (chủ dự án duyệt 2026-11-17):** chỉ offer **Minh Anh (sid1) ·
  Quang Huy (sid2, mặc định) · Thu Hà (sid3)** — bỏ Ngọc Lan(0)/Yến Nhi(4).
  Model csa GIỮ NGUYÊN 5 speaker (không đụng ONNX/metadata) — thu hẹp UI +
  `voice_sid()` chuẩn hóa setting cũ (0/4 → 2, ghi lại 1 lần). Gate MY/TTS: **254/0**.

### 2. Bug metadata sherpa (đã fix — đừng tái phạm)

Model Piper xuất từ piper chuẩn (CakeByVPBank) **thiếu embedded metadata sherpa**
(`SHERPA_ONNX_READ_META_DATA` bắt buộc, không default) → `SHERPA_ONNX_EXIT(-1)` =
**`exit(-1)` giết app (255, KHÔNG tombstone, log chỉ 1 dòng warning `'sample_rate' does
not exist`)**. Fix: nhúng 7 key bằng onnx lib (`model_type=vits · comment=piper ·
language=Vietnamese · voice=vi · has_espeak=1 · n_speakers=5 · sample_rate=22050`) —
`comment` **PHẢI chứa "piper"**. Tải lại model từ HF → phải nhúng lại (xem CREDITS/fetch-tts).

### 3. AI — "hỏi ngoài sách" + About nhà tài trợ (đợt prompt/About)

- **Hỏi ngoài sách (user test PASS):** system rule 4 cũ ("chỉ dựa vào đoạn văn") đè ask
  prompt → Gemini trả lời ừ/đoán. Nới có kiểm soát: câu hỏi TRONG đoạn vẫn grounding,
  câu hỏi RÕ RÀNG ngoài → kiến thức chung + nhãn **"ngoài đoạn văn:"**. Verify +4 check
  (**MY_AI 390/0**), giữ nguyên 4 assert chữ cũ (không phải mệnh lệnh/tiếng Việt/Markdown/bịa).
- **About nhà tài trợ — root cause patch KHÔNG hiệu lực (bẫy lớп, đừng lặp):**
  ① `require` bằng **DOTS** (`apps.reader.modules…`) vs app require bằng **SLASHES**
  (`apps/reader/modules…`) → `require` cache theo key gốc → patch bọc **bản sao module
  riêng**, app chạy bản khác → wrapper KHÔNG BAO GIỜ chạy (log im lặng). LUÔN require
  cùng key với caller (đọc source caller trước).
  ② Kể cả đúng key: wrap sau `setUpdateItemTable` vẫn thấy `about=nil` vì
  **`MenuSorter:sort` XÓA item khỏi `menu_items`** (`item_table[id] = nil` — "remove
  reference … orphaned") → fix = bọc **`MenuSorter.mergeAndSort`**: capture ref
  `item_table.about` TRƯỚC sort, tìm lại bằng **identity** (`t == ref`, sort không copy)
  trong cây kết quả → thay callback. Log证实: `mergeAndSort prefix=reader ref=true replaced=true`.
- **Vị trí text gốc About (trong APK, không push sửa được — CWD app private, `/proc/PID/cwd`
  = Permission denied):** `koreader/frontend/ui/elements/common_info_menu_table.lua:132` (Anh) ·
  `koreader/l10n/vi/koreader.po:13042` (dịch Việt). Thay bằng patch runtime
  `deploy/patches/2-02-about-v1.lua` (đóng gói kèm APK).
- **Sổ tay AI (`ai-notes`):** 2 đường lưu KHÁC nhau — **✎ Ghi chú** = highlight của sách
  (.sdr) · **Thêm… → Sổ tay AI** = `/sdcard/koreader/ai-notes/<tên sách>.md`
  (`datastorage.lua:22` data_dir = external/koreader). Thư mục **CHỈ tạo khi bấm
  "Sổ tay AI"** (không tự động) — push mới/máy mới chưa bấm = chưa có thư mục (bình thường).

### 4. BẪY ADB/TOOL mới gặp phiên này (copy-paste được)

- **`adb exec-out screencap -p` trên Tab8C bị prefix `capture from screenshot!`** → file
  PNG hỏng (`file` báo `data`). **Cách đúng:** `$ADB shell screencap -p /sdcard/x.png` →
  `$ADB pull /sdcard/x.png out.png`.
- **toybox grep KHÔNG hỗ trợ `\|` (BRE)** → `grep "a\|b"` im lặng/exit 1 → dùng
  **`grep -E "a|b"`** (đã lạc 1 vòng vì tưởng log mất).
- **Menu KOReader = tap zone 1/8 màn HÔNG phải giữa màn hình** (`defaults.lua:59`
  `DTAP_ZONE_MENU = {y=0, h=1/8}`): **tap (702,150)** mở menu · tap giữa (702,936) =
  lật trang (đã lạc 3 lần). Swipe mở menu PHẢI bắt đầu trong app (`input swipe 700 2 …`
  kéo trúng **notification shade Android** nếu bắt đầu y=2).
- **Tọa độ panel TTS MỚI (hàng "Giọng" đẩy layout — tọa độ cũ hết hạn):** ▶Đọc (300,827) ·
  Ngôn ngữ/Âm lượng y≈903 · **Giọng (490,1042)** · Tốc độ y≈1125 · Backend/Đóng y≈1235 ·
  mở menu (702,150) → ☰(1130,65) → TTS (300,785). Panel **KHÔNG tự đóng** sau khi bấm
  Đọc → tap tiếp trúng nút Đọc/lật trang (bẫy đã lạc).
- **Phím Back trong reader = location history** (2 lần = ConfirmBox "Thoát KOReader"),
  KHÔNG đóng sách. Đóng sách = ☰ → Thoát → Thoát (log `CloseDocument`).
- Giữ nguyên: package disable → `pm enable org.koreader.launcher` (gặp lần 3) ·
  keep.log xoay 4 file → grep cả `keep.log.{3,2,1}` + `keep.log` · ảnh stale → tin log ·
  `InfoMessage` lỗi early của `start_reading` KHÔNG log.

### 5. Kết quả test máy (bằng chứng)

- 3 giọng menu (Minh Anh/✓Quang Huy/Thu Hà) · đổi giọng GIỮA lúc đọc =
  `voice → sid=N (live)` KHÔNG `reading start` mới + job wav liên tục (job_24→29) +
  `ffi.load` chỉ 1 lần · đọc tràn trang `page+ 27→28→29` · lang=en ẩn hàng Giọng +
  `ready lang=en sid=0` · về vi giữ giọng · đóng sách `CloseDocument — đóng backend` ·
  cold open sau restart ~5–6s (chấp nhận) · 0 ANR sau fix · About hiển thị
  "Nhà tài trợ tính năng: Máy Đọc Sách David Nguyen" (ảnh `/tmp/opencode/tts3voice/d2-about.png`) ·
  hỏi ngoài sách Gemini trả lời (user: "đã hỏi ngoài sách ok, about ok").

## [V3.12] — 2026-11-17 — APK V3.3.10 crash khi khởi động Tab8C: bootstrap bị ngắt giữa chừng (ROOT CAUSE + FIX)

> Cài `KhoSach-V3.3.10-fullwrite` vào Tab8C → **crash ngay khi mở** (`CrashReportActivity`
> lặp). Đọc mục này TRƯỚC khi gặp crash "cannot open …/files/xxx" — KHÔNG điều tra lại.

### 1. Triệu chứng + log (bắt được bằng keep.log)

```
I/Assets  : Skip installation for revision v2026.07.2-316-g904011670_2026-11-07_android
E/NativeThread: Failed to run script: cannot open /data/user/0/org.koreader.launcher/files/llapp_main.lua: No such file or directory
→ ActivityTaskManager: START … CrashReportActivity   (mỗi lần mở)
```

- External **KHÔNG lỗi:** `/sdcard/koreader/` đủ (marker `V1.3.19…` + 6 plugin kể cả viettrang).
- `firstInstallTime == lastUpdateTime` = **gỡ rồi cài mới** (data internal trống).
- **KHÔNG root, KHÔNG run-as** (`package not debuggable`) → không xem/sửa `filesDir` bằng tay.

### 2. ROOT CAUSE (đã chốt — 3 mảnh khăng khít)

1. Boot đầu sau cài: `isNewBundle()` thấy **không có `git-rev`** → "New install" →
   `bootstrap()` chạy: `File(filesDir).deleteRecursively()` rồi extract `koreader.7z`.
2. Extract **bị NGẮT giữa chừng** (bằng chứng: file ANR `17-15-08` đúng cửa sổ cài 17:14 →
   boot 17:15). Thứ tự file TRONG archive (`7z l`): **`git-rev` = index #22**,
   **`llapp_main.lua` = index #551** → trạng thái dở dang: `git-rev` đã ghi (khớp
   `version.txt`), `llapp_main` chưa.
3. Mọi boot sau: `isNewBundle()` (`Assets.kt:112`) **chỉ so `git-rev` vs `version.txt`** →
   KHỚP → **"Skip installation"** → không bao giờ extract lại → **crash vĩnh viễn, không
   tự phục hồi**.

→ LỖ HỔNG: `isNewBundle` **không kiểm tra extract đã hoàn chỉnh** (chỉ tin `git-rev`).

### 3. FIX (đã làm — V3.3.11-bootfix)

`Assets.kt isNewBundle()` — khi `version == installedVersion`, kiểm thêm
`File(filesDir, "llapp_main.lua").exists()`:
- thiếu → log `Incomplete bootstrap: missing llapp_main.lua → re-run` → **bootstrap lại**
  (`deleteRecursively` + extract đầy đủ) → tự hồi;
- còn → skip như cũ (máy đang chạy OK không bị đụng).
**KHÔNG bump `version.txt`** (máy khỏe sẽ force extract vô ích) — fix bằng code là đủ.
Backup: `Assets.kt.bak-20261117`.

### 4. BẪY KHI DEBUG (lại vấp)

- **toybox grep không có `\|` (BRE)** — lần thứ 2 vấp (mất 1 vòng): luôn `grep -E "a|b"`.
- `logcat -d -t 400` trả rỗng ≠ không có lỗi → tăng `-d` đầy đủ / đọc `keep.log`.
- `crashReport()` tự `logcat -c` → **bắt log nền TRƯỚC khi reproduce** (giữ nguyên §1 [V3.10]).

### 5. Quy tắc phòng ngừa (áp dụng cho lần sau)

- Sau khi cài APK (đặc biệt **gỡ rồi cài mới**): mở app 1 lần, nếu thấy
  `CrashReportActivity` → đọc ngay `logcat -s Assets` — dòng `Skip installation` +
  `cannot open …/files/` = triệu chứng lỗi này.
- **Đừng** xoá `git-rev`/`pm clear` để chữa — fix nằm ở code `Assets.kt` (đã có).

## [V3.13] — 2026-11-19 — FIX GAP "dừng 1–2s rồi đọc tiếp" (cả2 backend, máy-agnostic)

> Admin: gap giữa dấu "." (phân cách câu) là HỢP LÝ nhưng phải **vừa phải** — không được
> 1–2s. Samsung "ít bị", Xiaomi Pad 2 thấy rõ. **Không debug máy — sửa theo phân tích code.**

### 1. Root cause trong code (2 backend, 2 thủ phạm)

- **System (`tts_android`):** SM chỉ `speak()` câu KẾ **SAU** khi câu hiện tại xong hẳn
  (`isSpeaking()` = whole-queue) → mỗi boundary câu = **tick detect (0–0.3s) + engine
  SYNTH câu kế (0.3–1.5s) = IM sẵn**. `TtsHelper.kt` **không có
  `UtteranceProgressListener`** → không pre-queue được (không biết câu nào xong).
  Gap ≈ f(speed engine) → máy Google TTS nhanh (Samsung) <0.3s (không thấy), máy khác
  0.5–2s (thấy rõ) — **giải thích "samsung ít bị"**.
- **Piper:** prefetch 5 + prewarm nhưng `pump()` **chỉ 1 job/tick** → máy RTF nhanh
  synth xong nhiều job cùng lúc → job kế chưa prewarm → `create+prepare 0.5–1s`.
- Chung: **KHÔNG watchdog/tối ưu nào bù được nếu content chưa sẵn khi cần** → fix =
  sẵn-sẵn-trước-khi-cần + adapt theo máy.

### 2. Fix (4 file + verify — gate TTS **254→272**, `GATE_EXIT=0`)

1. **`TtsHelper.kt`:** `UtteranceProgressListener` → `ConcurrentHashMap done/err` +
   static `isDone(id)/isError(id)/markAllError()` (JNI poll).
2. **`tts_android.lua`:** `play()` = speak câu cần + **PRE-QUEUE tối đa 4 câu kế đã
   submit** (id tăng = thứ tự chunk; engine Android synth queue nối tiếp → gap ≈ pause
   tự nhiên của engine = vỪA PHẢI) · `status()` per-utterance (`done` ngay câu NÀO xong,
   không chờ hết queue) · `cancel_all()` → `markAllError` (stop() không bắn onDone →
   chống status treo) · **APK cũ thiếu listener → `self.helper=nil` → legacy 1 câu**
   (push plugin lên máy chưa build lại vẫn chạy).
3. **`tts_piper.lua`:** `pump()` prewarm **TẤT CẢ** job synth xong (cap 3/tick, sort
   sm_id) → `play()` luôn có player sẵn.
4. **`tts_sm.lua`:** **ADAPTIVE prefetch** — mỗi lần `play`="wait" → `prefetch++`
   (cap **10**) → máy synth chậm tự nới biên; máy nhanh giữ 5.

### 3. 2 BẪY MỚI BẮT ĐƯỢC BẰNG VERIFY (đừng tái phạm)

- **`jboolean` JNI = số 0/1 — `0` trong Lua là TRUTHY** → nếu không so `~= 0` thì
  `CallStaticBooleanMethodA` trả 0 (không error) vẫn vào nhánh error → **mọi utterance
  failed → resubmit loop**. Luôn normalize `~= 0` cho mọi CallBoolean.
- **`jni_context(fn)` trả `(res, err)`** → `local ok, helper = jni_context(...)` là
  **GÁN NHẦM** (ok=res, helper=err) → `self.helper = nil` âm thầm → 6 test fail liên tiếp.
  Gán `local helper, herr = ...` rồi `if helper then`.
- Test cũ thiết kế theo `isSpeaking` (whole-queue) → đổi per-utterance phải cập nhật
  kỳ vọng test (queue rỗng ≠ onDone).

### 4. Còn lại / đợt sau

- **Kill chạy nền** (admin xác nhận Samsung CŨNG có — test chưa kỹ): KOReader **không có
  foreground service / WAKE_LOCK / MediaSession** (manifest đã kiểm) → MIUI/HyperOS kill
  khi thoát home. Fix riêng: foreground service + wake lock — **CHƯA LÀM** (tách đợt).
- Chưa có log gap máy thật (fix #3 plan gốc = đo gap system **CHƯA CÀI** — để lần test
  sau đọc bằng chứng: `tts_android: gap=` · Piper `gap=` đã có sẵn).

## [V3.14] — 2026-11-19 — FIX TỔNG HỢP: lặp đoạn (do pre-queue) · stereo nhảy kênh · delay GIỮA 2 trang

> Admin sau V3.3.20: gap còn ít hơn trước ✓ nhưng (a) **đoạn văn đọc LẠI** (từng fix I1-I6,
> tái phát sau gap-fix) · (b) **âm thanh nhảy kênh loa1↔loa2 + nhỏ đi (Piper)** ·
> (c) **delay GIỮA 2 trang** (chữ đã sẵn, khoảng trống giữa trang). Đã fix cả3.

### 1. LẶP ĐOẠN = do chính pre-queue của V3.3.20 (mình gây, mình sửa)

- `play(chunk1)` speak sẵn `tts1..tts5` (pre-queue) → SM advance → `play(chunk2)`
  **speak LẠI chunk2** dù nó đã trong queue → queue có `tts2` **2 lần** → tích tụ dần →
  **đoạn đã đọc bị nói lại**.
- **Fix A1:** `play()` nếu `j.spoken` → KHÔNG speak lại, chỉ `_prequeue_after()` + true.
- Verify A2: play job đã pre-queue → `speak_log` +0 · job mới → speak bình thường.

### 2. STEREO nhảy kênh/th nhỏ (Piper) = `jvalue[1]` TRÀN BIÊN

- `jniplayer.set_volume`: signature `setVolume (FF)V` (left, right) nhưng
  `jvalue_new() = ffi.new("jvalue[1]")` + chỉ set `a[0]` → **`a[1]` (right) = đọc 8 byte
  rác ngoài biên** — mỗi lần set_volume = rác khác → `0` (tắt kênh phải = nhỏ đi) / lớn
  (loa2 to) / ≈v (bình thường) → **"đôi khi" nhảy kênh**. Ambient cùng bug (chưa để ý).
- **Fix B2:** `jvalue_new()` → `jvalue[2]` + `set_volume` set `a[0].f = a[1].f = v`.
- **Audit B1:** toàn bộ signature vs mảng — `tts_android` **AN TOÀN** (speak `jvalue[4]`,
  putFloat/Locale `[2]`, 1-tham số `[1]`) · `jniplayer` chỉ `set_volume` thật sai
  (`_call` generic chỉ dùng cho method 0-tham số → an toàn).
- Verify B3: `snap()` cũ **chỉ chụp `args[0]`** → sửa chụp cả `args[1]` (`f2`) →
  assert `left==right==0.6`.

### 3. DELAY GIỮA 2 TRANG (A3)

- Prefetch trang kế **CÓ** (Phase 1b: `text_of(page)` load được trang CHƯA mở +
  submit khi kick câu cuối) — NHƯNG với system backend các câu đó **chỉ SUBMIT, chưa
  speak** → khi advance: `speak(B1)` lúc đó = synth 0.5–1.5s = delay giữa trang.
- **Fix A3:** hook `backend:prefetch_queue(ids)` — SM gọi sau khi prefetch trang kế →
  **system speak sẵn vào queue** (Piper không định nghĩa = no-op, đã synth+prewarm).
- Verify A4: `prefetch_queue` speak2 câu + gọi lại không trùng · SM integration:
  kick câu cuối trang → hook nhận đúng 2 job trang kế.

### 4. BẪY MỚI (verify bắt)

- **Colon-def + pcall sai tham số:** `function be:prefetch_queue(_, ids)` = 3 params
  (self, _, ids) — SM `pcall(f, backend, ids)` → `ids` rơi vào `_` → **nil âm thầm**
  (pcall nuốt). Colon-def chỉ cần `(ids)`.
- **`snap(args)` verify chỉ chụp `args[0]`** → test stereo phải chụp cả `args[1]`
  (nếu không, bug kênh phải lọt test).
- (Giữ) `jboolean` 0=truthy · `jni_context` trả `(res,err)` — V3.13.

### 5. Gate + APK

- Gate: `GATE_EXIT=0` — TTS **281/0** (272→281) · AMBIENT **99/0** (+B3) · 6 verify ·
  V-PROTOTYPE **304/0**.
- APK `KhoSach-V3.3.21-gapfix2-20261119` — marker `V1.3.21-gapfix2-20261119` (xem
  STATE (36) cho số liệu V-PACK/sha256).
- **Chưa làm:** foreground service + wake lock (kill chạy nền Samsung/Xiaomi).

## [V3.15] — 2026-11-19 — GIẢM DELAY DẤU CHẤM: tick 0.3→0.1s + log gap ngưỡng 0.3

> Admin sau V3.3.21: stereo PASS ✓ nhưng **delay giữa dấu chấm vẫn cao**.
> Thành phần delay mỗi boundary (đã phân tích): **trễ detect `done` qua tick 0.3s =
> 0–0.3s = lớn nhất còn lại** · `MediaPlayer.start()` ~0.05–0.15s (OS) · prewarm/synth
> wait đã fix trước. → Fix: `scheduleIn(0.1, tick)` (main) + ngưỡng log gap `0.5→0.3`
> (Piper `_kick_done` + system) — verify T5e×3 source check. Gate TTS **284/0**.
> **Ước còn ≈0.1–0.3s/boundary — KHÔNG về 0** (poll + AudioTrack start bất khả kháng;
> không có completion-callback Java→Lua trong phạm vi plugin). Nếu vẫn thấy rõ sau cài
> → log `gap=…` (≥0.3s) chỉ đúng thành phần còn lại (synth-wait hay OS) rồi xử lý tiếp.

## [V3.16] — 2026-11-19 — CHUNK 440 + PRE-QUEUE 6 (system bám theo Piper) · "Giữ màn hình bật" mặc định

> Admin: Piper ổn ✓ (còn gap nhẹ) — **system phải gap ít hơn giống piper** + delay dấu
> chấm giảm · **MỚI:** menu Bánh xe > Màn hình > Thời gian chờ màn hình > "Giữ màn hình
> bật" **làm mặc định**. Gộp1 build (`V1.3.23-screenon`).

### 1. System gap lớn hơn Piper — khảo sát (đã chốt)

| | Piper (ổn) | System |
|---|---|---|
| Nội dung | wav synth xong từ lâu (worker async) | **engine synth INSIDE queue** — không chắc đã xong khi đến lượt |
| Kick | mình `player:start()` chủ động | **engine làm chủ queue** — mình speak + poll `onDone` |
| Boundary | tick0.1 + start | tick0.1 + **pause/synth-trễ engine giữa 2 utterance** |

→ Android **không có API** "utterance đã synth sẵn" / chỉnh pause giữa utterance.
Phần mình đã tối ưu hết (pre-queue + tick0.1) → **cách duy nhất: GIẢM SỐ BOUNDARY**:

- **`CHUNK_CHARS` 220 → 440** (main.lua): mỗi utterance system = 2-4 câu → **số boundary
  giảm ½** → số lần "chờ gap" giảm ½ **cả2 backend**. Pause giữa câu **bên trong**
  utterance vẫn do engine tạo tự nhiên (vừa phải — không mất).
- **`PREQUEUE_MAX` 4 → 6** (tts_android): biên sâu hơn khi engine synth-trễ (queue không
  chạm đáy).
- Verify **T5f×2** (source check). Gate: TTS **286/0**.

### 2. "Giữ màn hình bật" mặc định (chống suspend/kill TTS)

- Setting key: **`android_screen_timeout`** · "Giữ màn hình bật" = **`-1`**
  (`AKEEP_SCREEN_ON_ENABLED`, android.lua:544) · **apply lúc boot** ở
  `device/android/device.lua:278-285` — `-1` apply **không cần permission "settings"**
  (nhánh `timeout == ENABLED`).
- **Patch `1-00-v1-defaults`**: thêm target `android_screen_timeout = -1` (ép mỗi boot
  như3 key V1 — menu luôn hiển thị bật; muốn tắt → sửa patch).
- **`pat_val` bug:** `%a+` (chỉ chữ) **KHÔNG khớp `-1`/số** → sẽ chèn trùng key (key mới
  sau `return{` bị key cũ đè) → đổi **`[%w%-]+`** (chữ + số + dấu -). Verify: +
  "chỉ xuất hiện 1 lần" + "180000 ÉP về -1". Gate V1DEFAULTS **24/0**.

### 3. BẪY MỚI — backup trong `patches/` bị stage vào APK

- `cp -r patches/.` (stage script) copy **MỌI file** trong `patches/` → backup
  `1-00-v1-defaults.lua.bak-20261119` bị đưa vào bundle (462→**463** — bắt được nhờ so
  số file). → **Backup KHÔNG được nằm trong thư mục stage** — move ra `deploy/`.
  (User-patch loader chỉ đọc `*.lua` nên không crash, nhưng là file rác trong APK.)

## [V3.17] — 2026-11-20 — APK V3.3.26-voiceinputfix: cài máy trơn Tab8C + test nhập giọng nói (F8 PASS)

### 1. Cài trên máy TRƠN (admin đã gỡ app + xoá `/sdcard/koreader`)

- `pm install -r` OK nhưng **package bị `enabled=3` (DISABLED_USER)** từ trạng thái cũ →
  `am start` báo **`Error type 3 / Activity does not exist`** + monkey
  **`No activities found`** dù resolver có activity. Fix: **`pm enable org.koreader.launcher`**
  → launch bình thường. (Không phải lỗi APK.)
- Bootstrap bundle **471 file** (marker `V1.3.25-voiceinput`): `Uncompressing module/koreader.7z`
  → `update installed in 2446ms` · 7 plugin + `data/asr/` đủ · `Patching failed=0` · 0 Lua error.
- **Đổi marker = BẮT BUỘC khi sửa file trong bundle** — máy đang cài marker cũ sẽ
  `isNewBundle` → "Skip installation" → fix KHÔNG vào máy (bẫy V3.3.10 cũ). Đợt này đổi
  `V1.3.25-voiceinput` → `V1.3.26-voiceinputfix` để extract lại (verify-lite assert cả2 nhánh
  phải đổi CÙNG LÚC — LITE còn phải giữ chuỗi `-lite-` để detect nhánh).

### 2. screencap Tab8C có PREFIX 25 bytes

- `adb exec-out screencap -p` trả file bắt đầu bằng **`capture from screenshot!\n` (25 bytes)**
  trước magic PNG → PIL "cannot identify". Fix: cắt tới offset của `\x89PNG`
  (`data.find(b'\x89PNG')`). (Ghi chú cũ [V3.11] nói prefix nhưng chưa nêu cách cắt.)
- Screencap vẫn có thể là **frame CŨ** (e-ink) — dùng log + lời admin, không suy diễn từ ảnh.

### 3. ⚠️ Logger Lua KHÔNG vào logcat trên máy này

- `logger.info` → `android.LOGI` → `__android_log_print(tag=android.prop.name)` — nhưng
  `grep <pid_app> /sdcard/keep.log` = **0 dòng** (default level=info, không phải level chặn).
  → **KHÔNG đọc được `voiceinput: decode X.Xs` bằng logcat** — plan F8 cần cách khác
  (bật verbose debug / ghi log file). Đừng kết luận "log không có = code không chạy"
  (test máy chứng minh code chạy tốt).

### 4. Quyền RECORD_AUDIO — test THẬT trên Tab8C (requestCode=2)

- Bấm glyph mic → **rationale dialog của app**: *"Ứng dụng cần quản trị ghi âm để nhập liệu
  bằng giọng nói"* (TỪ CHỐI / ĐỒNG Ý) — code `requestRecordAudio` (F5) chạy thật.
  Tọa độ nút ĐỒNG Ý Tab8C ≈ **(975,521)** — **cẩn thận**: pixel xanh trong SÁCH (chữ drop-cap
  màu xanh) dễ bị scan nhầm thành nút (đã nhầm 1 lần).
- Đồng ý → system dialog "Allow KOReader to record audio?" → **WHILE USING THE APP** →
  `granted=true`. Từ chối KHÔNG exit app (requestCode=2 ≠1) ✓.

### 5. Voiceinput F8 — PASS (admin test tay, Tab8C FULL V3.3.26)

- **PASS hết:** nút "Nói" trong Edit note/ô nhập AI (fix A: hook `InputDialog.init` —
  `InputDialog.show` KHÔNG tồn tại, bản cũ là dead code) · glyph mic **ẩn khi dialog mở /
  hiện lại khi đóng** (fix B) · bấm "Nói" → nói → chữ vào ô, **hết thoát ghi chú** ·
  mic trên trang → clipboard · **nhận dạng OK trong môi trường yên tĩnh**.
- **CHƯA TEST: môi trường ỒN** (admin xác nhận) — ngưỡng VAD `TH_ON=0.02/TH_OFF=0.01`
  chưa thử; nếu ồn → dễ bắt sai/im lặng sai → chỉnh `record.lua` VAD.
- Tọa độ Tab8C: **glyph mic (1372,1032)** (56×56, mép phải, dưới cluster viettrang
  pen(1372,904)/erase(1372,968) — KHÔNG đè) · tap giữa trang **KHÔNG mở menu** (khác SM-A546E).
- `adb devices` sau khi cắm: cần `svc power stayon usb` + `WAKEUP` trước khi test.

## [V3.18] — 2026-11-20 — SYNC (syncbox) test Tab8C + 3 bẫy mới

**Bối cảnh:** APK `KhoSach-V3.3.28-syncbox2` (FULL). Test vòng **Gửi → Nhận loopback**
trên **1 máy** qua server local `test/dev-server.mjs` (không cần Cloudflare).

### 1. Màn hình DOZE → bootstrap KHÔNG chạy (bẫy mới, mất 2 phút)

- `am start` khi `mWakefulness=Dozing` → process lên nhưng **KHÔNG** extract bundle:
  `/sdcard/koreader/deploy-version.txt` vẫn marker cũ, `plugins/syncbox.koplugin` **không có**,
  logcat trống. Tưởng APK hỏng.
- **Fix:** `input keyevent KEYCODE_WAKEUP` + `wm dismiss-keyguard` rồi force-stop + start lại.
  Sau đó marker mới + plugin 7 file xuất hiện. **Luôn kiểm `mWakefulness` trước khi kết luận.**

### 2. `Trapper:info` TREO ở bước 2/2 (bẫy lớn — đã sửa code)

- Triệu chứng: InfoMessage **"Đang gửi 2/2…"** đứng mãi; `ss -tn | grep 18787` **không có
  kết nối** (server không nhận request) → treo **trước** `api:put_file`, tức trong
  `Trapper:info` (coroutine không được resume). Bấm vào message → dismiss → không có dialog mã.
- **Fix đã chốt:** plugin **KHÔNG dùng `Trapper`** nữa. Dùng `run_blocking(text, fn)`:
  `InfoMessage:new{}` + `UIManager:show` + `forceRePaint` → chạy `pcall(fn)` (blocking) →
  `UIManager:close` + `forceRePaint`. Payload nhỏ (≤5 MB/file) nên chấp nhận blocking.
- Bài học: `Trapper:wrap/info` ổn trong cloudstorage, nhưng **không đáng tin trong plugin
  `is_doc_only=false`** — đừng debug tiếp bằng cách thêm yield; đổi sang blocking.

### 3. Tọa độ Tab8C cho SYNC (1404×1872, density 300)

| Thao tác | Tọa độ |
|---|---|
| Mở menu (đỉnh màn) | (702, 40) |
| Tab ▶ Chức năng (góc phải tab bar) | (1305, 62) |
| Mục "Đồng bộ (SYNC)" trong tab ▶ | (300, 900) |
| Submenu: Gửi / Nhận / Mã đã gửi / Gói chờ | y = 190 / 290 / 390 / 490 |
| Scope dialog: "Tạo mã" | (955, 1248) |
| Code dialog: Sao chép / Xong | (400, 1010) / (700, 1126) |
| Receive dialog: Dán / Mã gần đây / Huỷ / Nhận | (380,738) / (900,738) / (380,838) / (950,838) |
| Preview: Từ chối / Chấp nhận | (450,1183) / (930,1183) |
| Danh sách mã: dòng đầu / Đóng | (700, 941–946) / (700, 1010–1284 tuỳ dialog) |

- Screenshot vẫn có **25 byte prefix** `capture from screenshot!\n` trước `\x89PNG` — cắt trước khi đọc.
- Tap **giữa trang KHÔNG mở menu** trên Tab8C (khác điện thoại) — phải tap sát đỉnh `y≈40`.

### 4. Server local để test không cần Cloudflare

```bash
docker rm -f syncbox-dev; docker run -d --name syncbox-dev -p 18787:18787 \
  -e HOST=0.0.0.0 -v "$PWD/deploy/syncbox-worker":/w -w /w node:22-alpine node test/dev-server.mjs
# Trên máy: SYNC → Cài đặt → Máy chủ = http://192.168.1.16:18787 (hoặc push settings/syncbox.lua)
```

- Có thể **push thẳng file Lua** để test nhanh (không cần rebuild APK):
  `adb push deploy/plugins/syncbox.koplugin/main.lua /sdcard/koreader/plugins/syncbox.koplugin/main.lua`
  → force-stop → start. (Chỉ để TEST; bản xuất phải đóng trong APK + bump marker.)

### 5. Kết quả test (PASS)

- Gửi: dialog chọn phạm vi hiện **đúng số file + dung lượng**; upload 2/2; hiện mã + hết hạn +
  **Sao chép mã** (clipboard OK) + **Mã QR**.
- Nhận: **Dán** từ clipboard → preview hiện `Từ: Tab8C`, `Ghi chú AI: 1 (79 B)`,
  `Note/highlight: 1 (5 KB)`, Tổng → **Chấp nhận** → server `GET /v1/inbox/<id>` = **404** (ack xoá).
- Merge idempotent: file AI-note sau nhận **không nhân đôi block** (vẫn 1 block).
- **Mã đã gửi**: gửi lần 2 → `sent_codes` lưu vào `settings/syncbox.lua`; menu "Mã đã gửi…" hiện
  `9e1d0761 · 22/11/2026 17:16 · 2 file`; chọn → mở lại dialog QR/Copy (không upload lại).
- **Mã gần đây**: nút trong ô Nhận → `Tab8C · 006ffa02 · …` → chọn → tự điền mã.
- Nút **"Nói"** của voiceinput vẫn xuất hiện trong dialog Nhận (tích hợp OK).

## [V3] — <ngày> — <gõ thêm kinh nghiệm mới ở đây>
--> 
## [V3.19] — 2026-11-21 — SYNC v2 (hộp thư UUID + Trang tổng + poll) test Tab8C vs server THẬT

**Bối cảnh:** APK `V3.3.30-syncboxv2` (rồi fix → `V3.3.31-syncboxfix`), server production
`https://synccbox.w2weertkl.workers.dev`. Test 1 máy (tự gửi) — **PASS toàn bộ**.

### 1. Toạ độ menu SYNC **9 mục** (Tab8C 1404×1872) — khác bản 7 mục cũ!
Mở menu (702,40) → tab ▶ đã nhớ sẵn → tap **Đồng bộ (SYNC)** ở **(300,905)** (menu cha) →
submenu 9 mục (x≈300, cách nhau ~123px):

| Mục | y |
|---|---|
| Gửi dữ liệu đi… | 180 |
| Nhận dữ liệu… | 303 |
| Trang tổng… | 426 |
| Địa chỉ của tôi… | 549 |
| Sổ địa chỉ… | 672 |
| Gói đang chờ… | 795 |
| **Cài đặt đồng bộ** | **918** |
| Nhật ký gần đây | 1041 |
| Hướng dẫn | 1164 |

⚠️ **Tap (400,905) trúng "Cài đặt" chứ không phải mục nào khác** — mép dưới "Gói đang chờ"
sát 857, "Cài đặt" bắt đầu ~857. Muốn bấm "Gửi" phải y≈180.

### 2. Bẫy tap mù → **VLC "Xem live" chiếm màn hình, nuốt mọi tap** (mất ~15 phút)
- Tap mù khi menu/dialog đang mở → trúng **"Xem live (mặc định)"** (y≈180) → VLC phát live
  toàn màn (audio+video) → mọi tap sau đó **không tới KOReader** (dialog đứng im,
  `input tap` vô hiệu dù `mCurrentFocus` vẫn là koreader).
- Log nhận diện: `E/VLC ... http demux: local stream N error: Cancellation` liên tục.
- **Thoát:** tap **Dừng (1155,1840)**.
- `dumpsys window | grep mCurrentFocus` in **nhiều dòng `null`** (display phụ) →
  luôn lọc `grep -v null`, đừng kết luận "mất focus" từ dòng đầu.

### 3. `device_id` LEGACY không phải UUID (bug thật, đã fix)
- Tab8C: `device_id = "29F28065CA134428A1B807301D6538A7"` (32 hex HOA, không dấu gạch —
  không phải UUID v4) → `uuid_valid` fail → v2 không register được.
- Fix: plugin fallback **`syncbox_uuid`** (sinh 1 lần, lưu settings syncbox; KHÔNG đụng
  `device_id` chung của KOReader vì readerannotation dùng nó).

### 4. **luajson: `null` decode thành FUNCTION** (bug thật, đã fix — quan trọng)
- KOReader dùng luajson (`jsonutil.null = function() ...`). Server trả `"title":null` →
  client nhận **function** → `..` nổ: `attempt to concatenate field 'title' (a function value)`
  tại `_fmt_item` (mất Hộp thư). Tương tự `note`, `book_md5` (file ai_notes → tưởng có sách),
  `next_offset` (function = truthy → luôn hiện "Trang sau").
- Fix: `sb_util.json_decode` → **`strip_nulls`** đệ quy (function → nil) + `Util.str()`
  ở mọi chỗ nối chuỗi. Verify có test giả lập function (I29b/I29c, A31–A38).

### 5. UUID KOReader là **HOA** (`random.uuid` dùng `%02X`) — server phải nhận cả 2
- `9DAF6C8B-67E7-…` gửi lên là hợp lệ; regex server cũ chỉ lowercase → 400
  (`syncbox api: POST /v1/register -> 400 invalid`). Fix: regex `/i` + `normHex` lowercase
  tại register/send/mailbox/ack; smoke.sh giờ dùng **UUID hoa** để chốt.
- SHA/MD5 **giữ strict lowercase** (client băm hex thường) — nới ra sẽ che lỗi lệch hoa/thường.

### 6. Push settings test: **pull → sửa → push** (đừng ghi đè handcrafted)
- Tạo tay `settings/syncbox.lua` mới (không có `syncbox_uuid`/`device_token`) → plugin
  **sinh identity MỚI** (uuid+token khác) → đã gửi vào uuid cũ, hộp thư "trống" (tưởng bug).
- Muốn đổi 1 field: `adb pull` → sửa → `adb push` (giữ nguyên các key khác).

### 7. Kết quả PASS (server production)
- Địa chỉ của tôi: UUID lowercase + QR + Copy ✓ · Sổ địa chỉ: thêm/chọn ✓
- Gửi riêng (chọn UUID từ sổ): `send OK id=… kind=direct files=2 bytes=8599` → InfoMessage
  "Đã gửi tới Tab8C (tự gửi) · 2 file · 8 KB · hết hạn…" ✓
- Nhận: "Hộp thư — 1 gói chờ" (dòng `Tab8C · 2 file · 8 KB · 21/11 07:18` — title=null OK) →
  preview → **Chấp nhận** → `recv OK … ack=true` → mailbox trên server `count:0` ✓
- Trang tổng: "4 gói công khai" (title/note hiện đúng) → **Tải về** → `recv OK ack=false`,
  file ghi `/sdcard/koreader/ai-notes/pub-test.md` 22 B ✓, kệ vẫn còn (public tự hết hạn) ✓
- **Poll 1 phút**: hộp thoại "Có 1 gói dữ liệu mới từ May A / Xem ngay" → list ✓;
  tick sau **KHÔNG báo lặp** (notified_ids) ✓
- Menu badge `(N)` + `Nhận dữ liệu (N)` cập nhật theo unseen ✓

## [V3.20] — 2026-11-21 — Lenovo TB331FC ANR khi đang đọc sau khi join nhóm sync (Owner Sync)

**Triệu chứng:** Lenovo TB331FC (Lite 2.0.8) join nhóm từ Samsung A54 OK, đọc sách ~1 phút →
**"không phản hồi"**. Samsung A54 không bị (máy khoẻ hơn).

**Bằng chứng (log máy Lenovo):**
```
WindowManager: ANR in Window{... koreader.MainActivity}. Reason: ... is not responding. Waited 5006ms for MotionEvent
ActivityManager: ANR in org.koreader.launcher ... Input dispatching timed out
```
+ `/data/anr/anr_2026-11-21-09-4{1,2,4}-*.txt` (3 lần) + `logcat -b events | grep am_anr`.
+ log syncbox: `autosync OK pull(pkg=1 books=1 notes=1 ai=0 pos=1) push(pkg=1 books=1)` — tức
  **đang đọc sách mà vẫn tải/đẩy FILE SÁCH trong callback timer** (blocking) → chặn UI >5s.

**Nguyên nhân kèm theo (đẩy lặp):** payload annotations dùng `datetime = now` → `sha256` đổi mỗi
lượt quét → mỗi tick lại đẩy gói ghi chú mới (tốn traffic, làm nặng thêm).

**Fix (V3.3.34 / Lite V2.0.9):**
1. `do_auto_sync` phát hiện **đang mở sách** (`ui.document`) → `opts.books=false`:
   - `_owner_pull`: gói có sách **chưa có local** → **hoãn** (không tải, **không ack**) chờ lượt
     sync ở FileManager; vẫn áp ghi chú/AI/vị trí của gói.
   - `_owner_push`: **không đẩy file sách**, chỉ ghi chú/AI/vị trí.
   - Sync **tay** (`manual`) vẫn cho phép sách (người dùng chủ động, có InfoMessage).
2. `scan.lua` annotations: `datetime` = **mốc annotation mới nhất** (không dùng now) → sha ổn định.
3. Menu mới **Thành phần đồng bộ** (tick: Sách · Ghi chú/nét vẽ/highlight · Ghi chú AI ·
   Vị trí đang đọc · Tự động sync) để người dùng chọn gửi/không gửi rõ ràng.
4. Log thêm `[reading]` + `defer=`.

**Bài học:** mọi việc sync nặng (file sách MB) **không được chạy trong callback `scheduleIn`**
(UI thread) — chỉ chạy khi FileManager hoặc khi người dùng bấm sync; ghi chú/vị trí (KB) thì OK.

## [V3.21] — 2026-11-21 — Lenovo: "not responding" do THIẾU quyền All-files sau khi cài lại

**Triệu chứng:** Lenovo TB331FC sau khi cài lại APK (Lite) → app mở nhưng hay "không phản hồi"
(ANR), `/sdcard/koreader` **chỉ còn `plugins`**, không có `deploy-version.txt`/`settings/`,
log KHÔNG có dòng `deploy bundle` (bootstrap chưa chạy). Màn hình hiện hộp thoại
**"Please allow the app to manage all files."**

**Nguyên nhân:** Android **thu hồi `MANAGE_EXTERNAL_STORAGE`** khi cài lại app → KOReader không
ghi được `/sdcard/koreader` → bootstrap/extract thất bại + thao tác file treo → ANR.

**Fix (adb, không cần bấm tay):**
```bash
adb shell appops set org.koreader.launcher MANAGE_EXTERNAL_STORAGE allow
adb shell appops get org.koreader.launcher MANAGE_EXTERNAL_STORAGE   # → allow
# rồi force-stop + start lại → log phải có:
#   Assets: deploy bundle installed: <marker> (copied=463)
```
**Bài học:** mỗi lần CÀI LẠI APK trên máy mới/reinstall → **kiểm quyền All-files trước**,
nếu marker `deploy-version.txt` không xuất hiện sau ~40s thì 99% là thiếu quyền này (không phải
APK lỗi). Thêm vào quy trình cài đặt.

**Bổ sung (ANR do mạng/timer):** ANR "Waited 5006ms for MotionEvent" còn do auto-sync dùng
`_retry` 3 lần × timeout 8s (≈24s) + timer bị nhân đôi khi mở/đóng sách. Fix: auto/poll
`retries=1 + 3s`, chỉ `CURRENT` instance chạy timer, auto không tải/đẩy file sách.

## [V3.22] — 2026-11-21 — Samsung: `err=3` khi sync nhóm = **429 rate_limited** (server tính theo IP)

**Triệu chứng:** Samsung A54 (`R5CW30KHHRH`, LITE V2.0.12) tạo 3 ghi chú AI → bấm sync →
thông báo *"Có 3 lỗi (xem nhật ký)"*; log plugin `autosync OK … err=3` **lặp lại mỗi lượt**
kể cả khi `pkg=0` (không phải lỗi gói tải về). `pushed_index` vẫn cũ → mỗi lượt thử 3 lần gửi
(2 sách + AI) và đều thất bại.

**Bằng chứng (logcat, không đoán):**
```bash
adb -s R5CW30KHHRH shell "logcat -d -v time | grep 'syncbox api'"
#   W/KOReader: syncbox api: POST /v1/owner/push -> 429 rate_limited   (lặp 11:59, 12:00, 12:01, 12:07)
```
Server v2.2 giới hạn `MAX_CREATES_PER_DAY` **theo hash IP công cộng** (`rateCreate` →
`hashIp(clientIp)`). Hai máy trong cùng nhà dùng **chung Wi‑Fi/IP** → 27 gói (Lenovo) + 13 gói
(Samsung) **cộng dồn** vào một hạn mức; auto 10 phút làm cạn nhanh → mọi push sau đó 429.
(Lenovo và Samsung có thể đi IPv4/IPv6 khác nhau nên đôi lúc một máy vẫn push được.)

**Fix (2 phía):**
1. **Server v2.3**: owner push tính **theo từng máy** — bucket `hashIp + "|dev:" + device_id`
   (creates) và `…|put` (số file). Check TRƯỚC — chỉ `bumpRate` **sau khi tạo gói thành công**
   (request lỗi không ăn hạn mức). Mặc định mới: `MAX_OWNER_CREATES_PER_DAY=120`,
   `MAX_OWNER_PUTS_PER_DAY=800` (per máy). `dist/worker.js` mới: sha `0a39394c…` — **cần deploy dashboard**.
2. **Client**: gặp `rate_limited` → **nghỉ 30 phút** (`rate_until`; log `autosync SKIP rate_limited`),
   log **chi tiết lỗi** `err=N [push:rate_limited,…]`, tăng chu kỳ auto 10' → **60 phút**
   + chỉ sync khi **mở app / đóng sách / thoát app**; bỏ qua gói của **chính máy** (chỉ ack).

**Bài học:** (a) log chỉ đếm lỗi là vô dụng — phải log **chuỗi lỗi**; (b) rate limit theo IP
sai với mô hình "nhiều máy cùng nhà" — luôn key theo **device/owner**; (c) `err` lặp y hệt mỗi lượt
= lỗi phía **push/write**, không phải lỗi dữ liệu tải về.

## [V3.23] — 2026-11-21 — ANR khi "Sync XUỐNG" nhiều gói + bỏ hộp thoại "Đồng bộ ngay?"

**Triệu chứng:** Lenovo `HA20LHAV` ANR **12:39:35** (`Waited 5004ms for MotionEvent`) đúng lúc bấm
**Sync XUỐNG**; log `autosync OK down pull(pkg=31 books=2 notes=13 ai=3 pos=18)`.

**Nguyên nhân (cấu trúc, không phải timeout từng request):** mỗi gói cần 3 request
(manifest → tải file → ack); 31 gói ≈ 90–100 request **chạy liền nhau trong MỘT callback UI**
→ UI bị chặn hơn 5s dù mỗi request đã giới hạn 4s. (`run_blocking` chỉ pcall, không nhường UI.)

**Fix — sync "nền" hợp tác (cooperative):**
- `run_co()`: chạy flow trong **coroutine**; `co_yield()` sau **mỗi request** → `UIManager:scheduleIn(0.05, step)`
  → UI xử lý input giữa các request. Mỗi request vẫn ≤4s ⇒ không bao giờ chặn ≥5s.
- `co_yield` chỉ yield khi `coroutine.running() == SYNC_CO` (không yield từ main thread/timer khác).
- Giới hạn auto: **8 gói + 1 sách/lượt**, sách >8MB để tải tay; **tối đa 4 lần gửi/lượt**.
- Mạng lỗi lúc mới mở app (Wi-Fi chưa sẵn sàng) → **retry sau 90s** (tối đa 3 lần).
- Log vẫn `autosync OK <both|up|down> … err=N [chi tiết]` + `own=` (gói của chính máy).

**Bỏ hộp thoại "Có N sách cần đồng bộ — Đồng bộ ngay?"** (gây khó chịu khi 2 máy cùng đọc):
- **Auto tải sách khi KHÔNG đang đọc** (ở FileManager), tối đa 1 sách ≤8MB/lượt;
- **Đang đọc → hoãn im lặng** (không hỏi, không chặn) — tải ở lượt sau (đóng sách / mở app / 1 giờ);
- **Đẩy sách lên** chỉ khi bấm **Sync LÊN** (tay) — auto không upload file sách (dễ timeout).

**Đã kiểm:** sau fix không có ANR mới; log `err=0`, `own=2` (bỏ qua gói của mình), `pkg` tải đều.

## [V3.24] — 2026-11-21 — Kiểm chứng trên máy: tôn trọng toggle, KHÔNG nhảy trang khi đang đọc, vị trí theo percent

**Bối cảnh:** sau khi sửa logic sync (ack an toàn, toggle 2 chiều, luật vị trí), test thật trên Lenovo
`HA20LHAV` (Lite `V2.0.15/16`) bằng cách tạo gói `kind=position` từ "máy khác" qua API.

**Kết quả (bằng chứng):**
1. Tắt "Gửi & nhận vị trí" → log `pull(pkg=1 … pos=0 … drop=1)`, **không** tạo `pending/…/position.json`.
2. Bật lại, đang ở FileManager → `pos=1`, pending `position.json` được tạo (đúng: chưa áp).
3. Mở sách → `apply pending OK`, `.sdr last_page = 99` (áp khi mở sách).
4. **Đang đọc** → đẩy gói vị trí trang 150 → log `autosync OK [reading] … pos=1`, pending **vẫn còn**,
   `.sdr last_page` **vẫn 99** → **không nhảy trang** (ảnh `/tmp/opencode/reader_after2.png`).
5. Nhật ký có **giờ** (`13:36:48 autosync OK … defer=0(reading:0 big:0 quota:0 retry:0) own= drop= stale=`).

**Lỗi phát hiện thêm:** `GotoXPointer` từ máy khác có thể **không tìm thấy node** (sách mở trang 1
dù `last_page=99`). Fix: `apply_position` **ưu tiên percent** (`GotoPercent`) rồi mới xpointer/page;
lưu `last_xpointer/last_page` **thực** sau khi nhảy. Verify I60/I60b canh luật này.
**Kết quả sau fix:** gói `percent=0.25` → mở sách nhảy **466/1865 = 25%** (ảnh `/tmp/opencode/pos_pct2.png`).

**Cách mở sách để test (không cần bấm tay):**
```bash
adb shell am start -a android.intent.action.VIEW \
  -d 'file:///sdcard/koreader/ebooks/Mat%20Ma%20Tay%20Tang%20-%20Ha%20Ma.mobi' \
  -n org.koreader.launcher/org.koreader.launcher.MainActivity
```
**Bẫy test:** `local a, b = {}, { f = function() a.x = 1 end }` trong Lua 5.1 → closure ghi vào **global**,
không phải local → test fail oan. Tách thành 2 câu lệnh.
