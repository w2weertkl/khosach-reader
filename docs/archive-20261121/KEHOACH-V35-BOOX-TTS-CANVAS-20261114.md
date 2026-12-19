# Kế hoạch debug Tab 8C: TTS hệ thống + bút/ngón + xem ghi chú vẽ

2026-11-14 · **KẾ HOẠCH, CHƯA SỬA APP / CHƯA REPRO MÁY**. Đọc `AGENTS.md`,
`STATE.md` header mới nhất, `HANDOVER-V35-M3-TIEP.md`, `ADB-TEST.md [V3.4]`,
`KEHOACH-V35-CANVAS-20261114.md` và plan debug M3 trước khi thực thi.

## 1. Hiện trạng và phạm vi

- Người dùng báo trên Tab 8C: (A) TTS **Hệ thống máy** chọn đọc trang hiện tại,
  hiện “Đang chuẩn bị giọng đọc…” nhưng không đọc; cùng máy đổi Piper đọc được.
  (B) chuyển lần lượt tay → bút hoặc bút → tay trong canvas đôi khi nét sau
  không nhận; làm lại có lúc được. (C) vào **Chỉnh sửa ghi chú** chỉ thấy marker
  `KHO-VE:…`, không thấy hình.
- Báo cáo lần trước: code B-1/B-2/B-3, 5 độ dày đã push/test; T6/T10 PASS;
  màu mới **đã hoãn**. `STATE.md` header (6) mới hơn phần checklist cũ bên dưới
  của handover. Debug và debug_verbose được báo còn bật; cần kiểm lại thực tế.
- **Không kết luận nguyên nhân A/B khi chưa có log tái hiện cùng phiên**. Piper
  hoạt động không chứng minh engine Android đã có giọng, ngôn ngữ, init hoặc
  đường âm thanh đúng. C là hạn chế đường UI hiện hành, không tự suy ra mất file.
- Lúc lập kế hoạch `adb devices -l` **không thấy thiết bị**, chưa test máy. Host
  gate syntax + 6 verify `exit=0` (TTS 156/156, Viết 292/292). Không sửa code,
  settings hay dữ liệu máy trong phiên này.

## 2. P0 — chuẩn bị, không ảnh hưởng phiên người dùng

1. Hỏi người dùng cắm lại USB, xác nhận đúng Tab 8C `9E0C3DC4`, màn sáng, đang
   ở đâu và **có nét/ghi chú chưa lưu không**; mọi ADB dùng `-s 9E0C3DC4`. Không
   force-stop, tắt app, đổi engine/giọng/setting, push hay cài APK nếu chưa được
   đồng ý. Nếu không có máy, test host và ghi BLOCKED phần thiết bị.
2. Ghi baseline PID, version/marker, checksum source vs thiết bị của plugin
   writenote/TTS và bằng chứng plugin load 1 lần, không coi hash `/sdcard` là
   đủ. APK V3.3.5 là APK cũ + code push để test, **không nói APK đã đóng gói
   bản sửa**. Không chạy toàn bộ `push.sh`: có ghi đè và xóa file khác.
3. Giữ log nền đang có, log rotate rất nhanh khi verbose; không `logcat -c`,
   không xóa `keep.log*`. Thu ngay sau từng thao tác với thời gian/serial/PID;
   lọc `adbd`. `ADB-TEST.md`: Boox screencap có prefix/có thể stale; dựa thêm
   log và xác nhận mắt người dùng. Không log nội dung sách, note, key, tọa độ
   vẽ kéo dài; test bằng văn bản giả và sách fixture riêng. Log tạm có thể chứa
   thông tin riêng tư: giữ hạn chế truy cập, không đưa SFTP khi chưa đồng ý.
4. Bảo vệ dữ liệu: **sách đã thử có các nét thật của người dùng**, không xóa,
   chỉnh marker, ghi đè `.sdr`/JSON/settings hoặc restore backup cũ. Chỉ thử
   corrupt/orphan trên sách/ID fixture riêng đã được duyệt. Sao lưu dữ liệu riêng
   tư chỉ khi chủ dữ liệu đồng ý. Repo không có commit, file untracked: trước
   sửa copy baseline có ngày cho từng file dự định sửa vào `/tmp/opencode/`.

## 3. A — debug TTS hệ thống (ưu tiên 1)

### 3.1 Đo phân biệt, không cài/thay giọng tự ý

- Người dùng xác nhận ngôn ngữ đọc trong plugin, văn bản trang và âm lượng
  media/âm lượng TTS; ghi ID engine Android hiện chọn và máy có hoạt động khi
  dùng **mẫu nghe thử có sẵn của Android** hay không. Không yêu cầu gửi sách,
  API key, không cài voice/đổi engine/giọng hay cấu hình mặc định nếu chưa duyệt.
  Piper là đối chứng, không tự động thay backend người dùng đã chọn.
- Dùng cùng trang có text rõ + thời gian cụ thể: `system` → bấm đọc một lần,
  ghi thời điểm, thời gian chờ, UI sau ≥15 giây, có nghe/chuyển trạng thái/thoát
  thông báo hay không; dừng theo UI khi có thể. Sau đồng ý, so với Piper trên
  cùng trang. Đo thêm một mẫu text ngắn của plugin và một ngôn ngữ đã được người
  dùng cho phép, để phân biệt trang/locale/voice. Trả lại lựa chọn trước test.
- Đọc log đã có `tts:`, `tts_android:`, `TtsHelper`, Android `TextToSpeech` /
  engine và lỗi JNI quanh đúng mốc; ghi chuỗi init → `setLanguage` ret → backend
  ready → submit/play ret → status → audio, không log nội dung. `dumpsys audio`
  là hỗ trợ nhưng audio có thể phát bằng **process engine khác**: không chỉ grep
  MediaPlayer/PID KOReader như Piper rồi kết luận không có audio. Thu thông tin
  stream/output/âm lượng và PID phù hợp, không đổi cấu hình hệ thống.
- Có thể đọc không thay đổi `settings get secure tts_default_synth`, danh sách
  TTS service qua package manager nếu thiết bị hỗ trợ, `dumpsys package` liên
  quan; đối chiếu với engine cài/đã bật và test âm thanh Android. Danh sách
  `adb shell` không chứng minh app nhìn thấy engine. Manifest nguồn có
  `QUERY_ALL_PACKAGES` nhưng **chưa kiểm merged manifest/APK đang chạy**: package
  visibility chỉ là giả thuyết, không kết luận thiếu `<queries>` hay sửa manifest
  chỉ vì Android 11. Nếu cần sửa Kotlin/manifest/core thì dừng, nêu bằng chứng,
  xin duyệt, build/sign APK theo `AGENTS.md`.

### 3.2 Các điểm code cần test theo kết quả đo

1. `tts_android.lua:180–207` poll init tới 50×0,2s bằng `os.execute("sleep")`
   trên đường start; `TtsHelper.kt` dùng `OnInitListener` + initStatus chung.
   Kiểm timeout, callback lỗi, engine chậm/không callback, JNI exception và UI
   không treo; không khẳng định đây là nguyên nhân trước log. `main.lua:632–650`
   lấy `wait = UIManager:show(...)` trong khi `UIManager:show` không trả widget;
   cần test vòng đời thông báo và lỗi hiển thị (15s timeout không chứng minh
   backend còn chờ). Tạo `InfoMessage` riêng nếu test xác nhận cần; không làm
   thay đổi Piper/AI ở ngoài phạm vi.
2. `try_system` từ chối `lang_ret < 0` nhưng `M.open` chỉ từ chối `< -1`; test
   `-1` thiếu data, `-2` unsupported, nil/JNI exception, `0+` thành công; xử lý
   đúng theo API và thông báo người dùng, không tự cài model/engine.
3. `tts_sm.lua:189–210` khi `play` trả false có thể drop rồi submit lại mỗi
   tick; `tts_android.lua:311–329` không log chi tiết `speak` thất bại. Nếu đo
   được nhánh này: bounded retry + thông báo lỗi cụ thể, dừng sạch, không bỏ qua
   câu, không lặp vô hạn. Phân biệt `"wait"` của Piper với thất bại hệ thống;
   test generation/stop/pause/cancel, không đổi ngưỡng để pass.
4. `Sys:status` dựa `isSpeaking()` toàn queue; không mặc định callback đã phát
   hay audio nghe được khi API trả SUCCESS. Kiểm trường hợp chậm bắt đầu, lỗi
   engine sau submit, kết thúc/dừng, không bỏ sót/đọc lặp chunk. Cần listener
   native mới chỉ khi đã chứng minh và được duyệt.

**PASS A:** bằng chứng Tab8C system đọc nghe được văn bản đúng, dừng/đọc lại/
pause hợp lý; khi engine/voice lỗi app báo cụ thể và không treo/vòng lặp; Piper
vẫn đọc đúng trên cùng máy và regression `verify-tts.lua` cũ + test mới xanh.
Nếu hệ thống thiếu engine/voice và user không cài thì ghi BLOCKED, hướng dẫn tùy
chọn, không biến thành lỗi code đã fix.

## 4. B — vẽ luân phiên tay/bút (ưu tiên 2)

### 4.1 Reproduce có kiểm soát

Trên **fixture** canvas rỗng, giữ cùng vị trí/thiết bị, không dùng lệnh ADB
`input` giả thay cho bút thật. Ghi kết quả từng lần (vẽ hiện/được lưu hay không):

| Lượt | Thao tác | Lặp |
|---|---|---|
| B1 | ngón vẽ, nhấc hẳn → bút vẽ | ≥10 |
| B2 | bút vẽ, nhấc hẳn → ngón vẽ | ≥10 |
| B3 | tương tự B1/B2, chờ 1–2s giữa nét | ≥5 mỗi hướng |
| B4 | nhanh, chạm đồng thời/bàn tay tì, ra ngoài canvas, sau popup/toolbar | ≥5; ghi rõ có đồng thời |
| B5 | sau Hủy/mở lại, khóa/mở màn hoặc hủy input theo điều kiện cho phép | phân biệt lifecycle |

Chụp/ghi lúc mất nét, log ngay; so số nét trong fixture sau lưu và reopen, không
chỉ dựa screenshot stale. Nếu xảy ra, ghi thứ tự down/move/up/cancel, tool/slot,
trạng thái active và route action **tối giản**, không ghi vị trí/nội dung; chỉ
instrument có thời hạn sau đồng ý. Bút ra nét chưa chứng minh Android báo PEN;
đối chiếu PEN vs FINGER và thực tế bàn tay, không hứa palm rejection.

### 4.2 Giả thuyết có cơ sở từ code — phải tái hiện trước fix

- `stylus.lua:105–152`: ngón dùng `fstate.active` + gesture down/up; một số
  cancel/release không đi cùng đường. `strokes.lua:334–356` chỉ cho **một**
  contact active; nếu contact cũ kẹt thì contact khác bị ignore. Android
  `input_android.lua:184–191` ACTION_CANCEL reset input, không gửi up thường;
  có thể là một cơ chế gây lỗi nhưng **chưa có chứng cứ trên Tab8C**.
- Test đồng thời pen/finger, thiếu up/cancel, ID đổi, pointer reuse, bỏ ngón/
  nhấc bút, gesture khác, suspend/resume và slot cũ; không tự xóa active contact
  dựa timeout ngắn rồi gây nối nét giả. Giữ quyết định dominance từ down tới up;
  xem kỹ xử lý ownership callback toàn cục và toolbar, không nuốt touch/lật
  trang sau khi canvas đóng.
- Viết test dùng `stylus.lua` + `strokes.lua` thật, rồi UI event contract trên
  `canvas.lua` thật: B1/B2 nhiều lần, active bị hủy, thao tác đồng thời, tẩy,
  undo/redo, số nét/điểm, save/Hủy/reopen. Tạo test FAIL tái hiện từ chuỗi máy
  rồi sửa tối thiểu; nếu cần thay core/native, báo và xin duyệt.

**PASS B:** cả hai hướng trên ≥10/10 khi nhấc hoàn toàn (thêm lượt thử nhanh và
đồng thời được mô tả riêng), nét lưu/mở lại không mất/nối; ngón, bút, tẩy,
Undo/Redo và toolbar đều hoạt động; sau đóng vẫn chạm/lật trang bình thường,
không callback treo/crash. Không gọi là palm rejection hoàn chỉnh nếu chỉ đo
luân phiên, không hạ yêu cầu cho qua.

## 5. C — xem hình ngay từ luồng ghi chú (ưu tiên 3)

**Tạm thời cho người dùng:** chạm highlight đã lưu → **Menu Highlight** →
**…** → **Xem bản vẽ**. Nút này trong **menu highlight**, không phải trong
“Chỉnh sửa ghi chú”. Nó chỉ hiện khi annotation có marker; code
`writenote/main.lua:173–186` gọi `open_canvas(..., true)`, file/mã thiếu thì
báo và giữ dữ liệu. Nếu không thấy nút hoặc ảnh cũ, đối chiếu đúng annotation,
plugin load và thử với user, không thay marker.

Yêu cầu mới là xem hình từ luồng “Chỉnh sửa ghi chú”/note view, **chưa được
giải quyết bởi B-1 cũ**. Đầu tiên hỏi/ghi UX mong muốn: một nút “Xem bản vẽ”
trong cửa sổ ghi chú hoặc editor mở canvas riêng, hay preview hình ngay bên
trong? Đề xuất **nút mở canvas riêng** vì nhanh và giữ vector; không nói đã có
nút trong note view khi hiện tại chưa có.

- Khảo sát hook công khai của `ReaderHighlight:showHighlightNoteOrDialog`
  (`readerhighlight.lua:1317–1391`) và `ReaderBookmark:setBookmarkNote`
  (`readerbookmark.lua:1361–1448`), bao gồm entry từ Sổ tay và annotation
  index. Test đường note view và **editor** là hai UI riêng. Nếu hook/plugin
  an toàn thực sự hỗ trợ, thêm nút chỉ khi có marker, không thay marker/note;
  nếu phải patch core/monkey-patch thì nêu file, rủi ro và xin chủ dự án duyệt
  trước. Preview trực tiếp là phạm vi riêng, không tự hứa.
- Nếu editor đang có text chưa lưu: không tự đóng, lưu hoặc bỏ nội dung; hoặc
  yêu cầu người dùng **Lưu/Hủy** trước khi mở canvas theo lựa chọn rõ ràng.
  Khi quay về giữ đúng annotation; không tạo highlight hoặc drawing giả. Test
  note chữ/AI, chưa có marker, marker lỗi/missing/id mismatch, nhiều highlight,
  EPUB/PDF, lưu/hủy, mở Sổ tay; kiểm JSON và `.sdr` không bị sửa ngoài ý muốn.

**PASS C:** người dùng mở đúng hình từ giao diện đã chốt, text ghi chú và nét
không mất sau đóng/mở lại; nếu chưa được phép sửa UI thì ghi BLOCKED thay vì
tuyên bố nút menu highlight đã giải quyết yêu cầu mới.

## 6. Quy trình sửa và gate

1. Một người điều phối thiết bị; các bước A/B/C tách biệt, log trước sửa. Không
   đổi màu, model Piper/voice bank, format JSON hoặc behavior AI/TTS khác khi
   chưa duyệt. Nếu có nhiều agent, không cho hai agent cùng sửa một file/device.
2. Mỗi fix: test FAIL theo log → sửa tối thiểu → test PASS và regression thực
   thi logic thật (`verify-tts.lua`, `verify-writenote.lua`, UI stub đúng
   contract), rồi gate **y hệt `AGENTS.md`**, pipefail, output thật + exit.
   Kiểm cả trường hợp lỗi/timeout, không giảm ngưỡng hoặc giả lập luôn thành công.
3. Khi đã được đồng ý, chỉ push những file code đã sửa, kiểm code đang chạy
   (load đúng path, không trùng); trước restart xác nhận không còn dữ liệu chưa
   lưu. Test lại A/B/C trên Tab8C, kèm log và xác nhận nghe/nhìn của người dùng;
   các mục thiếu máy/giọng/đồng ý ghi BLOCKED. Không cần build để test Lua push;
   mọi APK phát hành phải stage rồi build/sign/V-PACK đủ plugin/models, không
   phụ thuộc push và cần người dùng đồng ý riêng.
4. Chạy TTS Piper/AI đọc/ambient/VLC, đọc trang/đoạn/các ngôn ngữ liên quan,
   canvas save/undo/reopen và note chữ cũ. Giữ test T9/T11 chưa đạt; thiếu AI
   key là BLOCKED. Dọn debug khi kết thúc qua UI, kiểm cả verbose và thoát bình
   thường; nếu không thể xác nhận thì báo còn bật, không `sed` hay chép backup
   settings cũ đè lên máy.
5. Cập nhật `STATE.md` header + nhật ký và `ADB-TEST.md` với bằng chứng thật;
   không ghi dữ liệu người dùng. M4 phát hành chỉ khi đã chốt phạm vi và duyệt.
