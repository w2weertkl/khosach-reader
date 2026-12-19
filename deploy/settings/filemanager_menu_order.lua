-- Override thứ tự menu FileManager — thêm tab "Chức năng" (VLC) + mục QSL.
-- Đặt tại: <settings>/filemanager_menu_order.lua (bundle: settings/…)
-- Merge đè lên frontend/ui/elements/filemanager_menu_order.lua
-- (xem MenuSorter:readMSSettings + mergeAndSort).
-- GIỮ NGUYÊN thứ tự tab mặc định, chỉ thêm "vlcplayer" vào cuối.
--
-- QSL5 (04/12): "Quản lý sách" chuyển sang ĐẦU tab `tools` (tab thứ 3, luôn
-- hiện). Tab `vlcplayer` bị TouchMenuBar đẩy sát mép phải (chỗ trông như nút ▶)
-- nên người dùng không tìm thấy — đã xác nhận trên Tab8C.
-- LƯU Ý: một item CHỈ được nằm trong MỘT nhóm order: MenuSorter duyệt
-- `pairs(order)` (thứ tự không xác định) → nằm 2 nơi là tab đích ngẫu nhiên.
local order = {
    ["KOMenu:menu_buttons"] = {
        "filemanager_settings",
        "setting",
        "tools",
        "search",
        "reader",
        "plus_menu",
        "main",
        "vlcplayer", -- tab Chức năng (VLC) — do plugin vlcplayer đăng ký
    },
    -- GIỮ ĐÚNG danh sách frontend + chèn qsl_quanly ở ĐẦU (order thay cả mảng).
    tools = {
        "qsl_quanly",         -- Quản lý sách (QSL: Lịch + ô mô-đun) — hàng đầu tab
        "read_timer",
        "calibre",
        "exporter",
        "statistics",
        "cloudstorage",
        "move_to_archive",
        "wallabag",
        "news_downloader",
        "text_editor",
        "profiles",
        "qrclipboard",
        "----------------------------",
        "more_tools",
    },
    vlcplayer = {
        -- QSL KHÔNG còn ở đây (xem đầu file) — chỉ giữ các mục VLC/tiện ích.
        "vlcplayer_live",   -- Xem live (mặc định) — link đã test V1
        "vlcplayer_pick",   -- Chọn file để phát…
        "vlcplayer_stream", -- Phát stream URL…
        "ambient_main",     -- ♪ Âm thanh (V2: ambient/mixer)
        "ambient_timer",    -- Hẹn giờ ngủ (V2)
        "tts_main",         -- 🔊 Đọc văn bản (TTS — V3)
        "viettrang_quick",  -- ✒ Chức năng bút (FIX-02 19/12: giống reader, thấy ở thư viện)
        "syncbox",          -- 📤 Đồng bộ (SYNC: Gửi/Nhận)
        "qsl_them",         -- ➕ Thêm (QSL17: bật/tắt tính năng ô 3 — radio module small)
        "----------------------------",
        "vlcplayer_help",   -- Hướng dẫn
    },
}
return order
