# STATE — koreader

> Cập nhật 2026-12-02. **Bản đồ tài liệu: `docs/INDEX.md`** (mở đúng file theo mục đích).
> **§5 chỉ giữ 2 entry cuối** (tiết kiệm token); nhật ký cũ: `docs/NHAT-KY-20261121-20261130.md`
> + `docs/archive-20261121/NHAT-KY-2026-11.md` + bản STATE cũ (`.bak-20261121`, `.bak-20261201`).
> Môi trường: project thật `/data/reader`, `/home/ad/reader` là **symlink**.

## 1. Trạng thái hiện tại

> **Phiên 07/12 (ELITE-novlc — CẮT toàn bộ VLC khỏi ELITE, user chốt):**
> VLC file-playback ngoài phạm vi; live stream giữ ở FULL. `stage-apk.sh`: ELITE không stage
> `vlcplayer.koplugin` + tạo marker `.lite` (Gradle strip libvlc/libvlcjni/libc++_shared).
> `verify-lite.lua` nhánh ELITE cập nhật (497 file, có `.lite`, không VLC).
> Bundle ELITE đang stage = `V3.0.68-elite-novlc-penmenu-20261207`; APK build + cài 2 máy sau gate.
> QSL20k đã mốc nghiệm thu trước đó (handover `HANDOVER-QSL20-GAY-20261207.md`).
> Bẫy thật Tab8C: bootstrap không xoá file cũ → thư mục vlcplayer sót vẫn load trên bản novlc —
> đã `rm -rf` tay + thêm dọn tự động vào `1-01-plugin-dedupe` (theo marker "novlc").
> **3 việc kế tiếp:** (1) gate `--full` ×3 exit 0 (xong); (2) build + cài 2 máy, kiểm log
> (không VLC · đọc sách/QSL bình thường); (3) registry + snapshot + SFTP.
> **Blocker:** không có (chờ port wireless Samsung mới nếu rớt).
>
> **Việc #1/9 xong 07/12 — AAB novlc rebuild + verify** (plan `koreader-elite-play-con-lai-20261207`):
> `bash deploy/build-aab.sh` (AAB_NAME=`e5-elite-novlc`) từ stage ELITE `V3.0.68` — **không sửa code**.
> AAB: `koreader/koreader-android-universal-e5-elite-novlc-20261207.aab` **192.463.374 B**
> sha `8d07cfe15c99…` (`AAB_RESULT=PASS`, jarsigner `jar verified` · `CN=Kho Sach Elite`).
> Verify: manifest `vn.khosach.reader`/targetSdk 36/versionCode 122625 · 8 `.so`/ABI ×2, **0 libvlc**
> (chỉ còn res `vlc_video_layout.xml`) · arm64 8/8 align 0x4000, **0 FAIL** ·
> **cài Tab8C** (bundletool universal, `install -r` sau uninstall — đã backup 33 file data):
> bootstrap 497 file → mở sách 0.457s → lật trang 1→2/446 → `Patching failed`=0 ·
> `verify --full` **exit 0**. AAB E4 cũ (còn VLC) = stale, đánh dấu bỏ ở registry §1e.
> Bẫy lặp lại: BOOX tự disable app mới cài (`enabled=3` → `pm enable`) · picker SAF ô danh sách
> không nhận `input tap` → TAB→ENTER theo mục, tap footer + ALLOW được.
>
> **Việc #4/9 E5.1 — xong phần adb 07/12** (chi tiết §5 + `elite/E5-KETQUA-20261207.md`):
> build hồi quy FULL+LITE PASS 2/2 (FULL 369.403.272 B · LITE 159.499.439 B) ·
> FULL sideload Tab8C (bootstrap V1.3.135 511 file, mở sách 0.516s) ·
> LITE cài đè (bootstrap V2.0.110 496 file, QSL 9 bìa, mở sách 0.486s) · `Patching failed`=0 ·
> dọn máy về nguyên trạng. Edge-to-edge + predictive back + nhóm tay = CHƯA LÀM (chờ port Samsung).
> **Việc #5/9 xong 08/12 — file ops SAF tree + ghi home** (chi tiết §5):
> `safRename` bridge Kotlin · `sb_util.delete/rename/move/write_home/is_dir` (chặn root/traversal,
> không ghi đè, rollback, chỉ dọn file dở không phải file user) · hook 2-05 mục 9 (delete/deleteSelected/
> move/copy/copyRecursive — lazy require sb_util tại thời điểm gọi, tự dọn cache/history/sidecar).
> Marker bump 3 nhánh (sb_util chung): FULL `V1.3.138-fops` · LITE `V2.0.113-lite-fops` ·
> ELITE `V3.0.73-elite-novlc-fops-20261207` · syncbox **412/0** (+24 case K) · gate **verify --full exit 0 ×3** ·
> build ELITE PASS → `deploy/apk/KhoSachElite-V3.0.73-elite-novlc-fops-debug-20261208.apk` (sha `28e137d88518`).
> **Test Tab8C PASS**: xoá 3 file test · đổi tên file thật OK · Cắt→Dán + Sao chép vào TESTSUB OK
> (saf-write 44.978.406 B + saf-delete gốc, `Patching failed`=0).
> Bẫy đã trả: (1) dest-thư-mục — mv/cp ngữ nghĩa DIR/ (fix sb_util + hook); (2) require sb_util lúc patch load
> fail (boot sớm) → lazy require; (3) log safWriteFile im lặng khi stream null → thêm log.


> **Việc #6/9 xong 08/12 — sync LÊN + Lenovo** (chi tiết §5, KHÔNG sửa code):
> Lenovo TB331FC (Android 13) fresh install ELITE V3.0.73 qua USB debug → boot picker đúng flow →
> grant `ebooks`. **Test tay PASS**: Tab8C (máy chính, QR cùng group) sync sách lên server (hộp thoại
> "Đang đồng bộ" tự đóng khi xong) → Lenovo sync về đủ 6–7 sách đúng nội dung.
> Trả lời bằng code 3 câu hỏi sync: (1) bấm ra ngoài KHÔNG ngừng sync (`run_co` coroutine nền +
> `dismissable=true`, `main.lua:116-120`); (2) hộp thoại đã cho ẩn nhưng chưa ghi rõ thư mục — user
> chấp nhận hiện trạng (PASS cho qua, không sửa); (3) không có `ebooks`: FULL/LITE tự tạo, ELITE dùng
> tree đã cấp / hỏi đổi thư mục / báo "(chưa cấp thư mục sách)" — không mất sync.


> **Việc #7/9 xong 08/12 — data safety + privacy policy** (chi tiết §5, KHÔNG sửa code app):
> `elite/DATA-SAFETY-20261208.md` — bảng trả lời form Console từ bằng chứng thật: 9 quyền ELITE
> (INTERNET/ACCESS_NETWORK_STATE/STORAGE maxSdk29/WRITE_SETTINGS/RECORD_AUDIO on-device/
> FOREGROUND_SERVICE+MEDIA_PLAYBACK/WAKE_LOCK; KHÔNG MANAGE/QUERY_ALL/location/ads/analytics) ·
> dữ liệu: sách+ghi chú (user bấm sync → server riêng) · Gemini key (user nhập → Google, dev không thấy) ·
> mic on-device · thời tiết theo tên thành phố (không GPS) · crash local không upload.
> Privacy policy SỐNG: https://koreader.mdsboox.shop/privacy.html (HTTP 200 công khai, VI+EN) +
> link footer index + sitemap. KHÔNG bump marker (không đổi code/bundle).


> **Handover Play listing 08/12** (`elite/HANDOVER-PLAY-LISTING-20261208.md`, 6 sections cho session khác):
> trạng thái build AAB E6 · tài sản listing (icon/feature có sẵn, screenshots CHƯA CÓ) · text listing copy-paste ·
> data safety tóm tắt · checklist Console 10 bước · việc còn mở (Samsung, test AAB Lenovo, quyết versionCode).
> Snapshot `reader-ui-20261208-handover` + SFTP. Không sửa code.

>
- **FULL** `V3.3.52-s2s3r` · **LITE** `V2.0.27-lite-s2s3r` (build 01-12) · **ARM 32-bit** `KhoSachLite-…-arm`
  (build 02-12, `armeabi-v7a`, cho máy e-ink cũ — **không phải bản chính**) — xem `docs/apk-registry.md` §1/§1c.
  **ARM: test tay Tab8C 02/12 PASS** (khởi động/TTS+lật trang/viết/âm thanh/sync OK) — báo cáo
  `docs/reference/KETQUA-ARM-MOAAN-20261202.md`.
- ⚠️ `V3.3.10-fullwrite` = CRASH khởi động — **đừng cài**.
- **Cài lại APK FULL/LITE → BẮT BUỘC** `adb shell appops set org.koreader.launcher MANAGE_EXTERNAL_STORAGE allow`
  (thiếu → bootstrap không chạy, `/sdcard/koreader` trống, app "không phản hồi" — ADB-TEST [V3.21]).
  **ELITE (`vn.khosach.reader`) từ E2b.4 KHÔNG cần** — quyền đã gỡ khỏi manifest, cài là chạy.
- ⚠️ **Máy Tab8C đang cài ELITE bản từ AAB (E3.2)**: `versionCode 122625`, ký **`CN=Kho Sach Elite`**
  (`elite.keystore`) — **cài đè APK test cũ (ký debug) sẽ fail chữ ký** → phải `adb uninstall` (mất
  `hashdocsettings` trong app sandbox — backup trước, xem `elite/E32-KETQUA-20261203.md`).
  **AAB**: `koreader/koreader-android-universal-e5-elite-novlc-20261207.aab` (2 ABI, sha `8d07cfe15c99`, 07/12 — xem registry §1e; e32/e4 cũ = stale).

### Gate (chi tiết lệnh trong `AGENTS.md`)
MY_AI 390 · TTS 316 · WRITENOTE 357 · AMBIENT 99 · V1DEFAULTS 24 · **FULL 54** / LITE 61 /
ELITE 61 · voiceinput 135 · **syncbox 364** · V-PROTOTYPE **370** · **QSL-PANELS 170** ·
server worker `node --test` **73/73**.
**Gate E2b.4 02/12 — `verify --full` XANH 3 NHÁNH + build 3/3**:
FULL `exit=0` (478 file, nhánh FULL **47**/0, V-PROTOTYPE 370 PASS) ·
LITE `exit=0` (463 file, nhánh LITE **54**/0) · ELITE `exit=0` (**465** file, nhánh ELITE **54**/0) ·
`CHECK_DOCS_OK` · build 3/3 `BUILD_RESULT=PASS`, 0 `^e: ` · **E3.2 03/12**: AAB 2 ABI ký
`CN=Kho Sach Elite` (jarsigner `jar verified`) · bundletool = `vn.khosach.reader`/24/36 ·
cài AAB lên Tab8C đọc sách + giữ highlight · **E4 03/12**: 16KB bằng linker flag trên NDK r23c —
arm64 **0/11 `.so` FAIL** (APK+AAB+lib trên máy), arm32 còn `libc++_shared` (VLC maven; Play chỉ
bắt buộc 64-bit) · AAB E4 233.335.946 B sha `2fb27dee…` · regression verify ×3 + build 3/3 xanh ·
smoke elite (AAB, install -r) + FULL sideload OK · bundle đang stage = **FULL**
(V1.3.76-s2s3r-20261201 — quy ước stage cuối; trước khi build/verify nhánh khác phải `stage-apk.sh` lại).
Marker phải khớp verify-lite: FULL `V1.3.143-fix20261219b` · LITE `V2.0.118-lite-fix20261219b` · ELITE `V3.0.78-elite-fix20261219b` (FIX-01..04 + FIX03tune 19/12: gate list-mode + viettrang_quick FM + cụm ngoại ngữ chạm-đọc giữ vị trí cuộn + warmup Piper en/zh ELITE + SVG rotate; ĐÃ CODE + BUILD + test máy).
**QSL9c (04/12) — ĐÃ SỬA CODE + TEST MÁY PASS — `HANDOVER-QSL-LAYOUT-20261204.md` §7**:
(1) cột trái **3 khối 1/3** (576 dọc / 420 ngang) + **chữ ô lọc 6 dòng dàn đều, canh giữa**
cả dọc/ngang (yêu cầu bổ sung: "các chữ trong ô lọc phải dàn đều vào ô cân đối");
(2) **9 sách**: cột trái dọc 400 → FileChooser `right_w=874`, `dimen/inner_dimen` +
`updateItems(nil,false)` (mosaic 3×3) + **dịch paintTo sang phải** + **forward `Event("Gesture")`**
xuống `FileManager.instance` + trả full-screen/footer khi đóng/xoay (trước đây overlay nuốt
chạm, chỉ thấy 6 bìa); (3) **font thời tiết to hơn** theo khối (yêu cầu bổ sung: "trên Tab8C
không thấy") + canh giữa khối bằng `ctx.text{measure=true}` mới ở 2-10. QSL **77/0**.
**Bẫy máy 04/12 (đã vá)**: `setDirty(fm, "all")` → crash `uimanager.lua:1160` (so sánh
nil) — phải là `setDirty(fm, "full")`; thêm case 6.7 kiểm mọi refreshtype hợp lệ.
**QSL9b**: `CoverMenu:updateItems` bỏ recalc khi `no_recalculate_dimen=true` → lưới vẫn
2 cột to; phải `updateItems(nil,false)`; footer số trang thu theo `right_w`.
**QSL9c**: `onGesture` nhận **ges** (không phải Event) → forward phải bọc
`Event:new("Gesture", ges)`, không thì bấm bìa không mở; font ngang 420px hạ theo `h`
để không tràn ngăn chấm. **Test Tab8C PASS** (V3.0.33): 9 bìa, mở sách, lật trang 2/3,
Back trả full-screen, xoay ngang OK, `Patching failed`=0.
**QSL9d (04/12) — phản hồi xem giao diện (3 điểm, user chọn "cắt vừa khung" cho bìa)**:
(1) **chữ ô lọc canh TRÁI** (lề `filter_pad_x=12`, thẳng hàng dòng chi tiết thời tiết;
biểu tượng từng dòng chưa áp — pending); (2) **thời tiết to thêm ~30-40%** (`detail`
28→40 / `temp` 48→62 / `icon` 80→96 ở dọc 576) + **`fit_size` tự hạ cỡ** khi dòng dài
tràn ô (`ctx.text` không wrap: "Cảm giác 26° · Ẩm 88%", "23°C · Sấm sét, mưa đá");
(3) **bìa lưới CẮT vừa khung ô** — `mosaicmenu` đổi từ thu-vừa-khung sang
`ImageWidget{scale_factor=0, crop_to_fit=true, width/height=khung}` → 9 ô bìa cùng
kích thước, PDF tỉ lệ lạ không còn cao/thấp lệch. QSL **78/0** (+1 case static
`crop_to_fit`).
**QSL9e (05/12) — 9 ô ĐỒNG KÍCH THƯỚC + thời tiết BOLD (test máy V3.0.34 thấy chưa đều)**:
đo pixel ảnh Tab8C: bìa thật **259×386** (bị patch `2-rounded-folder-covers`
`StretchingImageWidget` huỷ crop + ép 2:3) · FakeCover PDF **226×496** (7/8 bề rộng) ·
folder viền thụt 11px. Fix: (1) `mosaicmenu` **set lại `width/height/scale_factor=0/
crop_to_fit` SAU `ImageWidget:new`** (lệnh sau thắng trước `_render`) → bìa = khung ô;
(2) FakeCover `width = dimen.w` (bỏ 7/8); (3) folder `margin=0` → viền sát khung;
(4) **toàn khối thời tiết bold** (`bold=true` ở cả `fit_size`/measure lẫn vẽ — TextWidget
hỗ trợ bold thật). QSL **82/0** (+4 case: chống Stretching · FakeCover · folder margin ·
bold 13 chỗ/6 measure). Bump marker 3 nhánh qsl9e-20261205.
**QSL9f (05/12) — hộp bìa TỈ LỆ SÁCH 2:3 + pipeline bootstrap khi `install -r`**:
user sau QSL9e: "9 ô bằng nhau nhưng tỉ lệ đi theo pdf (chiều dài nhiều hơn)" —
mục tiêu bìa sách cơ bản, cân đối. Fix `mosaicmenu`: hộp `box_w×box_h` 2:3 lớn
nhất vừa ô (256×384, outer +2 viền = **258×386**), canh giữa ô (CenterContainer);
cả 3 nhánh bìa thật (`crop_to_fit` vào hộp) / FakeCover / folder dùng **CÙNG
`cover_outer_w/h`** — bỏ hoàn toàn lấp `dimen.w/h`. **Pipeline `make/android.mk`**:
`printf` version.txt (không `\n`) + `cat` hậu tố `deploy-version` vào + `cp` sang
`$(INSTALL_DIR)/koreader/git-rev` (trước bước mk7z) → `Assets.kt isNewBundle`
thấy lệch → **bootstrap re-extract core mỗi bản APK mới → từ nay `install -r`
không cần gỡ + cấp lại SAF** (bẫy QSL9e: `Skip installation for revision` giữ
core cũ trong filesDir). Verify QSL **85/0** (+3 case 6.2g: hộp 2:3 · FakeCover/
folder outer · folder CenterContainer). Bump marker 3 nhánh qsl9f-20261205.
**QSL10 (05/12) — TRANG CHỦ + 3 chế độ dàn trang + tìm kiếm nhanh + phân chấm**:
user chốt (C1/C2/C3): (1) **trang chủ = màn QSL** mặc định khi mở app (hook
`FileManager.showFiles`, fallback FM nếu QSL lỗi); (2) menu **đổi tên "Quản lý sách" →
"Thư viện"**; (3) **header dải phải** `[Nhà] [Tìm nhanh…] [chuyển dàn]` (đè TitleBar
FM): Nhà = về thư mục chính + trang chủ (hook `FileManager.onHome`), chuyển dàn xoay
vòng **3 chế độ** qua `CoverBrowser:setDisplayMode`: **qsl** (cột trái + lưới 874px) →
**grid** (lưới full 3×3) → **list** (`list_image_meta`, trang hoá);
(4) **ô tìm kiếm lọc lưới tại chỗ** (`switchItemTable` + item_table đã lưu, xoá
keyword → trả đủ; đổi thư mục → clear state); (5) **dải chấm to-nhỏ phân hàng sách**
theo wireframe `overlay-slot-tab8c-mau1.png`. Icon = **pha sau**. Verify QSL **92/0**
(+7 case 6.2h). Bump marker 3 nhánh qsl10-20261205 → **qsl10b** → **qsl10c**: (a) bỏ InputDialog/bàn phím inline (InputDialog chìm dưới overlay trên Tab8C → tap nút không tới); (b) **ô tìm kiếm TẠM CHƯA BẬT** — trên Tab8C tap trong dialog (stock, overlay đã đóng) **vẫn rò xuống lưới** mở sách → hẹn pha sau, giữ API `set_search/open_search`; nút hiện "Tìm kiếm nâng cao — pha sau". → **qsl10d**: thêm nút **Menu** vào header (header đè TitleBar FM → mất lối vào menu) + verify 4 nút. → **qsl11b**: **thiết kế lại header TỐI GIẢN** — 4 **icon** nhỏ canh phải (Menu ☰ · Nhà ⌂ · Tìm 🔍 · kiểu xem) thay nút chữ thô, **nhịp chấm "." phân vùng giữa icon + đường chấm ngăn header** (thống nhất ngôn ngữ chấm cột trái); **sửa danh sách dọc**: `restore_book_area` TRƯỚC `setDisplayMode` (list tính theo full-width → hết mất chữ) + recalc sau; **chống double-tap** (`tap_guard` 350ms — Tab8C gửi tap 2 lần → nút nhảy 2 bước). QSL **93/0**. **Test Tab8C PASS** (V3.0.40): boot→trang chủ · 3 chế độ QSL/Lưới/Lướt · Nhà từ `ai-notes`→`ebooks` · "Thư viện" hàng đầu Chế độ hiển thị · tap bìa OSHO đúng sách · `Patching failed`=0.
Sửa file **chung** trong bundle → bump marker **cả 2 nhánh**; file **riêng 1 nhánh** (vd
`patches-elite/`) → bump nhánh đó + update verify-lite cùng lúc.
**QSL15 (05/12) — LỌC THẬT 6 preset (thay `FILTER_ROWS` tĩnh) — TEST MÁY PASS**:
`Tất cả/Đang đọc/Chưa đọc/Đã xong/Yêu thích/Bộ sưu tập` lọc qua
`BookList.getBookStatus()` (sidecar `summary.status`, cache sẵn —
`koreader/frontend/ui/widget/booklist.lua:476-479`) + `ReadCollection`
(`frontend/readcollection.lua:108/125`; `settings/collection.lua`) — CHỈ ĐỌC, không ghi
data người dùng. Keyword AND preset qua chung `switchItemTable`; tap dải lọc (dòng chọn
**đảo màu**) + hit-test `filter_row_at`; preset lưu **file riêng ngoài bundle**
`settings/qsl_filter.lua`, đổi thư mục → clear về "Tất cả" (PLAN §9.8). Mọi require/callback
bọc pcall. Verify QSL **130/0** (+14 case QSL15). Gate `verify --full` **exit 0 ×3 nhánh**
(FULL 494 · LITE 479 · ELITE 482 · V-PROTOTYPE 370 · CHECK_DOCS_OK). Build ELITE PASS 0 `^e: `,
180.057.547 B, sha `6a0b13a65c65` →
`deploy/apk/KhoSachElite-V3.0.46-elite-qsl15-filter-debug-20261205.apk`. **Test Tab8C PASS**:
boot→trang chủ · `Đang đọc` 11 · `Chưa đọc` 16 · `Đã xong` 2 · `Yêu thích` 2 · `Bộ sưu tập` 2
(trên 27 mục; đổi status 1 sách → reading 12→11, complete 0→1 đúng) · keyword "don" → 1,
AND `Đang đọc`+don → 1, `Đã xong`+don → 0 · mở sách 2 lần overlay tự đóng, thoát không lỗi ·
`Patching failed`=0. Hồ sơ: `HANDOVER-QSL12-LUOI-CHAM-20261205.md` §10.
⚠️ V-PROTOTYPE **428 → 370**: mục 8 (prediction/palm/save-debounce/penrefresh) là **thí nghiệm nét bút đã bỏ**.

### SYNC (syncbox) — v2.3 đã deploy, v2.4 chờ deploy
- Server production **2.3.0** ĐÃ DEPLOY: `https://synccbox.w2weertkl.workers.dev` (`GET /v1/health`).
  ⚠️ **v2.4.0 (upload theo khối) CHỜ DEPLOY**: `dist/worker.js` sha `b5c624a5…`
  (SFTP `syncbox-worker/worker-v2.4.js`), `node --test 73/73`, thêm `PUT …/f/{i}/part/{n}` + `finish`.
- Tính năng: hộp thư UUID+token · Trang tổng 48h · gửi sách (cap 80MB, `book_md5`) · gửi vị trí đọc ·
  Owner Sync (nhóm máy, mã QR, ack riêng). Menu 3 nút: **Sync LÊN / Sync XUỐNG / Sync ngay (2 chiều)**.
- Auto: 60 phút + mở app (20s) + đóng sách (2 chiều) + thoát app (push); 8 gói + 1 sách ≤8MB/lượt;
  **không upload file sách**; lỗi mạng khi mở app → retry 90s×3; `rate_limited` → nghỉ 30 phút.
- Vị trí: `auto` (highlight cuối nếu ≤2 trang, xa → percent) / `percent` / `highlight`; chỉ áp **khi mở
  sách**, remote cũ hơn `.sdr` → bỏ; áp lỗi → **không ack** (không mất dữ liệu).
- Chỉ sync sách trong `ebooks/`; fix ANR Lenovo: timeout 3–4s + 1 retry, timer `CURRENT`.
- Chi tiết + việc còn thiếu: **`HANDOVER-SYNCBOX-V2-20261121.md`**.

### Đợt khác
- ⛔ **01/12 — ĐÓNG 2 ĐỢT THÍ NGHIỆM, KHÔNG CÓ TRONG BẢN MỚI**: chủ dự án xác nhận **kệ sách (giao
  diện) và nét bút nhanh/lực Tab8C đều thất bại** → **bỏ cả hai**. APK `V3.3.52-s2s3r-20261201` /
  `V2.0.27-lite-s2s3r-20261201` **dựng lại từ V3.3.49/V2.0.24** → không còn `2-04-bookshelf`,
  `deploy/shelf3d`, `device/pen/*`, `penrefresh.lua`, spike C (R8 bật lại, bỏ `onyxsdk-pen`/multidex),
  và **V-PROTOTYPE 428→370**. Hồ sơ cũ vẫn giữ để tra: `HANDOVER-KE-SACH-20261130.md` ·
  `HANDOVER-PEN-FAST-REFRESH.md` · `KETQUA-PEN-FAST-20261127.md`.
- **Nét nhanh / Dự đoán nét bút (Tab8C)** — ✅ **PHÁT HÀNH 27-11**: FULL `V3.3.51-penfast` / Lite
  `V2.0.26-penfast` (default ON **riêng Tab8C**, menu "Nét nhanh"/"Dự đoán nét bút", ẩn trên máy khác).
  Còn ~4–5/20 nét delay khi viết dồn dập (dữ liệu không mất). Hồ sơ: `docs/reference/KETQUA-PEN-FAST-20261127.md`.
  **Bàn giao + việc còn lại (S1–S5)**: `HANDOVER-PEN-FAST-REFRESH.md` — **S1 Samsung ✅ 27-11** (cài V3.3.51;
  marker/copy 479/PatchingFailed 0/OFF đúng máy thường/**không có "Nét nhanh"** — còn đọc 10');
  **S4 test host ✅ (423 PASS, trong gate)**; **S2: spike C 27/11 → C1/C2/C3 PASS nhưng cần
  `hidden_api_policy=1` (stock bị chặn) — chờ chốt tích hợp hay đóng đợt**; **Lenovo bỏ khỏi đợt**;
  còn **S3 camera**, **S5 checklist cuối**.
- **Voiceinput**: xong (V3.3.26) — còn test môi trường ồn + verbose.
- **Lưu từ đã tra**: chưa code — `HANDOVER-V34-DICTVOCAB.md`.
- **Prompt AI + giới thiệu**: ✅ **XONG 11-17** (admin test PASS; hồ sơ: `docs/reference/HANDOVER-AIPROMPT-GIOITHIEU.md`).
- **TTS**: gate 316; còn foreground service/wake lock + int8 model (optional).
- **Viết trên trang S2/S3 (nét ngón)**: ✅ **CHỐT 2026-11-26** — thu nhỏ10% + mượt + thư pháp nét ngón,
  hoãn cụm render0.3s, fix nhả trong vùng cụm. **Ghi chú:** có thể áp smooth3/thư pháp cho **nét BÚT** —
  đổi hợp đồng P3 LIVE=RAW → **cần duyệt riêng trước khi code** (chưa làm).
- **ReadQuest (plugin luyện cấp, `github.com/mrHizen/readquest.koplugin`)**: **KHẢO SÁT XONG 29/11 —
  CHƯA SỬA CODE**. Bản dùng thử: **release ZIP v3.4.0** (sha256 `910ff928…2734ef`), vì `main` chỉ 2.5.2
  và tag v3.4.0 trỏ code 2.5.2 (release **không có trong git**). Harness Lua dựng **19 màn PASS** sau khi
  vá 1 bug **P0** (`dateTimestamp` thiếu → màn Kỷ lục cá nhân lỗi, regression 3.4.0). P1 phải xử lý:
  status bar **chết** trên KOReader của ta (`getStatusText` không tồn tại) · bỏ **updater** (trái no-OTA) ·
  thêm `readquest` vào **`1-01-plugin-dedupe`**. Kế hoạch 4 pha + 6 quyết định cần chốt:
  **`docs/reference/KHAOSAT-READQUEST-20261129.md`**.

## 2. Việc còn mở (ưu tiên)

> **19/12 — CHỜ CHỌN NHÓM** (phiên nghiên cứu bị restart 2 lần): đọc
> `docs/NGHIEN-CUU-SKILL-OPENCODE-20261219.md` rồi chọn — ① ưu tiên 1+2 đầy đủ (~8 file) ·
> ② chỉ policy deny + 2 script chống bẫy · ③ thêm dọn 20 APK (3,4 GB) + archive HANDOVER · ④ chưa làm.
> Việc >3 file → viết plan trước.

1. **Syncbox**: ① **ĐÃ XONG — production đang chạy `2.5.0`** (đối chiếu thật 10/12: `GET /v1/health`
   → `{"version":"2.5.0"}` 2 lần ổn định · probe `PUT …/f/0/part/0` + `POST …/f/0/finish` trả
   `{"error":"gone","message":"unknown package"}` = **route upload khối ĐANG SỐNG** (khác hẳn
   route-missing) · nhật ký 26/11: "v2.4 đã deploy (health 2.4.0 ✓, endpoint chunk `/part`+`/finish`
   có thật)" · SFTP `syncbox-worker/worker-v2.5.js` (26/11). **Mục này trước đó STALE** — đã sửa);
   ② test sách 2 máy (`Mat Ma Tay Tang - Ha Ma.mobi`) qua LÊN/XUỐNG, vị trí đúng trang, highlight
   2 chiều, 0 ANR khi đọc 10' — **CÒN** (cần 2 máy; 10/12 không có thiết bị adb nào kết nối).
2. Test 2 máy tính năng cũ (TTS/AI/dict) trên Samsung A54 (wireless adb).
3. `wrangler.toml` ↔ binding dashboard (chỉ khi deploy bằng wrangler).
4. Dọn dữ liệu test trên máy (`ebooks/`, `books-inbox/`, `ai-notes/`).
5. Chuyển FULL↔LITE: gỡ app + xoá tay `/sdcard/koreader`.
6. **ARM 32-bit cho máy Moaan — ĐÃ BUILD + TEST TAY XONG 02/12 (chờ báo cáo lỗi)**
   `KhoSachLite-V2.0.27-lite-s2s3r-20261201-arm.apk` 150 MB, `armeabi-v7a`, versionCode 122621,
   registry §1c. Test tay Tab8C chạy 32-bit: khởi động không crash · **TTS Piper đọc + lật trang OK**
   (khởi động chậm, chấp nhận) · viết/vẽ OK · âm thanh OK · **sync tải 1 file từ Trang tổng OK**.
   Đã làm: shim `deploy/native/src/ttsworker.c` (+`build-ttsworker.sh`, host-test 26/26) ·
   `build-apk.sh` có `ARCH=arm` (`.bak-20261202`) · bundle **không đổi**/marker **không bump** ·
   arm64 build lại PASS, sha `.so` không đổi · `elite/` không bị đụng · bundle stage cuối = FULL.
   **Còn**: nhận báo cáo lỗi để fix (sửa file bundle ⇒ phải bump marker cả 2 nhánh) · **ASR 32-bit**
   (later) · đo RTF Cortex-A7 thật · nút web (tuỳ chọn). Báo cáo đóng đợt:
   **`docs/reference/KETQUA-ARM-MOAAN-20261202.md`**.
7. **ELITE (bản lên CH Play) — E0→E4 xong, kế tiếp E5 → E6**: `elite/KEHOACH-ELITE-20261201.md`.
   ✅ E0 · E1a · E1b · E2.1+E2.2 · E2b.1 · E2b.2 (P2 sách không copy) · E2b.3a datadir sandbox ·
   E2b.3b SAF tree home sách · **E2b.4 gỡ quyền All-files** (elite hết `MANAGE` — `aapt2 dump` APK thật ·
   deny cold-boot PASS 330ms · TTS FULL+LITE Piper phát thật · FULL/LITE diff 0, marker không bump) ·
   **E3.1 ✅ keystore riêng `deploy/keystore/elite.keystore`** (alias `elite`, **CN=Kho Sach Elite** —
   Admin chốt; `elite.pass` `chmod 600`; **custody: Admin giữ bản backup cuối**; backup 2 nơi local+SFTP
   sha khớp `fef51c39…`) · **E3.2 ✅ AAB 2 ABI** (`deploy/build-aab.sh` + flavor `universal` +
   `make bundle-aab`; AAB 233MB ký `CN=Kho Sach Elite`, bundletool 24/36, cài Tab8C đọc sách giữ
   highlight; regression 3 nhánh xanh) · **E4 ✅ 16KB** (linker flag `-Wl,-z,max-page-size=16384` trên
   NDK r23c — KHÔNG cần r28; arm64 **0/11 FAIL** trên APK/AAB/lib đã cài; arm32 còn `libc++_shared`
   của VLC maven — Play chỉ bắt buộc 64-bit; AAB E4 sha `2fb27dee…`; smoke elite+FULL OK)
   → **E5 → E6 Console**. Còn tồn: Bước 6/7 defer (file ops) · **video ngoài tree đã chốt hướng
   (spike root, fallback b) — chờ làm ở E5** · 7 APK test cũ + e32/e4 chờ dọn · test máy 32-bit thật ·
   test bản Play trên máy phụ.
8. Việc cũ: foreground service + wake lock (TTS bị kill nền) · int8 TTS (optional).
9. ⛔ **KỆ SÁCH — ĐÃ BỎ 01/12** (thất bại, không đưa vào `V3.3.52-s2s3r`; tài liệu giữ để tra):
   **KỆ SÁCH — BÀN GIAO MỚI 30/11: `HANDOVER-KE-SACH-20261130.md`** (đọc file này trước):
   việc đầu tiên = **sửa thứ tự blit** (kệ TRƯỚC, sách SAU — hiện kệ che 13 px đáy bìa + mất bóng
   tiếp xúc, sách trông nằm sau giá), rồi chọn **B1/B2** → tích hợp `blitFrom` vào Lua. Chi tiết +
   số nghiệm thu + bẫy ở handover. (Đợt 29/11: `HANDOVER-KE-SACH-20261129.md`): ✅ ① **stage + gate 2 nhánh
   (FULL+LITE) exit 0** + mục "Theme" vào doc KHAOSAT (29/11) · ✅ ② **preview UI đã render**:
   `docs/reference/preview-ke-sach-20261129/` (Tab8C 3×3, A54 3×4, dải kệ zoom, ảnh so mockup) +
   §8 KHAOSAT (7 điểm lệch mockup: kệ beige vs **gỗ nâu**, ribbon icon vs **bookmark đen**, pill %
   không viền, 3 vs 4 cột…) — **chờ chủ dự án chốt 3 câu (a/b/c) trước khi sửa code**. Còn ③ audit
   JSON 2 mục (6 dock icon thiếu, badge asset lệch mockup) ④ build APK → test máy (tap/long-press/
   lưới 9·12/placeholder) ⑤ đẩy ~30 sách mẫu ⑥ backup SFTP. **Chủ dự án đã chốt 29/11:** kệ **tông gỗ nâu + kệ dày 20dp + bóng 8 dải (A+B ĐÃ ÁP DỤNG)**, **giữ
   icon dogear**, **giữ pill % đen**.
   **Bước 1–2 v2 (30/11)**: đã có **sprite 3D dựng khối thật** — gáy cạnh cứng 10 px, mặt trên 6 px,
   mép giấy 10 px, kệ `0xE4`/lip `0x88`, ô “..” = bìa hồ sơ có tab — ảnh `preview-3d-02*.jpg` +
   `preview-3d-sprites-v2.jpg`, số đo §8.4 KHAOSAT. **Chờ duyệt trước khi thay `blitFrom` trong `2-04`.**
   (30/11 tối: **đã xong §2.1–2.3 handover mới** — sửa `compose_b.py` blit **kệ trước → bìa → overlay**,
   sửa `DACTAC` §4.3/§8 + `KHAOSAT` §8.7, fix off-by-one contact shadow 3→4 hàng, sinh lại asset B1/B2 +
   `preview-3d-04/05*`, nghiệm thu số đạt, validator 8/8 `SPRITE_OK`, gate `--quick` + `check-docs`
   **exit 0**; **chưa động Lua/bundle/marker**; chờ chốt **B1/B2 + độ sâu kệ 30→24**.)

## 3. Blocker / hạ tầng

- **Ổ đĩa (2026-11-21, đã xử lý)**: `/` từng 98% → đã di dời project sang **`/data/reader`**
  (`/home/ad/reader` = symlink) + gradle cache 16G sang `/data/reader-cache/gradle-home`
  → NVMe còn **~31G**. `koreader/build|install` là **thư mục thật**; build phải có
  `-e GRADLE_USER_HOME=/home/kobuild/.gradle` (xem `docs/kinh-nghiem-build-apk.md`).
  HDD `/data` (ST500LM034) SMART **PASSED** nhưng 36.337h / load-cycle 493k → **vẫn phải backup SFTP**.
- **Server v2.3**: đã deploy, không blocker. Wi-Fi Lenovo từng yếu → đã đổi; nếu upload sách >4s lại
  thất bại → cân nhắc chunked upload (chưa code).

## 4. Tài liệu — **`docs/INDEX.md`** (bản đồ 1 dòng/tài liệu)

- Nguồn sự thật APK: `docs/apk-registry.md` · Gate/build: `bash deploy/verify.sh --full` / `build-apk.sh`.
- Đang mở: `HANDOVER-SYNCBOX-V2-20261121.md` · `HANDOVER-V34-DICTVOCAB.md` · `HANDOVER-TTS-BOOX.md` ·
  `HANDOVER-PLAY-RELEASE.md` (**CHUẨN BỊ** — phát hành CH Play: LITE + `vn.khosach.reader`, G0 xong 24/11) ·
  `HANDOVER-PEN-FAST-REFRESH.md` (**BÀN GIAO 27/11** — đã phát hành V3.3.51/V2.0.26; việc còn lại S1–S5).
- Chuyên đề: `docs/kinh-nghiem-{build-apk,lua-patch,tts,thiet-bi}.md` · Test máy: `ADB-TEST.md`.
- Tham chiếu: `docs/reference/` · Lịch sử: `docs/archive-20261121/` (`MANIFEST.sha256`).
- Đang mở (Elite/CH Play): `elite/KEHOACH-ELITE-20261201.md` · `elite/README.md` · `HANDOVER-PLAY-RELEASE.md`.
- Kế hoạch lớn ngoài project: `/home/ad/.opencode/plan/`.

## 5. Nhật ký ngắn (CHỈ 2 ENTRY CUỐI — lịch sử: `docs/NHAT-KY-202612.md` (12/2026) · `docs/NHAT-KY-20261121-20261130.md` (11/2026) · `docs/archive-20261121/NHAT-KY-2026-11.md`)
- **2026-12-19 (NGHIEN-CUU SKILL OPENCODE — báo cáo + đo chi phí, CHỜ DUYỆT, không đổi gate)**:
  Lưu `docs/NGHIEN-CUU-SKILL-OPENCODE-20261219.md` (+1 dòng `INDEX` §B, `check-docs` exit 0): mô hình
  skill mỏng (description trả tiền mỗi step, thân nạp khi gọi) · **đo thật: 05/12 = 6 skill ≈418 token/step
  → 19/12 = 29 skill ≈1.988 token/step, 24/29 vô quan hệ koreader** (pcb ×15, in-3D ×3, video ×6) ·
  đề xuất chờ duyệt: `deploy/bump-marker.sh` (AGENTS vẫn ghi "CẢ 2 nhánh" nhưng `stage-apk.sh` có **3**
  VERSION) + `deploy/snapshot.sh` (thay block 10 dòng chép tay trong AGENTS) + **policy `skill.use` deny
  ~24 skill** ở `.opencode/opencode.json` (−1.700 token/step, chặn load nhầm) + skill `release-apk`/`lua-patch` ·
  A+B+C 05/12 còn nguyên (`.opencode/`, image `khosach-verify:1`, STATE §5=2 entry) · gate:
  `check-docs` **exit 0 ×2**. *Bị restart 2 lần, question tool fail — chờ user chọn nhóm ở phiên sau.*

- **2026-12-19 (FIX TỔNG THỂ 01–04 — ĐÃ BUILD 3/3 + TEST MÁY Tab8C PASS 3/4, FIX-03 chờ test)**:
  Theo `docs/FIX-TONG-THE-20261219.md`, hỏi chuyên gia (Gemini) chuẩn hoá checklist trước khi code
  (đồng ý bọc instance; G1 charpos chốt bằng code = codepoint `textboxwidget:294/2418`, tên hàm
  `util.get*CharOffset` chuyên gia gợi ý không tồn tại). FIX-01 2 gate list-mode/hình-dòng trong
  `ns_spike_extras` · FIX-02 `viettrang_quick` vào `filemanager_menu_order` · FIX-03 parser
  `⟦EN|⟧/⟦ZH|⟧` thuần (ai_actions) + bọc ScrollTextWidget instance (underline 1px liền qua
  `_getXYForCharPos` + tap→`readAloud(text,lang)`, dừng bài cũ) + prompt bắt marker mọi cụm +
  **tách CUT: ELITE giữ Piper en/zh** (vẫn cắt vais1000, giữ marker .lite) · FIX-04
  `icons/rotate.svg` qua IconWidget cache theo size + fallback primitives khi thiếu file.
  Marker **`V1.3.142-fix20261219` · `V2.0.117-lite-fix20261219` · `V3.0.77-elite-fix20261219`** +
  verify-lite ×3 (đo thật ELITE 511 file/290M · FULL 512 · LITE 497). Gate: **MY_AI 407/0 ·
  QSL 241/0 · `verify --full` exit 0 ×3 nhánh** (bundle đang stage = FULL) · snapshot
  `reader-ui-20261219-fix20261219` + SFTP. **Build 3/3 PASS** (FULL 353MB sha `c8d07531…` ·
  ELITE 277MB ký CN=Kho Sach Elite sha `b40b85a4…` · LITE 152MB sha `7607aa3b…` — artifact ở
  `koreader/koreader-android-arm64-fix20261219-*.apk`). Cài Tab8C: gỡ bản cũ (chữ ký AAB lệch
  keystore local) → cài ELITE mới → trả datadir backup → BOOX tự disable (`enabled=3`) →
  `pm enable` + cấp lại SAF. **ANR khởi động ×2 = chạm liên tục lúc app quét/copy sách SAF
  cache lạnh lần đầu** (log 18:41/18:43 cho thấy: saf-copy flood + Input timeout; không chạm →
  app sống, `Patching failed`=0) — không phải code fix. **Test máy Admin PASS FIX-01/02/04**
  (log: `NS ext SKIP list-mode dw=1404` thật). **FIX-03 EN test máy PASS** (chạm cụm đọc ok);
  2 điểm tinh chỉnh sau test: (a) đọc xong nhảy về đầu trang — gốc: `reinit` dùng
  `getCurrentRatio` không tồn tại trên ScrollTextWidget (chỉ ScrollHtmlWidget có) → sửa lưu
  `virtual_line_num` + `scrollLines` khôi phục đúng dòng; (b) chậm do cold-open Piper →
  thêm `TtsPlugin:warmup(lang)` gọi lúc mở cửa sổ Học + bỏ stopReading thừa. Marker b
  (`V1.3.143/V2.0.118/V3.0.78-fix20261219b`, build 3/3 PASS sha FULL `8e3447dc…` ELITE
  `a811e6b1…` LITE `4d19104b…`), ELITE tune đã `install -r` Tab8C — **chờ Admin test lại
  vị trí cuộn + tốc độ chạm đầu** + registry khi phát hành.

