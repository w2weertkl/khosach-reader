#!/usr/bin/env bash
# Stage nội dung deploy/ vào cây build KOReader để đóng gói vào APK
# (assets/module/koreader-deploy.7z — xem make/android.mk update-apk).
#
# QUY TẮC AN TOÀN:
# - Plugin user-data (my_ai settings.lua, prompts_user.lua) KHÔNG BAO GIỜ được stage.
# - Chỉ dùng file-list tường minh cho plugin my_ai (không cp -r toàn bộ).
# - deploy-version.txt là marker để Assets.kt quyết định extract lại.
set -euo pipefail
cd "$(dirname "$0")"

REPO="../koreader"
STAGE="$REPO/platform/android/deploy-bundle"

# --- APK LITE (bản LÀM THÊM — full vẫn là BẢN CHÍNH, 2 APK song song) --------
# Dùng: LITE=1 bash deploy/stage-apk.sh
# Cắt: model TTS en (75MB) / zh (63MB) / vi-vais1000 (61MB) + plugin VLC.
#      (libvlc.so + libc++_shared.so do build.gradle tự loại khi thấy marker .lite)
# GIỮ — ĐỪNG "tối ưu" cắt (chốt 2026-11-18):
#   · data/tts/espeak-ng-data — TTS vi BẮT BUỘC: tts_piper.lua:123 gán data_dir,
#     187-191 thiếu phondata/en_dict → missing_espeak_data → TTS không mở nổi
#   · data/dict — từ điển Anh–Việt + Việt–Anh (admin: "cần dict cho en")
#   · data/ambient + plugin ambientsound — âm thanh nền (nhẹ, giữ)
#   · plugin viettrang — nút viết
LITE="${LITE:-0}"
# --- APK ELITE (bản lên Google Play — KEHOACH §5.1 E2.2, quyết #1/#2) ----------
# Dùng: ELITE=1 bash deploy/stage-apk.sh
# Nội dung = LITE (cắt model vais1000) + KHÔNG VLC (user chốt cắt toàn bộ
# VLC khỏi ELITE 07/12 — VLC chỉ còn ở FULL) + model en/zh (FIX-03 19/12:
# AI Học EN/ZH chạm-đọc cụm cần Piper en/zh offline — Elite +138MB),
# kể cả marker .lite (→ Gradle strip libvlc.so/libvlcjni/libc++_shared).
# Chạy chung LITE=1 cũng được (ELITE ưu tiên hơn LITE).
ELITE="${ELITE:-0}"
# Cờ cắt model TTS en/zh: chỉ LITE (FIX-03 19/12 tách khỏi ELITE).
# ELITE vẫn cắt vais1000 ở khối copy TTS bên dưới.
CUT=0
if [ "$LITE" = "1" ]; then
    CUT=1
fi

if [ "$ELITE" = "1" ]; then
    # LƯU Ý: marker PHẢI chứa "-elite-" (verify-lite detect nhánh elite qua chuỗi này)
    # E2b.3b: bump V3.0.0 → V3.0.3 (V3.0.1 = thêm patch 2-05-elite-saf; V3.0.2 = log chẩn đoán; V3.0.3 = home_dir = root của tree).
    # E5.3 (03/12): V3.0.4 = SAF copy vào cache + chặn JNI ở fork child.
    # E5.4 (03/12): V3.0.5 = SAF write + guard OTA; V3.0.6 = syncbox lưu vào tree;
    # V3.0.7 = refresh/đưa FileManager về thư viện sau khi tải sách.
    # E5.5 (03/12): V3.0.8 = patch 1-02-bootstrap-dirs (skeleton ai-notes/notes/pagestrokes/syncbox).
    # E6a (03/12): V3.0.9 = syncbox liệt kê tree qua SAF (sb_util.list_entries) +
    #              ebooks_dir không fallback thư mục ma trong sandbox +
    #              FileManager mặc định mở TREE (fix "thư mục ban đầu biến mất").
    # E6b (03/12): V3.0.10 = sửa RACE với picker SAF bất đồng bộ — bước 7/8 đọc
    #              root LAZY (boot cài mới: patch chạy TRƯỚC khi user chọn thư mục
    #              → hook bị bỏ qua cả phiên đầu → FM rơi sandbox//storage/emulated/0).
    # E6c (03/12): V3.0.11 = patch 2-07 shortcut "AI Học Tập" (menu "+") → đường
    #              vào ai-notes / syncbox / books-inbox trong sandbox.
    # E6d (03/12): V3.0.12 = chuẩn hoá path (elite_saf_path) + guard goHome/
    #              changeToPath + syncbox chống trùng sách theo md5 + lọc candidate
    #              ngoài root (chống ghi sách ra ngoài thư viện được cấp).
    # E6d-fix (03/12): V3.0.13 = rút gọn `..`/`.` trước kiểm ranh giới —
    #              chặn nút `..` ở root thư viện lọt ra /storage/emulated/0
    #              (bằng chứng Tab8C: FM đứng ở /storage/emulated/0 chỉ thấy ebooks).
    # E6d-fix2 (03/12): V3.0.14 = ẩn nút `..` khi đứng ở root thư viện
    #              (bấm vào cũng bị chặn đứng yên → để lại chỉ gây hiểu nhầm).
    # E6e (03/12): V3.0.15 = ô ảo "AI study" trong thư viện (thay hàng menu +
    #              và submenu dialog hay crash) → bấm vào thẳng datadir sandbox;
    #              PathAPI thêm canon + in_support cho phép cha datadir (.../files).
    # P1 (04/12): V3.0.17 = TTS lazy-close: đóng sách giữ engine Piper 5'
    #              (mở sách mới trong 5' bấm ▶ reuse, ready ≈ 0s) + InfoMessage
    #              hiện ngay (forceRePaint) khi bấm ▶ + đóng engine khi suspend.
    # P1b (04/12): V3.0.18 = TTS giữ engine QUA suspend (tối đa 10'): suspend
    #              không đóng nữa (P1 đóng → cold 5-6s lặp lại mỗi lần rời app);
    #              log 3 đường cold/lazy-reuse/resume-warm + first-kick riêng.
    # PF (04/12): V3.0.19 = TTS prefetch trang kế sớm (còn 2 câu cuối) + warm text.
    # QSL1 (04/12): V3.0.20 = nền tảng ô mô-đun 2-10-qsl-panels.lua (API v1:
    #              khung 2 ô + loader panels/lich + ctx + pcall 3-lỗi + khóa api)
    #              + panels/lich trong bundle (manifest/main/assets cal).
    # QSL2 (04/12): V3.0.21 = màn xem Quản lý sách 2-11-qsl-view.lua (cột trái
    #              LỌC placeholder + ô lớn qua ctx API + nút Đổi mô-đun;
    #              đường dọc chấm x515; vào bằng mục menu FileManager/tools).
    # QSL3 (04/12): V3.0.22 = "Quản lý sách" lên ĐẦU tab Chức năng
    #              (filemanager_menu_order: qsl_quanly đứng đầu vlcplayer;
    #              sorting_hint tools giữ làm fallback nhánh LITE cắt VLC).
    # QSL4 (04/12): V3.0.23 = hook menu chèn TRƯỚC orig (orig tự sort+đóng tab
    #              ở cuối chính nó — chèn sau mất khỏi mọi tab) + verify stub
    #              orig trung thực (sort bên trong) + 2 case vị trí qua hook+sort.
    # QSL5 (04/12): V3.0.24 = (a) "Quản lý sách" lên ĐẦU tab `tools` (tab thứ 3
    #              luôn hiện — tab vlcplayer bị đẩy sát mép phải, trông như nút ▶);
    #              (b) màu paintRect đổi sang Color8 (trước truyền số → Lịch ném
    #              lỗi bị pcall nuốt → ô lớn trắng trơn) + verify bắt đúng hợp đồng.
    # QSL6 (04/12): V3.0.25 = hàng "Quản lý sách" ở ĐẦU submenu "Chế độ hiển thị"
    #              (bọc instance coverbrowser qua registerToMainMenu; giữ mục tab
    #              tools làm dự phòng). Không đổi layout/input/order.
    # QSL7 (04/12): V3.0.26 = mô-đun lớn Đồng hồ + thời tiết (Open-Meteo, cache 60')
    #              thay Lịch/7 kỳ quan; ctx.text + ctx.net.fetch_json; layout ngang
    #              (cột 540, bỏ ô nhỏ) + onScreenResize; chấm 4x4@0x77.
    # QSL7b (04/12): V3.0.27 = vá 2 lỗi thấy trên máy: ctx.text chia scaleBySize
    #              (chữ phóng ×2 tràn ô) + http.request{table} trả (1,code) như
    #              syncbox (đọc nhầm code=1 → thời tiết luôn "—").
    # QSL7c (04/12): V3.0.28 = vá 3 lỗi vẽ lại: dimen ô ghi vị trí thật (setDirty
    #              đúng vùng), ctx.invalidate() mặc định cả ô, flush ép vượt cửa
    #              sổ gom 250ms; json.decode = require("json") (util không có).
    # QSL8 (04/12): V3.0.29 = thời tiết chi tiết + cấu hình: cảm giác/độ ẩm/gió/
    #              mưa giờ tới + icon nắng-mây-mưa; menu Cài đặt "Thời tiết"
    #              (5 thành phố · °C/°F · 15/30/60 phút), áp ngay qua reload.
    # QSL8b (04/12): V3.0.30 = vá crash khi đổi thành phố: KHÔNG chạy HTTP/flush
    #              trong callback menu (hẹn 0.2s), pcall cả checked_func; setDirty
    #              chỉ trên QSL._view (top-level), không trên ô con/stale view.
    # QSL9 (04/12): V3.0.31 = cột trái 3 khối 1/3 (576 dọc / 420 ngang) + chữ lọc
    #              dàn đều canh giữa; lưới sách thu về vùng phải 874px (9 bìa) +
    #              forward chạm xuống FileManager + trả full-screen khi đóng;
    #              cỡ chữ đồng hồ/thời tiết co theo khối, to hơn trên Tab8C.
    # QSL9b (04/12): V3.0.32 = vá 2 lỗi bắt trên Tab8C: setDirty(fm,"all") crash
    #              uimanager:1160 → "full"; CoverMenu bỏ recalc khi no_recalc=true
    #              → gọi updateItems(nil,false) để lưới đúng 3 cột 262px; thu footer
    #              (số trang) theo right_w.
    # QSL9c (04/12): V3.0.33 = forward gesture phải bọc Event("Gesture", ges)
    #              (onGesture nhận ges, không phải Event → trước đó FM nhận bảng
    #              không có .handler nên bấm bìa không mở); font đồng hồ/thời tiết
    #              co thêm theo h (ngang 420px không tràn qua ngăn chấm).
    # QSL9d (04/12): V3.0.34 = phản hồi xem giao diện: chữ ô lọc canh TRÁI (lề 12);
    #              thời tiết to thêm ~30-40% (detail 40 / temp 62 dọc) + tự hạ cỡ
    #              khỏi tràn ô; bìa lưới CẮT vừa khung ô (crop_to_fit) → 9 ô đồng đều.
    # QSL9e (05/12): V3.0.35 = 9 ô ĐỒNG KÍCH THƯỚC (đo máy: bìa 259×386 vs PDF
    #              FakeCover 226×496): set lại width/scale SAU ImageWidget:new
    #              (chống StretchingImageWidget ép 2:3) + FakeCover bỏ 7/8 +
    #              folder margin=0; khối thời tiết BOLD (measure + vẽ).
    # QSL9f (05/12): V3.0.36 = hộp bìa TỈ LỆ SÁCH 2:3 (user: 9 ô bằng nhau nhưng
    #              tỉ lệ theo PDF quá dài) — box 2:3 canh giữa ô, cả bìa thật/
    #              FakeCover/folder cùng outer; version.txt + git-rev ghép hậu
    #              tố deploy → install -r cũng bootstrap lại core (không cần gỡ).
    # QSL12 (05/12): V3.0.43 = lưới chấm TRÒN 5 lớp zic-zac (Ø8/6/4/2/1,
    #              gradient 0x77→0xBB, lệch +8px) + đồng bộ tròn cột trái/header.
    # QSL15 (05/12): V3.0.46 = LỌC THẬT 6 preset (Tất cả/Đang đọc/Chưa đọc/
    #              Đã xong/Yêu thích/Bộ sưu tập) qua BookList.getBookStatus +
    #              ReadCollection; keyword AND preset; tap dải lọc + dòng chọn
    #              đảo màu; preset lưu file riêng ngoài bundle (qsl_filter.lua).
    # QSL16 (05/12): V3.0.47 = Lịch mô-đun thay được: banner 7 kỳ quan line-art +
    #              Tháng/năm + hàng thứ + số ngày + ghi chú 3 đường (gõ/pen/nói) +
    #              nền tảng ctx.image/text_input/choice/pen.open + nút Đổi mô-đun.
    # QSL20k (07/12, chốt user: chấm MÉP PHẢI dải + ĐEN ĐẬM).
    # QSL20j (07/12): gáy xỏ kim — cột chấm Ø3 cách 6px giữa dải.
    # QSL20i = P2 (07/12, chốt user: góc TRÁI khung vuông — 2--rounded-covers
    #              chỉ bo TR/BR): gáy FULL chiều cao khung, bỏ thụt bo góc.
    # NOVLC (07/12, chốt user: cắt toàn bộ VLC khỏi ELITE — VLC chỉ còn ở FULL):
    # không stage vlcplayer.koplugin + tạo marker .lite (strip libvlc.so).
    # +1-01 dọn thư mục vlc sót (bootstrap không xoá file cũ).
    # PENMENU (07/12): lối vào "Chức năng bút" trong tab ▶ (viettrang_quick sau
    # tts_main, reader_menu_order; vị trí cũ more_tools giữ nguyên).
    # FGS (07/12, việc #3): tts_fgs.lua — foreground service giữ TTS đọc nền
    # (chỉ elite active, FULL/LITE no-op).
    # FOPS (07/12, việc #5): sb_util delete/rename/move/write_home + hook fileops
    # trong 2-05 (chỉ elite active qua bridge).
    # FIX (19/12): FIX-01 gate list-mode ns_spike_extras + FIX-02 viettrang_quick
    # ở FM + FIX-03 cụm ngoại ngữ chạm-đọc (ai_actions/ai_window/main/prompts)
    # + Piper en/zh vào ELITE + FIX-04 SVG rotate qua IconWidget.
    # FIX03tune (19/12): giữ vị trí cuộn khi reinit (virtual_line_num) + warmup Piper.
    VERSION="V3.0.78-elite-fix20261219b"
elif [ "$LITE" = "1" ]; then
    # LƯU Ý: marker PHẢI chứa "-lite-" (verify-lite detect nhánh qua chuỗi này)
    # E6a (03/12): V2.0.56 = syncbox list_entries/list_dir + ebooks_dir guard nil (FULL/LITE 0 đổi hành vi).
    # E6d (03/12): V2.0.57 = syncbox chống trùng sách theo md5 + summary "bỏ trùng".
    # P1 (04/12): V2.0.59 = TTS lazy-close (FULL/LITE 0 đổi hành vi ngoài TTS).
    # P1b (04/12): V2.0.60 = TTS giữ engine qua suspend 10' + log 3 đường.
    # PF (04/12): V2.0.61 = TTS prefetch trang kế sớm (còn 2 câu cuối) + warm text.
    # QSL1 (04/12): V2.0.62 = nền tảng ô mô-đun (như FULL).
    # QSL2 (04/12): V2.0.63 = màn xem Quản lý sách 2-11-qsl-view.lua.
    # QSL3 (04/12): V2.0.64 = "Quản lý sách" lên ĐẦU tab Chức năng
    #              (order file; LITE cắt VLC → fallback tab tools qua hint).
    # QSL4 (04/12): V2.0.65 = như FULL (hook chèn trước orig + verify trung thực).
    # QSL5 (04/12): V2.0.66 = như FULL: mục lên ĐẦU tab tools + màu Color8.
    # QSL6 (04/12): V2.0.67 = như FULL: mục ở ĐẦU submenu "Chế độ hiển thị".
    # QSL7 (04/12): V2.0.68 = như FULL: Đồng hồ + thời tiết, layout ngang, chấm đậm.
    # QSL7b (04/12): V2.0.69 = như FULL: vá scale chữ + đọc code HTTP.
    # QSL7c (04/12): V2.0.70 = như FULL: vá vẽ lại (dimen/invalidate/flush).
    # QSL8 (04/12): V2.0.71 = như FULL: thời tiết chi tiết + menu Cài đặt.
    # QSL8b (04/12): V2.0.72 = như FULL: vá crash đổi thành phố.
    # QSL9 (04/12): V2.0.73 = như FULL: 3 khối 1/3 + 9 sách (forward input) + font.
    # QSL9b (04/12): V2.0.74 = như FULL: vá setDirty + recalc lưới + footer.
    # QSL9c (04/12): V2.0.75 = như FULL: forward Event(Gesture) + font ngang 420px.
    # QSL9d (04/12): V2.0.76 = như FULL: ô lọc canh trái + thời tiết to hơn
    #              (tự hạ cỡ khỏi tràn) + bìa lưới crop_to_fit (9 ô đồng đều).
    # QSL9e (05/12): V2.0.77 = như FULL: 9 ô đồng kích thước (chống ép 2:3 +
    #              FakeCover 7/8 + folder margin) + thời tiết bold.
    # QSL9f (05/12): V2.0.78 = như FULL: hộp bìa tỉ lệ sách 2:3 canh giữa ô.
    # QSL12 (05/12): V2.0.85 = như FULL: lưới chấm tròn 5 lớp zic-zac.
    # QSL15 (05/12): V2.0.88 = như FULL: lọc thật 6 preset + keyword AND +
    #              tap dải lọc + preset lưu file riêng ngoài bundle.
    # QSL16 (05/12): như FULL.
    # QSL20k (07/12): chấm mép phải + đen đậm.
    # QSL20j (07/12): gáy xỏ kim.
    # QSL20i = P2 (07/12): như FULL (góc trái vuông + gáy full khung).
    # PENMENU (07/12): như FULL (viettrang_quick trong tab ▶).
    # FGS (07/12, việc #3): tts_fgs.lua (chỉ elite active, LITE no-op).
    # FOPS (07/12, việc #5): sb_util delete/rename/move/write_home (LITE no-op).
    # FIX (19/12): như FULL (FIX-01/02/03-parser+widget/04; LITE giữ cắt en/zh).
    # FIX03tune (19/12): như FULL (reinit giữ vị trí + TTS warmup).
    VERSION="V2.0.118-lite-fix20261219b"
else
    # E6a (03/12): V1.3.81 = syncbox list_entries/list_dir + ebooks_dir guard nil (FULL/LITE 0 đổi hành vi).
    # E6d (03/12): V1.3.82 = syncbox chống trùng sách theo md5 + summary "bỏ trùng".
    # P1 (04/12): V1.3.84 = TTS lazy-close (FULL/LITE 0 đổi hành vi ngoài TTS).
    # P1b (04/12): V1.3.85 = TTS giữ engine qua suspend 10' + log 3 đường.
    # PF (04/12): V1.3.86 = TTS prefetch trang kế sớm (còn 2 câu cuối) + warm text.
    # QSL1 (04/12): V1.3.87 = nền tảng ô mô-đun 2-10-qsl-panels.lua + panels/lich.
    # QSL2 (04/12): V1.3.88 = màn xem Quản lý sách 2-11-qsl-view.lua.
    # QSL3 (04/12): V1.3.89 = "Quản lý sách" lên ĐẦU tab Chức năng
    #              (filemanager_menu_order: qsl_quanly đứng đầu vlcplayer).
    # QSL4 (04/12): V1.3.90 = hook menu chèn TRƯỚC orig + verify trung thực.
    # QSL5 (04/12): V1.3.91 = như FULL: mục lên ĐẦU tab tools + màu Color8.
    # QSL6 (04/12): V1.3.92 = như FULL: mục ở ĐẦU submenu "Chế độ hiển thị".
    # QSL7 (04/12): V1.3.93 = như FULL: Đồng hồ + thời tiết, layout ngang, chấm đậm.
    # QSL7b (04/12): V1.3.94 = như FULL: vá scale chữ + đọc code HTTP.
    # QSL7c (04/12): V1.3.95 = như FULL: vá vẽ lại (dimen/invalidate/flush).
    # QSL8 (04/12): V1.3.96 = như FULL: thời tiết chi tiết + menu Cài đặt.
    # QSL8b (04/12): V1.3.97 = như FULL: vá crash đổi thành phố.
    # QSL9 (04/12): V1.3.98 = như FULL: 3 khối 1/3 + 9 sách (forward input) + font.
    # QSL9b (04/12): V1.3.99 = như FULL: vá setDirty + recalc lưới + footer.
    # QSL9c (04/12): V1.3.100 = như FULL: forward Event(Gesture) + font ngang 420px.
    # QSL9d (04/12): V1.3.101 = như FULL: ô lọc canh trái + thời tiết to hơn
    #              (tự hạ cỡ khỏi tràn) + bìa lưới crop_to_fit (9 ô đồng đều).
    # QSL9e (05/12): V1.3.102 = như FULL: 9 ô đồng kích thước + thời tiết bold.
    # QSL9f (05/12): V1.3.103 = như FULL: hộp bìa tỉ lệ sách 2:3 canh giữa ô.
    # QSL12 (05/12): V1.3.110 = như FULL: lưới chấm tròn 5 lớp zic-zac.
    # QSL15 (05/12): V1.3.113 = LỌC THẬT 6 preset (BookList + ReadCollection)
    #              + keyword AND + tap dải lọc (dòng chọn đảo màu) + qsl_filter.lua.
    # QSL16 (05/12): Lịch thay được + banner kỳ quan + ghi chú 3 đường.
    # QSL20k (07/12): chấm mép phải + đen đậm.
    # QSL20j (07/12): gáy xỏ kim.
    # QSL20i = P2 (07/12): góc TRÁI vuông (2--rounded-covers chỉ bo TR/BR) +
    #              gáy full khung mọi ô sách.
    # PENMENU (07/12): viettrang_quick trong tab ▶ (reader).
    # FGS (07/12, việc #3): tts_fgs.lua (chỉ elite active, FULL no-op).
    # FOPS (07/12, việc #5): sb_util delete/rename/move/write_home (FULL no-op).
    # FIX (19/12): FIX-01 gate list-mode ns_spike_extras + FIX-02 viettrang_quick
    # ở FM + FIX-03 cụm ngoại ngữ chạm-đọc + FIX-04 SVG rotate qua IconWidget.
    # FIX03tune (19/12): giữ vị trí cuộn khi reinit (virtual_line_num) + warmup Piper.
    VERSION="V1.3.143-fix20261219b"
fi

rm -rf "$STAGE"
mkdir -p "$STAGE/settings" "$STAGE/plugins/my_ai.koplugin" \
    "$STAGE/plugins/ambientsound.koplugin" "$STAGE/plugins/tts.koplugin" \
    "$STAGE/plugins/writenote.koplugin" "$STAGE/plugins/viettrang.koplugin" \
    "$STAGE/plugins/voiceinput.koplugin" "$STAGE/plugins/syncbox.koplugin"
# ELITE: KHÔNG stage VLC (user chốt cắt toàn bộ VLC khỏi ELITE 07/12 —
# VLC chỉ còn ở FULL). LITE cũng không có.
if [ "$LITE" != "1" ] && [ "$ELITE" != "1" ]; then
    mkdir -p "$STAGE/plugins/vlcplayer.koplugin"
fi

# Patches (18 — của dự án; KHÔNG có 2-98-debug của user)
cp -r patches/. "$STAGE/patches/"
# QSL1 (04/12): gói mô-đun TRONG bundle — panels/<id>/{manifest.lua,main.lua,assets/}.
# Mô-đun người dùng NGOÀI bundle (sandbox/datadir) không bump marker, không qua đây.
mkdir -p "$STAGE/panels"
cp -r panels/. "$STAGE/panels/"
# ELITE ONLY — E2b.3b: patch SAF tree home sách (2-05-elite-saf.lua).
# KHÔNG nằm trong patches/ (cp -r ở trên) → FULL/LITE KHÔNG có file này.
if [ "$ELITE" = "1" ]; then
    cp patches-elite/2-05-elite-saf.lua "$STAGE/patches/"
    # E6c: shortcut "AI Học Tập" trong menu "+" (đường vào thư mục chức năng
    # trong sandbox — người dùng không thấy khi duyệt thư viện sách).
    cp patches-elite/2-07-ai-study-menu.lua "$STAGE/patches/"
fi
# Fonts (7), Dict (8), Icons (9), Logo
cp -r fonts/. "$STAGE/fonts/"
mkdir -p "$STAGE/data"
cp -r data/dict "$STAGE/data/dict"   # chỉ dict loose — KHÔNG kèm en-vi.tar.gz
# Âm thanh ambient V2 (OGG — không stage file sinh tạm *.wav) + CREDITS (bắt buộc với CC-BY)
if ls data/ambient/*.ogg >/dev/null 2>&1; then
    mkdir -p "$STAGE/data/ambient"
    cp data/ambient/*.ogg "$STAGE/data/ambient/"
    [ -f data/ambient/CREDITS.md ] && cp data/ambient/CREDITS.md "$STAGE/data/ambient/"
    true
fi
# TTS V3/V3.1: ĐÓNG GÓI ĐẦY ĐỦ model Piper + espeak-ng-data (bản xuất phải
# chạy được TRÊN MÁY MỚI mà KHÔNG cần push — chốt của chủ dự án 2026-11-12;
# fetch-tts.py vẫn giữ như phương án cài qua mạng).
mkdir -p "$STAGE/data/tts"
cp data/tts/CREDITS.md "$STAGE/data/tts/CREDITS.md"
if [ "$CUT" = "1" ]; then
    # LITE: chỉ model vi csa (1 file 74MB đa giọng) + espeak-ng-data (bắt buộc).
    # BỎ: vi/vais1000 (fallback cũ 61MB) · en (75MB) · zh (63MB).
    cp -r data/tts/vi "$STAGE/data/tts/"
    rm -f "$STAGE/data/tts/vi/vi_VN-vais1000-medium.onnx" \
          "$STAGE/data/tts/vi/vi_VN-vais1000-medium.onnx.json"
elif [ "$ELITE" = "1" ]; then
    # ELITE (FIX-03 19/12): vi csa (bỏ vais1000 như LITE) + en + zh để cụm
    # ngoại ngữ chạm-đọc bằng Piper offline (không phụ thuộc system TTS máy).
    # Vẫn giữ marker .lite bên dưới (strip VLC khỏi APK ELITE).
    cp -r data/tts/vi data/tts/en data/tts/zh "$STAGE/data/tts/"
    rm -f "$STAGE/data/tts/vi/vi_VN-vais1000-medium.onnx" \
          "$STAGE/data/tts/vi/vi_VN-vais1000-medium.onnx.json"
else
    cp -r data/tts/vi data/tts/en data/tts/zh "$STAGE/data/tts/"
fi
mkdir -p "$STAGE/data/tts/espeak-ng-data"
cp -r data/tts/espeak-ng-data/. "$STAGE/data/tts/espeak-ng-data/"
# SAFETY: tuyệt đối không mang file .wav sinh tạm vào bundle
if find "$STAGE/data/tts" -name "*.wav" | grep -q .; then
    echo "SAFETY FAIL: có file .wav trong data/tts bundle"; exit 1
fi
if [ "$CUT" = "1" ]; then
    echo "SAFETY_OK (LITE: model vi csa + espeak đóng gói, không wav)"
elif [ "$ELITE" = "1" ]; then
    echo "SAFETY_OK (ELITE: model vi csa + en + zh + espeak đóng gói, không wav, không vais1000)"
else
    echo "SAFETY_OK (data/tts: model vi/en/zh + espeak đóng gói, không wav)"
fi
cp -r icons/. "$STAGE/icons/"
cp logo.png "$STAGE/logo.png"
# Settings: default máy mới + menu order (tab Chức năng) + FTP config
cp settings.reader.lua "$STAGE/settings.reader.lua"
cp settings/cloudstorage.lua settings/filemanager_menu_order.lua settings/reader_menu_order.lua "$STAGE/settings/"
# Plugins: my_ai theo DANH SÁCH TƯỜNG MINH (bỏ settings.lua + prompts_user.lua)
# ai_actions/ai_window = cửa sổ kết quả AI (flashcard đã gỡ 2026-11-13)
for f in _meta.lua main.lua ai.lua ai_config.lua ai_prompts.lua ai_user_prompts.lua \
         ai_actions.lua ai_window.lua settings.lua.example; do
    cp "plugins/my_ai.koplugin/$f" "$STAGE/plugins/my_ai.koplugin/"
done
if [ "$LITE" != "1" ] && [ "$ELITE" != "1" ]; then
    cp plugins/vlcplayer.koplugin/_meta.lua plugins/vlcplayer.koplugin/main.lua "$STAGE/plugins/vlcplayer.koplugin/"
fi
cp plugins/ambientsound.koplugin/_meta.lua plugins/ambientsound.koplugin/main.lua \
   plugins/ambientsound.koplugin/jniplayer.lua "$STAGE/plugins/ambientsound.koplugin/"
# TTS V3 — plugin đọc văn bản (code thuần Lua; .so sherpa/shim vào APK qua
# make/android.mk từ deploy/native/<abi>/, model Piper trong data/tts/)
for f in _meta.lua main.lua tts_sm.lua tts_text.lua tts_android.lua tts_piper.lua tts_fgs.lua; do
    cp "plugins/tts.koplugin/$f" "$STAGE/plugins/tts.koplugin/"
done
# Plugin Viết (M1 chữ + M2 canvas) — code thuần, KHÔNG có file user-data
# (settings/notes của người dùng nằm ngoài bundle — xem HANDOVER/plan §3)
for f in _meta.lua main.lua note_actions.lua note_hook.lua strokes.lua draw_store.lua \
         stylus.lua canvas.lua save_actions.lua; do
    cp "plugins/writenote.koplugin/$f" "$STAGE/plugins/writenote.koplugin/"
done
# Plugin "Viết trên trang" (P3 smoothing + Q3 taper — M4 đưa vào APK, duyệt 2026-11-17).
# Nguồn ngoài deploy/ → path tương đối sau khi cd về deploy(). DANH SÁCH TƯỜNG MINH
# (8 file lua — KHÔNG cp -r: README/probe/verify không vào bundle).
for f in _meta.lua main.lua mode.lua pagestore.lua inputadapter.lua viewlayer.lua \
         smoothing.lua taper.lua; do
    cp "../proto-viettrang/viettrang.koplugin/$f" "$STAGE/plugins/viettrang.koplugin/"
done
# Plugin nhập giọng nói (voiceinput — plan koreader-voice-input-viet §2.5).
# CHỈ .lua tường minh (README/verify không vào bundle).
for f in _meta.lua main.lua record.lua asr.lua; do
    cp "plugins/voiceinput.koplugin/$f" "$STAGE/plugins/voiceinput.koplugin/"
done
# Plugin đồng bộ dữ liệu (syncbox — plan koreader-syncbox-uuid).
# KHÔNG stage server (deploy/syncbox-worker) — chỉ code Lua.
for f in _meta.lua main.lua api.lua scan.lua merge.lua ui.lua sb_util.lua; do
    cp "plugins/syncbox.koplugin/$f" "$STAGE/plugins/syncbox.koplugin/"
done
# Model STT offline (zipformer-vi-30M-int8 ~32MB — cả 2 nhánh FULL/LITE,
# fetch qua tools/fetch-asr.py). KHÔNG stage test_wavs (fetch đã loại).
mkdir -p "$STAGE/data/asr"
cp data/asr/encoder.int8.onnx data/asr/decoder.onnx data/asr/joiner.int8.onnx \
   data/asr/tokens.txt data/asr/CREDITS.md "$STAGE/data/asr/"
if find "$STAGE/data/asr" -name "*.wav" | grep -q .; then
    echo "SAFETY FAIL: có file .wav trong data/asr bundle"; exit 1
fi
echo "SAFETY_OK (asr: 4 file model + CREDITS, không wav)"
# SAFETY: plugin viết stage phải CHỈ là file .lua (không data/JSON nét vẽ)
if find "$STAGE/plugins/viettrang.koplugin" ! -name "*.lua" -type f | grep -q .; then
    echo "ERROR: viettrang stage có file không phải .lua!" >&2
    exit 1
fi
echo "SAFETY_OK (viettrang: 8 file .lua, không user-data)"

# Marker ".lite" → make/android.mk tự thêm -Plite=true cho Gradle
# (build.gradle loại libvlc.so). Stage luôn rm -rf trước → không rò sang nhánh full.
# ELITE: CÓ tạo .lite (đã cắt plugin VLC 07/12 → strip libvlc như LITE).
if [ "$LITE" = "1" ] || [ "$ELITE" = "1" ]; then
    touch "$STAGE/.lite"
fi
echo "$VERSION" > "$STAGE/deploy-version.txt"

echo "STAGED → $STAGE"
if [ "$ELITE" = "1" ]; then
    echo "mode:   ELITE"
elif [ "$LITE" = "1" ]; then
    echo "mode:   LITE"
else
    echo "mode:   FULL"
fi
echo "version: $VERSION"
echo "files:   $(find "$STAGE" -type f | wc -l)"
# Kiểm an toàn: không được có file user-data
if find "$STAGE" -name "settings.lua" -o -name "prompts_user.lua" | grep -q .; then
    echo "ERROR: bundle chứa file user-data!" >&2
    exit 1
fi
echo "SAFETY_OK (không có settings.lua/prompts_user.lua)"
# Âm thanh: chỉ stage OGG (WAV là file sinh tạm, ~10× to hơn)
if find "$STAGE" -name "*.wav" | grep -q .; then
    echo "ERROR: bundle chứa file WAV sinh tạm!" >&2
    exit 1
fi
echo "SAFETY_OK (chỉ có OGG trong data/ambient)"
