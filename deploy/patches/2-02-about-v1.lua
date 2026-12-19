--[[
    Thông tin chung (About) phiên bản V1 — thay callback About bằng ABOUT_V1
    (ngắn gọn + dòng LIÊN HỆ: liên hệ báo lỗi / thêm tính năng).

    Vì KHÔNG sửa core được (frontend nằm trong APK — CWD app private, không push):
    thay callback lúc RUNTIME. Bọc **MenuSorter.mergeAndSort** — không bọc
    setUpdateItemTable như bản cũ:
    - setUpdateItemTable: MenuSorter:sort XÓA item khỏi menu_items sau khi xếp
      (`item_table[id] = nil` — "remove reference … so it won't show up as
      orphaned") → wrap SAU orig luôn thấy menu_items.about = nil (bug thật
      2026-11-17: About không đổi + log about=false).
    - mergeAndSort: chạy NGAY TRƯỚC lúc sort, item_table.about vẫn còn → capture
      ref, orig() xong → tìm lại ref (sort giữ nguyên reference, KHÔNG copy) trong
      cây kết quả bằng so sánh identity → thay callback.

    Nguồn text gốc (chỉ tham khảo — trong APK, không sửa được):
    - koreader/frontend/ui/elements/common_info_menu_table.lua:132 (Anh)
    - koreader/l10n/vi/koreader.po:13042 (dịch Việt: "Được cấp phép theo Affero GPL v3…")

    Bẫy đã biết: global "_" KHÔNG tồn tại → phải local _ = require("gettext").
    Patch dofile mỗi lần mở menu About? KHÔNG — patch chạy 1 lần lúc boot
    (wrap method vĩnh viễn đến khi restart).
]]

local logger = require("logger")
local _ = require("gettext") -- global "_" không tồn tại — phải require (tránh lỗi như 2-00)

local ABOUT_V1 = _([[KHO SÁCH — KOReader V1
Giấy phép: Affero GPL v3

LIÊN HỆ
Liên hệ báo lỗi hoặc cần thêm tính năng: https://koreader.mdsboox.shop — email: w2weertkl@gmail.com

TÍNH NĂNG
Splash · Tiếng Việt · Font · Từ điển · AI Gemini · VLC · FTP kho sách]])

local ok, err = pcall(function()
    local InfoMessage = require("ui/widget/infomessage")
    local UIManager = require("ui/uimanager")
    local MenuSorter = require("ui/menusorter")

    local origMerge = MenuSorter.mergeAndSort
    MenuSorter.mergeAndSort = function(self, prefix, item_table, order)
        local ref = item_table and item_table.about
        local result = origMerge(self, prefix, item_table, order)
        local replaced = false
        if ref and type(result) == "table" then
            local function walk(t, depth)
                if replaced or type(t) ~= "table" or depth > 12 then return end
                if t == ref then
                    t.keep_menu_open = true
                    t.callback = function()
                        UIManager:show(InfoMessage:new{
                            text = ABOUT_V1,
                            icon = "koreader",
                        })
                    end
                    replaced = true
                    return
                end
                for _, v in pairs(t) do
                    if type(v) == "table" then
                        walk(v, depth + 1)
                    end
                    if replaced then return end
                end
            end
            walk(result, 0)
        end
        logger.info("about-v1: mergeAndSort prefix=" .. tostring(prefix)
            .. " ref=" .. tostring(ref ~= nil)
            .. " replaced=" .. tostring(replaced))
        return result
    end
    logger.info("about-v1: MenuSorter.mergeAndSort đã bọc")
end)

if not ok then
    logger.warn("about-v1 failed:", err)
end
