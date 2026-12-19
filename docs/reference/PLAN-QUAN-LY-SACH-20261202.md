# Kế hoạch SƠ BỘ — Giao diện "Quản lý sách" (phân khu + lọc + lịch + nhắc việc)

> Ngày: 2026-12-02 · Khảo sát + kế hoạch sơ bộ, chưa code. Đọc cùng: `HANDOVER-KE-SACH-20261130.md`
> (bài học đợt kệ sách), `docs/reference/KHAOSAT-KE-SACH-20261129.md` §8, patch `2-03-v1-mosaic`.

## 0. Ràng buộc từ lịch sử (đừng vấp lại)

- 01/12 chủ dự án đã ĐÓNG đợt kệ sách (thất bại) — APK mới dựng lại từ V3.3.49/V2.0.24,
  không còn `2-04-bookshelf`. Thiết kế mới PHẢI nhẹ, không 3D/sprite nặng, không blit nhiều lớp
  (bẫy cũ: thứ tự blit kệ/sách, `natsort` thứ tự patch, bìa lơ lửng trong `CenterContainer`).
- Tái dùng mosaic covers sẵn có (`2-03-v1-mosaic` + `MyFakeCover`), chỉ thêm layout phân khu.

## 1. Mục tiêu + nguyên tắc

- Đơn giản, nhẹ, tinh tế trên e-ink (đen/trắng/xám, không màu mè, ít refresh).
- Phân khu bằng đường line mảnh hoặc hàng `....`, không khung 3D.

## 2. Bố cục (theo ý chủ dự án)

- Trái (hẹp ~30%): trên = Bộ lọc sách, dưới = Lịch 30 ngày.
- Phải (rộng ~70%): phân khu chính "Quản lý sách" — lưới ảnh bìa.
- Dải nhắc việc gần nhất: 1 dòng gọn ở **cuối** hoặc **sticker cạnh lịch** (chốt §7, quyết final ở mockup).

## 3. Các phân khu

1. **Quản lý sách (chính):** lưới bìa mosaic hiện có; phân tách hàng đậm/nhạt xen kẽ;
   hiệu ứng "thu nhỏ": hàng trên điểm ảnh lớn → hàng dưới nhỏ dần (chỉ scale icon/cover 2 mức, không animation).
2. **Lọc sách:** theo tên/tác giả/thể loại/đã đọc-chưa đọc; lưu preset lọc đơn giản.
3. **Lịch 30 ngày:** lưới ngày, chấm vào từng ngày → tạo/sửa ghi chú ngày (text);
   trang trí chủ đề 7 kỳ quan thế giới SVG trắng-đen (line-art, 1 icon/kỳ quan, đặt ở đầu lịch, nét mảnh hợp e-ink).
4. **Nhắc việc gần nhất:** 1 việc sắp tới nhất + giờ; nhập liệu 3 đường: gõ chữ (type), viết tay (pen — tái dùng writenote strokes), ghi âm (voiceinput/ASR có sẵn).

## 4. Icon + asset

- Bộ icon riêng vẽ mới (line-art trắng-đen, 1px-2px): lọc, lịch, nhắc việc, bút, mic, bàn phím.
- 7 SVG kỳ quan: line-art đen-trắng, tối giản chi tiết (e-ink không hiển thị tốt nét mảnh <1px).
- Mockup/render ý tưởng: thư mục `sftp:/home/admin/backup/koreader/giao-dien/` — **làm bằng build agent**
  (cần `docker cp` qua container `sftp`).

## 5. Bước làm (sơ bộ)

- P0 (mockup, build agent): Claude render 2–3 phương án bố cục (trái-lọc/lịch + phải-sách) → PNG preview →
  up `sftp/backup/koreader/giao-dien/` → chủ dự án chọn 1.
- P1: spike layout phân khu trên KOReader (line separator + 2 cột) trên 1 màn test, đo refresh/flash.
- P2: lọc sách (preset + menu) → P3: lịch 30 ngày + ghi chú ngày (lưu file riêng, không đụng settings thật).
- P4: nhắc việc + 3 đường nhập (type/pen/voice — pen/voice tái dùng plugin sẵn, không viết lại engine).
- P5: icon + SVG kỳ quan final → gate + device test.
- P1–P5 phần cột trái được thay bằng bước 0–4 ở § Nền tảng ô mô-đun (lịch là mô-đun đầu tiên,
  không làm cửa sau riêng); P0 mockup + vùng sách giữ nguyên.

## Nền tảng ô mô-đun (slot) — chốt 2 ô, 02/12

> Đổi thứ tự: nền tảng đi trước, lịch là mô-đun đầu tiên chạy trên API chung.
> Việc 1 của Giai đoạn 0b (khảo sát storage/pen/audio) là đầu vào cho đặc tả API bước 0.

- **Lõi cố định:** lọc sách + lưới bìa. **2 ô thay được:** ô lớn (cột trái phần dưới, ~450×870,
  mặc định Lịch) + ô nhỏ (cuối cột trái, ~450×300, mặc định Sắp tới). Hai ô **cùng 1 API**,
  chỉ khác kích thước. Giữ lâu vào tiêu đề ô → mở danh sách "Đổi mô-đun".
- **Gói mô-đun** (`panels/lich/`, `panels/bang-gia-ck/`, `panels/co-tuong/`…): `manifest.lua`
  (`id/name/version/api/slots/needs/icon`) + `main.lua` (vòng đời `init(ctx)/paint/onTap/onTick/onHide`)
  + `assets/`. Hợp đồng nhỏ: vài hàm bắt buộc, còn lại tuỳ chọn.
- **Nền tảng cung cấp:** theme (xám/đường/font), bộ 18 icon, thành phần dựng sẵn (tiêu đề ô, hàng,
  nút, huy hiệu, lưới, halftone), lưu trữ riêng từng mô-đun, `invalidate(rect)` gom làm tươi cho e-ink,
  sự kiện (`date:selected`, `book:opened`…), dịch vụ theo quyền (network/audio/pen — chỉ trao khi
  manifest khai báo).
- **Chống 1 mô-đun làm hỏng giao diện:** mọi lệnh mô-đun chạy trong `pcall`; lỗi → ô hiện
  "Mô-đun gặp lỗi" + nút đổi; lỗi 3 lần liên tiếp → tự tắt; mô-đun chỉ nhận bảng API giới hạn.
- **Giới hạn nói thẳng:** Lua KOReader đơn luồng, không sandbox thật — nguyên tắc "chỉ cài mô-đun bạn tin",
  ghi rõ trong tài liệu; cấm chặn (mạng phải bất đồng bộ) vì treo vòng lặp = đứng giao diện.
- **Mô-đun thử API (đủ khi cả 3 chạy không sửa lõi):** Lịch (storage, chạm ngày, `date:selected`, kỳ quan) ·
  Bảng giá CK (mạng, nhịp định kỳ, làm tươi giới hạn — dữ liệu giả trước) · Cờ tướng (vẽ tự do, chạm,
  lưu ván). Sắp tới là bài thử thứ tư cho quyền pen/audio.
- **Trải nghiệm người làm mô-đun:** `_template/` mẫu chú thích đầy đủ · chạy trên trình giả lập KOReader
  đúng cỡ Tab8C (bước 0 chứng minh chạy được, có đường lui koplugin+restart nếu hot-swap không ổn) ·
  checker kiểu `check_sprite.py` (manifest, API, global cấm, cỡ ảnh, lỗi rõ dòng) · 1 trang "Viết mô-đun
  trong 30 phút" · khóa `api`, từ chối mô-đun đòi API cao hơn.
- **Thứ tự làm:** 0) đặc tả API v1 một trang + duyệt → 1) khung ô + nạp + chặn lỗi, Lịch viết hoàn toàn
  qua API (gỡ file Lịch → ô báo, không sập) → 2) Bảng giá (giả) + Cờ tướng (phải sửa lõi thì sửa API) →
  3) giao diện đổi mô-đun + ô nhỏ Sắp tới (nhớ lựa chọn, test máy thật) → 4) template + checker + tài liệu.
  Lịch đầy đủ làm dần bước 1–3, không chờ nền tảng xong.
- **Điều kiện kèm theo quyết định 2 ô:** mô-đun khai `min_size`; màn hẹp không đủ chỗ → ô hiện nút
  "Đổi mô-đun" thay vì vỡ layout; mặc định vẫn ghim Sắp tới ở ô nhỏ (UX hiện tại không đổi).

## 6. Rủi ro

- KOReader FileManager/MosaicMenu là lưới toàn màn hình — chia 2 cột trái/phải phải bọc container,
  dễ vấp bẫy cũ (bìa lơ lửng, `dimen=nil`, thứ tự patch `natsort`).
- Lịch + ghi chú + nhắc việc = dữ liệu người dùng mới → quy ước file riêng, backup, không để bundle đè.
- Ghi âm/ASR model 32MB + pen strokes tốn RAM máy yếu → test Tab8C/A54 thật.
- E-ink: tránh animation, tránh xám quá nhạt (mờ), chấm ngày phải đủ to để tap.

## 7. Đã chốt với chủ dự án (02/12)

1. Dải nhắc việc: đặt ở **cuối** hoặc dạng **sticker cạnh lịch** (quyết final ở vòng mockup).
2. Lịch: **30 ngày cố định**; cuộn theo tháng để sau khi giao diện hoàn tất.
3. Ghi chú ngày: chấp nhận **cả 3 đường nhập** (gõ chữ + pen + ghi âm).
4. Icon (04/12): chốt phong cách **modern** làm chính (nét dày + khối đặc;
   SFTP `giao dien/icons-modern-20261204/`; line-art/dot giữ làm dự phòng).

## 8. Hiệu ứng bìa kiểu Newsstand iOS 5 (ý chủ dự án)

- Ảnh bìa + **lớp phản chiếu mờ bên dưới** + **dải mảnh cạnh trái** (gáy sách) → nhìn như cuốn sách thật.
- Rất đơn giản, hiệu quả; hợp e-ink vì chỉ là 2 lớp tĩnh, không animation:
  - Phản chiếu: lật dọc nửa dưới bìa, vẽ xám nhạt (~30%), không cần blur thật (dither/e-ink friendly).
  - Gáy trái: dải dọc 3–4px xám đậm + 1px sáng cạnh trong tạo khối.
- Biến thể **gáy xỏ kim** (ý chủ dự án 02/12): thay/dặm thêm dọc gáy 1 cột chấm nhỏ
  `"...."` (2–3px, cách nhau 4–6px, có thể xen kẽ `"...."` / `".___. "` 2 cột so le)
  → nhìn như sách khâu chỉ. Cực nhẹ (vài chục dot tĩnh), hợp e-ink hơn cả dải đặc.
- Làm sau khi chốt mockup bố cục (P1): spike 1 ô bìa đo độ tương phản trên Tab8C/A54 trước khi áp cả lưới.

## 9. NHẮC NHỞ — kinh nghiệm đợt trước (đừng vấp lại)

> Nguồn: `HANDOVER-KE-SACH-20261130.md` §2–§3 (4 bug thật) + AGENTS.md "Bẫy chết người".
> Đợt kệ sách 30/11 THẤT BẠI, đóng 01/12 — thiết kế này cố ý nhẹ để không lặp lại.

1. **Blit đúng thứ tự** (bug 30/11: kệ vẽ SAU che 13px đáy bìa): nền → bìa → overlay/gáy/chấm xỏ kim SAU cùng.
2. **Thứ tự patch là `natsort`, không phải alphanum** (`2-rounded…` chạy TRƯỚC `2-04` → mất upvalue
   `FakeCover`): patch mới đặt tên tránh va chạm, dò upvalue đệ quy ≤3 lớp khi bọc `update()`.
3. **Bìa lơ lửng** (dimen nil lúc `update()` trong nhiều `CenterContainer` lồng): dò tới `FrameContainer`
   (`bordersize ~= nil`) rồi bọc `BottomContainer` — giữ nguyên cho hiệu ứng phản chiếu/gáy.
4. **`chrome_widgets` so `nil == nil` → return luôn**: chuẩn hoá `want` trước khi so.
5. **Chia dải/off-by-one** (`band_h = floor(h/n)` → 7 dải 1px + 1 dải 8px): dùng `floor(i·h/n)` cho
   hàng đậm/nhạt xen kẽ và cột chấm xỏ kim.
6. **Đổi file bundle → bump marker CẢ 2 nhánh + sửa `verify-lite.lua` cùng lúc** (29/11: máy giữ bundle cũ).
7. **Plugin mới 1 thư mục riêng**, thêm `1-01-plugin-dedupe` + 2 file `settings/*_menu_order` — gỡ là sạch.
8. **Dữ liệu người dùng** (preset lọc, ghi chú ngày, nhắc việc) → file riêng, bundle không đè, backup kèm ngày.
9. **Gate trước khi cài máy**: `stage-apk.sh` → `verify.sh --full` exit 0; snapshot mới mỗi đợt thử nghiệm.
10. **Tap vật lý không ăn → tối đa 3 cách rồi hỏi ngay** (bài học E2b.3b 02/12); chấm ngày/gáy chạm phải đủ to.

## Giai đoạn 0b: khảo sát khả thi + xuất asset cho giao diện "Quản lý sách"

> Phạm vi: CHỈ khảo sát và xuất asset. KHÔNG sửa Lua, KHÔNG build, KHÔNG cài máy. Xong thì dừng chờ duyệt.

### Bố cục chốt (Tab8C 1404×1872, ảnh chuẩn: wireframe-tab8c.png)

- Lề 40. Cột trái x40–490 (450). Đường dọc chấm tại x515. Vùng sách x540–1364.
- Cột trái từ trên: LỌC (6 dòng pitch 66, dòng chọn đảo màu) → ngăn chấm → LỊCH (banner ảnh kỳ quan
  450×190, tên tháng + nút trước/sau, hàng thứ, lưới ngày ô 64×64) → ngăn chấm → SẮP TỚI
  (việc gần nhất + 3 nút nhập bút/gõ/ghi âm + nút thêm).
- Vùng sách: lưới 3 cột × 4 hàng, bìa 240×360, khe cột 52, dải phân hàng halftone cao 52
  (khoảng cách chấm 12, 4 hàng chấm, to→nhỏ xuống dưới; hệ số theo hàng 1.0/0.82/0.64/0.5).
- Ngăn vùng chỉ có 2 kiểu: đường đặc 2px (phân khu lớn) và đường chấm (phân khu nhỏ).
- Chữ 3 mức xám: 0x22 chính, 0x77 phụ, 0xAA mờ.

### Việc 1: khảo sát code KOReader hiện tại, trả lời bằng bằng chứng (đường dẫn file + hàm)

a) Lọc: lấy trạng thái đọc (đang đọc / chưa đọc / đã xong / yêu thích) và bộ sưu tập từ đâu; chi phí duyệt ~130 sách.
b) Có widget lưới bìa tự dựng được trong plugin/patch không, hay phải sửa FileManager/Mosaic menu.
   Nêu cách ít xâm lấn nhất.
c) Vẽ halftone: cách rẻ nhất (ảnh dựng sẵn một dải cao 52 theo hệ số hàng, hay vẽ runtime).
   Ưu tiên ảnh dựng sẵn.
d) Lịch: dữ liệu ghi chú lưu thế nào (đề xuất file LuaSettings, mục {ngày, hạn?, loại: chữ|nét bút|âm thanh,
   nội dung/đường dẫn, đã xong}).
e) Nhập bằng bút: tái dùng nút vẽ bút hiện có được không, rủi ro độ trễ.
f) Ghi âm trên Android: KOReader có gọi được micro không. Nếu không, phương án mở app ngoài rồi đính file.
- Mỗi mục kết luận: làm được / làm được có điều kiện / chưa chắc, kèm rủi ro.

### Việc 2: xuất bộ icon (từ script icons.py + sheet.py, lưới 48, nét 3)

- 18 icon: search filter all reading unread done fav coll sort cal prev next note add pen keys mic bell.
- Cỡ đúng pixel (không scale lúc chạy): 32, 38, 40, 44 (đối chiếu wireframe), mỗi cỡ 2 biến thể:
  nền sáng 0xF4 và đảo màu (dòng đang chọn).
- PNG Gray 8-bit, mép mờ nướng sẵn theo màu nền phẳng của biến thể, rồi chạy check_sprite.py theo luật
  alpha/mức xám hiện có. Nếu luật 12 mức xám làm mép icon xấu, báo cáo bằng ảnh phóng 4× so sánh,
  đừng tự nới luật.

### Việc 3: bố cục A54 (ô 312×510)

- Chưa vẽ. Chỉ đề xuất 2 phương án thu gọn (cột trái gập thành thanh trên / lịch thu gọn 1 tuần),
  kèm số liệu cỡ chạm tối thiểu.

### Cơ chế layout thích ứng theo tỉ lệ màn hình (ý chủ dự án 02/12)

- Số đo bố cục chốt Tab8C là **bộ tham số gốc**, runtime tính lại theo W/H thực tế thay vì hardcode pixel:
  lề, rộng cột trái, cỡ bìa (giữ tỉ lệ 2:3), số cột/hàng lưới, pitch dòng lọc, ô ngày lịch.
- Quy tắc gập theo chiều rộng: màn rộng (Tab8C) giữ 2 vùng trái+phải; màn hẹp (A54) áp 1 trong 2 phương án
  Việc 3. Ngưỡng gập + cỡ chạm tối thiểu lấy từ số liệu Việc 3, không đoán mò.
- Icon/halftone không scale mờ lúc chạy: chọn cỡ icon xuất sẵn gần nhất (Việc 2), dải halftone dựng sẵn
  theo hệ số hàng (§bố cục chốt).

### Sản phẩm Giai đoạn 0b

- `docs/reference/` ghi §KHAOSAT-QLS (kết luận việc 1), thư mục `icons/`, sha256,
  `verify --quick` + `check-docs` exit 0. Rồi DỪNG.
