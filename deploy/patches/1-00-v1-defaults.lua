--[[--
    V1 — ÉP mặc định cài đặt NGAY LẦN BOOT ĐẦU (kể cả máy đã có settings cũ).

    Chạy ở priority "1" (early) — TRƯỚC khi G_reader_settings mở file
    (reader.lua: open ~dòng 37, changeLang ~dòng 58) → sửa TRỰC TIẾP file
    settings.reader.lua thì lần boot NÀY đã có hiệu lực:
      - language = "vi"                  (mặc định tiếng Việt)
      - system_fonts = true              (font ngoài /sdcard/koreader/fonts)
      - plugins_disable_external = false (plugin ngoài LUÔN bật — V1 "fix luôn")
      - android_screen_timeout = -1      ("Giữ màn hình bật" = AKEEP_SCREEN_ON_ENABLED
                                          — device.lua boot apply; menu Bánh xe >
                                          Màn hình > Thời gian chờ màn hình luôn bật)

    Idempotent: key đã đúng → không đổi; key thiếu → chèn sau "return {".
    File chưa tồn tại → tạo minimal (bundle thường đã copy trước, đây là phòng hờ).

    ⚠️ Chính sách V1: 3 key này bị ÉP MỖI LẦN boot (cài đặt là dùng được;
    nếu sau này cần cho phép tắt plugin ngoài → phải sửa patch này).
]]

local logger = require("logger")

local SETTINGS_PATH
do
    local ok, DataStorage = pcall(require, "datastorage")
    if ok and DataStorage then
        SETTINGS_PATH = DataStorage:getDataDir() .. "/settings.reader.lua"
    end
end

if not SETTINGS_PATH then
    logger.warn("v1-defaults: cannot resolve settings path")
    return
end

-- is_string=true → giá trị trong ngoặc kép; false → boolean/số
-- LƯU Ý: Lua patterns KHÔNG có "|" (alternation) → tách nhánh rõ ràng.
-- pat_val cho giá trị thô: [%w%-]+ — chấp nhận chữ (true/false) VÀ số/âm
-- (android_screen_timeout = -1) — "%a+" cũ KHÔNG khớp "-1" → chèn trùng key.
local function ensure_key(content, key, is_string, value)
    local qkey = '%["' .. key .. '"%]'
    local pat_val = is_string and '"[^"]*"' or '[%w%-]+'
    -- 形式 ["key"] = ...
    local pat_quoted = qkey .. '%s*=%s*' .. pat_val
    if content:find(pat_quoted) then
        local rep = is_string and ('["' .. key .. '"] = "' .. value .. '"')
            or ('["' .. key .. '"] = ' .. tostring(value))
        return (content:gsub(pat_quoted, rep, 1))
    end
    -- 形式 key = ... — bắt buộc có dấu phân cách trước
    -- (đầu dòng/'{'/','/whitespace) để không khớp nhầm chuỗi chứa key
    local pat_bare = '([%s,{])' .. key .. '%s*=%s*' .. pat_val
    if content:find(pat_bare) then
        local rep = is_string and (key .. ' = "' .. value .. '"')
            or (key .. ' = ' .. tostring(value))
        return (content:gsub(pat_bare, '%1' .. rep, 1))
    end
    -- Thiếu key → chèn sau "return {"
    local insert = is_string and (key .. ' = "' .. value .. '",')
        or (key .. ' = ' .. tostring(value) .. ',')
    if content:find("return%s*{") then
        return (content:gsub("return%s*{", "return {\n    " .. insert, 1))
    end
    return content
end

local file = io.open(SETTINGS_PATH, "rb")
local content
if file then
    content = file:read("*a")
    file:close()
else
    content = "return {\n}\n"
end

local changed = false
local report = {}
local targets = {
    { key = "language",                 is_string = true,  value = "vi" },
    { key = "system_fonts",             is_string = false, value = true },
    { key = "plugins_disable_external", is_string = false, value = false },
    -- "Giữ màn hình bật" (gap-fix: màn hình tự tắt → suspend/kill TTS trên
    -- máy Android) — -1 = AKEEP_SCREEN_ON_ENABLED (android.lua:544)
    { key = "android_screen_timeout",   is_string = false, value = -1 },
}
for _, t in ipairs(targets) do
    local before = content
    local ok, c = pcall(ensure_key, content, t.key, t.is_string, t.value)
    if ok then
        content = c
        if content ~= before then
            changed = true
            table.insert(report, t.key .. "=forced")
        end
    else
        logger.warn("v1-defaults: ensure_key failed for", t.key, tostring(c))
    end
end

if changed then
    local out = io.open(SETTINGS_PATH, "wb")
    if out then
        out:write(content)
        out:close()
        logger.info("v1-defaults: settings updated:", table.concat(report, ", "))
    else
        logger.warn("v1-defaults: cannot write", SETTINGS_PATH)
    end
end
