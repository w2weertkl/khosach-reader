--[[--
Verify plugin voiceinput (chạy host bằng lua5.1, không cần thiết bị).

Bao phủ (plan koreader-voice-input-viet §2.6):
- asr      : EXPECTED_SIZEOF=608 + version 1.13.8 (G2 chốt) · CDEF chứa 9 symbol
             (đọc source + bytes .so THẬT) · version-guard code có mặt ·
             available() false khi thiếu model · decode too_short ·
             ensure thiếu model → lỗi rõ · recognizer cache (Create 1 lần) ·
             Decode mỗi lượt tạo+Destroy stream.
- record   : rms (0 / giá trị thật / guard n<1) · VAD: cap 20s, nói đủ + im 1.2s
             → stop, câu rất ngắn → fallback 3s, CHƯA nói → không stop sớm,
             hysteresis giữa 2 ngưỡng · start/stop/read khi chưa mở → lỗi rõ
             (android stub không có vm → not_android, không crash).
- main     : patch InputDialog.**init** (fix A 2026-11-20 — show KHÔNG tồn tại,
             dead code cũ) · nút "Nói" addWidget đúng 1 lần, reinit không trùng,
             callback truyền target · mic_rect trong màn hình + dưới cluster +
             hit_mic · button_visible mặc định · paint_mic 2 trạng thái +
             **fix B: ẩn glyph khi InputDialog mở · UIManager.show/close wrapper
             → repaint** · find_input_dialog (bỏ invisible/keyboard, ưu tiên
             target) · insert → dialog / clipboard fallback · zone tap ngoài
             rect → false (lọt đọc sách), trong rect → xử lý · permission:
             nil → báo Android-only, false → request + KHÔNG ghi, thiếu model
             → KHÔNG ghi · full session: on_mic → tick → VAD stop → InfoMessage
             decode → insert text · bấm lần 2 = dừng sớm · shutdown unschedule +
             stop · menu toggle.
- keywords : 3 file source chứa chuỗi bắt buộc (ASR/JNI/VAD/zone).

Chạy (gộp Verify của AGENTS.md):
  docker run --rm -v <repo>:/repo -v <repo>/deploy:/w -w /w alpine:latest \
    sh -c 'apk add --no-cache lua5.1 >/dev/null && lua5.1 /w/verify/verify-voiceinput.lua'
]]

local passed, failed = 0, 0
local function check(cond, name)
    if cond then passed = passed + 1; print("PASS " .. name)
    else failed = failed + 1; print("FAIL " .. name) end
end

--------------------------------------------------------------------------------
-- Stub KOReader (mô phỏng verify-tts)
--------------------------------------------------------------------------------

local function new_i16(n)
    local t = {}
    for i = 0, (n or 1) - 1 do t[i] = 0 end
    -- __add: pointer arithmetic (pcm + off) cho ffi.copy
    return setmetatable(t, {
        __add = function(a, b) return { _base = a, _off = b } end,
    })
end

-- JNI/FFI call counters
local J = { cdef = 0, copy = 0, creates = 0, destroys = 0, loads = {} }

local FAKE_LIB = {}
FAKE_LIB["libsherpa-onnx-c-api.so"] = {
    SherpaOnnxGetVersionStr = function() return "1.13.8" end,
    SherpaOnnxCreateOfflineRecognizer = function(cfg)
        J.creates = J.creates + 1
        return { __rec = true }
    end,
    SherpaOnnxDestroyOfflineRecognizer = function() end,
    SherpaOnnxCreateOfflineStream = function() return { __stream = true } end,
    SherpaOnnxDestroyOfflineStream = function() J.destroys = J.destroys + 1 end,
    SherpaOnnxAcceptWaveformOffline = function() end,
    SherpaOnnxDecodeOfflineStream = function() end,
    SherpaOnnxGetOfflineStreamResult = function()
        return { text = "xin chao" }
    end,
    SherpaOnnxDestroyOfflineRecognizerResult = function() end,
}

package.preload["ffi"] = function()
    return {
        C = { JNI_VERSION_1_6 = 0x00010006 },
        new = function(t, ...)
            if t == "JNIEnv*[1]" then return { [0] = { [0] = {} } } end
            if t:find("^jvalue%[") then
                local n = tonumber(t:match("%[(%d+)%]")) or 1
                local arr = {}
                for i = 0, n - 1 do arr[i] = {} end
                return arr
            end
            if t == "int16_t[?]" or t == "float[?]" then
                local n = select(1, ...)
                return new_i16(n)
            end
            if t == "SherpaOnnxOfflineRecognizerConfig" then
                return {
                    feat_config = {},
                    model_config = { transducer = {} },
                    lm_config = {},
                }
            end
            error("ffi.new chưa stub: " .. tostring(t))
        end,
        cast = function(_, v) return v end,
        cdef = function() J.cdef = J.cdef + 1 end,
        sizeof = function(t)
            if t == "SherpaOnnxOfflineRecognizerConfig" then return 608 end
            error("ffi.sizeof chưa stub: " .. tostring(t))
        end,
        load = function(name)
            J.loads[#J.loads + 1] = name
            local lib = FAKE_LIB[name]
            if not lib then error("cannot load " .. name) end
            return lib
        end,
        string = function(s) return tostring(s) end,
        copy = function() J.copy = J.copy + 1 end,
    }
end

-- android: settings có (để test permission), NHƯNG không có app.vm
-- → record.lua jni_context trả "not_android" (đúng như máy ảo host).
local ANDROID = {
    perm = false,          -- trạng thái giả lập quyền
    requested = {},        -- ghi nhận requestPermission
}
package.preload["android"] = function()
    return {
        settings = {
            hasPermission = function(p)
                if p == "record" then return ANDROID.perm end
                return false
            end,
            requestPermission = function(p, rationale, ok, cancel)
                ANDROID.requested[#ANDROID.requested + 1] = {
                    p = p, rationale = rationale, ok = ok, cancel = cancel,
                }
            end,
        },
        -- THIẾU app.activity.vm → cố ý: start() sẽ "not_android"
    }
end

package.preload["gettext"] = function() return function(s) return s end end
package.preload["ffi/blitbuffer"] = function()
    return {
        COLOR_BLACK = 0x000000,
        COLOR_WHITE = 0xFFEFFF,
    }
end
local LOGS = { warn = {}, info = {} }
package.preload["logger"] = function()
    return {
        warn = function(...)
            local parts = {}
            for i = 1, select("#", ...) do
                parts[#parts + 1] = tostring((select(i, ...)))
            end
            LOGS.warn[#LOGS.warn + 1] = table.concat(parts, " ")
        end,
        info = function()
            LOGS.info[#LOGS.info + 1] = "x"
        end,
        dbg = function() end,
        err = function() end,
    }
end

-- InputDialog stub: CÓ init (method THẬT bị patch) · KHÔNG CÓ show — method
-- này KHÔNG tồn tại trong inputdialog.lua thật; verify PHẢI chặn patch dead
-- code (bẫy 2026-11-20: patch show cũ = không bao giờ chạy, 124/0 vẫn pass).
local InputDialog = {
    init = function(self, _reinit)
        self._init_count = (self._init_count or 0) + 1
    end,
}
package.preload["ui/widget/inputdialog"] = function() return InputDialog end

local ADDED = {}
package.preload["ui/widget/button"] = function()
    return {
        new = function(a, b)
            local v = b or a
            ADDED[#ADDED + 1] = v
            return v
        end,
    }
end

local SHOWN = {}   -- InfoMessage + Notification
local SETDIRTY = {} -- đếm setDirty (test fix B: repaint khi show/close dialog)
package.preload["ui/widget/infomessage"] = function()
    return {
        new = function(a, b)
            local v = b or a
            v._kind = "info"
            SHOWN[#SHOWN + 1] = v
            return v
        end,
    }
end
package.preload["ui/widget/notification"] = function()
    return {
        new = function(a, b)
            local v = b or a
            v._kind = "notif"
            SHOWN[#SHOWN + 1] = v
            return v
        end,
    }
end

local SCHEDULED, UNSCHEDULED = {}, {}
package.preload["ui/uimanager"] = function()
    return {
        show = function(_, w) SHOWN[#SHOWN + 1] = w end,
        close = function() end,
        scheduleIn = function(_, t, fn) SCHEDULED[#SCHEDULED + 1] = fn end,
        unschedule = function(_, fn)
            UNSCHEDULED[#UNSCHEDULED + 1] = fn
            return true
        end,
        forceRePaint = function() end,
        setDirty = function(...)
            SETDIRTY[#SETDIRTY + 1] = { ... }
        end,
        isWidgetShown = function(_, w)
            return w ~= nil and w._shown ~= false and w._shown ~= nil
        end,
        _window_stack = {},
    }
end
local UIManager = require("ui/uimanager") -- gọi preload → cache

local WC = {}
WC.__index = WC
function WC:extend(t)
    return setmetatable(t, { __index = WC })
end
package.preload["ui/widget/container/widgetcontainer"] = function() return WC end

package.preload["ui/geometry"] = function()
    return { new = function(_, t) return t end }
end

-- Device: màn hình 800×1200 + clipboard ghi nhận
local CLIP = {}
package.preload["device"] = function()
    return {
        screen = {
            getWidth = function() return 800 end,
            getHeight = function() return 1200 end,
        },
        input = {
            setClipboardText = function(t)
                CLIP[#CLIP + 1] = t
            end,
        },
    }
end

G_reader_settings = {
    data = {},
    readSetting = function(_, k) return G_reader_settings.data[k] end,
    saveSetting = function(_, k, v) G_reader_settings.data[k] = v end,
}

-- Lấy module qua require (cùng instance với main.lua sẽ require)
package.path = "plugins/voiceinput.koplugin/?.lua;" .. package.path
local Asr = require("asr")
local Record = require("record")

--------------------------------------------------------------------------------
-- 1. ASR: constant G2 + CDEF symbols (source + bytes .so thật)
--------------------------------------------------------------------------------

check(Asr._EXPECTED_SIZEOF == 608, "asr: sizeof chốt 608 (G2)")
check(Asr._EXPECTED_VERSION == "1.13.8", "asr: version chốt 1.13.8 (G2)")

local function read_file(path, mode)
    local f = io.open(path, mode or "r")
    if not f then return nil end
    local data = f:read("*a")
    f:close()
    return data
end

local asr_src = read_file("plugins/voiceinput.koplugin/asr.lua") or ""
local SYMBOLS = {
    "SherpaOnnxCreateOfflineRecognizer",
    "SherpaOnnxCreateOfflineStream",
    "SherpaOnnxAcceptWaveformOffline",
    "SherpaOnnxDecodeOfflineStream",
    "SherpaOnnxGetOfflineStreamResult",
    "SherpaOnnxDestroyOfflineRecognizer",
    "SherpaOnnxDestroyOfflineStream",
    "SherpaOnnxDestroyOfflineRecognizerResult",
    "SherpaOnnxGetVersionStr",
}
for _, s in ipairs(SYMBOLS) do
    check(asr_src:find(s, 1, true) ~= nil, "asr: CDEF chứa " .. s)
end
check(asr_src:find("GetVersionStr()", 1, true) ~= nil
    and asr_src:find("EXPECTED_VERSION", 1, true) ~= nil,
    "asr: version-guard code có mặt")
check(asr_src:find("EXPECTED_SIZEOF", 1, true) ~= nil,
    "asr: sizeof-guard code có mặt")

-- bytes .so THẬT (4.3MB) chứa đủ symbol strings
local so = read_file("native/arm64-v8a/libsherpa-onnx-c-api.so", "rb")
check(so ~= nil, "asr: đọc được libsherpa-onnx-c-api.so")
if so then
    for _, s in ipairs(SYMBOLS) do
        check(so:find(s, 1, true) ~= nil, "so: symbol " .. s)
    end
    check(so:find("1.13.8", 1, true) ~= nil, "so: version string 1.13.8")
end

--------------------------------------------------------------------------------
-- 2. ASR: behavior (available / too_short / missing model / cache / destroy)
--------------------------------------------------------------------------------

check(Asr.available() == false, "asr: host thiếu model → available=false")
local ok_cl = pcall(Asr.close)
check(ok_cl, "asr: close idempotent không crash")

local ok_t, res_t, err_t = Asr.decode(new_i16(100), 100)
check(ok_t == nil and res_t == "too_short",
    "asr: decode <1600 mẫu → too_short")

local ok_m, err_m = Asr.ensure()
check(ok_m == nil and tostring(err_m):find("missing_model", 1, true) ~= nil,
    "asr: thiếu model → lỗi missing_model rõ")

-- giả lập model có: cache recognizer (Create đúng 1 lần)
local orig_available = Asr.available
Asr.available = function() return true end
local ok1 = Asr.ensure()
local ok2 = Asr.ensure()
check(ok1 == true and ok2 == true, "asr: ensure 2 lần → đều true")
check(J.creates == 1, "asr: recognizer cache — Create đúng 1 lần")

-- decode nguyên vòng: stream tạo + destroy mỗi lượt
local ok_d, text_d = Asr.decode(new_i16(1600), 1600)
check(ok_d == "xin chao" and text_d == nil,
    "asr: decode trả text (trim) đúng")
check(J.destroys == 1, "asr: DestroyOfflineStream mỗi lượt decode")
local ok_d2 = Asr.decode(new_i16(3200), 3200)
check(ok_d2 ~= nil, "asr: lượt 2 decode ok")
check(J.destroys == 2, "asr: lượt 2 destroy stream tiếp")
check(J.creates == 1, "asr: cache giữ nguyên qua 2 lượt decode")
Asr.available = orig_available

--------------------------------------------------------------------------------
-- 3. RECORD: rms + VAD (thuần)
--------------------------------------------------------------------------------

check(Record.SAMPLE_RATE == 16000, "record: sample rate 16k")
check(Record.VAD.MAX_S == 20, "record: cap 20s")
check(Record.VAD.MIN_SPEECH_S == 0.5, "record: min speech 0.5s")
check(Record.VAD.SILENCE_S == 1.2, "record: silence limit 1.2s")

check(Record.rms(nil, 10) == 0, "record: rms nil → 0")
check(Record.rms(new_i16(10), 0) == 0, "record: rms n<1 → 0")
local zeros = new_i16(100)
check(Record.rms(zeros, 100) == 0, "record: rms im lặng → 0")
local loud = new_i16(100)
for i = 0, 99 do loud[i] = 16384 end -- 0.5 full-scale
local r = Record.rms(loud, 100)
check(math.abs(r - 0.5) < 1e-9, "record: rms hằng 0.5 → 0.5")

-- VAD: im từ đầu → cap 20s dừng, CHƯA nói
local v1 = Record.vad_new()
local verdict1
for _ = 1, 200 do
    verdict1 = verdict1 or Record.vad_feed(v1, 0, 0.1)
end
check(verdict1 == "stop", "record: VAD im từ đầu → stop ở cap")
check(v1.speech_s == 0, "record: VAD chưa nói → speech_s=0")

-- VAD: nói 1s (rms cao) rồi im → stop khi silence ≥1.2
local v2 = Record.vad_new()
local verdict2
for _ = 1, 10 do
    Record.vad_feed(v2, 0.1, 0.1) -- 1s nói
end
for _ = 1, 12 do
    verdict2 = Record.vad_feed(v2, 0, 0.1) -- 1.2s im
end
check(verdict2 == "stop", "record: VAD nói đủ + im 1.2s → stop")
check(v2.speech_s >= 0.5, "record: VAD speech_s ≥ 0.5")

-- VAD: câu rất ngắn (0.3s) → KHÔNG stop ở 1.2s (speech<0.5) → fallback 3s
local v3 = Record.vad_new()
local verdict3, stopped_at
for _ = 1, 3 do Record.vad_feed(v3, 0.1, 0.1) end -- 0.3s nói
for i = 1, 12 do
    verdict3 = Record.vad_feed(v3, 0, 0.1)
    if verdict3 and not stopped_at then stopped_at = i end
end
check(verdict3 == nil, "record: câu 0.3s + im 1.2s → CHƯA stop (speech<0.5)")
for i = 13, 30 do
    verdict3 = Record.vad_feed(v3, 0, 0.1)
    if verdict3 then stopped_at = i end
end
check(verdict3 == "stop", "record: câu 0.3s → fallback stop khi im đủ lâu")

-- VAD hysteresis: rms giữa TH_OFF(0.01) và TH_ON(0.02) GIỮ trạng thái
local v4 = Record.vad_new()
Record.vad_feed(v4, 0.05, 0.1) -- bật speaking
check(v4.speaking == true, "record: VAD rms≥TH_ON → speaking")
Record.vad_feed(v4, 0.015, 0.1) -- giữa 2 ngưỡng
check(v4.speaking == true, "record: VAD hysteresis — giữa ngưỡng giữ speaking")
Record.vad_feed(v4, 0.005, 0.1) -- < TH_OFF
check(v4.speaking == false, "record: VAD rms<TH_OFF → ngừng speaking")

-- record lifecycle khi CHƯA start (host không JNI) → lỗi rõ, không crash
local ok_s, err_s = Record.start()
check(ok_s == nil and err_s == "not_android",
    "record: start không có vm → not_android")
check(Record.stop() == true, "record: stop khi chưa start → true (idempotent)")
local ok_r, err_r = Record.read_chunk()
check(ok_r == nil and err_r == "not_started",
    "record: read khi chưa start → not_started")
check(Record.is_recording() == false, "record: is_recording=false")
check(Record.get_buf() == nil, "record: get_buf nil khi chưa start")

--------------------------------------------------------------------------------
-- 4. MAIN: load (patch InputDialog.init — FIX A 2026-11-20)
--------------------------------------------------------------------------------

check(InputDialog.show == nil, "stub InputDialog KHÔNG có method show")
local init_before = InputDialog.init
local Main = dofile("plugins/voiceinput.koplugin/main.lua")
check(type(Main) == "table", "main: dofile trả class")
check(InputDialog._voiceinput_patched == true, "main: InputDialog bị patch")
check(InputDialog.init ~= init_before, "main: init đã bị bọc (fix A)")
check(InputDialog.show == nil,
    "main: KHÔNG tạo method show (dead code bị loại — bẫy đã dính)")

-- init lần 1 → nút "Nói" thêm đúng 1 lần; reinit → không thêm trùng
local mic_dlg = {
    width = 300,
    button_padding = 0,
    _btns = {},
    addWidget = function(self, b) table.insert(self._btns, b) end,
}
InputDialog.init(mic_dlg)
check(#mic_dlg._btns == 1, "init lần 1 → thêm nút Nói đúng 1 lần")
check(mic_dlg._btns[1] ~= nil and mic_dlg._btns[1].text ~= nil
    and type(mic_dlg._btns[1].callback) == "function",
    "nút Nói có text + callback")
InputDialog.init(mic_dlg) -- reinit (keyboard hiện/ẩn)
check(#mic_dlg._btns == 1, "init lần 2 (reinit) → KHÔNG thêm trùng")

-- callback nút → on_mic(dialog): đang ghi → dừng sớm với target đúng
Main._set_session({
    vad = Record.vad_new(),
    pcm = {},
    n = 0,
    target = nil,
})
mic_dlg._btns[1].callback()
check(Main._get_session() == nil,
    "bấm Nói khi đang ghi → dừng sớm (callback truyền dialog)")

-- bọc ĐÔI: dofile lần 2 KHÔNG wrap lại (guard trên INSTANCE UIManager)
local init_after_first = InputDialog.init
local Main2 = dofile("plugins/voiceinput.koplugin/main.lua")
check(InputDialog.init == init_after_first, "main: dofile lần 2 KHÔNG wrap đôi")
check(Main2 ~= Main, "main: lần 2 tạo class mới (nhưng patch guard giữ)")

--------------------------------------------------------------------------------
-- 5. MAIN: mic_rect / hit / visible / paint
--------------------------------------------------------------------------------

local rect = Main._mic_rect()
check(rect ~= nil, "main: mic_rect không nil (screen 800×1200)")
if rect then
    check(rect.x + rect.w <= 800, "main: mic_rect không tràn phải")
    check(rect.y >= 8 and rect.y + rect.h <= 1200, "main: mic_rect trong màn")
    -- dưới cluster viettrang: cluster y = (1200-120)/2 = 540 → bottom 660
    local cluster_bottom = math.floor((1200 - 120) / 2) + 120
    check(rect.y >= cluster_bottom,
        "main: mic_rect DƯỚI cụm nút bút (không đè)")
    check(rect.w == 56 and rect.h == 56, "main: mic 56×56 (cỡ nút bút)")
end
check(Main._hit_mic(790, rect and rect.y + 10 or 0)
    == (rect ~= nil), "main: hit_mic trong rect")
check(Main._hit_mic(10, 10) == false, "main: hit_mic ngoài rect → false")
check(Main._button_visible() == true, "main: button_visible mặc định true")

-- paint 2 trạng thái: ghi nhận paintRect
local PAINTS = {}
local fake_bb = {
    paintRect = function(_, x, y, w, h, c)
        PAINTS[#PAINTS + 1] = { x = x, y = y, w = w, h = h, c = c }
    end,
    paintBorder = function() end,
}
Main._set_active_view(nil)
Main._paint_mic(fake_bb, 0, 0)
local n_idle = #PAINTS
check(n_idle >= 5, "main: paint idle vẽ glyph (≥5 rect)")
Main._set_session({ vad = Record.vad_new(), pcm = new_i16(10), n = 0 })
PAINTS = {}
Main._paint_mic(fake_bb, 0, 0)
check(#PAINTS >= 5, "main: paint recording vẽ glyph (≥5 rect)")
Main._set_session(nil)

-- FIX B (2026-11-20): glyph ẩn khi InputDialog mở → không bấm nhầm đóng dialog
UIManager._window_stack = { { widget = { _input_widget = {}, invisible = false } } }
PAINTS = {}
Main._paint_mic(fake_bb, 0, 0)
check(#PAINTS == 0, "fix B: paint mic ẨN khi InputDialog mở (0 rect)")
UIManager._window_stack = { { widget = { _input_widget = {}, invisible = true } } }
PAINTS = {}
Main._paint_mic(fake_bb, 0, 0)
check(#PAINTS >= 5, "fix B: dialog invisible → glyph vẫn vẽ")
UIManager._window_stack = {}

-- FIX B: UIManager.show/close wrapper → repaint glyph (ẩn khi mở, hiện khi đóng)
-- LƯU Ý: PHẢI gọi bằng COLON (UIManager:show) — dot-call sẽ rơi widget vào self.
Main._set_active_view({ dialog = {} })
local n_before = #SETDIRTY
local wrap_dlg = { _voiceinput_mic_added = true, _input_widget = {} }
UIManager:show(wrap_dlg)
check(#SETDIRTY > n_before, "fix B: UIManager.show wrapper → repaint glyph")
n_before = #SETDIRTY
UIManager:close(wrap_dlg)
check(#SETDIRTY > n_before, "fix B: UIManager.close wrapper → repaint glyph")
-- widget KHÔNG phải dialog mic → không repaint thừa
n_before = #SETDIRTY
UIManager:show({ some_widget = true })
check(#SETDIRTY == n_before, "fix B: show widget khác → KHÔNG repaint thừa")
Main._set_active_view(nil)

--------------------------------------------------------------------------------
-- 6. MAIN: find_input_dialog + insert_text
--------------------------------------------------------------------------------

local dlg_added = {}
local function make_dialog(shown)
    local d = {
        _input_widget = {},
        _shown = shown,
        width = 300,
        button_padding = 5,
        addWidget = function(self, b)
            dlg_added[#dlg_added + 1] = b
        end,
        addTextToInput = function(self, t)
            self._inserted = (self._inserted or "") .. t
        end,
        setInputText = function(self, t)
            self._settext = t
        end,
        getInputText = function(self)
            return self._curtext or ""
        end,
    }
    return d
end

-- stack: [invisible có input_widget] → bỏ · [keyboard] → bỏ · [dialog thật]
local d_inv = make_dialog(true); d_inv.invisible = true
local kb = { name = "VirtualKeyboard", _shown = true }
local d_real = make_dialog(true)
UIManager._window_stack = {
    { widget = d_inv },
    { widget = kb },
    { widget = d_real },
}
-- isWidgetShown stub: w._shown ~= nil/true → shown. d_inv._shown=true nhưng invisible
local found = Main._find_input_dialog(nil)
check(found == d_real, "main: find dialog — bỏ invisible + keyboard")

-- ưu tiên target khi còn shown
local d_target = make_dialog(true)
found = Main._find_input_dialog(d_target)
check(found == d_target, "main: find dialog — ưu tiên target còn shown")

-- target đóng (shown=false) → quét stack
local d_closed = make_dialog(false)
found = Main._find_input_dialog(d_closed)
check(found == d_real, "main: find dialog — target đóng → quét stack")

-- stack trống → nil
UIManager._window_stack = {}
check(Main._find_input_dialog(nil) == nil, "main: stack trống → nil")

-- insert: có dialog trống → setInputText
d_real._curtext = ""
local ok_i = Main._insert_text("xin chao", d_real)
check(ok_i == true and d_real._settext == "xin chao",
    "main: insert dialog trống → setInputText")
-- insert: dialog có text → addTextToInput (append)
d_real._curtext = "cau hoi: "
d_real._settext = nil
ok_i = Main._insert_text("phien ban", d_real)
check(ok_i == true and d_real._inserted == "phien ban",
    "main: insert dialog có text → addTextToInput")
-- insert: không dialog → clipboard
UIManager._window_stack = {}
CLIP = {}
ok_i = Main._insert_text("text clipboard", nil)
check(ok_i == true and CLIP[1] == "text clipboard",
    "main: insert không dialog → clipboard")
check(Main._insert_text("", nil) == false, "main: insert rỗng → false")

--------------------------------------------------------------------------------
-- 7. MAIN: zone tap (trong/ngoài rect) + permission gates
--------------------------------------------------------------------------------

-- tap NGOÀI rect → false (tap lọt xuống đọc sách)
local outside = Main._handle_zone_gesture({ pos = { x = 100, y = 100 } })
check(outside == false, "main: zone tap ngoài rect → false (lọt đọc sách)")

-- permission nil (android stub THIẾU vm nhưng CÓ settings → false) — kiểm nhánh false
ANDROID.perm = false
ANDROID.requested = {}
local n_shown_before = #SHOWN
Main._on_mic(nil)
check(#ANDROID.requested == 1
    and ANDROID.requested[1].p == "record"
    and ANDROID.requested[1].ok ~= nil,
    "main: chưa quyền → requestPermission('record') có rationale/ok/cancel")
check(#SHOWN > n_shown_before, "main: chưa quyền → hiện Notification hướng dẫn")
check(Main._get_session() == nil, "main: chưa quyền → KHÔNG bắt đầu ghi")

-- permission true + thiếu model → không ghi
ANDROID.perm = true
local ok_av = Asr.available
Asr.available = function() return false end
Main._on_mic(nil)
check(Main._get_session() == nil, "main: thiếu model → KHÔNG bắt đầu ghi")
Asr.available = ok_av

--------------------------------------------------------------------------------
-- 8. MAIN: full session — on_mic → tick → VAD stop → decode → insert
--------------------------------------------------------------------------------

ANDROID.perm = true
Asr.available = function() return true end

-- giả lập record: start OK, read trả 1600 mẫu, rms = nói
local orig = {
    start = Record.start, read_chunk = Record.read_chunk,
    stop = Record.stop, rms = Record.rms, get_buf = Record.get_buf,
}
Record.start = function() return true end
Record.stop = function() return true end
Record.read_chunk = function() return 1600 end
Record.get_buf = function() return new_i16(1600) end
Record.rms = function() return 0.1 end -- luôn "đang nói"

-- decode: ghi đè Asr.decode (test insert, không test JNI ở đây)
local orig_decode = Asr.decode
local decode_called = 0
Asr.decode = function(pcm, n)
    decode_called = decode_called + 1
    check(n >= 1600, "session: decode nhận n≥1600")
    return "cau tra loi"
end

local d_sess = make_dialog(true)
d_sess._curtext = ""
SCHEDULED, UNSCHEDULED = {}, {}
Main._on_mic(d_sess) -- bắt đầu ghi
local s = Main._get_session()
check(s ~= nil, "main: on_mic (đủ quyền+model) → session bắt đầu")
check(s.target == d_sess, "main: session giữ target dialog")
check(#SCHEDULED == 1, "main: tick được scheduleIn(0.1)")

-- tick ×20: rms luôn nói → VAD chưa stop (tổng 2s < cap, chưa im)
for _ = 1, 20 do Main._tick() end
s = Main._get_session()
check(s ~= nil and s.n == 1600 * 20,
    "main: tick tích lũy 32000 mẫu (20×1600)")
check(#SCHEDULED >= 21, "main: mỗi tick tự reschedule")

-- đổi sang im lặng → VAD stop → finish → InfoMessage decode + schedule decode
Record.rms = function() return 0 end
-- speech_s đã ~2s ≥ 0.5 → silence 1.2s (12 tick) → stop
for _ = 1, 13 do
    if Main._get_session() then Main._tick() end
end
check(Main._get_session() == nil, "main: VAD stop → session kết thúc")
check(#UNSCHEDULED >= 1, "main: finish unschedule tick")
local found_decode_msg = false
for _, w in ipairs(SHOWN) do
    if w._kind == "info" and tostring(w.text):find("Đang nhận dạng", 1, true) then
        found_decode_msg = true
    end
end
check(found_decode_msg, "main: hiện InfoMessage 'Đang nhận dạng…'")

-- chạy callback decode vừa schedule (forceRePaint + pcall → insert)
local decode_cb = SCHEDULED[#SCHEDULED]
check(type(decode_cb) == "function", "main: decode được scheduleIn(0.1)")
decode_cb()
check(decode_called == 1, "main: decode được gọi 1 lần")
check(d_sess._settext == "cau tra loi",
    "main: kết quả decode insert vào target dialog")

-- bấm lần 2 = dừng sớm (session đang mở → on_mic → finish early)
Record.rms = function() return 0.1 end
Main._on_mic(d_sess) -- start lại
check(Main._get_session() ~= nil, "main: start lại được")
Main._on_mic(d_sess) -- bấm lần 2 → early stop
check(Main._get_session() == nil, "main: bấm lần 2 → dừng sớm (early)")

--------------------------------------------------------------------------------
-- 9. MAIN: shutdown dọn sạch
--------------------------------------------------------------------------------

Record.rms = function() return 0.1 end
Main._on_mic(nil)
check(Main._get_session() ~= nil, "main: start cho shutdown test")
local inst = setmetatable({ ui = nil }, { __index = Main })
inst:_shutdown()
check(Main._get_session() == nil, "main: shutdown → dừng session (close)")
check(#UNSCHEDULED >= 1, "main: shutdown unschedule tick")

-- zone registration: ui stub
local reg = {}
local ui_stub = {
    _zones = { existing_zone_1 = {}, existing_zone_2 = {} },
    registerTouchZones = function(_, zones) reg = zones end,
    unRegisterTouchZones = function() end,
}
local inst2 = setmetatable({ ui = ui_stub }, { __index = Main })
inst2:onReaderReady()
check(#reg == 1 and reg[1].id == "voiceinput_tap",
    "main: onReaderReady đăng ký zone voiceinput_tap")
check(type(reg[1].overrides) == "table" and #reg[1].overrides == 2,
    "main: zone overrides chứa 2 zone hiện có")
check(reg[1].screen_zone.ratio_w == 1, "main: zone fullscreen")
-- handler ngoài rect → false
local h_out = reg[1].handler({ pos = { x = 5, y = 5 } })
check(h_out == false, "main: zone handler ngoài rect → false")
inst2:_shutdown()
check(inst2._zones_on == false, "main: shutdown gỡ zone")

--------------------------------------------------------------------------------
-- 10. MAIN: menu toggle
--------------------------------------------------------------------------------

local menu = {}
inst2:addToMainMenu(menu)
check(menu.voiceinput_toggle ~= nil, "main: menu toggle tồn tại")
local before = G_reader_settings.data[Main._PREF_BUTTON]
menu.voiceinput_toggle.callback()
local after = G_reader_settings.data[Main._PREF_BUTTON]
check(after == (not (before == nil or before)),
    "main: menu callback đảo pref (mặc định true → false)")
G_reader_settings.data[Main._PREF_BUTTON] = nil -- reset

-- restore record/decode
Record.start, Record.stop, Record.read_chunk = orig.start, orig.stop, orig.read_chunk
Record.rms, Record.get_buf = orig.rms, orig.get_buf
Asr.decode = orig_decode
Asr.available = orig_available

--------------------------------------------------------------------------------
-- 11. Keywords bắt buộc trong source (bundle check → V-PACK F7)
--------------------------------------------------------------------------------

local rec_src = read_file("plugins/voiceinput.koplugin/record.lua") or ""
local main_src = read_file("plugins/voiceinput.koplugin/main.lua") or ""
local kw = {
    { rec_src, "AudioRecord", "record: keyword AudioRecord" },
    { rec_src, "READ_NON_BLOCKING", "record: keyword non-blocking read" },
    { rec_src, "GetStaticMethodID", "record: keyword static minBufferSize" },
    { rec_src, "vad_feed", "record: keyword vad_feed" },
    { rec_src, "NewGlobalRef", "record: keyword GlobalRef" },
    { main_src, "voiceinput_tap", "main: keyword zone id" },
    { main_src, "requestPermission", "main: keyword permission" },
    { main_src, "addTextToInput", "main: keyword insert" },
    { main_src, "setClipboardText", "main: keyword clipboard fallback" },
    { main_src, "_voiceinput_patched", "main: keyword patch guard" },
    { asr_src, "SherpaOnnxOfflineRecognizerConfig", "asr: keyword config" },
    { asr_src, "greedy_search", "asr: keyword decoding method" },
}
for _, k in ipairs(kw) do
    check(k[1]:find(k[2], 1, true) ~= nil, k[3])
end

-- fetch-asr + CREDITS tồn tại (F1)
check(read_file("tools/fetch-asr.py") ~= nil, "f1: fetch-asr.py tồn tại")
check(read_file("data/asr/CREDITS.md") ~= nil, "f1: CREDITS.md tồn tại")
check(read_file("data/asr/encoder.int8.onnx", "rb") ~= nil,
    "f1: encoder.int8.onnx tồn tại")

--------------------------------------------------------------------------------

print(string.format("RESULT: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
print("VOICEINPUT_VERIFY_OK")
os.exit(0)
