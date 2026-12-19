# HANDOVER — Mục menu "Quản lý sách" không hiện trên Tab8C (04/12/2026)

> ## ✅ PHIÊN 2 — ĐÃ GIẢI (cùng ngày, xem §6 cuối file)
> Hai nguyên nhân gốc, đều xác nhận bằng ảnh chụp + thao tác adb thật trên Tab8C:
> 1. **Menu KHÔNG hỏng**: mục "Quản lý sách" nằm ở tab `vlcplayer` (icon `play`) —
>    tab này bị `TouchMenuBar` đẩy sát mép phải (trông y như nút ▶). Bấm ▶ → tab
>    Chức năng → dòng ĐẦU là "Quản lý sách" → mở được màn QSL. Người dùng không
>    biết ▶ là tab nên tưởng không có. **Fix: chuyển mục lên ĐẦU tab `tools`**
>    (tab thứ 3, luôn hiện) trong `deploy/settings/filemanager_menu_order.lua`.
> 2. **Ô Lịch trắng trơn**: `2-10` truyền màu **số Lua** vào `bb:paintRect` (đời
>    mới bắt buộc `Color8`) → Lịch ném lỗi, bị `pcall` nuốt. Dấu vân tay: các dải
>    chấm ngăn + đường chấm dọc cũng mất. Gate cũ xanh oan vì stub **ép màu phải
>    là số**. **Fix: `QSL.color()` bọc `Color8` + stub verify bắt buộc Color8.**
>
> §1-§5 dưới đây là lịch sử điều tra phiên 1 (vẫn đúng, giữ để tra cứu).
> Log device trong `/tmp/opencode/` máy build (qsl-*.png, tts-*.log). APK V3.0.23 đang cài trên Tab8C.

## 1. Đã làm gì (theo thứ tự)

| # | Nội dung | Marker ELITE | Gate | Kết quả máy |
|---|---|---|---|---|
| B1 | Khung 2 ô + loader + Lịch qua API (`2-10-qsl-panels.lua`, `panels/lich/`) | V3.0.20 | verify ×3 xanh, QSL 42/0 | Boot log OK (`qsl-panels: API v1`, Lịch nạp không lỗi). Không có UI nhìn được (đúng thiết kế). |
| B2 | Màn xem (`2-11-qsl-view.lua`): cột trái + Lịch qua ctx, vào bằng menu FM `sorting_hint="tools"` | V3.0.21 | xanh | User không tìm thấy ở tab tools. |
| B3 | Chuyển sang ĐẦU tab Chức năng: thêm `"qsl_quanly"` đầu list `vlcplayer` trong `deploy/settings/filemanager_menu_order.lua` | V3.0.22 | xanh, QSL 44/0 | User vẫn không thấy ở Chức năng. |
| B4 | Vá hook: chèn item TRƯỚC `orig` (thay vì sau) | V3.0.23 | xanh, QSL 46/0 (case 6.5c/d FAIL trên code cũ) | User vẫn không thấy. APK `KhoSachElite-V3.0.23-elite-qslfix-debug-20261204.apk` sha `0d28e49c…`, registry §1d QSLFIX, snapshot `reader-qsl-fix-20261204` đã SFTP. |

## 2. Root cause ĐÃ CHẮC (B4, có bằng chứng)

`FileManagerMenu:setUpdateItemTable` (`koreader/.../filemanagermenu.lua:133-884`) tự gọi
`mergeAndSort` + đóng `tab_item_table` ở cuối chính nó (dòng 882-883). Hook cũ chèn item
SAU `orig` → sort xong rồi → không bao giờ hiện. Đã tái hiện đúng bằng sort thật trên host
(docker lua5.1 + `menusorter.lua` + file order thật, script `/tmp/opencode/repro-qsl-menu.lua`):
order mới → qsl ĐẦU tab vlcplayer; order cũ/thiếu → qsl CUỐI tab tools. **Cả 2 nhánh đều phải thấy.**

## 3. Nghịch lý chưa giải (vì sao B4 vẫn không hiện)

Sort đúng + hook đúng + bundle V3.0.23 đã cài (log `deploy bundle installed: V3.0.23`,
`qsl-view: đã gắn mục menu... (đầu tab Chức năng)`) mà user tìm cả Chức năng + tools
(kể cả trang 2, thư mục con) đều không có. Không có `menu id not found` / crash trong log.

Các giả thuyết còn lại (xếp theo khả năng):
1. **File order trên máy là bản CŨ** (thiếu `qsl_quanly` trong vlcplayer): extractor báo
   `copied=479 skipped=1` + Android Auto Backup có thể restore settings cũ sau gỡ/cài.
   → qsl rơi về cuối tools. Nhưng user cũng không thấy ở tools → hoặc bỏ sót, hoặc (2).
2. **User nhìn nhầm menu**: nút + mở PlusMenu (không phải menu chính); menu chính mở bằng
   tap giữa mép trên. Đã hướng dẫn nhiều lần; user khẳng định đã vào đúng tab cờ-lê/Chức năng.
3. **Tab vlcplayer không tồn tại trong FM menu trên Elite** (plugin không đăng ký ở FM):
   log chỉ thấy `vlcplayer: registered to main menu` lúc mở READER menu, chưa từng thấy lúc
   build FM menu. Nếu tab không tồn tại → order bỏ qua + warn `menu id not found: vlcplayer`
   (chưa thấy trong log — buffer ngắn, chưa loại trừ).
4. `tab_item_table` cache + `onRebuildMenu` không chạy sau khi user grant quyền (ít khả năng).

## 4. Việc tiếp theo (phiên sau làm đúng thứ tự)

1. **Khẳng định tab vlcplayer trong FM menu**: mở FM menu trên máy → `logcat | grep -a "menu id not found"` ngay. Có dòng `vlcplayer` → tab không tồn tại → sửa: đăng ký tab độc lập cho QSL (không ăn theo vlcplayer), hoặc ép tab luôn dựng.
2. **Khẳng định file order trên máy**: tìm cách đọc `settings/filemanager_menu_order.lua` trong sandbox (không run-as được vì release — cân nhắc build debug `debuggable=true` 1 lần, hoặc thêm log tạm in `order.vlcplayer[1]` lúc sort rồi gỡ).
3. **Đường vào dự phòng không phụ thuộc menu**: thêm nút mở trực tiếp (tap giữ icon home? mục PlusMenu? cử chỉ vuốt) — user đã mò menu 4 vòng, không để họ mò lần 5.
4. Mỗi lần sửa: bump marker 3 nhánh + verify (giữ case 6.5c/d) + build + cài máy test ngay, đừng dồn.

## 5. Lệnh mở đầu phiên sau

```bash
export ADB=$HOME/bin/platform-tools/adb DEV="-s 9E0C3DC4"
$ADB $DEV shell pidof vn.khosach.reader   # app còn sống không
$ADB $DEV shell logcat -c                 # clear trước khi user mở FM menu
# (user mở menu chính FM) rồi:
$ADB $DEV shell logcat -d | grep -aE 'menu id not found|qsl|QSL|vlcplayer.*FM|tab_item'
```

## 6. PHIÊN 2 — nguyên nhân gốc + cách sửa + bằng chứng (04/12)

### 6.1 Đường vào: tab bị đẩy sát mép phải, không phải mất
- Ảnh chụp Tab8C: menu FileManager có 6 icon tab, **khoảng trống lớn**, rồi 1 icon ▶
  ở mép phải. `touchmenu.lua:421-435` chèn `HorizontalSpan(stretch_width)` TRƯỚC icon
  cuối ⇒ tab cuối (`vlcplayer`, icon `play`) bị dồn ra mép. **Bấm ▶ = chuyển sang tab
  Chức năng**, không phải nút mở rộng.
- Log/ảnh: bấm ▶ → tab Chức năng, dòng đầu "Quản lý sách"; bấm → `qsl-view: mở Quản lý sách`.
- **Sửa**: `qsl_quanly` lên **ĐẦU `tools`** (tab thứ 3). `MenuSorter` thay CẢ mảng order
  ⇒ phải copy đủ list `tools` của frontend; **bỏ `qsl_quanly` khỏi `vlcplayer`** (vì
  `pairs(order)` không đảm bảo thứ tự → nằm 2 nhóm là tab đích ngẫu nhiên).
  `sorting_hint="tools"` trong patch giữ làm fallback khi máy còn file order cũ.

### 6.2 Ô lớn trắng: màu phải là Color8
- `blitbuffer.lua:1760-1770` `paintRect` gọi `value:getColor8()` ⇒ số Lua ném lỗi.
- `2-10` cũ: `THEME = {fg=0x22,...}`, `grey=0xAA`; `2-11` cũ: `faint=0xAA`.
- `lich/main.lua:58` ném ngay lệnh vẽ đầu → `QSL.call` (pcall) + `2-11:178` (pcall)
  nuốt 2 tầng → trắng trơn, **không log**. Dấu vân tay: chấm ngăn/dọc cũng mất.
- **Sửa**: `QSL.color(n)` → `Color8` (pcall require, host không ffi giữ số);
  `2-11` dùng `Blitbuffer.COLOR_GRAY`; thêm log 1 lần khi `paintTo` ô lớn fail.

### 6.3 Gate cũ xanh oan — đã siết
- `verify-qsl-panels.lua` cũ stub `bb.paintRect` nhận mọi kiểu và **assert màu phải
  bằng số** (`c ~= 0x22...`). Nay: preload `ffi/blitbuffer` có `Color8` **TRƯỚC**
  `dofile(2-10)`, stub **bắt buộc bảng Color8**; thêm case theme Color8 + case
  "qsl không nằm trong vlcplayer"; 6.5 đổi sang `tools` pos 1, 6.5d giữ fallback.
- **Chứng minh gate bắt được bug**: chạy verify với bản 2-10 cũ (màu số) →
  `FAIL theme...`, `FAIL paint... (xấu=121)`, `FAIL màn xem...`, `45/3` (trước: 46/0).
  Bản mới: **48/0**.

### 6.4 Kết quả test máy Tab8C (04/12, bản `V3.0.24-elite-qsl5`, cài mới sạch)
- `deploy bundle installed: V3.0.24-elite-20261204 (copied=480 skipped=0)` · `Patching failed`=0.
- Tab tools (cờ-lê, tab thứ 3) → **"Quản lý sách" là hàng ĐẦU** (trên "Đọc bộ đếm thời gian") —
  không cần cuộn, không cần bấm ▶.
- Bấm vào → màn QSL mở: banner xám 190px + 2 nút trước/sau + lưới 30 ô 64px +
  ngày chọn tô đậm + **2 dải chấm ngăn + đường chấm dọc x515 đã trở lại**.
- Chạm nút ◀ → lưới đổi sang tháng trước (offset đổi, ngày chọn biến mất) — đúng.
- Chữ ngày/tháng trong Lịch **chưa có** là đúng thiết kế bước này (`lich/main.lua:11`:
  "Chữ tháng/năm + nhập ghi chú: hẹn bước sau").
- ⚠️ Gỡ app đã xoá grant thư mục SAF → lần mở tới người dùng chọn `ebooks` lại (1 lần).

### 6.5 Việc còn lại (bước sau, không thuộc QSL5)
- Chữ ngày/tháng + ghi chú trong Lịch (cần helper text của nền tảng).
- Nếu vẫn muốn đường vào "không qua menu chính": đề xuất đã bàn = ô trong lưới thư
  viện (như "AI study") hoặc hàng đầu menu "+"; chưa làm (chủ dự án chọn chỉ 2 sửa bắt buộc).

## 7. QSL6 — mục vào ĐẦU "Chế độ hiển thị" (04/12, theo đề xuất chủ dự án)

**Lý do**: tab tools đã đúng nhưng vẫn không phải chỗ người dùng tìm. "Chế độ hiển thị"
(submenu đầu tab FM settings) là nơi quen đổi kiểu xem thư viện → đặt mục ở đó hợp lý.

**Cách làm** (1 file: `deploy/patches/2-11-qsl-view.lua`):
- Coverbrowser là plugin **lõi trong APK** (không sửa file được) → hook instance:
  bọc `FileManagerMenu:registerToMainMenu`, khi gặp widget `name=="coverbrowser"`
  thì bọc `widget.addToMainMenu`; sau khi nó dựng
  `menu_items.filemanager_display_mode` → chèn hàng ĐẦU
  `{ text="Quản lý sách", separator=true, callback=QSLView.show }`.
- Lưới an toàn: trong hook `setUpdateItemTable` cũng quét `self.registered_widgets`
  bọc coverbrowser (phòng khi nó đăng ký trước/được nạp lại).
- Giữ nguyên mục đầu tab `tools` làm dự phòng; **không** đổi order/layout/input.
- Chống nhân đôi: cờ `_qsl_dm_wrapped` + quét `_qsl_entry` trong submenu.

**Đã biết (khảo sát)**: màn QSL là overlay toàn màn hình; `UIManager:sendEvent` chỉ
gửi cho widget trên cùng → **bấm/lật trang bên phải bị chặn** khi panel mở (đã thử
trên Tab8C). Vì vậy QSL6 vẫn là màn chuyên biệt (Back để về), chưa phải "mode sống".
Muốn thành mode thật: phải forward sự kiện ngoài vùng trái xuống `FileManager.instance`
+ chống mất nét khi FM repaint + nhớ trạng thái (xem kế hoạch B trong phiên).

**Verify**: thêm stub `registerToMainMenu` + coverbrowser giả; 5 case mới
(đăng ký 1 lần · hàng ĐẦU + radio gốc giữ nguyên · bấm mở màn · không nhân đôi ·
đăng ký trùng). QSL-PANELS **53/0**.

**Test máy Tab8C (04/12, V3.0.25, `install -r` giữ grant SAF)**: log
`deploy bundle installed: V3.0.25-elite-20261204 (copied=479 skipped=1)` +
`qsl-view: đã bọc coverbrowser để chèn mục Chế độ hiển thị`; mở
**Chế độ hiển thị → "Quản lý sách" là hàng ĐẦU** (có dòng ngăn, radio gốc giữ nguyên)
→ bấm mở màn QSL, Lịch vẽ đủ; mục đầu tab tools vẫn còn; `Patching failed`=0.

## 8. QSL7 — Đồng hồ + thời tiết thay Lịch, layout ngang, chấm đậm (04/12)

**Chủ dự án chốt**: banner "7 kỳ quan" 450×190 quá nhỏ/khó coi trên Tab8C → thay ô lớn
bằng **Đồng hồ số + thời tiết Hà Nội**; xoay ngang **panel tự co giãn**; chấm phân
vùng đậm hơn.

**Thay đổi**
- `deploy/panels/dongho/{manifest,main}.lua` (mới, 2 file): giờ `HH:MM` cỡ lớn +
  thứ/ngày; dòng `Hà Nội 31° · Ít mây` + `Cao 33° · Thấp 24°`; Open-Meteo
  (không key), cache `wx` 60' trong store riêng; lỗi → "Thời tiết: —".
- `2-10`: `QSL.DEFAULT_ASSIGN.large = "dongho"` (Lịch vẫn trong bundle);
  `ctx.text(bb,x,y,text,opt)` (TextWidget, trả w/h, canh giữa); `ctx.net.fetch_json`;
  `make_ctx/load_panel/open_slot/build_slot` nhận `geo` động.
- `2-11`: `layout(W,H)` 2 nhánh — dọc như cũ; **ngang** cột trái 540, lọc pitch 56,
  ô lớn `H`-40-… (~920), **bỏ ô nhỏ**; chấm **4×4 @0x77 cách 10**; `onScreenResize`
  + `onSetDimensions` → `QSLView.reflow` (hẹn 0.05s, dựng lại màn, setDirty full);
  nhịp 1 phút (`UIManager:scheduleIn`, huỷ khi đóng) gọi `onTick` → cập nhật giờ +
  tải lại thời tiết khi cache cũ.
- Verify: +7 case (default dongho · layout ngang · reflow 1404×1872→1872×1404 ·
  ctx.text/giờ · fetch+cache · dòng 31°); chấm đổi sang 4×4. **QSL 60/0**.

**Khảo sát xoay ngang (bằng chứng Tab8C)**
- FM tự xoay đúng (`Resizing screen to "1872x1404+0+0"`, FM 4 cột) nhờ
  `device/android/device.lua:164-175` (config change → resize + broadcast
  `ScreenResize`/`SetDimensions` + `FileManager:reinit`).
- Trước QSL7: panel dựng khi ngang vẫn cột 540 nhưng ô nhỏ **rơi ngoài màn**
  (small_y≈1406 > 1404), ô lớn cứng 870 → thừa trắng; xoay khi panel mở thì overlay
  **không có handler resize** → giữ layout dọc, bị cắt.
- Sau QSL7: overlay nhận `ScreenResize` (broadcast tới mọi widget) → dựng lại màn
  theo W/H; kiểm host bằng case reflow; kiểm máy bằng `wm size 1872x1404` (cùng
  đường config change) khi panel đang mở.

**Cách kiểm máy (không cần menu)**
```bash
adb shell wm size 1872x1404   # panel đang mở → phải tự dựng lại layout ngang
adb shell wm size reset       # về dọc
```

### 8b. Hai lỗi bắt được trên máy ở bản V3.0.26 (đã vá ở V3.0.27)

1. **Chữ đồng hồ phóng ×~2.2, tràn khỏi cột**: `ctx.text` truyền `opt.size` (pixel)
   vào `Font:getFace` — hàm này nhân `Screen:scaleBySize` (Tab8C 300dpi ≈ ×2.2).
   Vá: chia `opt.size / scaleBySize(1)` trước khi gọi getFace (host-test sc=1).
   Đồng thời hạ cỡ giờ `w*0.28` (≤130) và đặt khối ở `y + h*0.22`.
2. **Thời tiết luôn "—"**: `http.request{...}` (dạng bảng, có sink) trả
   `(1, code, headers, status)`; code cũ đọc `code = 1` → coi là lỗi. Vá: bỏ giá
   trị đầu như syncbox `socket.skip(1, ...)`; dùng đúng đường syncbox
   (`socketutil:set_timeout` theo cặp + `ltn12.sink.table`), log lỗi có tên.

**Xoay ngang kiểm trên máy**: mở panel dọc → `adb shell wm size 1872x1404`
(cùng đường `APP_CMD_CONFIG_CHANGED`) → log `qsl-view: xoay → dựng lại 1872x1404`,
panel đổi cột 540 / bỏ ô nhỏ / FM 4 cột; `wm size reset` → về dọc. Ảnh chụp khớp.

### 8c. Ba lỗi nữa bắt trên máy (vá ở V3.0.28)

3. **Dòng thời tiết không bao giờ vẽ lại** (dù đã tải được 25°): ô lớn không ghi
   `dimen.x/y` khi `paintTo` → `UIManager:setDirty(widget)` chọn vùng (0,0,450,870),
   còn dòng thời tiết ở y≈900 → ngoài vùng. `ctx.invalidate()` không rect lại đặt
   pending `{0,0,0,0}`; tick flush ngay sau cb trong khi cửa sổ gom là 250ms → bỏ.
   **Vá**: `dimen` ghi vị trí thật (40,504); `invalidate()` mặc định cả ô; tick
   `QSL.flush(now + 250 + 10)` để vượt cửa sổ gom. Verify thêm 3 case (63/0).
4. **`util.json_decode` không tồn tại**: core `util` KHÔNG có json; syncbox dùng
   `sb_util` riêng. Vá: `require("json").decode` (như wikipedia/translator).
   (Lỗi 2 trước đó đọc `code` sai vì `http.request{...}` trả `(1, code, ...)` —
   dùng `local okr, _res, c = pcall(...)`.)

**Kết quả máy (V3.0.27 + patch push, trước khi đóng APK V3.0.28)**: đồng hồ 18:50,
`Hà Nội 25° · Trời quang`, `Cao 28° · Thấp 21°`; chấm 4×4 rõ; `wm size 1872x1404`
→ log `xoay → dựng lại 1872x1404`, cột 540, đồng hồ/thời tiết vẫn đúng, FM 4 cột.

## 9. QSL8 — Thời tiết chi tiết + menu cấu hình + icon (04/12)

**Chủ dự án chọn** (trong 6 hướng đề xuất): thêm cảm giác/độ ẩm/gió/mưa; chọn thành phố
+ đơn vị + tần suất; icon thời tiết + cỡ chữ. Không làm dự báo 3 ngày / AQI / chống treo.

**Mô-đun `panels/dongho`**
- Open-Meteo thêm `current=apparent_temperature,relative_humidity_2m,wind_speed_10m`
  + `hourly=precipitation_probability` (lấy giờ hiện tại) → lưu `wx`:
  `temp, code, feels, hum, wind, pop, max, min`.
- Icon vẽ bằng `bb:paintCircle` + `paintRect` (không asset): nắng (0/1), mây (2/3/45/48),
  mưa (51–67, 80–82, 95–99), tuyết (71–77, 85/86).
- Khối thời tiết: icon ~72px + `Hà Nội` / `25°C · Trời quang` / `Cảm giác 34° · Ẩm 68%` /
  `Gió 8 km/h` / `Mưa 20% giờ tới` / `Cao · Thấp`.
- `M.CITIES` 5 thành phố; `M.config` đọc store `city/unit/ttl`; `M.reload(ctx,cfg)`
  áp ngay + tải lại; URL đổi `temperature_unit=fahrenheit&wind_speed_unit=mph` khi °F.

**Menu Cài đặt** (`2-11`, hook `setUpdateItemTable`): thêm `menu_items.qsl_weather`
(`sorting_hint="setting"`) → tab bánh răng có mục **"Thời tiết"**: Thành phố (5 radio) ·
Đơn vị (°C/°F) · Cập nhật (15/30/60 phút). Callback ghi store + gọi `reload` (không
dùng ButtonDialog lồng — tránh lỗi từng gặp trên Tab8C).

**Verify**: +4 case (cảm giác/ẩm/gió/mưa · reload lưu cfg · menu 3 nhóm · đổi °F áp ngay)
→ **QSL 67/0**.

## 10. QSL8b — Vá crash khi đổi thành phố (04/12)

**Hiện tượng**: ở bản V3.0.29, mở panel QSL → đóng → vào Cài đặt → Thời tiết →
Thành phố → chọn thành phố thì **KOReader thoát ra CrashReport** (không có FATAL Java;
là Lua error trong callback menu làm `UIManager` xpcall → `os.exit(1)`).

**Nguyên nhân**: callback menu gọi thẳng `QSL.flush_deferred` → chạy HTTPS **đồng bộ
3–4s ngay trong event xử lý menu**, rồi `setDirty` trên `QSL._view or st.widget`
(`QSL._view` có thể là màn đã đóng / ô con không nằm window stack). Kết hợp menu đang
vẽ + block dài → lỗi.

**Vá (V3.0.30)**
- Callback menu chỉ: lưu store + `QSL.call(st,"reload",...)` (queue fetch) +
  `UIManager:scheduleIn(0.2, ...)` mới `flush_deferred`/`flush`/`setDirty(QSL._view)`.
- Bọc `pcall` cho `checked_func` và cho `weather_menu_item()` lúc dựng menu.
- `setDirty` **chỉ** trên màn xem top-level (`QSL._view`), không trên ô con.

**Test lại trên Tab8C**: đổi Hà Nội → TP.HCM → Đà Nẵng → Hà Nội liên tiếp (có mở/đóng
panel trước đó): không crash; log `dongho: cb temp=25 code=51 feels=30 hum=94 wind=2 pop=73`
(Đà Nẵng, mưa phùn) rồi về Hà Nội 24°; store `city=hanoi`.
