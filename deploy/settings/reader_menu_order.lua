-- Override thứ tự menu Reader — thêm tab "Chức năng" (VLC).
-- Đặt tại: /sdcard/koreader/settings/reader_menu_order.lua
-- Merge đè lên frontend/ui/elements/reader_menu_order.lua.
local order = {
    ["KOMenu:menu_buttons"] = {
        "navi",
        "typeset",
        "setting",
        "tools",
        "search",
        "filemanager",
        "main",
        "vlcplayer", -- tab Chức năng (VLC) — do plugin vlcplayer đăng ký
    },
    vlcplayer = {
        "vlcplayer_live",   -- Xem live (mặc định) — link đã test V1
        "vlcplayer_pick",   -- Chọn file để phát…
        "vlcplayer_stream", -- Phát stream URL…
        "ambient_main",     -- ♪ Âm thanh (V2: ambient/mixer)
        "ambient_timer",    -- Hẹn giờ ngủ (V2)
        "tts_main",         -- 🔊 Đọc văn bản (TTS — V3)
        "viettrang_quick",  -- ✒ Chức năng bút (07/12: lối vào thứ 2, sau TTS)
        "syncbox",          -- 📤 Đồng bộ (SYNC: Gửi/Nhận)
        "----------------------------",
        "vlcplayer_help",   -- Hướng dẫn
    },
}
return order
