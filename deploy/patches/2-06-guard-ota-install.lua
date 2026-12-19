--[[
E5.4 — chặn hộp thoại "Update is ready. Install it now?" khi OTA không bật.

Bối cảnh: EventReceiver (exported) forward ACTION_DOWNLOAD_COMPLETE thành event 110;
frontend/device/android/device.lua đặt android.ota.isPending rồi gọi Device:install().
Elite không có in-app update nhưng handler không kiểm tra hasOTAUpdates() → broadcast
download của app khác (hoặc am broadcast) bật hộp thoại cài đặt giả.

Guard này chỉ cho install khi:
  - Device:hasOTAUpdates() == true (bản có OTA thật), hoặc
  - android.ota.isRunning == true (đang tải APK OTA do app khởi tạo).
Ngược lại: bỏ qua (chỉ log debug).

Load order: file "2-06-..." chạy trước "2-no-ota.lua" (2-0 < 2-n) — nhưng
hasOTAUpdates() được đọc tại runtime nên vẫn thấy giá trị false do 2-no-ota set.
]]

local logger = require("logger")
local Device = require("device")

if Device and Device.install and not Device._v1_ota_guard then
    Device._v1_ota_guard = true
    local orig_install = Device.install
    Device.install = function(self, ...)
        local has_ota = false
        local ok_dev, val = pcall(function() return self:hasOTAUpdates() end)
        if ok_dev then has_ota = val and true or false end

        local running = false
        local ok_a, android = pcall(require, "android")
        if ok_a and android and android.ota then
            running = android.ota.isRunning and true or false
        end

        if not (has_ota or running) then
            logger.dbg("ota-guard: ignore install (OTA off)")
            return
        end
        return orig_install(self, ...)
    end
end
