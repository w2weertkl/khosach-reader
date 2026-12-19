--[[--
    PATCH TẠM để Verify mục #5 (từ điển): mô phỏng đúng cách KOReader phát hiện
    từ điển (ReaderDictionary:init → quét .ifo có bookname=) và in ra logcat.
    SAU KHI VERIFY XONG → XOÁ FILE NÀY.
--]]--
local logger = require("logger")
local DataStorage = require("datastorage")
local lfs = require("libs/libkoreader-lfs")

local dir = DataStorage:getDataDir() .. "/data/dict"
local found = 0

local ok, iter, dir_obj = pcall(lfs.dir, dir)
if not ok then
    logger.warn("VERIFY_DICT: cannot open dir ", dir, " -> ", tostring(iter))
    return
end

for name in iter, dir_obj do
    if name:match("%.ifo$") then
        local full = dir .. "/" .. name
        local f = io.open(full, "r")
        if f then
            local content = f:read("*all")
            f:close()
            local bookname = content:match("\nbookname=(.-)\r?\n")
            local wordcount = content:match("\nwordcount=(.-)\r?\n")
            if bookname then
                found = found + 1
                logger.info("VERIFY_DICT: bookname=", bookname, " words=", wordcount or "?", " file=", full)
            else
                logger.warn("VERIFY_DICT: no bookname= in ", full)
            end
        end
    end
end
logger.info("VERIFY_DICT total=", found, " dir=", dir)
