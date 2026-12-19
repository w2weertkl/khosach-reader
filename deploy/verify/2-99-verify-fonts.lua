--[[--
    PATCH TẠM để Verify mục #4 (font): buộc KOReader quét danh sách font
    và in ra logcat những font khớp với bộ của dự án.
    SAU KHI VERIFY XONG → XOÁ FILE NÀY.
--]]--
local logger = require("logger")
local ok, FontList = pcall(require, "fontlist")
if not ok or not FontList then
    logger.warn("VERIFY_FONTS: cannot require fontlist")
    return
end

local list = FontList:getFontList() or {}
local hits = {}
for _, path in ipairs(list) do
    local low = path:lower()
    if low:find("bevietnam", 1, true) or low:find("bokerlam", 1, true) then
        table.insert(hits, path)
    end
end
logger.info("VERIFY_FONTS total=", #list, " hits=", #hits)
for _, p in ipairs(hits) do
    logger.info("VERIFY_FONT: ", p)
end
