--[[--
main.lua — plugin "Nhập giọng nói" (voiceinput): bấm 🎤 → ghi âm tiếng Việt
→ VAD tự dừng khi im lặng → nhận dạng offline (sherpa-onnx) → chèn chữ vào
ô nhập đang mở (hỏi AI / hỏi tiếp / Edit note / mọi InputDialog) — không có
ô nào → clipboard.

2 đường bấm (plan §2.3):
  A. NÚT TRANG (kiểu nút bút): view module vẽ mép phải + touch zone `tap`
     fullscreen (hit-test rect; trả false ngoài rect → tap lọt xuống đọc sách).
     Chỉ chạy khi ReaderUI là window trên cùng (dialog mở → zone không nhận).
  B. NÚT TRONG DIALOG: patch InputDialog.show (module-level, guard 1 lần) →
     dialog:addWidget(Button "Nói") — pattern chạy thật của note_hook.lua:128.
     Đây là đường CHÍNH khi có ô nhập mở.

Hợp đồng ghi âm (plan §2.2):
  chưa quyền → requestPermission("record") (requestCode 2 — KHÔNG đụng 1,
  từ chối KHÔNG exit app) · thiếu model → báo, không ghi ·
  tick 0.1s đọc non-blocking → VAD RMS (hysteresis + min 0.5s + silence 1.2s
  + cap 20s) → InfoMessage "Đang nhận dạng…" → forceRePaint → scheduleIn(0.1)
  → pcall decode (chống ANR — pattern tts/main.lua:948-974) → insert/clipboard.

Không ghi log nội dung sách/ghi chú (chỉ log mã lỗi + thời gian decode).

@module voiceinput (main)
]]

local WidgetContainer = require("ui/widget/container/widgetcontainer")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local Notification = require("ui/widget/notification")
local InputDialog = require("ui/widget/inputdialog")
local logger = require("logger")
local _ = require("gettext")
local ffi = require("ffi")

local Asr = require("asr")
local Record = require("record")

local VoiceInput = WidgetContainer:extend{
    name = "voiceinput",
    is_doc_only = true, -- cần ReaderView (nút trang) — như viettrang
}

local PREF_BUTTON = "voiceinput_button_visible" -- pref TOÀN CỤC (nút hiện/ẩn)
local MIC_SIZE = 56 -- px — cùng cỡ nút bút (viewlayer.BUTTON_SIZE)
local MAX_SAMPLES = Record.VAD.MAX_S * Record.SAMPLE_RATE -- 20s × 16k = 320000

--------------------------------------------------------------------------------
-- Module-level session (1 phiên ghi tại 1 thời điểm — reader UI đơn)
--------------------------------------------------------------------------------

local session            -- { target, vad, pcm(int16), n, tick_fn } | nil
local active_view        -- ReaderView đang gắn nút (repaint khi đổi trạng thái)

--------------------------------------------------------------------------------
-- Thúi / pref
--------------------------------------------------------------------------------

local function notify(msg, timeout)
    pcall(UIManager.show, UIManager, Notification:new{
        text = msg,
        timeout = timeout or 3,
    })
end

local function button_visible()
    local ok, v = pcall(function()
        return G_reader_settings:readSetting(PREF_BUTTON)
    end)
    if not ok or v == nil then return true end -- chưa set → bật (mặc định)
    return v and true or false
end

--- Rect nút mic theo tọa độ MÀN HÌNH: mép phải, DƯỚI cụm nút viettrang
-- (BUTTON_SIZE=56, BTN_GAP=8 → group_h=120, y giữa màn). Không đè nút bút
-- vì dưới hẳn cluster; clamp tránh tràn đáy.
local function mic_rect()
    local ok, Device = pcall(require, "device")
    if not ok or not Device or not Device.screen then return nil end
    local w, h = Device.screen:getWidth(), Device.screen:getHeight()
    if not w or not h or w < 80 or h < 160 then return nil end
    local margin = 4
    local x = w - MIC_SIZE - margin
    local group_h = 2 * MIC_SIZE + 8 -- cluster viettrang (2 nút + gap)
    local y = math.floor((h - group_h) / 2) + group_h + 8 -- dưới cluster
    if y + MIC_SIZE > h - 8 then y = h - 8 - MIC_SIZE end -- clamp đáy
    if y < 8 then y = 8 end
    return { x = x, y = y, w = MIC_SIZE, h = MIC_SIZE }
end

local function hit_mic(x, y)
    local r = mic_rect()
    if not r then return false end
    return x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h
end

local function repaint_mic()
    if not active_view then return end
    local r = mic_rect()
    if not r then return end
    local ok, Geom = pcall(require, "ui/geometry")
    if not ok then return end
    local w = active_view.dialog
    if w then
        pcall(UIManager.setDirty, UIManager, w, "partial",
            Geom:new{ x = r.x, y = r.y, w = r.w, h = r.h })
    end
end

--- Có InputDialog nào đang mở không? (glyph mic phải ẩn — Fix B)
local function any_input_dialog_open()
    local stack = UIManager._window_stack
    if type(stack) ~= "table" then return false end
    for i = #stack, 1, -1 do
        local w = stack[i] and stack[i].widget
        if type(w) == "table" and not w.invisible
            and type(w._input_widget) ~= "nil" then
            return true
        end
    end
    return false
end

--- Vẽ glyph mic (fill đặc — style đen/trắng như nút bút, không anti-alias).
-- FIX B: bỏ qua khi có InputDialog đang mở (glyph nằm ngoài khung dialog →
-- bấm trúng vùng Tap toàn màn hình của dialog → onCloseDialog → "thoát ghi chú").
local function paint_mic(bb, ox, oy)
    if any_input_dialog_open() then return end
    local r = mic_rect()
    if not r then return end
    local Blitbuffer = require("ffi/blitbuffer")
    local x, y = r.x + (ox or 0), r.y + (oy or 0)
    local recording = session ~= nil
    local bg = recording and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_WHITE
    local fg = recording and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK
    bb:paintRect(x, y, r.w, r.h, bg)
    if not recording then
        bb:paintBorder(x, y, r.w, r.h, 2, Blitbuffer.COLOR_BLACK)
    end
    local cx = x + math.floor(r.w / 2)
    -- capsule đầu mic
    bb:paintRect(cx - 8, y + 8, 16, 22, fg)
    -- cung ôm (2 cạnh + đáy)
    bb:paintRect(cx - 12, y + 26, 2, 10, fg)
    bb:paintRect(cx + 10, y + 26, 2, 10, fg)
    bb:paintRect(cx - 12, y + 34, 24, 2, fg)
    -- chân + đế
    bb:paintRect(cx - 1, y + 36, 2, 6, fg)
    bb:paintRect(cx - 8, y + 42, 16, 2, fg)
end

--------------------------------------------------------------------------------
-- Quyền RECORD_AUDIO (android.settings — nhánh "record" thêm ở F5)
--------------------------------------------------------------------------------

local PERM_RATIONALE = "Ứng dụng cần quyền ghi âm để nhập liệu bằng giọng nói."
local PERM_OK = "Đồng ý"
local PERM_CANCEL = "Từ chối"

--- true = đã có quyền · false = CHƯA (đã gửi yêu cầu) · nil = không kiểm được.
local function has_permission()
    local ok, android = pcall(require, "android")
    if not ok or type(android) ~= "table" or type(android.settings) ~= "table"
        or type(android.settings.hasPermission) ~= "function" then
        return nil
    end
    local granted = android.settings.hasPermission("record")
    return granted and true or false
end

local function request_permission()
    pcall(function()
        local android = require("android")
        android.settings.requestPermission("record", PERM_RATIONALE,
            PERM_OK, PERM_CANCEL)
    end)
end

--------------------------------------------------------------------------------
-- Chèn chữ (plan §1.3: find stack pattern note_hook + addTextToInput)
--------------------------------------------------------------------------------

--- Tìm InputDialog đang hiển thị: ưu tiên target (nút bấm), rồi quét stack
-- (bỏ invisible; keyboard ảo nằm trên → không dùng getTopmostVisibleWidget).
local function find_input_dialog(target)
    if type(target) == "table" and type(target.addTextToInput) == "function"
        and type(target.getInputText) == "function"
        and UIManager.isWidgetShown and UIManager:isWidgetShown(target) then
        return target
    end
    local stack = UIManager._window_stack
    if type(stack) == "table" then
        for i = #stack, 1, -1 do
            local w = stack[i] and stack[i].widget
            if type(w) == "table" and not w.invisible
                and type(w._input_widget) ~= "nil"
                and type(w.addTextToInput) == "function" then
                return w
            end
        end
    end
    return nil
end

--- Chèn text: dialog trống → setInputText, không → addTextToInput (tự repaint);
-- không có dialog → clipboard + báo. Trả true nếu vào được chỗ nào.
local function insert_text(text, target)
    if type(text) ~= "string" or text == "" then return false end
    local d = find_input_dialog(target)
    if d then
        local ok, err = pcall(function()
            local cur = ""
            if type(d.getInputText) == "function" then
                cur = d:getInputText() or ""
            end
            if cur == "" and type(d.setInputText) == "function" then
                d:setInputText(text)
            else
                d:addTextToInput(text)
            end
        end)
        if ok then
            logger.info("voiceinput: inserted", #text, "chars to dialog")
            return true
        end
        logger.warn("voiceinput: insert failed", tostring(err))
    end
    local ok_c = pcall(function()
        local Device = require("device")
        Device.input.setClipboardText(text)
    end)
    if ok_c then
        notify(string.format(_("Đã sao chép %d ký tự vào clipboard."), #text))
        return true
    end
    notify(_("Không chèn được chữ vào ô nhập."))
    return false
end

--------------------------------------------------------------------------------
-- Session: tick ghi âm → VAD → finish → decode → insert
--------------------------------------------------------------------------------

local tick -- forward (named local → reference ổn định cho unschedule)

local function finish_session(reason)
    local s = session
    if not s then return end
    session = nil
    pcall(UIManager.unschedule, UIManager, tick)
    pcall(Record.stop)
    repaint_mic()

    if reason == "close" then
        return -- đóng sách → dọn im lặng, không UI
    end
    if reason == "error" then
        notify(_("Lỗi khi đọc mic — thử lại."))
        return
    end
    if s.n < Record.SAMPLE_RATE / 10 or s.vad.speech_s <= 0 then
        notify(_("Không nghe thấy tiếng nói."))
        return
    end

    -- Decode bất đồng bộ: hiện InfoMessage TRƯỚC rồi mới block (chống ANR —
    -- pattern tts/main.lua:948-974: show → forceRePaint → scheduleIn → pcall).
    local wait = InfoMessage:new{ text = _("Đang nhận dạng…"), timeout = 30 }
    pcall(UIManager.show, UIManager, wait)
    UIManager:forceRePaint()
    UIManager:scheduleIn(0.1, function()
        local t0 = os.clock()
        local ok, res, err = pcall(Asr.decode, s.pcm, s.n)
        logger.info(string.format("voiceinput: decode %.2fs n=%d ok=%s",
            os.clock() - t0, s.n, tostring(ok)))
        pcall(UIManager.close, UIManager, wait)
        if not ok then
            notify(string.format(_("Lỗi nhận dạng: %s"), tostring(res)))
            return
        end
        if type(res) ~= "string" or res == "" then
            if err then
                notify(string.format(_("Lỗi nhận dạng: %s"), tostring(err)))
            else
                notify(_("Không nhận được chữ."))
            end
            return
        end
        insert_text(res, s.target)
    end)
end

tick = function()
    local s = session
    if not s then return end
    local n, err = Record.read_chunk()
    if n == nil then
        logger.warn("voiceinput: read error", tostring(err))
        finish_session("error")
        return
    end
    local rms = 0
    if n > 0 then
        if s.n + n <= MAX_SAMPLES then
            ffi.copy(s.pcm + s.n, Record.get_buf(), n * 2)
            s.n = s.n + n
        end
        rms = Record.rms(Record.get_buf(), n)
    end
    -- dt: mẫu thật đã đọc (n/16k), rỗng → 0.1s wall (mic chết vẫn kích cap)
    local dt = n > 0 and (n / Record.SAMPLE_RATE) or 0.1
    local verdict = Record.vad_feed(s.vad, rms, dt)
    if verdict == "stop" then
        finish_session("vad")
        return
    end
    UIManager:scheduleIn(0.1, tick) -- CÙNG reference → unschedule được
end

--- Điểm vào duy nhất của cả 2 nút. target = dialog đang mở (nil = nút trang).
local function on_mic(target)
    if session then
        finish_session("early") -- bấm lần 2 = dừng sớm
        return
    end

    local perm = has_permission()
    if perm == nil then
        notify(_("Nhập giọng nói chỉ chạy trên Android."))
        return
    end
    if not perm then
        request_permission()
        notify(_("Đã yêu cầu quyền ghi âm — bấm lại nút sau khi đồng ý."), 5)
        return
    end
    if not Asr.available() then
        notify(_("Thiếu model nhận dạng (data/asr) — chạy fetch-asr.py."), 5)
        return
    end

    local ok, err = Record.start()
    if not ok then
        logger.warn("voiceinput: record start failed", tostring(err))
        notify(string.format(_("Không mở được mic: %s"), tostring(err)))
        return
    end

    session = {
        target = target,
        vad = Record.vad_new(),
        pcm = ffi.new("int16_t[?]", MAX_SAMPLES),
        n = 0,
    }
    notify(_("Đang nghe… (im lặng sẽ tự dừng)"), Record.VAD.MAX_S)
    repaint_mic()
    UIManager:scheduleIn(0.1, tick)
end

--------------------------------------------------------------------------------
-- Zone nút trang (pattern viettrang: fullscreen + overrides → zone mình đứng
-- TRƯỚC; handler trả false ngoài rect → tap lọt xuống đọc sách bình thường)
--------------------------------------------------------------------------------

local function handle_zone_gesture(ges)
    if not button_visible() then return false end
    local pos = ges and ges.pos
    if not pos then return false end
    if not hit_mic(pos.x, pos.y) then return false end
    on_mic(nil)
    return true
end

local MIC_ZONES = {
    { id = "voiceinput_tap", ges = "tap" },
}

--------------------------------------------------------------------------------
-- Patch InputDialog.show — nút "Nói" trong MỌI ô nhập (guard 1 lần)
--------------------------------------------------------------------------------

local function attach_mic_button(dialog)
    if type(dialog) ~= "table" or type(dialog.addWidget) ~= "function" then
        return false
    end
    if dialog._voiceinput_mic_added then return false end
    local ok_b, Button = pcall(require, "ui/widget/button")
    if not ok_b or type(Button) ~= "table" or type(Button.new) ~= "function" then
        return false
    end
    local width
    if type(dialog.width) == "number" then
        local pad = type(dialog.button_padding) == "number"
            and dialog.button_padding or 0
        width = dialog.width - 2 * pad
    end
    local btn = Button:new{
        text = _("Nói"),
        width = width,
        callback = function()
            on_mic(dialog)
        end,
        show_parent = dialog,
    }
    dialog._voiceinput_mic_added = true
    local ok_add, err = pcall(dialog.addWidget, dialog, btn)
    if not ok_add then
        dialog._voiceinput_mic_added = nil
        logger.warn("voiceinput: add mic button failed", tostring(err))
        return false
    end
    pcall(function() UIManager:setDirty(dialog, "flashui") end)
    return true
end

-- Patch 1 lần tại module level (dofile 1 lần/plugin).
-- FIX (2026-11-20): KHÔNG patch `InputDialog.show` — method NÀY KHÔNG TỒN TẠI
-- (mọi caller dùng UIManager:show) → bản cũ là dead code, nút "Nói" chưa bao
-- giờ xuất hiện. Patch `init` (inputdialog.lua:205 — method THẬT, chạy trong
-- InputDialog:new). Reinit: guard _voiceinput_mic_added không thêm trùng
-- (_added_widgets tự chèn lại).
if not InputDialog._voiceinput_patched then
    local orig_init = InputDialog.init
    InputDialog.init = function(self, ...)
        local ret = { orig_init(self, ...) }
        pcall(attach_mic_button, self)
        return unpack(ret)
    end
    InputDialog._voiceinput_patched = true
end

--------------------------------------------------------------------------------
-- FIX B: repaint glyph sau khi UIManager:show/close dialog mic (any_input_dialog_open
-- đã define ở trên, trước paint_mic). UIManager là instance table
-- (uimanager.lua:24 `local UIManager = {...}`).
--------------------------------------------------------------------------------

local function repaint_for_dialog(widget)
    if type(widget) == "table" and widget._voiceinput_mic_added then
        pcall(repaint_mic)
    end
end

if not UIManager._voiceinput_ui_patched then -- guard trên INSTANCE (dofile lần 2 không wrap đôi)
    local orig_ui_show = UIManager.show
    UIManager.show = function(self, widget, ...)
        local ret = orig_ui_show(self, widget, ...)
        repaint_for_dialog(widget)
        return ret
    end
    local orig_ui_close = UIManager.close
    UIManager.close = function(self, widget, ...)
        local ret = orig_ui_close(self, widget, ...)
        repaint_for_dialog(widget)
        return ret
    end
    UIManager._voiceinput_ui_patched = true
end

--------------------------------------------------------------------------------
-- Lifecycle plugin
--------------------------------------------------------------------------------

function VoiceInput:init()
    local view = self.ui and self.ui.view
    if view and view.registerViewModule then
        self._mic_layer = {
            paintTo = function(_, bb, x, y)
                if not button_visible() then return end
                local ok, err = pcall(paint_mic, bb, x, y)
                if not ok then
                    logger.warn("voiceinput: paint error", tostring(err))
                end
            end,
        }
        view:registerViewModule("voiceinput", self._mic_layer)
        active_view = view
        self._view_ref = view
    end
    if self.ui and self.ui.menu then
        self.ui.menu:registerToMainMenu(self)
    end
end

function VoiceInput:onReaderReady()
    local ui = self.ui
    if not ui or not ui.registerTouchZones or self._zones_on then return end
    -- overrides = zone đang có (loại zone của mình) → zone mình đứng TRƯỚC
    local overrides = {}
    for id in pairs(ui._zones or {}) do
        if id ~= MIC_ZONES[1].id then
            overrides[#overrides + 1] = id
        end
    end
    table.sort(overrides) -- ổn định, không phụ thuộc hash
    local zones = {}
    for _, z in ipairs(MIC_ZONES) do
        zones[#zones + 1] = {
            id = z.id,
            ges = z.ges,
            screen_zone = { ratio_x = 0, ratio_y = 0, ratio_w = 1, ratio_h = 1 },
            overrides = overrides,
            handler = function(ges)
                local ok, ret = pcall(handle_zone_gesture, ges)
                if not ok then
                    logger.warn("voiceinput: zone error", tostring(ret))
                    return false -- lỗi → trả lại đọc sách (không kẹt)
                end
                return ret and true or false
            end,
        }
    end
    ui:registerTouchZones(zones)
    self._zones = zones
    self._zones_on = true
end

function VoiceInput:_shutdown()
    if session then finish_session("close") end
    if self._zones_on and self.ui and self.ui.unRegisterTouchZones
        and self._zones then
        pcall(self.ui.unRegisterTouchZones, self.ui, self._zones)
    end
    self._zones_on = false
    self._zones = nil
    if active_view == self._view_ref or not active_view then
        active_view = nil
    end
    self._view_ref = nil
end

function VoiceInput:onCloseWidget()
    self:_shutdown()
end

function VoiceInput:onCloseDocument()
    self:_shutdown()
end

function VoiceInput:addToMainMenu(menu_items)
    menu_items.voiceinput_toggle = {
        text = _("Nút mic nhập giọng nói"),
        sorting_hint = "tools",
        callback = function()
            local cur = button_visible()
            pcall(function()
                G_reader_settings:saveSetting(PREF_BUTTON, not cur)
            end)
            notify(not cur and _("Nút mic: BẬT") or _("Nút mic: TẮT"))
            repaint_mic()
        end,
    }
end

-- export cho verify (không đụng hành vi production)
VoiceInput._on_mic = on_mic
VoiceInput._tick = tick
VoiceInput._finish_session = finish_session
VoiceInput._insert_text = insert_text
VoiceInput._find_input_dialog = find_input_dialog
VoiceInput._mic_rect = mic_rect
VoiceInput._hit_mic = hit_mic
VoiceInput._button_visible = button_visible
VoiceInput._paint_mic = paint_mic
VoiceInput._handle_zone_gesture = handle_zone_gesture
VoiceInput._attach_mic_button = attach_mic_button
VoiceInput._has_permission = has_permission
VoiceInput._get_session = function() return session end
VoiceInput._set_session = function(s) session = s end
VoiceInput._get_active_view = function() return active_view end
VoiceInput._set_active_view = function(v) active_view = v end
VoiceInput._PREF_BUTTON = PREF_BUTTON
VoiceInput._MAX_SAMPLES = MAX_SAMPLES

return VoiceInput
