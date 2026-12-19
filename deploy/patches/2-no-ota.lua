--[[
Tắt kiểm tra/cập nhật OTA của KOReader.
APK tự ký sẽ lệch chữ ký với OTA chính thức → chặn hoàn toàn.
- Device.hasOTAUpdates = false → common_info_menu_table không tạo mục Update.
- OTAManager.fetchAndProcessUpdate = no-op → chặn nếu bị gọi từ nơi khác.
]]

local Device = require("device")
Device.hasOTAUpdates = function()
    return false
end

local ok, OTAManager = pcall(require, "ui/otamanager")
if ok and OTAManager then
    OTAManager.fetchAndProcessUpdate = function() end
    OTAManager.checkUpdate = function()
        return -1
    end
end
