# KHẢO SÁT ReadQuest — plugin "Đọc Sách Luyện Cấp" cho KOReader

> Ngày: **2026-11-29** · Người khảo sát: agent · Trạng thái: **NGHIÊN CỨU XONG — CHƯA SỬA CODE**
> Mục tiêu: đánh giá plugin `github.com/mrHizen/readquest.koplugin` để **áp vào APK Kho Sách**,
> liệt kê lỗi thật (có bằng chứng chạy được) + kế hoạch tinh chỉnh.
> Mọi kết luận dưới đây đã kiểm bằng: `luac5.1 -p` (syntax), harness Lua 5.1 giả lập KOReader
> (dựng **19 màn chính** với state rỗng/giàu + 7 màn chi tiết/phụ), quét bytecode tìm global thiếu,
> đối chiếu API với cây `koreader/` của ta (v2026.07.2-316).

---

## 0. TL;DR — chốt nhanh

| Câu hỏi | Kết luận |
|---|---|
| Plugin có chạy được trên KOReader của ta? | **Có** — API cốt lõi đều tồn tại; harness dựng đủ 19 màn, 0 lỗi sau khi vá 1 bug chặn. |
| Có nên lấy bản nào? | **v3.4.0 (release ZIP 27/11)** — bản mới nhất, nhưng **phải vá P0** và **pin sha256**. |
| Rủi ro lớn nhất | ① **Không có mã nguồn 3.x trong git** (tag v3.4.0 trỏ code 2.5.2) ② **1 bug crash màn "Kỷ lục cá nhân"** ③ **updater tự thay plugin** (trái chính sách no-OTA) ④ **thiếu entry dedupe** → bản CWD cũ đè bản mới. |
| Có phải sửa nhiều file dự án? | Có — stage/verify/marker/dedupe/menu/docs ≈ **9–11 file**. Vì vậy phiên này **chỉ khảo sát + kế hoạch**, chưa sửa. |
| Cần chủ dự án chốt | 6 quyết định ở §9 (menu, tên, weekly prompt, status bar, phạm vi tính năng, GPL). |

---

## 1. Nguồn & phiên bản — có "bẫy" lớn

### 1.1. Repo

- `github.com/mrHizen/readquest.koplugin` — tạo **2026-11-25**, 4 star, 0 fork, GPL-3.0.
- 4 release trong **2 ngày** (25→27/11): `v2.5.2` → `v3.0.0` → `v3.0.1` → `v3.4.0`.
- Tác giả là người Việt (comment + i18n VI đầy đủ 461 key, không thiếu key nào).

### 1.2. Bẫy: **release ≠ git**

| Kiểm tra | Kết quả |
|---|---|
| `main` (HEAD 730881f) | `Core.VERSION = "2.5.2"`, UI 1.261 dòng, tổng 4.490 dòng |
| Tag `v3.0.0`, `v3.0.1`, `v3.4.0` | **đều trỏ cây code 2.5.2** (`git show v3.4.0:readquest_core.lua` → `2.5.2`) |
| ZIP release `v3.4.0` | `Core.VERSION = "3.4.0"`, UI 3.306 dòng, tổng **10.976 dòng** — **không có trong bất kỳ commit/branch nào** |
| Hệ quả | Không diff được upstream bằng git; mỗi release là một "binary drop" source; GPL source-offer dựa vào ZIP |

**ZIP đã tải & hash (dùng để vendor):**

| Release | sha256 | Dòng Lua | Ghi chú |
|---|---|---|---|
| `v2.5.2` | `003389ddeb4735cda459eb4c8dd6c2a79b7213ef1c8cad8ff2fba849adbecc34` | 4.490 | tag ghi 2.4 |
| `v3.0.0` | `a97ec2440c8c35592c9113d855dfc488ea85757cdaaf01c8dbfeb2be24e7a2bf` | 7.976 | |
| `v3.0.1` | `142554f0feea636f303f0067a83be9cbfb0b296cfed14a98d8e1ba1725c53395` | 8.696 | |
| **`v3.4.0`** | **`910ff928bdcab2d0c39351b9f4bbfb840cb64fdefaab85309b0e4ad9132734ef`** | **10.976** | bản đề xuất |

> **Khuyến nghị:** vendor đúng ZIP `v3.4.0` vào `deploy/plugins/readquest.koplugin/`, ghi sha256
> vào `_meta.lua`/NOTICE + tài liệu; coi repo upstream là "nguồn tham khảo", **không** auto-merge.

### 1.3. Lệch phiên bản nội bộ (nhỏ nhưng nên sửa khi fork)

- `main.lua` header: `ReadQuest 3.2.0` · `_meta.lua` + `Core.VERSION`: `3.4.0`.
- `_meta.version` phải khớp `Core.VERSION` (README upstream yêu cầu) — hiện khớp 3.4.0, chỉ header sai.

---

## 2. Kiến trúc & tính năng (v3.4.0)

### 2.1. File (7 file Lua, ~250 KB, **không có asset ảnh** — icon vẽ bằng `paintRect`)

| File | Dòng | Vai trò |
|---|---:|---|
| `main.lua` | 2.002 | Plugin (WidgetContainer), vòng đời, EXP/page credit, boss, session, weekly, backup, reading plan |
| `readquest_core.lua` | 1.547 | State normalize, level/EXP, loot, achievements, recap/trend/records/plan math |
| `readquest_ui.lua` | 3.306 | Toàn bộ UI tự vẽ trên `Blitbuffer` (Canvas/Hub/Popup/Toast/WeeklyPrompt/WeeklyRecap) |
| `readquest_i18n.lua` | 3.142 | 6 ngôn ngữ (VI/EN/FR/JA/ZH/KO) — tổng 461 key; VI/EN đủ 461, FR/JA/ZH/KO 439 (fallback EN) |
| `readquest_icons.lua` | 484 | ~50 icon vector vẽ bằng `paintRect` |
| `readquest_updater.lua` | 489 | **GitHub self-updater** (tải ZIP, thay thư mục plugin) — **sẽ bỏ** |
| `_meta.lua` | 6 | metadata cho PluginLoader |

### 2.2. Luồng dữ liệu

```
PageUpdate(pageno) → onPageUpdate: dt=os.time()-last_time; step=pageno-last_page
   step 1..2 & min_secs ≤ dt ≤ max_secs → creditPage:
      +EXP (streak/skill), st.pages++, st.seconds+=dt, today.pages++
      recordHistory(days/months/years + per-book)
      bossMilestone (25/50/75/90%) → toast
      completeDaily (goal) → streak + bonus + popup
   maybeDefeatBoss: pageno/total ≥ 97% & pages ≥ bossMinPages → checkBoss (EXP+loot)
onCloseDocument → updateWeeklyQuests → save → showSessionSummary (record sessions[])
```

- Lưu state: `LuaSettings` tại **`/sdcard/koreader/settings/readquest.lua`** (1 key `state`).
- Backup: `settings/readquest_backups/readquest-backup-YYYYMMDD-HHMMSS-vX.Y.Z[−NN].rqbackup`
  (JSON envelope + checksum; giữ 20 bản; giới hạn 10 MB).
- Weekly: ledger 52 tuần trong `state.weekly.weeks`; tiến độ suy ra từ `state.days` (không đếm trùng).
- Reading plan/TBR: `state.reading_plan` (tbr/plans/history ≤100).

### 2.3. Màn hình (19 chính + 7 chi tiết/phụ)

`home` · `progression` · `skilltree` · `titles` · `bestiary(+detail)` · `collections(+detail)` ·
`personal_records` · `boss` · `ach` · `inv` (3 tab) · `ranks` · `calendar` · `sessions(+detail)` ·
`weekly` · `recap` (Tuần/Tháng/Năm × Tổng quan/Sách) · `plans` + `plan_add` + `plan_detail` + `tbr_detail` ·
`settings` · `backup(+detail)` · `help`.

Điều hướng: tap hit-region; vuốt ngang đổi trang; 2 ngón → screenshot; phím Back → lùi màn.

### 2.4. Điểm hay (đáng giữ)

- Không cần asset/font riêng; icon monochrome hợp gu "Kho Sách"; chữ Việt đủ, có bản địa hoá văn hoá
  (Học Trò → Trạng Nguyên; achievement "Đèn Sách Ba Đêm"…).
- Toàn bộ UI **tự vẽ**, không patch file hệ thống → **không xung đột 14 patch của ta**.
- State tự chứa; không mạng (sau khi bỏ updater); API đều có trong KOReader của ta.

---

## 3. Tương thích với KOReader của ta (v2026.07.2-316-g904011670)

| API plugin dùng | Có trong `koreader/`? | Ghi chú |
|---|---|---|
| `WidgetContainer/InputContainer`, `Geom`, `GestureRange` | ✅ | chuẩn |
| `TextWidget{max_width}`, `TextBoxWidget{width,alignment}`, `:free()` | ✅ | `textwidget.lua:36,380` |
| `Font:getFace("cfont"/"tfont", size)` | ✅ | `font.lua:42-46`; size tự scale |
| `Screen:scaleBySize` (Android = min(W,H)/600) | ✅ | A54: **scale 1.8** → canvas 600×1300 |
| `Device:hasKeys()`, key Back | ✅ | Android `hasKeys = yes` |
| `Dispatcher:registerAction(category="none")` | ✅ | `dispatcher.lua:674` |
| `UIManager:show/close(..., "flashui", dimen)`, `scheduleIn`, `broadcastEvent` | ✅ | `show(...,refreshregion)` nhận Geom |
| `ScreenResize` broadcast khi xoay máy | ✅ | `device/android/device.lua:169` |
| `DateTimeWidget{callback=...}` | ✅ | callback nhận **widget** (có `.year/.month/.day` đã cập nhật) — plugin dùng đúng |
| `ReaderFooter:addAdditionalFooterContent` | ✅ | `readerfooter.lua:2052` |
| **`ReaderFooter:getStatusText`** | ❌ **KHÔNG có** | hook `main.lua:965` là **dead code** |
| `Screenshoter`, `ReaderUI.instance`, `Screen:shot` | ✅ | |
| `ffi/archiver` (updater) | ✅ | `base/ffi/archiver.lua` — nhưng sẽ bỏ updater |
| `UIManager:restartKOReader` (updater) | ✅ | sẽ bỏ |

**Kết luận tương thích: ổn.** Khác biệt duy nhất ảnh hưởng tính năng là **status bar** (mục RQ-02).

---

## 4. Lỗi phát hiện — có bằng chứng

> Mức: **P0** chặn dùng · **P1** phải sửa trước khi phát hành · **P2** nên sửa · **P3** polish.
> Cột "Bằng chứng" ghi kết quả chạy thật, không phải suy đoán.

| ID | Mức | Vị trí (v3.4.0) | Lỗi | Bằng chứng | Cách sửa đề xuất |
|---|---|---|---|---|---|
| **RQ-01** | **P0** | `readquest_core.lua:1162` | Gọi `dateTimestamp(date)` **không tồn tại** → **màn "Kỷ lục cá nhân" văng lỗi** ngay khi có dữ liệu ngày | Harness: `ERR attempt to call global 'dateTimestamp' (a nil value)` tại `computePersonalRecords`; bytecode quét toàn bộ 7 file chỉ có **1** global thiếu duy nhất là `dateTimestamp`; lỗi **mới** ở 3.4.0 (3.0.x chưa có hàm này) | Thêm `Core.dateTimestamp(date)` parse `YYYY-MM-DD` (giống `dateDiff`), gọi `Core.dateTimestamp`; test hồi quy trong `verify-readquest` |
| **RQ-02** | **P1** | `main.lua:949-984` | **Status bar chết trên KOReader của ta**: `footer.getStatusText` không tồn tại → hook bỏ qua; `addAdditionalFooterContent` chỉ hiện khi footer bật *all-at-once* hoặc chọn mode "External content" (mặc định `all_at_once=false`, `page_progress=true`) → bật "Hiện trên thanh trạng thái" **không thấy gì** | `koreader/frontend/apps/reader/modules/readerfooter.lua`: không có `getStatusText`; `:2052` add; default `:472-481`; `updateFooterTextGenerator` `:992` chọn generator đầu tiên | Bọc `footer.genFooterText` (chuỗi **ngắn** `Lv.12 (61%)`), re-wrap sau `updateFooterTextGenerator`; **chỉ đăng ký khi `cfg.status_bar`**; bỏ side-effect đổi `footer.settings.additional_content` |
| **RQ-03** | **P1** | `readquest_ui.lua:2536-2545` + `readquest_updater.lua` | Nút **"Cập nhật"** tải ZIP GitHub rồi **thay thư mục plugin** + `restartKOReader` → trái chính sách **no-OTA**, có thể ghi đè bản fork, tự đổi code trên máy người dùng | `updater`: `os.rename(PLUGIN_DIR, …)`, `UIManager:restartKOReader()`; README quảng cáo tính năng này | **Xoá** `readquest_updater.lua` + nút update (còn 2 nút: Sao lưu / Đặt lại); bỏ key `set_update_*`, `update_*` không dùng |
| **RQ-04** | **P1** | `deploy/patches/1-01-plugin-dedupe.lua` (dự án) | Chưa có `readquest` trong danh sách dedupe → bootstrap APK tạo bản CWD trong `filesDir`; `package.path`/`package.loaded` trộn module giữa 2 bản → sửa plugin "không có tác dụng", nguy cơ main/core lệch version | Cơ chế đã ghi trong patch (ca syncbox 26/11: bản cũ đè bản mới) | Thêm `"readquest"` vào `PLUGINS` của patch 1-01 |
| **RQ-05** | **P2** | `readquest_i18n.lua` key `help_streak_d` (cả 6 ngôn ngữ) | Chuỗi có `%%` nhưng được gọi **không tham số** (`self:t("help_streak_d")`) → hiện nguyên `5%%`, `50%%` trong màn Cách chơi | Quét call-site: chỉ key này; `I18N.t` chỉ `string.format` khi có args | Đổi `%%` → `%` trong cả 6 ngôn ngữ |
| **RQ-06** | **P2** | `readquest_ui.lua:449-452, 1663, 2661` | `back_screen` dính sau khi dùng **phím Back cứng**: mở Session/Backup detail → Back cứng về Home nhưng không xoá `back_screen`; mở Boss rồi bấm nút Back trên header → nhảy về Sessions/Backup | Đọc code: `Hub:onBack` không đụng `back_screen`; header đọc `self.back_screen or "home"` | Dùng map `PARENT[screen]`; `go()` set/clear `back_screen`; `onBack` + header + vuốt dùng chung |
| **RQ-07** | **P2** | `readquest_ui.lua:305-322, 598` | Xoay ngang: `Hub` giữ `W/H` cũ, **không có `onScreenResize`**; Home cao 440dp + 3 hàng tile → **4 item cuối tràn đáy** trên 1300×600 | Harness landscape 2340×1080: home overflow 4 item; 18 màn khác 0; Android broadcast `ScreenResize` tồn tại | `Hub:onScreenResize` cập nhật `W/H/dimen` + rebuild; Home co giãn/giảm chiều cao khi `avail` thấp; đóng/rebuild Popup & Weekly |
| **RQ-08** | **P2** | `readquest_ui.lua:596-598` | Trên **điện thoại cao** (A54: 600×1300dp) Home chỉ dùng ~60% chiều cao: nội dung hết ~784dp, **trống ~502dp** dưới tile | Tính theo `scaleBySize` thật (1.8) + harness | Tăng `th` tối đa / giãn `gap` / căn giữa khối tile; kiểm lại 600×800 |
| **RQ-09** | **P2** | `main.lua:1183-1406` | **Weekly prompt tự bật full-screen** trên Home (FileManager) sau 1,5 s; `onPathChanged` kích hoạt mỗi lần đổi thư mục; **cài mới có lịch sử đọc → hiện luôn "tổng kết tuần trước"** dù chưa từng tham gia; có thể hiện đè dialog khác | `scheduleHomePromptCheck(1.5)` trong `init`; `maybeShowPreviousWeeklyRecap` chỉ cần `report.has_activity`; `record` nil vẫn hiện | Thêm `cfg.weekly_prompt=false` mặc định cho bản ta; chỉ hiện recap cho tuần **sau ngày cài**; chỉ hiện khi không có modal khác |
| **RQ-10** | **P2** | `main.lua:985-1009` + `1812-1826` | Mỗi trang được credit → `refreshStatusBar()` → `footer:onUpdateFooter(true)`, trong khi `ReaderFooter:onPageUpdate` **đã** repaint footer trước đó → **repaint footer 2 lần/trang** (e-ink nháy/ghost; Android tốn) | `readerfooter.lua:2416` onPageUpdate → `onUpdateFooter()`; plugin gọi thêm `:1004` | Bỏ repaint trong luồng credit; chỉ refresh khi lên cấp/achievement (hoặc throttle 5 s) |
| **RQ-11** | **P3** | `main.lua:720-726` | `resetAll()` không reset `self.session` → sau khi Đặt lại, đóng sách vẫn ghi 1 session với số liệu **trước reset** vào lịch sử | Đọc code; `showSessionSummary` dùng session cũ | Gọi `self:resetSession()` + clear `pending/popq` trong `resetAll` |
| **RQ-12** | **P3** | `readquest_ui.lua` nhiều chỗ | Nhãn bị cắt "…" trên màn hẹp: `Lộ trình thăng hạng` (19 ký tự) ở tile Home trên 600dp; 480×800 cắt thêm "Kế hoạch đọc", "Bách khoa Boss"… | Harness (đếm ký tự UTF-8 + `max_width`): A54 4 text cắt, 480×800 9 text | Rút nhãn (`Thăng hạng`, `Sổ tay Boss`), giảm icon tile 56→48dp hoặc font 20→19 |
| **RQ-13** | **P3** | `main.lua:51` | `math.randomseed(os.time())` trong `init` (chạy 2 lần: FM + Reader) → reseed RNG toàn cục | code | Bỏ (LuaJIT tự seed đủ dùng cho loot) |
| **RQ-14** | **P3** | `main.lua:2` | Header `3.2.0` ≠ `_meta`/`Core.VERSION` `3.4.0` | code | Sửa header khi fork |
| **RQ-15** | **P3** | `readquest_core.lua:345-347` | `bossMinPages(total)=min(15,max(3,ceil(5%)))` → sách **1–2 trang** cần 3 trang đã đọc = **không thể hạ boss** | code | `min(total, …)` hoặc đánh dấu "quá ngắn" |
| **RQ-16** | **P3** | `readquest_core.lua:1413` + `main.lua:117-123` | `state.days` **không prune**: 1 năm ≈ **336 KB**, 5 năm ≈ **1,6 MB**; `save()` ghi lại **toàn bộ** mỗi 10 trang (LuaSettings ghi cả `.old`) | Đo `dump` thật: 30 ngày 33 KB · 1 năm 336 KB · 2 năm 753 KB · 5 năm 1,6 MB; round-trip OK | Prune `days` cũ hơn ~730 ngày (giữ months/years); hoặc giảm tần suất save (mỗi 20–30 trang) |
| **RQ-17** | **P3** | `main.lua:22-35` | `registerInToolsMenu()` chèn thẳng `"readquest"` vào bảng order của frontend — thủ thuật runtime; nếu ta cũng khai báo trong `settings/*_menu_order.lua` thì vị trí tab **không xác định** (MenuSorter duyệt `pairs(order)`, item bị xoá khỏi `item_table` sau lần đặt đầu) | `menusorter.lua:38-42,53-75` | Bỏ hack; khai báo 1 nơi duy nhất (order file của ta **hoặc** `sorting_hint`) |
| **RQ-18** | **P3** | `readquest_core.lua:763` | `computeRecap` ép `"week" → "month"` (API chết); UI recap tuần đi đường `computeWeeklyReport` nên **không lỗi người dùng**, nhưng dễ gây bug sau này | Test: `computeRecap(st,"week",weekkey)` → 0 trang dù tuần có 70 trang | Thêm nhánh week hoặc `assert(mode~="week")` |
| **RQ-19** | **P3** | `readquest_ui.lua:2801+` | `Popup` không có `key_events.Back`; popup session summary có thể hiện đè sách vừa mở | code + `Device:hasKeys()=yes` | Thêm Back → `dismiss()`; đóng popup trong `onShowingReader` |

**Không thấy lỗi:** syntax 7/7 file OK; i18n VI/EN đủ 461/461 key (FR/JA/ZH/KO thiếu 22 key nhưng fallback EN, không hiện key thô);
icon dùng đều có định nghĩa; serialization state round-trip OK (kể cả path có nháy/tiếng Việt);
migration state 2.x → 3.4 chạy OK (days rỗng, months/years giữ). **Chưa chạy thật** `createBackup/restoreBackup`
(cần `json` + `lfs` của KOReader) — mới review code (envelope/checksum/giới hạn 20 bản/10 MB), sẽ test ở pha 4.

---

## 5. Rủi ro tích hợp với APK Kho Sách

| # | Rủi ro | Chi tiết | Xử lý |
|---|---|---|---|
| 1 | **Plugin trùng 2 nơi** | bootstrap giải nén bundle vào `filesDir` + `extractDeploy` sang `/sdcard`; bản CWD load sau, đè bản datadir; `package.loaded` giữ module bản đầu | thêm `readquest` vào `1-01-plugin-dedupe` (RQ-04) |
| 2 | **Updater** | thay thư mục plugin, gọi mạng, restart app; sẽ "chết" sau khi APK cài lại (bundle đè) hoặc tệ hơn: bản CWD mới + datadir cũ lệch | bỏ hẳn (RQ-03) |
| 3 | **File count gate** | `verify-lite.lua` đòi **đúng 479 file FULL / 464 LITE**; thêm 7 lua + LICENSE = **+8** mỗi nhánh | cập nhật 487/472 + thêm check plugin vào verify-lite |
| 4 | **Marker** | đổi nội dung bundle → máy cũ phải extract lại; `check-docs.sh` đối chiếu marker `stage-apk.sh` ↔ bundle ↔ STATE | bump **cả 2 marker** FULL/LITE + STATE cùng lúc (quy tắc STATE) |
| 5 | **Menu** | `sorting_hint="tools"` + hack chèn order; tab "Chức năng" (`vlcplayer`) của ta là chỗ người dùng quen | chốt §9.1; bỏ hack nếu đặt tab riêng |
| 6 | **Footer** | mặc định footer hiện `page_progress`; text RQ không hiện; hook làm đổi `footer.settings` dù tắt | làm wrapper + chỉ bật khi user chọn (RQ-02) |
| 7 | **Weekly prompt** | tự hiện full-screen trên Home, kể cả khi đang duyệt thư mục / có dialog | default off cho bản ta (RQ-09) |
| 8 | **Dữ liệu người dùng** | state ở `/sdcard/koreader/settings/readquest.lua` — **không** bị APK update xoá (giống my_ai settings), nhưng **xoá `/sdcard/koreader` = mất tiến trình**; backup cũng nằm đó; syncbox **không** sync settings | ghi chú vận hành; có thể bổ sung "Xuất backup" sang SFTP sau (ngoài phạm vi) |
| 9 | **GPL-3.0** | plugin GPL-3.0 (KOReader AGPL-3.0); phân phối APK kèm source Lua + LICENSE; phải **đánh dấu sửa đổi** | thêm `LICENSE` + `NOTICE` (nguồn, sha256, ngày, thay đổi); giữ header tác giả |
| 10 | **Phình state** | 1,6 MB sau 5 năm; ghi mỗi 10 trang | RQ-16 |
| 11 | **Không có git upstream** | release ZIP không trùng commit nào; không diff được | vendor + pin sha; lưu ZIP gốc vào `deploy/plugins/readquest.koplugin/UPSTREAM/` hoặc tài liệu hash |
| 12 | **i18n VI chất lượng** | đủ key nhưng vài chỗ máy dịch: "Bách khoa Boss", "Phẩm Phục Học Giả", "trang đã chém" (thay cho "trang đã đọc"), `time_hm_short="%dh %dp"` | rà + sửa khi tinh chỉnh (§8) |

---

## 6. Đánh giá UI trên thiết bị của ta

- **Scale thật**: KOReader Android tính `scaleBySize = ceil(px × (min(W,H)/600 + dpi_scale)/2)`; **không** theo DPI
  trừ khi user đặt `screen_dpi`. A54 1080×2340 → **1.8** → canvas **600×1300** (không phải 393×851 như dp Android).
- **Kết quả harness** (sau vá P0): 19/19 màn chính + 7 màn chi tiết dựng OK; 18 màn chính chạy ở
  1080×2340 (1.8), 1440×3120 (2.4), 720×1280 (1.2), 600×800 (1.0), 480×800 (0.8) — **0 crash,
  0 item vẽ ngoài màn** (trừ Home khi xoay ngang).
- **Cắt chữ** (A54): 4 text, chủ yếu subtitle; riêng `Lộ trình thăng hạng` là tiêu đề tile → nên rút gọn.
- **Home top-heavy** trên máy cao (RQ-08) — sẽ chỉnh khi test máy thật.
- **Màu/đậm nhạt**: 5 mức xám `k/w/d/m/l`; hợp màn LCD lẫn e-ink; không dùng ảnh.
- **Font**: `cfont/tfont` = NotoSans (có tiếng Việt). Muốn "Kho Sách" đồng bộ Be Vietnam Pro phải truyền face
  cụ thể + fallback `pcall` (chỉ nên làm sau khi chạy ổn).

---

## 7. Kế hoạch áp vào APK (đề xuất 4 pha)

### Pha 0 — Vendor & nguồn (1 phiên)
1. Giải nén ZIP `v3.4.0` → `deploy/plugins/readquest.koplugin/` (7 `.lua` + `LICENSE` + `NOTICE`).
2. Ghi sha256 ZIP + ngày + danh sách sửa đổi vào `NOTICE`/`_meta.description` (ngắn).
3. Không lấy file nào từ `main` (2.5.2).

### Pha 1 — Sửa P0/P1 (1 phiên)
| File | Việc |
|---|---|
| `readquest_core.lua` | thêm `Core.dateTimestamp` + dùng (RQ-01); cân nhắc prune `days` (RQ-16); sửa `bossMinPages` (RQ-15) |
| `readquest_ui.lua` | bỏ nút Cập nhật (RQ-03); `back_screen` map (RQ-06); `onScreenResize` (RQ-07); `Popup` Back (RQ-19); rút nhãn (RQ-12); `resetAll` session (RQ-11) |
| `readquest_i18n.lua` | sửa `%%` (RQ-05); rà VI; thêm key mới nếu đổi nhãn |
| `main.lua` | bỏ updater require; status-bar wrapper (RQ-02); bỏ `math.randomseed` (RQ-13); `cfg.weekly_prompt` default off (RQ-09); `resetSession` (RQ-11); bỏ `registerInToolsMenu` nếu chuyển tab (RQ-17) |
| `deploy/patches/1-01-plugin-dedupe.lua` | thêm `"readquest"` (RQ-04) |

### Pha 2 — Đưa vào build/gate (1 phiên)
| File | Việc |
|---|---|
| `deploy/stage-apk.sh` | `mkdir plugins/readquest.koplugin`; copy 8 file (cả FULL/LITE); **bump marker 2 nhánh** |
| `deploy/verify/verify-lite.lua` | thêm `readquest` vào list plugin; sửa **479→487**, **464→472**; check `main.lua` tồn tại |
| `deploy/verify.sh` | thêm `plugins/readquest.koplugin/*.lua` vào `SYNTAX`; thêm `verify-readquest.lua` vào `TESTS` |
| `deploy/verify/verify-readquest.lua` | **mới** — port harness: syntax, version khớp, không updater/mạng, `dateTimestamp` + `computePersonalRecords` có data, dựng 19 màn (state rỗng + giàu + chi tiết), i18n key VI, icon dùng có định nghĩa, `%%` sót, dedupe list, bundle đủ file |
| `deploy/settings/{reader,filemanager}_menu_order.lua` | chốt §9.1 (thêm `readquest` vào tab nếu chọn "Chức năng") |
| `deploy/settings.reader.lua` | (tuỳ) không đổi footer; có thể thêm `footer = {...}`? **không khuyến nghị** |
| `STATE.md` / `docs/apk-registry.md` / `AGENTS.md` | marker, gear count `READQUEST N`, registry sau khi build |

### Pha 3 — Tinh chỉnh UI/UX (1–2 phiên, cần test máy)
- Home: dùng chiều cao (RQ-08), rút nhãn (RQ-12), xoay ngang (RQ-07).
- Weekly prompt mặc định tắt; chỉ recap tuần sau ngày cài (RQ-09).
- Status bar ngắn gọn (RQ-02), bỏ repaint trùng (RQ-10).
- Rà toàn bộ VI (tên tab, "Bách khoa Boss"→"Sổ tay Boss", "trang đã chém"→"trang đã đọc" ở chỗ không cần
  chất giọng RPG, `%dh %dp`→`%dg %dp` hoặc "20g 00p").
- (Tuỳ) font Be Vietnam Pro cho header; hiện giữ NotoSans để an toàn.

### Pha 4 — Build & test máy thật (1 phiên)
- `bash deploy/stage-apk.sh` → `bash deploy/verify.sh --full` → `bash deploy/build-apk.sh full --sign`.
- Cài **mới** (uninstall → install) trên A54; test checklist:
  1. Menu → mở Hub; 19 màn (đi + Back cứng + vuốt); xoay ngang.
  2. Đọc 10 trang ≥10 s/trang → EXP, toast, footer (nếu bật), session summary khi đóng sách.
  3. Boss: mở sách 300 trang, đọc ≥15 trang, nhảy 97% → hạ boss + loot.
  4. Sao lưu → sửa state → phục hồi → số liệu về đúng; backup list phân trang.
  5. Tắt app / mở lại: state còn; tắt/bật plugin trong Plugin manager.
  6. `adb logcat -d | grep -iE "readquest|Patching failed|Error when loading"` = 0 lỗi.
  7. Cài đè APK mới (không xoá `/sdcard/koreader`) → tiến trình còn; marker mới; bản CWD bị dedupe xoá.
- Xuất APK + backup SFTP theo quy trình; cập nhật registry.

---

## 8. Bộ test đề xuất `verify-readquest.lua` (nội dung)

1. **Syntax/version**: 7 file `luac -p`; `_meta.version == Core.VERSION`; header khớp.
2. **Không OTA/mạng**: không có `readquest_updater.lua`; `main.lua`/UI không `require("socket`/`http.request`/
   `os.rename(PLUGIN`; không chuỗi `api.github.com`.
3. **Hồi quy P0**: state có `days` → `Core.computePersonalRecords` trả `best_day`, không lỗi.
4. **State**: `normalize` state 2.x cũ → đủ field; round-trip `dump`→`dofile` giữ exp/pages/sessions/plan.
5. **UI smoke**: stub KOReader (Screen/Widget/Text/Geom/UIManager) dựng 19 màn chính + 7 màn chi tiết ở
   1080×2340/600×800; đếm item ngoài màn = 0 (trừ home landscape nếu chưa sửa); không lỗi.
6. **i18n**: key dùng trong `t("…")` có trong VI/EN; không còn `%%` ở key gọi 0 args.
7. **Icon**: mọi tên icon tĩnh dùng trong UI/main đều có trong `readquest_icons.lua`.
8. **Tích hợp**: `1-01-plugin-dedupe.lua` chứa `readquest`; bundle stage có đủ 8 file; `verify-lite`
   count khớp marker.

> Harness đã dựng trong phiên này (stub ~180 dòng + 3 driver) chạy tốt; chỉ cần chuyển vào `deploy/verify/`
> và bỏ đường dẫn `/tmp`.

---

## 9. Cần chủ dự án chốt (trước khi sửa)

1. **Menu**: đặt ReadQuest ở đâu? (A) tab **"Chức năng"** của ta (cạnh TTS/Syncbox — dễ thấy)
   (B) **Tools** như upstream (C) tab top-level riêng "Luyện cấp" (đẹp nhưng thêm 1 tab).
2. **Tên/branding**: giữ **"Đọc Sách Luyện Cấp"** hay đổi **"Kho Sách — Luyện Cấp"**? Có đổi rank
   (Học Trò→Trạng Nguyên) không? Có giữ loot/boss không?
3. **Weekly prompt/tổng kết tuần**: giữ tự hiện (gamification mạnh) hay **mặc định TẮT** (khuyến nghị)?
4. **Status bar**: thêm `Lv.12 (61%)` vào footer (khuyến nghị, chỉ khi user bật) hay bỏ hẳn?
5. **Phạm vi**: giữ đủ 3.4 (Kế hoạch đọc/TBR/Kỷ lục) hay ẩn bớt để gọn?
6. **GPL**: chấp nhận bundle plugin GPL-3.0 + source Lua trong APK, kèm LICENSE/NOTICE? (KOReader đã AGPL.)

---

## 10. Phụ lục — lệnh & bằng chứng

```bash
# Nguồn
git clone --depth 1 https://github.com/mrHizen/readquest.koplugin   # main = 2.5.2
curl -L -o rq-v3.4.0.zip .../releases/download/v3.4.0/readquest.koplugin-v3.4.0.zip
sha256sum rq-v3.4.0.zip   # 910ff928…2734ef

# Syntax
docker run --rm -v "$PWD":/p alpine sh -c 'apk add lua5.1; for f in /p/*.lua; do luac5.1 -p $f; done'
# → OK 7/7

# Global thiếu (bytecode)
luac5.1 -l -p *.lua | grep GETGLOBAL | ...   # chỉ dateTimestamp

# Harness UI (stub KOReader) — kết quả sau vá P0
19 màn × 5 kích thước: fails=0; landscape home overflow=4
A54 1080×2340 scale 1.8: truncatedTexts=4

# State size (dump thật của LuaSettings)
30 ngày 32.931 B · 1 năm 335.860 B · 2 năm 753.174 B · 5 năm 1.638.125 B
```

**File tham chiếu trong phiên:** bản sạch `v3.4.0` + bản đã vá thử `Core.dateTimestamp` (harness) —
không đặt trong repo dự án; khi được duyệt sẽ vendor vào `deploy/plugins/readquest.koplugin/`.
