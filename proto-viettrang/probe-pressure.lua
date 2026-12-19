--[[--
probe-pressure.lua — CÔNG CỤ ĐO TẠM (khảo sát Q3 — plan P3 §1.3). KHÔNG phải plugin.

Mục đích: trả lời "bút Tab8C có báo pressure thật qua MotionEvent không?" mà KHÔNG
sửa core / KHÔNG build APK.

Cơ chế (v2 — 2026-11-16, sau khi đo: namespace ffi.load KHÔNG cho gán field
"missing declaration for symbol" nên KHÔNG thể bọc android.lib.X trực tiếp):
  module `ffi/input_android` export bảng `input` với `input.waitForEvent` (function);
  `motionEventHandler` là local function của chunk module → là UPVALUE của waitForEvent.
  Probe: debug.getupvalue tìm "motionEventHandler" → debug.setupvalue thay bằng wrapper
  gọi GỐC (hành vi y hệt) + đọc trực tiếp android.lib.AMotionEvent_getPressure/
  getTouchMajor/getToolType (đọc symbol qua __index — declaration đã có, KHÔNG gán) →
  log VT_PROBE cho stylus/eraser, throttle 1/8 event. Nếu mất upvalue (sửa core) →
  probe abort có log, không đụng gì.

Cách dùng (đã được chủ dự án đồng ý — plan P3 §1.3 / STATE (29)):
  adb push proto-viettrang/probe-pressure.lua /sdcard/koreader/patches/2-99-pressure-probe.lua
  → restart KOReader → vẽ bút 3 nét MẠNH + 3 nét NHẸ →
  adb shell grep -a VT_PROBE /sdcard/keep.log | tail -40
  → XOÁ NGAY: adb shell rm /sdcard/koreader/patches/2-99-pressure-probe.lua

Đọc kết quả: pressure thay đổi theo lực (vd 0.05→0.90) = CÓ data thật (Q3 pressure khả
thi — cần 2 sửa core nhỏ + build APK, duyệt riêng). Pressure hằng số (thường 1.0) =
không có data lực → Q3 speed-taper (slot.timev) hoặc bỏ. Bằng chứng bổ trợ tầng kernel:
`getevent -lt` trên event3 (Wacom ABS_PRESSURE 0–4095 — ĐÃ THẤY sẵn, xem ADB-TEST).

An toàn: pcall từng bước, mọi abort đều log `VT_PROBE abort: <lý do>`; không sửa file
code; chỉ log giá trị cảm biến (tool/pressure/touch_major) — KHÔNG tọa độ/nội dung.
KHÔNG đưa file này vào deploy/patches hay APK. Đo xong phải xoá khỏi máy.
--]]

local function say(level, s)
    local m = "VT_PROBE " .. s
    local ok, logger = pcall(require, "logger")
    if ok and logger and logger[level] then logger[level](m) end
end
local function why(s) say("warn", "abort: " .. tostring(s)) end

local ok_ia, input = pcall(require, "ffi/input_android")
if not ok_ia or type(input) ~= "table" or type(input.waitForEvent) ~= "function" then
    why("no-input-android:" .. tostring(input))
    return
end

-- 1) tìm upvalue motionEventHandler trên input.waitForEvent
local orig_wait = input.waitForEvent
local mh_idx, orig_mh
for i = 1, 30 do
    local name, value = debug.getupvalue(orig_wait, i)
    if not name then break end
    if name == "motionEventHandler" then
        mh_idx, orig_mh = i, value
        break
    end
end
if not mh_idx then
    local names = {}
    for i = 1, 30 do
        local name = debug.getupvalue(orig_wait, i)
        if not name then break end
        names[#names + 1] = name
    end
    why("upvalue-motionEventHandler-not-found; waitForEvent upvalues=" .. table.concat(names, ","))
    return
end

-- 2) symbol đọc được? (đọc qua __index — không gán)
local ok_syms, get_pressure, get_touch_major, get_tool_type, get_action, get_pointer_count =
    pcall(function()
        local lib = require("android").lib
        return lib.AMotionEvent_getPressure,
               lib.AMotionEvent_getTouchMajor,
               lib.AMotionEvent_getToolType,
               lib.AMotionEvent_getAction,
               lib.AMotionEvent_getPointerCount
    end)
if not ok_syms or not get_pressure or not get_tool_type or not get_action then
    why("missing-syms:" .. tostring(get_pressure) .. "/" .. tostring(get_tool_type))
    return
end

local ACTION_MASK, ACTION_DOWN, ACTION_UP, ACTION_MOVE = 0xFF, 0, 1, 2
local TOOL_STYLUS, TOOL_ERASER = 2, 4 -- AMOTION_EVENT_TOOL_TYPE_*
local n = 0

-- 3) wrapper: đọc cảm biến TRƯỚC, rồi gọi handler gốc nguyên vẹn
local function wrapped_mh(ev)
    n = n + 1
    if n % 8 == 1 then -- throttle: keep.log xoay nhanh khi vẽ (ADB-TEST V3.7 mục 5)
        local ok, err = pcall(function()
            local action = get_action(ev) % 256 -- AMOTION_EVENT_ACTION_MASK = 0xFF (không cần lib bit)
            if action == ACTION_DOWN or action == ACTION_UP or action == ACTION_MOVE then
                local cnt = tonumber(get_pointer_count(ev)) or 1
                -- đọc mọi pointer nhưng CHỈ log stylus/eraser (ngón tay không cần)
                for i = 0, cnt - 1 do
                    local tool = get_tool_type(ev, i)
                    if tool == TOOL_STYLUS or tool == TOOL_ERASER then
                        local p = get_pressure(ev, i)
                        local tm = get_touch_major and get_touch_major(ev, i) or -1
                        say("info", string.format("act=%d tool=%d pressure=%.4f touch_major=%.2f",
                            action, tool, p, tm))
                        break -- 1 pointer stylus là đủ cho đo
                    end
                end
            end
        end)
        if not ok then why("read-sensor:" .. tostring(err)) end
    end
    return orig_mh(ev) -- hành vi bridge GỐC giữ nguyên (lỗi gốc cũng ném y như cũ)
end

local ok_set = pcall(debug.setupvalue, orig_wait, mh_idx, wrapped_mh)
if ok_set then
    say("info", "armed v2 (upvalue hook) — vẽ bút 3 nét mạnh + 3 nét nhẹ, xoá patch sau đo")
else
    why("setupvalue-failed")
end
