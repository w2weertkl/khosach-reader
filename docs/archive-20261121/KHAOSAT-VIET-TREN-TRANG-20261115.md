# Khảo sát viết trực tiếp trên trang sách — 2026-11-15

**Chỉ khảo sát mã nguồn, chưa làm tính năng, chưa thử trên máy.** Mục tiêu người
dùng: nút bút chì nhỏ trên giao diện đọc; chỉ khi bật mới viết lên trang, tránh
chạm nhầm. Hướng trải nghiệm tương tự BOOX; chưa có cơ sở hứa tương đương BOOX
về độ trễ, palm rejection, tính năng hay khả năng tương thích.

## 1. Giữ lại bài học từ canvas trong ghi chú

- **Canvas hiện tại không viết lên trang sách.** Đường hiện có là chọn chữ →
  Viết → Vẽ trong canvas riêng, lưu vector vào `notes/<document_id>.json`, gắn
  marker `[KHO-VE:<drawing_id>]` vào note của annotation. UI xem lại mở từ
  highlight hoặc cửa sổ note. Không thay schema/làm mất bản vẽ hiện tại khi
  nghiên cứu chức năng mới.
- `strokes.lua` có logic nét, lấy mẫu, clip, giới hạn, tẩy theo nét, undo/redo,
  layout; `stylus.lua` xử lý callback và `canvas.lua` có paint/dirty region.
  Có thể nghiên cứu tái sử dụng, **không thể lấy nguyên canvas phủ lên trang**:
  canvas hiện vẽ nền trắng, dùng tọa độ canvas và modal chiếm gesture.
- Callback stylus của `device/input.lua:473-525` chỉ có **một slot toàn cục**.
  Phải bảo vệ chủ sở hữu, khôi phục khi đóng và tránh can thiệp callback mới của
  thành phần khác. Ngón có thể lọt vào `pen_slot` nên phải lọc tool. Quyền chiếm
  input chốt từ DOWN đến UP, không chiếm giữa chừng.
- Android `ACTION_CANCEL` có thể reset mà không gửi UP; code hiện đối chiếu
  `ev_slots`, đóng contact cũ khi id đổi/chuyển tay-bút và flush khi đóng. Không
  lấy host test làm bằng chứng bút, palm rejection hay độ trễ màn hình thật.
  Theo `STATE.md` header (9), test đổi ngón ↔ bút nhiều lần vẫn còn mở.
- Dữ liệu quan trọng: ID sách ở `.sdr`, không dựa tên file; validate schema và
  ID, file hỏng không ghi đè, orphan chỉ báo không tự xóa. Lưu note-canvas hiện
  ghi JSON tmp → kiểm → rename, cập nhật annotation → flush → đọc lại cả hai;
  không coi đây là transaction hoàn chỉnh hay hứa chống mất điện. fsync file
  lỗi thì báo; fsync thư mục hiện chỉ cảnh báo. Không log nội dung người dùng.
- Các lỗi máy thật từng lọt host: `Widget:new` gọi `init()` không truyền args;
  `Screen` cần require; dirty region phải là `Geom`; editor có thể bị bàn phím
  che, tìm dialog phải xét window stack. Test phải gọi UI thật và có ảnh/log.
- Tình trạng gần nhất: V3.3.6 được chủ dự án test sơ bộ Tab 8C; V3.3.7 đã
  build với canvas mặc định bật nhưng **chưa cài/test máy**. Một số test an
  toàn/regression và test đổi tay-bút vẫn mở; xem header mới nhất của `STATE.md`
  thay vì các phần lịch sử cũ trong handover.

## 2. Bằng chứng và đánh giá khả thi

| Vấn đề | Bằng chứng trong mã | Đánh giá |
|---|---|---|
| Lớp vẽ trên trang | `frontend/apps/reader/modules/readerview.lua:152-174,185-259` có `registerViewModule` và paint module sau nội dung; ví dụ `plugins/perceptionexpander.koplugin/main.lua:93-95` | Khả thi làm prototype plugin, nhưng còn phải kiểm thứ tự lớp, nút/gesture, repaint và lifecycle; không khẳng định chắc không cần sửa core. |
| Bật/tắt bút | `frontend/device/input.lua:473-525`; adapter `deploy/plugins/writenote.koplugin/stylus.lua` | Có thể thiết kế chế độ đọc mặc định và chế độ bút; nút nhỏ là một bài toán UI/điều hướng riêng. Khi tắt không được nuốt input. |
| PDF trang cố định | `readerview.lua:302-327,415-489` đổi giữa tọa độ màn hình và trang theo zoom/vùng nhìn | Khả thi cao cho PDF thường bằng vector gắn trang gốc; còn phải chứng minh phép đổi tọa độ khi xoay, cắt lề, cuộn, nhiều trang và zoom. PDF chế độ reflow/text-wrap phải xử lý riêng, không giả định như trang cố định. |
| EPUB và PRC | `credocument.lua:1614-1616,1633,1638` đăng ký EPUB/MOBI/PRC cho CRe; `605-645,719-747,879-949` có tìm chữ, XPointer và tọa độ tương ứng | Khả thi có điều kiện, khó hơn: trang thay đổi khi font/cỡ chữ, lề, bố cục, xoay. XPointer là mốc nội dung, **không tự biến nét viết tay thành bố cục đúng sau reflow**. Phải thử trên sách thật/fixture; PRC tùy cấu trúc và khả năng mở của engine, không bảo đảm mọi file. EPUB có thể chọn provider khác; phân nhánh theo engine thực tế, không chỉ đuôi. |
| Xuất nét PDF | `base/ffi/mupdf.lua:819-871` có `addInkAnnotation`; `frontend/document/pdfdocument.lua:239-319` có đường ghi markup/PDF | Mã tạo Ink có sẵn ở tầng thấp nhưng tìm trong mã Lua hiện không thấy caller. Chưa kiểm symbol native trong APK, lưu thực tế, xóa/sửa nét, PDF khóa hay phần mềm ngoài. Đây là hướng nghiên cứu sau, không phải tính năng đã có; lưu ra PDF là thay đổi file gốc, cần quyết định riêng. |

## 3. Đề xuất thiết kế an toàn để xin duyệt

1. Mặc định **chế độ đọc**, bật bút → **chế độ viết** có dấu hiệu rõ; tắt bút
   → đọc. **Chủ dự án đã chốt:** có nhánh chức năng bút trong menu, trong đó có
   tùy chọn bật/tắt nút bút nổi trên màn hình. Nút nổi để chuyển chế độ nhanh;
   khi ẩn vẫn truy cập chức năng và bật lại nút từ menu. Trạng thái hiển thị nút
   và trạng thái viết là hai việc riêng: ẩn nút không tự động cho phép viết.
   Vị trí, cách tránh che chữ và cách thoát chế độ viết khi nút bị ẩn cần thiết
   kế và thử thực tế; menu phải luôn có đường tắt chế độ viết.
2. **Chủ dự án không đồng ý giới hạn chỉ bút:** khi bật chế độ viết, phải hỗ
   trợ cả **bút và ngón tay**, để người không có bút vẫn khoanh chữ, ghi chú.
   Khi tắt chế độ viết, chạm không tạo nét. Đây là yêu cầu thiết kế, chưa triển
   khai hay kiểm chứng trên máy. Cần thử đa chạm, đặt bàn tay và phân biệt các
   thao tác; hỗ trợ vẽ bằng ngón không đồng nghĩa có palm rejection, có thể nhận
   nhầm lòng bàn tay. Không tự coi thiết bị báo sai tool là bút.
3. Chế độ đọc phải giữ bôi đen, từ điển, AI, TTS, lật trang; vẽ không vô tình
   bật menu/chọn chữ. Khi mất focus, mở dialog, sleep, xoay hoặc đóng sách cần
   xử lý nét dở và trả input an toàn, không tự mất dữ liệu.
4. PDF: lưu vector sidecar riêng theo document_id + số trang + tọa độ trang,
   không sửa PDF gốc, không trộn/ghi đè dữ liệu canvas note. Kiểm biến đổi ngược
   khi xoay/zoom và tình huống reflow trước khi nhận hỗ trợ; định nghĩa lưu tự
   động hay Lưu/Hủy và phục hồi sau crash trước khi code.
5. EPUB/PRC: thử anchor theo từ/đoạn XPointer kèm offset nét và thông tin bố
   cục. Vùng trắng, ảnh, chữ nhiều dòng, nét kéo qua nhiều từ/trang, hai cột,
   thay font và xoay có thể không ánh xạ tốt. Nếu chưa chứng minh được an toàn,
   **không âm thầm vẽ sai vị trí**: giữ dữ liệu, cảnh báo/ẩn lớp hoặc cho xem
   đúng bố cục cũ; cần chốt UX. Một anchor gần nét chỉ là hướng thử nghiệm, không
   đảm bảo đưa toàn bộ nét về đúng chỗ sau reflow.
6. Phân biệt 2 chế độ dữ liệu: sidecar chỉ Kho Sách đọc được; xuất vào PDF
   để app khác xem là chức năng riêng, cần user duyệt và thử trên bản sao.

## 4. Lộ trình khảo sát thực nghiệm — chưa phê duyệt triển khai

- **P0:** dùng fixture không chứa dữ liệu thật. Chứng minh nút bật/tắt, view
  module, bút/ngón, xung đột callback, repaint và thoát không kẹt. Đo độ trễ,
  tốc độ, ghosting trên BOOX Tab 8C; cần phép đo/ảnh/log thật, không chỉ host.
- **P1 PDF:** trang cố định; thử zoom/pan/xoay/crop/cuộn/nhiều trang, lưu/mở
  lại, crash và permission, dữ liệu cũ. Đánh giá riêng PDF reflow. Xuất Ink
  chỉ là spike trên file thử riêng nếu được duyệt.
- **P2 EPUB rồi PRC:** fixture văn bản, ảnh/vùng trắng, dấu tiếng Việt/Trung,
  cỡ chữ/lề/font, một/hai cột, xoay, thay trang và mở lại. Đo mức lệch của
  anchor; thất bại phải giữ nét và báo, không giả vờ tương thích mọi layout.
- **P3:** fault injection lưu/đọc/schema hỏng, tắt đột ngột, di chuyển sách,
  xử lý sao chép, regression các chức năng đang có; test A54 và Tab 8C, máy
  khác khi có. Chỉ khi đạt và được duyệt mới stage, build, ký và phát hành.

## 5. Những câu cần chủ dự án chốt

- Khi chế độ viết đang bật và ngón tay dùng để vẽ, người dùng muốn lật trang
  bằng cách nào: tắt chế độ viết trước, nút riêng, hay thao tác khác?
- Có chấp nhận làm PDF trước, EPUB/PRC sau, và không hiện nét EPUB/PRC khi đổi
  bố cục nếu chưa định vị lại an toàn? Hay bắt buộc đủ ba định dạng từ đầu?
- Lưu tự động từng nét hay có Lưu/Hủy? Có cần xuất nét vào PDF để app khác đọc
  hay chỉ lưu riêng trong Kho Sách? Không thay đổi PDF gốc nếu chưa được duyệt.

## 6. Báo cáo kỹ hơn — mức khó và nguyên nhân

### 6.1. Nút bút và hai chế độ — khả thi cao, nhưng phải kiểm xung đột

- Có thể thiết kế nhánh menu + tùy chọn hiện/ẩn nút nổi đã được chủ dự án chốt.
  **Hiện nút ≠ đang viết**; mặc định đọc và chỉ khi bật viết mới vẽ. Khi nút
  nổi bị ẩn, menu vẫn phải có đường bật/tắt viết và hiện lại nút.
- Nút nhỏ dễ khó chạm trên điện thoại, che chữ/highlight/footer, bị toolbar/menu
  hoặc dialog phủ; cần vùng chạm phù hợp, tránh xung đột mép màn hình, xoay,
  thanh trạng thái và nhiều kích thước màn hình. Đây là việc UI cần thử thật.
- `readermenu.lua:95-166` đã đăng ký các vùng chạm có ưu tiên/override;
  `readerhighlight.lua:1700-1744` dùng giữ để chọn chữ/ảnh. Một lần chạm khi
  đang viết không thể vừa chắc chắn là nét vừa chắc chắn là chọn chữ/lật trang.
  Cần quyết định cách mở menu/lật trang, ưu tiên nút và tránh tạo chấm thừa khi
  nhấn nút; khi tắt viết phải trả nguyên hành vi tra từ/AI/chọn chữ.
- Tắt viết, thoát sách, dialog, đổi hướng, sleep, TTS tự lật trang và mất focus
  đều có thể xảy ra khi nét còn dở. Phải chốt cắt/lưu nét đang viết và tránh
  vẽ tiếp sang trang khác. Không tự hứa cách lưu nào khi chưa được duyệt.

### 6.2. Bút và ngón tay — khả thi nhưng rủi ro UX cao

- Android hiện chuyển stylus/eraser và tool khác về mã nội bộ tại
  `base/ffi/input_android.lua:67-86`; `ACTION_MOVE` có đọc cả các mẫu lịch sử
  (`:168-183`). Tuy vậy callback của `frontend/device/input.lua:487-524` chỉ
  route stylus hoặc slot đặc biệt, không phải luồng raw thông thường của mọi
  ngón tay. **Hai đường input khác nhau**, cần thử trên từng loại thiết bị.
- Canvas hiện lấy ngón qua GestureDetector (`stylus.lua:156-223`): có pan,
  nhưng nhánh swipe kết thúc bằng điểm nhấc. Vẽ nhanh có nguy cơ mất chi tiết/
  thành đoạn thẳng; đây là **suy luận từ code**, chưa đo trên Tab 8C. Cần
  vẽ vòng tròn nhanh/chậm, nét nhỏ, chấm, vuốt dài; nếu gesture không đủ mẫu,
  nghiên cứu input khác và xin duyệt nếu phải sửa core/native.
- `Strokes.route` hiện chỉ cho một contact active; ACTION_CANCEL, đổi tay/bút,
  hai ngón và tay chạm trước bút đều có thể làm đứt hoặc bỏ nét. Code đã có xử
  lý đóng contact cũ nhưng test luân phiên tay/bút trên máy vẫn còn mở.
- Cho phép ngón vẽ cũng có nghĩa **có thể nhận lòng bàn tay thành nét**: nếu
  phần cứng/Android không phân biệt, phần mềm không thể chắc chắn biết ý định.
  Có thể nghiên cứu lựa chọn tự nguyện hoặc quy tắc khi bút đang hoạt động,
  song không được tự bỏ hỗ trợ ngón. Chưa chứng minh palm rejection.
- Dữ liệu nét hiện là điểm x/y, độ dày và màu; đường input đã đọc **không thấy**
  truyền pressure/tilt vào schema nét. Nét có độ dày theo lực/độ nghiêng không
  mặc nhiên có sẵn. Bút thụ động có thể được Android báo như ngón, cần test.

### 6.3. Vị trí chính xác theo định dạng — rủi ro quan trọng nhất

**PDF thông thường (trang cố định):** Mỗi điểm có thể lưu theo trang + tọa độ
trang thay vì pixel màn hình. `readerview.lua:302-327,415-489` có phép biến đổi
theo vùng nhìn/zoom; có thông tin rotation nhưng **không được giả định** phép
đổi đó đã bao gồm mọi bước về tọa độ gốc. Cần test vòng xuôi/ngược, crop box,
xoay 0/90/180/270, scroll, zoom, trang cạnh nhau, đường chạm biên và ảnh scan.
KOpt còn có chế độ chỉnh/straighten (`koptinterface.lua:401-411`): phải thử
hoặc giới hạn riêng, không gộp vào chế độ trang nguyên gốc.

**PDF reflow:** `koptinterface.lua:372-375,405-411` có đường render khác cho
text-wrap. Trang được dàn lại; ánh xạ nét tùy ý về trang gốc không tự suy ra
chỉ bằng zoom/trang. Đề xuất chưa duyệt: khi chưa chứng minh được phép đổi,
thông báo chưa hỗ trợ viết trong reflow thay vì lưu sai. Không thay PDF gốc.

**EPUB/PRC CRe:** vị trí một từ có XPointer và có thể tìm tọa độ từ pointer;
`credocument.lua:605-645,719-747,912-949`. Nhưng một vòng tròn có thể bao nhiều
từ ở nhiều dòng, chữ chạy sang trang khác sau đổi cỡ font. Gắn cả vòng vào một
điểm chỉ di chuyển nguyên hình, không tự điều chỉnh tương ứng các dòng mới.
Các trường hợp khó: ghi ngoài lề/trên ảnh/khoảng trắng không có từ tại điểm
chạm, sách hai cột, từ nằm cuối trang, chữ Việt/Trung, sách cập nhật nội dung.
`getWordFromPosition` có thể trả nil khi không có chữ. XPointer là **mốc có ích,
không phải lời giải đã chứng minh** cho ghi tay theo reflow.

Ba cách thử, chưa chốt: (A) giữ nét theo ảnh/bố cục cũ, đơn giản hơn nhưng khi
đổi layout phải báo/ẩn và cho phục hồi bố cục cũ; (B) gắn theo từ/đoạn, thuận
tiện hơn nhưng nét có thể lệch hoặc bị chia trang; (C) giới hạn thay bố cục khi
đang xem bản vẽ, giảm bất ngờ nhưng hạn chế đọc sách. Các cách cần prototype
và quyết định của chủ dự án; không xóa nét hoặc âm thầm đặt sai. PRC có nhiều
biến thể, chỉ khẳng định engine có đăng ký `.prc`, không đảm bảo mọi file mở
được hay hoạt động giống nhau. Phải xét **engine thực tế**, EPUB có thể dùng
provider khác.

### 6.4. Tốc độ, chất lượng nét và màn hình e-ink

- `UIManager:setDirty` chỉ xếp lịch, vẽ/refresh ở tick sau, không phải cập nhật
  màn hình ngay (`uimanager.lua:531-553`). `canvas.lua:306-321,353-371` có
  refresh từng vùng nét, tẩy thì refresh vùng lớn. Đây là nền tảng để thử, chưa
  chứng minh độ trễ tương đương ứng dụng BOOX. Chưa đo độ trễ nào trong đợt này.
- E-ink có đánh đổi tốc độ/nét đậm/ghosting/chớp; `uimanager.lua:555-592`
  mô tả nhiều kiểu refresh và khả năng partial bị nâng thành flash. Android/ROM
  có thể xử lý các kiểu khác nhau. Dùng màn hình điện thoại để test logic không
  thay được đo thật trên BOOX, và không giả định tính năng tăng tốc của hãng
  khả dụng cho app này.
- Canvas vẽ lại các nét qua `paintRect` (`canvas.lua:243-296`), logic có giới
  hạn **500 nét/canvas, 5000 điểm/nét, file 5 MiB** (`strokes.lua:21-28`); tẩy
  quét các nét/đoạn (`:220-248`). Nếu tái sử dụng nguyên cho cả cuốn sách có
  thể nhanh chạm giới hạn hoặc chậm khi nhiều nét. Cần thiết kế chia dữ liệu,
  chỉ xử lý trang/vùng đang thấy và benchmark; không tự tăng/bỏ ngưỡng khi chưa
  có test an toàn. Tẩy hiện là **xóa cả nét**, không phải tẩy một phần.
- Chữ trên sách phải còn rõ khi vẽ màu/xám, khi xóa phải khôi phục ảnh nền,
  không vẽ đè lên nút/footer hoặc để bóng cũ. Test chế độ tối và màn hình màu;
  thứ tự paint `view_modules` dùng `pairs` (`readerview.lua:256-259`), không
  được mặc định thứ tự cố định khi có nhiều module phủ.

### 6.5. Bảo vệ dữ liệu và khả năng di chuyển

- Cần mô hình riêng cho nét trên trang, không ghi đè schema/file note-canvas;
  tái sử dụng phần logic chỉ sau khi kiểm giới hạn và tương thích. Gắn ID ổn
  định với `.sdr` giúp di chuyển theo luồng KOReader, nhưng **copy file sách mà
  không copy `.sdr`/sidecar thì không tự có nét**; copy cả `.sdr` có thể tạo hai
  bản cùng ID, cần chính sách tránh ghi đè/gộp nhầm. Nếu nội dung sách bị thay
  thế, số trang/XPointer có thể còn tồn tại nhưng trỏ sai; cần phát hiện và báo.
- Các trường hợp phải test: không đủ dung lượng/quyền, file hỏng, hết pin, app
  bị kill ngay sau nét, ghi/rename/fsync thất bại, nhiều lần mở/ghi, nhiều phiên,
  xóa/tẩy/undo, update APK, mở lại, backup/khôi phục cả sách + `.sdr` + sidecar.
  Cần chính sách rõ lưu từng nét hay theo phiên, đánh dấu chưa lưu và phục hồi;
  không quảng cáo nguyên tử/chống mất điện khi chưa chứng minh.
- Sidecar giúp giữ file gốc nhưng nét **không tự hiện ở app khác**. Nếu xuất
  PDF Ink, hàm thấp `mupdf.lua:825` chưa có caller trong Lua tìm thấy; cần thử
  trên bản sao, xác minh thư viện APK, quyền, màu/độ dày, ghi/xóa/sửa, đồng bộ
  sidecar và mở bằng phần mềm khác. `pdfdocument.lua:307-319` ghi tài liệu khi
  đóng nếu edited; đường xuất mới không được tự sửa PDF thật khi chưa duyệt.
- Không đóng gói dữ liệu người dùng vào APK, không push đè, không log nội dung;
  backup ghi chú lên SFTP chỉ theo đồng ý của chủ dữ liệu.

### 6.6. Khuyến nghị ra quyết định và kiểm chứng

Không đưa thời gian hoàn thành hoặc mức tương đương BOOX khi chưa có prototype.
Điểm chặn lớn nhất là **EPUB/PRC khi thay bố cục**, kế đến là chất lượng ngón
tay và trải nghiệm e-ink. Nên thử từng bước trên fixture: ① bật/tắt + bút/ngón,
② PDF cố định + lưu/reopen + biến đổi, ③ EPUB/PRC reflow và tình huống không
có anchor. Mỗi bước ghi kết quả ảnh/log, mẫu nét và điều kiện, kèm host verify;
không đoán thời gian đáp ứng hay xóa/cập nhật dữ liệu thật. Nếu chỉ đạt một bố
cục thì nói rõ giới hạn, không gọi là hỗ trợ reflow đầy đủ. Nếu cần sửa core
hay native, dừng trình bày phạm vi và xin duyệt theo handover.
