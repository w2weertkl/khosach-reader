# Kế hoạch thử nghiệm PDF trang cố định và EPUB/PRC

2026-11-15 · **PHẠM VI: THIẾT KẾ TEST, CHƯA TRIỂN KHAI CODE.** Tài liệu là
phân đoạn để các agent chuẩn bị môi trường/test và kiểm chứng theo hợp đồng.
Chưa có tính năng viết lên trang để test, chưa cài/push/build, chưa sửa dữ liệu
thật. Chỉ dùng fixture/sổ tay riêng, không dùng sách hoặc ghi chú của người dùng
trong bài test. Phân công chỉ hợp lệ khi chủ dự án đồng ý chạy các agent và
các agent tuân theo ranh giới ở §4.

## 0. Yêu cầu nghiệm thu chung

- Không nói "đạt" nếu chỉ thấy code; phải có một bài test chạy được hoặc ảnh/
  log/file thật đọc lại được. Không tự đưa giả định host làm bằng chứng máy.
- Trước mọi thay đổi: lưu baseline md5 của code + fixture + trạng thái sách,
  đặt bản cũ có ngày. Không xóa/ghi đè dữ liệu thật; backup SFTP cần đồng ý.
- Ghi kết quả theo case ID, điều kiện, kết quả thật, bằng chứng và quan sát;
  phân biệt PASS / FAIL / BLOCKED / NOT_SUPPORTED / NEEDS_USER_DECISION.
- Mỗi agent không thay đổi schema của agent khác; file dùng chung phải ghi
  contract + version, validate trước khi lưu. Không tự sửa core/native; nếu
  prototype cho thấy cần, dừng, nêu lý do, xin duyệt.
- Mỗi lần sửa code: giữ baseline và chạy gate host đầy đủ bằng `set -o pipefail`
  trước khi bàn giao. Không push bản prototype lên thiết bị mà chưa được duyệt.

## 1. Agent P1 — PDF trang cố định

### Mục tiêu

Chứng minh một nét đã vẽ trên PDF không reflow có thể: vẽ, lưu, mở lại và giữ
đúng vị trí tương đối với chữ sau zoom/xoay. Đây là nghiên cứu PDF trang cố
định, **không** nhận thử PDF text-wrap/retext trong đợt này.

### Trước khi sửa code

- Xác nhận fixture PDF có ít nhất: trang 0°; trang kích thước khác; số hiệu
  không bắt đầu ở 1; trang có ảnh scan; trang khác nhau crop box; trang có
  vùng trắng/ảnh. Tạo bằng tool có trong máy hoặc fixture sạch có nguồn rõ.
- Xác định phép đổi tọa độ thật bằng vòng thử độc lập: input tọa độ trang ->
  tọa độ màn hình -> input ngược -> tọa độ trang. Phải kiểm trang, zoom, vùng
  nhìn, xoay 0/90/180/270, ảnh scan và trang có CropBox khác. Ghi tolerance.
- Kiểm các tính năng reader có thể đổi kết quả: zoom, pan/scroll, một/hai cột
  trang, chuyển trang, ảnh scan, crop page, straighten/auto-straighten,
  threshold. Chưa cho phép tính năng này khi chưa định nghĩa.
- Chụp baseline trước test: md5 fixture + `.sdr` + file note-canvas đang có;
  backup riêng cho test. Không đọc hoặc sao chép sách thật vào fixture.

### Hợp đồng dữ liệu đề xuất để prototype

- Mẫu riêng cho sidecar, KHÔNG ghi đè `notes/<id>.json` ghi chú hiện có.
- Mỗi nét: unique stroke id, page_no (theo quy ước đã thống nhất), điểm theo
  **tọa độ trang gốc**, width/color, layout metadata ở mức tối thiểu cần kiểm
  chứng, timestamp. Có schema version + document_id + content hash/identity để
  phát hiện nội dung đổi.
- Điểm phải lưu theo tọa độ trang gốc, KHÔNG ghi tọa độ màn hình. Chưa thêm
  PDF Ink/export/ghi file PDF gốc vào phạm vi này.
- Ghi tmp+đọc lại+validate+rename như bài học hiện có; fail closed, không ghi
  đè file hỏng, không tự xóa/gộp. Đơn giản hóa trước, không sao chép các ràng
  buộc note-canvas nếu không cần; cần test an toàn sau.

### Test P1 (trình tự)

1. **Vẽ + lưu**: đặt dấu tham chiếu rõ (chữ, hình tròn, góc trang), vẽ nét
   xuống, ghi điểm trang. Đóng sổ, mở lại. Kiểm điểm, trang và hình ảnh khớp.
2. **Mở lại nhiều lần + phiên mới**: force-stop app; nếu prototype hỗ trợ
   reload then reopen. Không tự xóa sổ hoặc dữ liệu cũ.
3. **Zoom/pan**: zoom 50/100/200%, pan, quay lại kích thước; so vị trí theo
   chữ/ảnh trong từng trạng thái. Kiểm không xê dịch tích lũy sau nhiều lần.
4. **Xoay**: xoay theo từng hướng 0/90/180/270 rồi quay về; kiểm vị trí và
   kích thước nét. Nếu xoay chỉ trong session, ghi rõ.
5. **Trang/crop khác**: trang có kích thước/crop khác nhau, ảnh scan và một
   trang trống/không có text. Kiểm không dùng chung một phép đổi sai trang.
6. **Ảnh nền khác**: ảnh nền sáng/đậm, màu, footer/header, đường viền. Kiểm
   nét không bị mất, không làm đổi ảnh nền sau khi xóa/tẩy/undo.
7. **Môi trường lỗi**: đóng app khi đang có nét chưa lưu, thiếu dung lượng
   (nếu giả lập an toàn), file JSON hỏng, đổi document id. Kiểm file cũ giữ,
   báo lỗi rõ, không mất dữ liệu. Không chủ động thay file thật.
8. **Giới hạn & hiệu năng**: nhiều trang/nét, một nét dài; kiểm thời gian
   repaint, đọc/ghi, tiêu hở RAM và giới hạn hiện có. Không tự đổi ngưỡng.
9. **Regression**: chọn chữ/từ điển/AI/TTS/chú thích PDF hiện có; PDF vẫn
   highlight/save như trước và không có sự thay đổi không mong muốn.
10. **Chỉ tính PASS** nếu đủ: fixture chạy; 0 crash; sidecar đọc lại được;
   điểm ở cả tọa độ trang và trạng thái zoom/xoay; dữ liệu cũ còn nguyên;
   test lỗi không tạo dữ liệu sai; host gate toàn bộ pass. Chưa đạt thì ghi
   BLOCKED hoặc FAIL kèm nguyên nhân.

### Báo cáo P1

Gồm phép đổi tọa độ, tolerance, bảng case, ảnh/log/file thật, baseline và
rollback, các tính năng PDF cần giới hạn, đề xuất schema (nếu đạt), mục chưa
đạt và quyết định cần chủ dự án. Không xuất APK hay kết luận "PDF hỗ trợ đầy
đủ" nếu thiếu case reflow (vốn ngoài phạm vi).

## 2. Agent P2 — EPUB/PRC: reflow và vùng không có chữ

### Mục tiêu

Đo khả năng định vị nét trên EPUB/PRC sau thay cỡ chữ và bố cục. Mục tiêu đầu
không phải "nét luôn chính xác"; phải chứng minh **nét không bị lưu sai hoặc
mất khi chưa có khả năng ánh xạ an toàn**.

### Fixtures và cấu hình

- Tạo sách văn bản riêng, không dùng sách thật: EPUB có nhiều đoạn dài; ảnh
  và khoảng trắng; một cột mặc định; nội dung khác nhau khi đổi font. Kiểm
  PRC bằng fixture độc lập; ghi rõ engine/provider thực tế, vì `.prc` chưa
  đủ để xác định cấu trúc.
- Mỗi case dùng một bản copy + metadata riêng; trước/sau ghi md5. Không đổi
  metadata của sách thật; mọi thao tác `.sdr` trên fixture có backup.
- Chuẩn bị cấu hình: cỡ chữ/lề/font, một cột/một trang, scroll/page mode nếu
  hỗ trợ, xoay. Không chọn cấu hình chưa có bằng chứng vận hành.

### Hợp đồng dữ liệu đề xuất để prototype

- Mỗi nét cần: drawing id, document id, vị trí trang/thời điểm tạo, nội dung
  anchor (XPointer/CFI/pos nếu engine có) + offset nội bộ cho từng điểm, metadata
  bố cục tại thời điểm lưu và fingerprint nội dung. Tuy nhiên đây là **đề
  xuất cần kiểm chứng**, không coi XPointer đủ để di chuyển nét chính xác.
- Dữ liệu phải giữ được khi anchor không tìm thấy/invalid. Có chế độ đánh dấu
  "chưa ánh xạ được"; KHÔNG tự đặt nét theo trang cũ, không xóa nét, không
  đổi nội dung sách. Cần có cách quay lại chính xác bản bố cục cũ nếu quyết
  định cho phép, nhưng chưa chốt UX.

### Test P2 (trình tự)

1. **Vẽ trên văn bản**: bôi nét trên một câu ngắn, nhiều dòng, đầu/đuối trang.
   Đóng sổ, mở lại, kiểm anchor và vị trí với cùng cỡ chữ/bố cục.
2. **Đổi cỡ chữ**: tăng/giảm rồi đặt lại, kiểm nét theo nội dung. Với một dòng
   dài bị tách/thêm dòng, ghi rõ độ lệch; nếu chưa ánh xạ được thì báo rõ thay
   vì gọi PASS.
3. **Đổi lề/width**: đổi lề hoặc chiều rộng; kiểm nếu anchor theo nội dung
   vẫn đúng. Kiểm khi đổi cả cỡ chữ và lề, không chỉ từng thứ một.
4. **Đổi font**: font khác nếu có sẵn; kiểm khác biệt. Không tự thêm font.
5. **Vị trí cuối trang**: một câu cuối trang bị chuyển sang trang khác; kiểm
   xem nét có được phân trang, gộp lại hay chỉ di chuyển theo trang. Nếu không
   biết ánh xạ thì ghi "chưa hỗ trợ", không chia/gộp nét âm thầm.
6. **Vùng không có chữ**: khoảng trắng, lề, ảnh, vị trí trống. Kiểm anchor
   bị nil/invalid; dữ liệu giữ nguyên, cảnh báo rõ. Kiểm ảnh bị đổi kích thước
   nếu hỗ trợ.
7. **Bố cục khác**: trang dài (scroll), một trang, ảnh lớn, hai cột nếu fixture
   có. Kiểm giao diện render khác; nếu không hỗ trợ thì ghi giới hạn.
8. **PRC**: chạy lại các case EPUB tương ứng, ghi engine/provider, lỗi mở
   file. Không coi một PRC mở được là mọi PRC được hỗ trợ.
9. **Vòng xoay**: xoay 90/180/270, kiểm anchor theo nội dung và thay đổi vị
   trí màn hình. Không tính PASS nếu chỉ đổi tọa độ màn hình mà nội dung sai.
10. **Không có text anchor**: kiểm đường lỗi/hiện trạng thái "chưa định vị".
    Không tự thêm highlight, không sửa ghi chú và không tạo nét giả.
11. **Giới hạn**: đổi bố cục giữa lúc vẽ, đóng app, đổi phiên bản nội dung,
    đổi cỡ chữ quá nhỏ/lớn. Kiểm dữ liệu cũ còn nguyên và được cảnh báo.
12. **Regression**: đọc, bôi đen, từ điển, AI, TTS, bookmark/highlight, quay
    lại cấu hình mặc định. Không thay đổi nội dung ghi chú cũ.

### Báo cáo P2

Gồm bảng theo từng case: anchor tìm thấy? vị trí đạt? dữ liệu giữ nguyên?
thông báo người dùng? Kèm ảnh/log/file thật và ảnh chụp trước/sau thay đổi
bố cục. Phân loại: `EXACT`, `APPROXIMATE`, `NOT_SUPPORTED`, `BLOCKED`. Chỉ
gọi hỗ trợ "bố cục thay đổi" nếu đủ case chính và có cách bảo vệ dữ liệu.

## 3. Thứ tự chạy cho các agent

1. **Chuẩn bị**: đọc `AGENTS.md`, `STATE.md`, `ADB-TEST.md`, `HANDOVER-V35-VIET.md`
   và tài liệu khảo sát; xác nhận trạng thái code/máy bằng lệnh thật, không suy
   diễn. Kiểm baseline trước khi sửa.
2. **Không có tính năng thì không làm test UI**: trước khi sửa code, xác nhận
   chức năng chưa có; không gọi các test "PASS" chỉ vì mock được. Dùng mock
   chỉ để kiểm logic thuần, tách khỏi xác nhận máy thật.
3. **P1 PDF trước**: nó cho dữ liệu tọa độ phong phú và ít phụ thuộc layout;
   các agent chỉ test một phạm vi, không trộn P2 vào cùng lần. Kết thúc ghi
   report + baseline.
4. **P2 EPUB/PRC sau**: dùng bài học P1 nhưng không coi phép đổi PDF là đúng
   cho reflow; tách riêng engine CRe và PRC.
5. **Chỉ phát triển bước tiếp theo** khi từng agent báo rõ phần thành công/
   hỏng và xin duyệt phạm vi. Không tự hợp nhất schema, không gộp code song
   song trước khi hai báo cáo được kiểm.

## 4. Ranh giới phân công và cách dùng agent

- Agent PDF chỉ đổi/sửa trong không gian PDF prototype và test riêng; không
  đụng EPUB/PRC, ghi chú canvas hiện có, `.env`, `state.json`, sách thật,
  `settings.reader.lua` hay dữ liệu máy. Agent EPUB/PRC tương tự nhưng chỉ
  đổi không gian CRe/PRC và fixture riêng.
- Cả hai không push, không restart service, không build/release APK, không
  sửa `.env`, secret, data, sqlite/wav, hoặc gỡ dữ liệu. Cấm commit/git push/
  sudo; chỉ tạo report + code prototype có baseline nếu đã được cho phép.
- Nếu cần sửa frontend/device/native để thực hiện việc thử nghiệm, **dừng lại**;
  báo file/function, lý do, lựa chọn thay thế và xin chủ dự án duyệt. Không
  lén sửa core để "test được".
- Mỗi agent không đọc ghi chú/sách thật để lấy nội dung test; không log nội
  dung sách/ghi chú, chỉ log ID/case/mã lỗi và số liệu.

## 5. Câu hỏi cần chốt trước khi giao agent thực thi

- Cho phép agent viết code prototype trong repository/deploy hay chỉ tạo
  test/fixture/report ngoài repo? Tôi khuyến nghị prototype ở không gian riêng
  có baseline, không vào bundle APK.
- Chấp nhận cách nào khi EPUB/PRC chưa ánh xạ được: báo "chưa hỗ trợ" và giữ
  dữ liệu (khuyến nghị), hay tự động thử theo trang cũ và có cảnh báo? Không
  nên cho tự động đặt sai vị trí trước khi có bằng chứng.
- Muốn thử trên máy thật Tab 8C ngay hay chỉ host + fixture trước? Nếu có
  máy, cần kết nối wireless/USB, backup sách fixture riêng, log nền và ảnh
  thật; không dùng ảnh stale làm bằng chứng duy nhất.
