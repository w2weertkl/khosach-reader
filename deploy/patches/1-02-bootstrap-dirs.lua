--[[ E5.5 — dựng sẵn skeleton thư mục nội bộ sau khi cài.
Chỉ tạo thư mục rỗng nếu thiếu; lỗi ghi → log warn, KHÔNG làm chết app.
Không đụng books-inbox, không tạo thư mục trong thư viện sách. ]]

local logger = require("logger")
local lfs = require("libs/libkoreader-lfs")
local util = require("util")
local DataStorage = require("datastorage")

local ok, err = pcall(function()
    local base = DataStorage:getDataDir()
    local dirs = {
        "ai-notes",
        "notes",
        "pagestrokes",
        "syncbox",
        "syncbox/tmp",
        "syncbox/pending",
    }
    for _i = 1, #dirs do
        local p = base .. "/" .. dirs[_i]
        if lfs.attributes(p, "mode") ~= "directory" then
            local made = util.makePath(p)
            if not made and lfs.attributes(p, "mode") ~= "directory" then
                logger.warn("E5.5 bootstrap: không tạo được " .. p)
            end
        end
    end
    logger.info("E5.5 bootstrap: skeleton OK @ " .. base)
end)

if not ok then
    logger.warn("E5.5 bootstrap FAILED:", err)
end
