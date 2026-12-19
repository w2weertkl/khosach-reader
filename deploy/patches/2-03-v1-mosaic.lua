--[[--
    V1 — ÉP hiển thị mặc định: MOSAIC WITH COVER IMAGES (mosaic_image).

    Chạy priority "2" (late, sau UIManager, TRƯỚC khi plugins load) —
    coverbrowser (builtin) chưa được load lúc này nên phải require thủ công
    bằng đường dẫn (package.path thêm thư mục plugin) rồi gọi thẳng
    BookInfoManager (module, chưa cần instance của coverbrowser).

    Ép cả3 view: filemanager / history / history start_with=history /
    collection — theo chính sách V1 "cài đặt là dùng được".
    (Nếu máy đã có display_mode khác → bị ghi đè = chủ đích.)
]]

local logger = require("logger")

local ok, err = pcall(function()
    package.path = "plugins/coverbrowser.koplugin/?.lua;" .. package.path
    local BookInfoManager = require("bookinfomanager")
    BookInfoManager:init() -- set db_location + mở settings cache
    BookInfoManager:saveSetting("filemanager_display_mode", "mosaic_image")
    BookInfoManager:saveSetting("history_display_mode", "mosaic_image")
    BookInfoManager:saveSetting("collection_display_mode", "mosaic_image")
    logger.info("v1-mosaic: display mode = mosaic_image (filemanager/history/collection)")
end)

if not ok then
    logger.warn("v1-mosaic failed:", err)
end
