-- Cài đặt mặc định cho bản KOReader thương hiệu.
-- Cài tại: /sdcard/koreader/settings.reader.lua
-- KOReader đọc file này bằng dofile() nên phải return một table.
--
-- ⚠️ CHỈ DÙNG CHO MÁY CHƯA CÓ settings.reader.lua.
--    Máy đã có settings thật (hàng nghìn byte) → PHẢI MERGE key vào file cũ,
--    TUYỆT ĐỐI không push file này đè lên (sẽ mất toàn bộ cấu hình người dùng).
--    Backup trên máy: settings.reader.lua.bak-20261107
return {
    language = "vi",        -- mặc định tiếng Việt
    system_fonts = true,    -- cho phép quét font ngoài (/sdcard/koreader/fonts)
    plugins_disable_external = false, -- V1: plugin ngoài (my_ai, vlcplayer) LUÔN bật
}
