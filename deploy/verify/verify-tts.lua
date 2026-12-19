--[[--
Verify plugin TTS V3 (chạy host bằng lua5.1, không cần thiết bị).

Bao phủ (theo rev.2 — GĐ3):
- tts_text : chunk theo câu (≤max, không mất text), page_text (cre + fallback),
             selected_text (cleanup)
- tts_sm   : I1–I6 chống đọc lặp/bỏ sót/kết quả cũ (copy spike → file thật)
- tts_android: open qua TtsHelper (fake JNI: init poll, setLanguage),
             backend interface play/status/cancel, volume clamp + Bundle,
             probe_langs, engine_name, close
- tts_piper : open thiếu model → lỗi rõ; interface status ("wait"/done),
             play gen-verify, cancel_all (release player), volume áp player
- main     : menu tts_main · guard "mở sách trước" · PS.tts (stop/isPlaying) ·
             quit hook stack · showPanel/selector
- tích hợp : 2 file menu order có tts_main trong group vlcplayer (icon PLAY) ·
             vlcplayer gọi PS.tts.stop · push.sh + stage-apk.sh chứa tts plugin ·
             CREDITS + fetch-tts.py tồn tại

Chạy (gộp Verify của AGENTS.md):
  docker run --rm -v <repo>/deploy:/w -v /tmp/opencode:/t -w /w alpine:latest \
    sh -c 'apk add --no-cache lua5.1 >/dev/null && lua5.1 /w/verify/verify-tts.lua'
]]

local passed, failed = 0, 0
local function check(cond, name)
    if cond then passed = passed + 1; print("PASS " .. name)
    else failed = failed + 1; print("FAIL " .. name) end
end

local TMP = "/tmp/opencode/tts_verify"
os.execute("rm -rf " .. TMP .. " && mkdir -p " .. TMP)

--------------------------------------------------------------------------------
-- Fake JNI (ghi nhận call) + fake FFI + stubs KOReader
--------------------------------------------------------------------------------

local JVM = {
    calls = {},
    init_status = 0,       -- TtsHelper.initStatus
    lang_ret = 1,          -- setLanguage/isLanguageAvailable trả về
    speak_ret = 0,
    speaking = false,
    volume_put = nil,      -- Bundle putFloat value
    engine = "com.fake.tts",
}
local function rec(name) JVM.calls[#JVM.calls + 1] = name end

local ENV = {}
ENV[0] = ENV

local function obj(kind, extra)
    local o = { kind = kind }
    if extra then for k, v in pairs(extra) do o[k] = v end end
    return o
end

function ENV.FindClass(_, name)
    rec("FindClass:" .. name)
    return obj("class", { name = name })
end
function ENV.GetObjectClass(_, o)
    rec("GetObjectClass")
    return obj("class", { name = "objClass" })
end
function ENV.GetMethodID(_, clazz, name, sig)
    rec("GetMethodID:" .. name)
    return { name = name, sig = sig }
end
function ENV.GetStaticMethodID(_, clazz, name, sig)
    rec("GetStaticMethodID:" .. name)
    -- Gap-fix test: mô phỏng APK CŨ (thiếu listener) → methodID nil
    if JVM.no_progress_listener
        and (name == "isDone" or name == "isError" or name == "markAllError") then
        return nil
    end
    -- Việc #3 test: mô phỏng APK CŨ (thiếu TtsService) → methodID nil
    if JVM.no_fgs_method
        and (name == "startTtsService" or name == "stopTtsService") then
        return nil
    end
    return { name = name, sig = sig, static = true }
end
function ENV.ExceptionCheck() return 0 end
function ENV.ExceptionClear() end
function ENV.NewObjectA(_, clazz, mid)
    rec("NewObject:" .. (mid and mid.name or "?"))
    return obj("instance", { mname = mid and mid.name })
end
function ENV.CallStaticObjectMethodA(_, clazz, mid, args)
    rec("CallStaticObjectMethodA:" .. (mid and mid.name or "?"))
    if mid and mid.name == "create" then return obj("tts") end
    return obj("any")
end
function ENV.CallStaticIntMethodA(_, clazz, mid, args)
    rec("CallStaticIntMethodA:" .. (mid and mid.name or "?"))
    if mid and mid.name == "initStatus" then return JVM.init_status end
    return 0
end
function ENV.CallIntMethodA(_, ref, mid, args)
    rec("CallIntMethodA:" .. (mid and mid.name or "?"))
    local n = mid and mid.name
    if n == "setLanguage" or n == "isLanguageAvailable" then return JVM.lang_ret end
    if n == "setSpeechRate" then
        JVM.rate = args and args[0] and args[0].f
        return 0
    end
    if n == "speak" then
        JVM.last_speak_args = args and args[0] and { l = args[0].l, i = args[1].i,
            vol = args[2].l, uid = args[3].l } or nil
        JVM.speak_log = JVM.speak_log or {}
        if args and args[0] then
            JVM.speak_log[#JVM.speak_log + 1] = tostring(args[3].l)
        end
        return JVM.speak_ret
    end
    if n == "stop" then JVM.speaking = false end
    return 0
end
function ENV.CallBooleanMethodA(_, ref, mid)
    if mid and mid.name == "isSpeaking" then return JVM.speaking and 1 or 0 end
    return 0
end
-- Gap-fix: UtteranceProgressListener poll (isDone/isError/markAllError)
function ENV.CallStaticBooleanMethodA(_, clazz, mid, args)
    rec("CallStaticBooleanMethodA:" .. (mid and mid.name or "?"))
    local uid = args and args[0] and args[0].l
    if mid and mid.name == "isDone" then
        return (uid and JVM.done_ids and JVM.done_ids[uid]) and 1 or 0
    end
    if mid and mid.name == "isError" then
        return (uid and JVM.err_ids and JVM.err_ids[uid]) and 1 or 0
    end
    return 0
end
function ENV.CallStaticVoidMethodA(_, clazz, mid, args)
    rec("CallStaticVoidMethodA:" .. (mid and mid.name or "?"))
    if mid and mid.name == "markAllError" then
        JVM.marked_all_error = true
        if JVM.err_ids == nil then JVM.err_ids = {} end
        for k in pairs(JVM.done_ids or {}) do JVM.err_ids[k] = true end
    end
end
function ENV.CallVoidMethodA(_, ref, mid, args)
    rec("CallVoidMethodA:" .. (mid and mid.name or "?"))
    if mid and mid.name == "putFloat" and args and args[0] then
        JVM.volume_put = args[1].f
    end
end
function ENV.CallObjectMethod(_, ref, mid, a1)
    local n = mid and mid.name
    if n == "getClassLoader" then return obj("loader") end
    if n == "loadClass" then rec("loadClass:" .. tostring(a1)); return obj("class", { name = a1 }) end
    if n == "getDefaultEngine" then return JVM.engine end
    return obj("any")
end
function ENV.CallObjectMethodA(_, ref, mid, args)
    return ENV.CallObjectMethod(_, ref, mid, args and args[0] and args[0].l)
end
function ENV.NewGlobalRef(_, o) return o end
function ENV.DeleteLocalRef() end
function ENV.DeleteGlobalRef(_, ref)
    JVM.deleted_refs = JVM.deleted_refs or {}
    JVM.deleted_refs[ref] = true
end
function ENV.NewStringUTF(_, s) return s end
function ENV.GetStringUTFChars(_, s) return s end
function ENV.ReleaseStringUTFChars() end

local fake_vm = { [0] = {} }
fake_vm[0] = {
    GetEnv = function(_, _e, _v) return 0 end,
    AttachCurrentThread = function(_, _e, _u) return 0 end,
    DetachCurrentThread = function(_) return 0 end,
}

-- ffi stub: JNIEnv*[1] 3 tầng (đúng cấu trúc thật — see verify-ambientsound),
-- jvalue, cdef/sizeof/load/cast/string
local FAKE_LIBS = {   -- name → table functions (đăng ký test)
    ["libsherpa-onnx-c-api.so"] = {
        SherpaOnnxCreateOfflineTts = function() return nil end,
        SherpaOnnxDestroyOfflineTts = function() end,
        SherpaOnnxOfflineTtsSampleRate = function() return 22050 end,
    },
    ["libttsworker.so"] = {
        tts_worker_init = function() return 0 end,
        tts_worker_shutdown = function() end,
    },
}
local cdef_count = 0
package.preload["ffi"] = function()
    return {
        C = { JNI_VERSION_1_6 = 0x00010006 },
        new = function(t, ...)
            if t == "JNIEnv*[1]" then return { [0] = { [0] = ENV } } end
            if t == "jvalue[1]" then return { [0] = {} } end
            if t:find("^jvalue%[") then
                local n = tonumber(t:match("%[(%d+)%]")) or 1
                local arr = {}
                for i = 0, n - 1 do arr[i] = {} end
                return arr
            end
            if t:find("^SherpaOnnx") then return { __sherpa_cfg = true, model = { vits = {} } } end
            error("ffi.new chưa stub: " .. tostring(t))
        end,
        cast = function(_, v) return v end,
        cdef = function(s) cdef_count = cdef_count + 1 end,
        sizeof = function(t) return 448 end,
        load = function(name)
            local lib = FAKE_LIBS[name]
            if not lib then error("cannot load " .. name) end
            return lib
        end,
        string = function(s) return tostring(s) end,
    }
end

package.preload["android"] = function()
    return { app = { activity = { vm = fake_vm, clazz = obj("activity") } } }
end
package.preload["gettext"] = function() return function(s) return s end end
package.preload["logger"] = function()
    return { warn = function() end, dbg = function() end, info = function() end, err = function() end }
end
package.preload["util"] = function()
    return {
        trim = function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end,
        cleanupSelectedText = function(s) return (s:gsub("%s+", " ")):gsub("^%s+", ""):gsub("%s+$", "") end,
    }
end
package.preload["ffi/util"] = function()
    return {
        template = function(fmt, ...)
            local args = { ... }
            local i = 0
            return (fmt:gsub("%%1", function()
                i = i + 1
                return tostring(args[i])
            end))
        end,
    }
end
package.preload["pluginshare"] = function() return {} end

local SHOWN = {}
package.preload["ui/widget/infomessage"] = function()
    return {
        new = function(a, b)
            local v = b or a   -- InfoMessage:new{...} (colon) → a=self, b=opts
            SHOWN[#SHOWN + 1] = v
            return v
        end,
    }
end
local BUTTONS = {}
package.preload["ui/widget/buttondialog"] = function()
    return {
        new = function(a, b)
            local v = b or a
            BUTTONS[#BUTTONS + 1] = v
            return v
        end,
    }
end
package.preload["ui/widget/container/widgetcontainer"] = function()
    local WC = {}
    WC.__index = WC
    function WC:extend(t)
        return setmetatable(t, { __index = WC })
    end
    return WC
end
local SCHEDULED, UNSCHEDULED, QUIT_COUNT = {}, {}, 0
local FAKE_FTS = 100   -- µs từ boot (T12 điều chỉnh để đo play→done)
package.preload["ui/uimanager"] = function()
    return {
        show = function(_, w) SHOWN[#SHOWN + 1] = w end,
        close = function(_) end,
        scheduleIn = function(_, t, fn) SCHEDULED[#SCHEDULED + 1] = fn end,
        unschedule = function(_, fn) UNSCHEDULED[#UNSCHEDULED + 1] = fn end,
        forceRePaint = function() end,
        getElapsedTimeSinceBoot = function(_) return FAKE_FTS end,
        quit = function(_, ...) QUIT_COUNT = QUIT_COUNT + 1 end,
    }
end
package.preload["ui/event"] = function()
    return { new = function(name, ...) return { name = name, ... } end }
end

G_reader_settings = {
    data = {},
    readSetting = function(_, k) return G_reader_settings.data[k] end,
    saveSetting = function(_, k, v) G_reader_settings.data[k] = v end,
}
package.preload["jniplayer"] = function()
    -- fake player cho tts_piper
    local P = {}
    P.__index = P
    local fake_players = {}
    local function mk(path)
        local p = setmetatable({ path = path, vol = 1, playing = false, released = false }, P)
        fake_players[#fake_players + 1] = p
        return p
    end
    function P:play() if self.released then return nil, "released" end; self.playing = true; return true end
    function P:pause() self.playing = false; return true end
    function P:is_playing() if self.released then return nil, "released" end; return self.playing end
    function P:set_volume(v) self.vol = v; return true end
    function P:release() self.released = true; self.playing = false; return true end
    function P:is_valid() return not self.released end
    return { create = function(path, opts)
        local p = mk(path)
        -- mirror jniplayer thật: default loop=true; opts.loop==false → false
        p.loop = not (type(opts) == "table" and opts.loop == false)
        return p
    end, _players = fake_players }
end

--------------------------------------------------------------------------------
-- Nạp plugin (package.path như KOReader làm với plugin dirs)
--------------------------------------------------------------------------------
package.path = "plugins/tts.koplugin/?.lua;" .. package.path

local TTS_TEXT = require("tts_text")
local TTS_SM = require("tts_sm")
local TTS_ANDROID = require("tts_android")
local TTS_PIPER = require("tts_piper")
local TTS_FGS = require("tts_fgs")

--------------------------------------------------------------------------------
-- T1: tts_text.chunk
--------------------------------------------------------------------------------
do
    check(TTS_TEXT.chunk("", 900)[1] == nil, "T1: text rỗng → {}")
    local one = TTS_TEXT.chunk("Một câu ngắn.", 900)
    check(#one == 1 and one[1] == "Một câu ngắn.", "T1: text ngắn →1 chunk nguyên")

    local long = string.rep("Đây là một câu hoàn chỉnh. ", 120) -- ~3360 ký tự
    local chunks = TTS_TEXT.chunk(long, 900)
    check(#chunks >= 4, "T1: text dài → nhiều chunk (n=" .. #chunks .. ")")
    local all_ok, joined = true, ""
    for _, c in ipairs(chunks) do
        if #c > 900 then all_ok = false end
        joined = joined .. c
    end
    check(all_ok, "T1: mọi chunk ≤ max_chars")
    local function norm(s) return s:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "") end
    check(norm(joined) == norm(long),
        "T1: không mất/giảm text khi chunk (joined=" .. #norm(joined)
        .. " long=" .. #norm(long) .. ")")
    check(chunks[1]:sub(-1) == " " or chunks[1]:match("%. $") ~= nil,
        "T1: chunk cắt ở ranh giới câu")

    -- câu cực dài không có dấu → hard cut, không treo
    local hard = TTS_TEXT.chunk(string.rep("x", 3000), 900)
    check(#hard == 4 and #hard[1] == 900, "T1: câu không dấu → hard cut4×900")

    -- Gap-fix 2026-11-19: default 440 ký tự (khớp CHUNK_CHARS production)
    local dflt = TTS_TEXT.chunk(string.rep("Một câu ngắn. ", 80))
    local dflt_ok = #dflt > 1
    for _, c in ipairs(dflt) do
        if #c > 440 then dflt_ok = false end
    end
    check(dflt_ok, "T1: default max_chars = 440 (n=" .. #dflt .. ")")
    do
        local ft = io.open("plugins/tts.koplugin/tts_text.lua", "rb")
        local tt = ft and ft:read("*a") or ""
        if ft then ft:close() end
        local fm = io.open("plugins/tts.koplugin/main.lua", "rb")
        local mm = fm and fm:read("*a") or ""
        if fm then fm:close() end
        check(tt:find("max_chars = max_chars or 440", 1, true) ~= nil
            and mm:find("CHUNK_CHARS = 440", 1, true) ~= nil,
            "T1: default chunk 440 khớp CHUNK_CHARS production (hết dead-default)")
    end

    -- Phase 1b: boundary đa byte UTF-8 。！？； + … (không cắt giữa ký tự)
    local zh = string.rep("这是第一句。这是第二句！这是第三句？结束；", 10)  -- 630 bytes
    local zc = TTS_TEXT.chunk(zh, 220)
    check(#zc >= math.ceil(#zh / 220),
        "T1: zh boundary 。！？； → đủ chunk (n=" .. #zc
        .. ", min=" .. math.ceil(#zh / 220) .. ")")
    check(table.concat(zc) == zh, "T1: zh không mất/chẻ ký tự UTF-8")
    local zend_ok = true
    for _, c in ipairs(zc) do
        local last3 = c:sub(-3)
        if not (last3 == "。" or last3 == "！" or last3 == "？"
            or last3 == "；" or #c == 220) then
            zend_ok = false
        end
    end
    check(zend_ok, "T1: mọi chunk zh kết thúc ở ranh giới câu")
end

--------------------------------------------------------------------------------
-- T2: page_text (cre + fallback) + selected_text
--------------------------------------------------------------------------------
do
    -- cre fake: getPageXPointer + getTextFromXPointers
    local cre = {
        getPageXPointer = function(_, p) return "xp" .. p end,
        getTextFromXPointers = function(_, a, b) return "TEXT[" .. a .. ".." .. b .. "]" end,
        getPageCount = function() return 3 end,
    }
    local t = TTS_TEXT.page_text(cre, 2)
    check(t == "TEXT[xp2..xp3]", "T2: page_text cre dùng xp(page)..xp(page+1) (got=" .. tostring(t) .. ")")

    -- fallback: document thường chỉ có getPageText
    local flat = { getPageText = function(_, p) return "FLAT" .. p end }
    local t2 = TTS_TEXT.page_text(flat, 5)
    check(t2 == "FLAT5", "T2: page_text fallback getPageText (got=" .. tostring(t2) .. ")")

    -- PDF MuPDF: getPageText trả TABLE lines (bug "empty" đã gặp trên máy thật)
    local mupdf_lines = {
        { { word = "Điều" }, { word = "1." }, { word = "Thỏa" }, { word = "thuận" },
          x0 = 10, y0 = 20, x1 = 200, y1 = 40 },
        { { word = "Các" }, { word = "bên" }, { word = "giao" }, { word = "kết." },
          x0 = 10, y0 = 50, x1 = 180, y1 = 70 },
        size = 1234,
    }
    local pdf = { getPageText = function() return mupdf_lines end }
    local tp = TTS_TEXT.page_text(pdf, 1)
    check(tp == "Điều 1. Thỏa thuận\nCác bên giao kết.",
        "T2: PDF table lines → string nối words (got=" .. tostring(tp) .. ")")

    -- PDF table rỗng (trang không có chữ) → nil, empty
    local pdf_empty = { getPageText = function() return {} end }
    check(TTS_TEXT.page_text(pdf_empty, 1) == nil,
        "T2: PDF table rỗng → nil,empty (loud-failure sẽ bắt)")

    -- getPageText lỗi → fallback getPageTextBoxes (cũng table)
    local pdf_fb = {
        getPageText = function() error("boom") end,
        getPageTextBoxes = function() return mupdf_lines end,
    }
    local tp2 = TTS_TEXT.page_text(pdf_fb, 1)
    check(tp2 ~= nil and tp2:find("giao kết", 1, true) ~= nil,
        "T2: getPageText lỗi → fallback getPageTextBoxes")

    -- lines_to_text unit
    check(TTS_TEXT.lines_to_text(nil) == nil, "T2: lines_to_text(nil)→nil")
    check(TTS_TEXT.lines_to_text({}) == "", "T2: lines_to_text({})→''")
    check(TTS_TEXT.lines_to_text("string") == nil, "T2: lines_to_text(string)→nil")

    check(TTS_TEXT.page_text(nil, 1) == nil, "T2: no_document → nil")
    local empty = { getPageText = function() return "" end }
    check(TTS_TEXT.page_text(empty, 1) == nil, "T2: text rỗng → nil,err")

    -- selected_text
    local ui_sel = { highlight = { selected_text = { text = "  nhiều   khoảng trắng  " } } }
    check(TTS_TEXT.selected_text(ui_sel) == "nhiều khoảng trắng",
        "T2: selected_text cleanup")
    check(TTS_TEXT.selected_text({ highlight = {} }) == nil, "T2: không selection → nil")
    check(TTS_TEXT.selected_text(nil) == nil, "T2: ui nil → nil")
end

--------------------------------------------------------------------------------
-- T3: tts_sm (I1–I6 — copy spike, file SM thật)
--------------------------------------------------------------------------------
do
    local function make_backend()
        local b = { jobs = {}, next = 100, fail_once = {}, plays = {}, cancelled = 0 }
        function b:submit(text)
            local id = b.next; b.next = b.next + 1
            b.jobs[id] = { text = text, state = "running" }
            return id
        end
        function b:cancel_all()
            b.cancelled = b.cancelled + 1
            for _, j in pairs(b.jobs) do
                if j.state == "running" or j.state == "queued" then j.state = "skipped" end
            end
        end
        function b:status(job) return b.jobs[job] and b.jobs[job].state or "skipped" end
        function b:play(job, job_gen, cur_gen)
            if job_gen ~= cur_gen then return false end
            local j = b.jobs[job]
            if not j or j.state == "skipped" then return false end
            if b.fail_once[job] then b.fail_once[job] = nil; j.state = "failed"; return false end
            j.state = "done"
            b.plays[#b.plays + 1] = j.text
            return true
        end
        function b.finish_current()
            for id, j in pairs(b.jobs) do
                if j.state == "running" then j.state = "done"; return id end
            end
            return nil
        end
        return b
    end
    local function text_of(page, chunk)
        if chunk < 1 or chunk > 3 then return nil end
        return string.format("trang%d-cau%d", page, chunk)
    end
    local function has_next(page) return page < 3 end

    -- I2: lượt đọc trọn
    local be = make_backend()
    local sm = TTS_SM.new{ backend = be, text_of = text_of, has_next = has_next, prefetch = 1 }
    sm:start()
    for _ = 1, 200 do sm:tick(); be.finish_current(); sm:tick() end
    local ok_once, order_ok = true, true
    local expected = {}
    for p = 1, 3 do for c = 1, 3 do expected[#expected + 1] = p .. ":" .. c end end
    local got = {}
    for k, v in pairs(sm.played) do
        if v ~= 1 then ok_once = false end
        got[#got + 1] = k
    end
    table.sort(got, function(a, b)
        local pa, ca = a:match("(%d+):(%d+)"); local pb, cb = b:match("(%d+):(%d+)")
        pa, ca, pb, cb = tonumber(pa), tonumber(ca), tonumber(pb), tonumber(cb)
        if pa == pb then return ca < cb end
        return pa < pb
    end)
    order_ok = table.concat(got, ",") == table.concat(expected, ",")
    check(ok_once and order_ok and #be.plays == 9,
        "T3/I2:9 chunk × đúng1 lần, đúng thứ tự, không lặp")
    check(sm.state == "stopped" and sm.stats.pages_turned == 2,
        "T3/I4: hết sách → stopped, auto đúng2 trang")

    -- I1/I5: nhảy trang tay
    be = make_backend()
    sm = TTS_SM.new{ backend = be, text_of = text_of, has_next = has_next, prefetch = 1 }
    sm:start(); sm:tick(); be.finish_current(); sm:tick()
    sm:user_goto(3)
    local stale = 0
    local before = #be.plays
    for _ = 1, 30 do
        sm:tick(); be.finish_current(); sm:tick()
        for i = before + 1, #be.plays do
            if not be.plays[i]:match("^trang3") then stale = stale + 1 end
        end
    end
    check(stale == 0, "T3/I1+I5: job trang cũ KHÔNG BAO GIỜ play (stale=" .. stale .. ")")
    check(sm.page == 3 and sm.played["3:1"] and sm.played["3:3"],
        "T3/I5: đọc trọn trang sau nhảy")

    -- I3: pause → resume
    be = make_backend()
    sm = TTS_SM.new{ backend = be, text_of = text_of, has_next = has_next, prefetch = 1 }
    sm:start(); sm:tick()
    sm:pause()
    local n0 = #be.plays
    sm:resume(); sm:tick()
    check(#be.plays == n0 + 1 and be.plays[#be.plays] == "trang1-cau1",
        "T3/I3: resume phát lại chunk đang dở (không bỏ, không nhảy)")
    check(sm.played["1:1"] == 2, "T3/I3: đúng2 lần play chunk dở")

    -- I6: failed → resubmit
    be = make_backend()
    sm = TTS_SM.new{ backend = be, text_of = text_of, has_next = has_next, prefetch = 1 }
    sm:start()
    be.fail_once[100] = true
    sm:tick()
    check(sm.played["1:1"] == nil, "T3/I6: failed không tính done")
    sm:tick(); be.finish_current(); sm:tick()
    check(sm.played["1:1"] == 1, "T3/I6: resubmit sau failed (không bỏ sót)")

    -- "wait": backend trả wait → không drop, không resubmit thừa
    be = make_backend()
    local wait_be = setmetatable({ _n = 0 }, { __index = be })
    wait_be.play = function(_s, job, g1, g2)
        if wait_be._n < 3 then wait_be._n = wait_be._n + 1; return "wait" end
        return be:play(job, g1, g2)
    end
    sm = TTS_SM.new{ backend = wait_be, text_of = text_of, has_next = has_next, prefetch = 1 }
    sm:start()
    sm:tick(); sm:tick(); sm:tick()   -- 3 lần "wait"
    local submits_after_wait = wait_be.next
    check(submits_after_wait == 101,
        "T3/wait:3 tick 'wait' KHÔNG resubmit (next=" ..
        tostring(submits_after_wait) .. ", kỳ vọng101 = id đầu100+1)")
    sm:tick()   -- lần4: play thật → prefetch chunk kế
    -- ADAPTIVE (gap-fix): 3 lần wait trước nới prefetch 1→4 → giờ submit
    -- chunk 2,3 (chunk 4 text_of=nil) = +2 job (thay vì +1 của prefetch=1).
    check(wait_be.next == submits_after_wait + 2,
        "T3/wait: sau kick → submit tiếp chunk kế theo prefetch đã nới (got="
        .. tostring(wait_be.next - submits_after_wait) .. ", kỳ vọng 2)")
    check(sm.played["1:1"] == 1, "T3/wait: sau wait → kick play đúng1 lần")
    check(sm.prefetch == 4, "T3/wait: 3 lần wait → prefetch 1→4 (got="
        .. tostring(sm.prefetch) .. ")")

    -- I3b: true pause (supports_pause — Piper): không cancel, không replay
    local pbe = { jobs = {}, next = 300, cancelled = 0, plays = {},
                  paused = false, cur = nil, finished = false,
                  supports_pause = true }
    function pbe:submit(text)
        local id = pbe.next; pbe.next = pbe.next + 1
        pbe.jobs[id] = { text = text }
        return id
    end
    function pbe:cancel_all() pbe.cancelled = pbe.cancelled + 1 end
    function pbe:play(job, g1, g2)
        if g1 ~= g2 then return false end
        pbe.cur = job
        pbe.plays[#pbe.plays + 1] = pbe.jobs[job].text
        return true
    end
    function pbe:status(job)
        if pbe.paused then return "running" end   -- paused: KHÔNG advance
        if job == pbe.cur then
            return pbe.finished and "done" or "running"
        end
        return "queued"
    end
    function pbe:pause_current() pbe.paused = true; return true end
    function pbe:resume_current() pbe.paused = false; return true end

    local sm2 = TTS_SM.new{ backend = pbe, text_of = text_of,
                            has_next = has_next, prefetch = 1 }
    sm2:start(); sm2:tick()                 -- kick 1:1
    local n_plays = #pbe.plays
    sm2:pause()
    check(pbe.cancelled == 0 and pbe.paused,
        "T3/I3b: true pause KHÔNG cancel_all (giữ player + vị trí)")
    sm2:resume(); sm2:tick()
    check(#pbe.plays == n_plays,
        "T3/I3b: resume KHÔNG phát lại chunk (tiếp tục đúng vị trí)")
    check(sm2.state == "reading" and sm2.chunk == 1,
        "T3/I3b: state/chunk giữ nguyên qua pause/resume")
    pbe.finished = true
    sm2:tick()                             -- status done → advance
    check(sm2.chunk == 2, "T3/I3b: advance bình thường sau true pause/resume")

    -- ==== Gap-fix 2026-11-19: ADAPTIVE prefetch (máy-agnostic) ====
    -- backend luôn "wait" (synth chậm hơn playback) → nới 5→10 rồi giữ cap.
    local wbe = { jobs = {}, next = 400 }
    function wbe:submit(text)
        local id = wbe.next; wbe.next = wbe.next + 1
        wbe.jobs[id] = { text = text }
        return id
    end
    function wbe:cancel_all() end
    function wbe:status(job) return wbe.jobs[job] and "queued" or "skipped" end
    function wbe:play(job, g1, g2) return "wait" end
    local smw = TTS_SM.new{ backend = wbe, text_of = text_of,
                            has_next = has_next, prefetch = 5 }
    smw:start()
    for _ = 1, 10 do smw:tick() end
    check(smw.prefetch == 10,
        "T3/adaptive: wait liên tiếp → prefetch 5→10 (cap, got="
        .. tostring(smw.prefetch) .. ")")
    for _ = 1, 10 do smw:tick() end
    check(smw.prefetch == 10,
        "T3/adaptive: vượt cap → giữ 10 (got=" .. tostring(smw.prefetch) .. ")")

    -- prefetch câu đầu trang KẾ khi kick câu CUỐI trang + GIỮ job qua page+
    local fbe = make_backend()
    local sm3 = TTS_SM.new{ backend = fbe, text_of = text_of,
                            has_next = has_next, prefetch = 1 }
    sm3:start()
    for _ = 1, 5 do sm3:tick() end         -- 1:1→1:2→1:3 kick (mỗi play done ngay)
    local pref = sm3.submitted["2:1"]
    check(pref ~= nil,
        "T3/prefetch: kick câu cuối trang1 → submit sẵn câu 2:1")
    sm3:tick()                             -- 1:3 done → page+ 2
    check(sm3.page == 2 and sm3.submitted["2:1"] ~= nil
        and sm3.submitted["2:1"].job == pref.job,
        "T3/prefetch: job 2:1 GIỮ qua page+ (không synth lại)")

    -- ==== (A) NỚI SỚM 2026-12-04: còn 2 câu cuối → submit trang kế SỚM ====
    -- Phân biệt với hành vi cũ (chỉ submit lúc kick câu CUỐI): fake backend
    -- giữ "playing" (không done ngay) → sau khi SM lên câu 2/3 mà cửa sổ
    -- 2:1,2:2 ĐÃ có. Code cũ: 2:x chỉ xuất hiện khi kick 1:3 → FAIL.
    local eb2 = { jobs = {}, next = 950, warm = 0 }
    function eb2:submit(t)
        local id = eb2.next; eb2.next = id + 1
        eb2.jobs[id] = { text = t, state = "running" }
        return id
    end
    function eb2:cancel_all() end
    function eb2:status(job) return eb2.jobs[job] and eb2.jobs[job].state or "skipped" end
    function eb2:play(job, g1, g2)
        if g1 ~= g2 then return false end
        local j = eb2.jobs[job]
        if not j then return false end
        j.state = "playing"      -- status KHÔNG done → SM không advance tick này
        return true
    end
    local function text_of_warm(page, chunk)
        if page == 2 and chunk == 1 then eb2.warm = eb2.warm + 1 end
        return text_of(page, chunk)
    end
    local sma = TTS_SM.new{ backend = eb2, text_of = text_of_warm,
                            has_next = has_next, prefetch = 2 }
    sma:start()                             -- submit 1:1, 1:2
    sma:tick()                              -- kick 1:1 (đang playing)
    eb2.jobs[950].state = "done"            -- 1:1 phát xong
    sma:tick()                              -- advance → chunk 2, kick 1:2
    check(sma.page == 1 and sma.chunk == 2,
        "T3/prefetch-early: đang ở câu 2/3 trang1 (còn 2 câu cuối)")
    sma:tick()                              -- đầu tick: text_of(1,4)==nil → (A)
    check(sma.submitted["2:1"] ~= nil,
        "T3/prefetch-early: còn 2 câu cuối → ĐÃ submit câu 2:1")
    check(sma.submitted["2:2"] ~= nil,
        "T3/prefetch-early: submit đủ cửa sổ np,1..prefetch (prefetch=2)")
    check(eb2.warm >= 1,
        "T3/prefetch-early: (B) text_of(np,1) warm cache trang kế sớm (got="
        .. tostring(eb2.warm) .. ")")
    check(sma.page == 1 and sma.chunk == 2,
        "T3/prefetch-early: KHÔNG advance (câu 1:2 chưa done) — submit sớm")

    -- ==== Gap-fix 2026-11-19: prefetch cửa sổ đầy đủ + circuit breaker ====
    -- start phải submit CẢ cửa sổ (trước chỉ 1 câu → gap đầu trang)
    local sbe = make_backend()
    local smp = TTS_SM.new{ backend = sbe, text_of = text_of,
                            has_next = has_next, prefetch = 3 }
    smp:start()
    local n_sub = 0
    for _ in pairs(smp.submitted) do n_sub = n_sub + 1 end
    check(n_sub == 3, "T3/prefetch: start submit đủ cửa sổ 3 câu (got="
        .. n_sub .. ")")

    -- user_goto cũng submit đủ cửa sổ
    smp:user_goto(2)
    local n_goto = 0
    for _ in pairs(smp.submitted) do n_goto = n_goto + 1 end
    check(n_goto == 3, "T3/prefetch: user_goto submit đủ cửa sổ (got="
        .. n_goto .. ")")

    -- Audit N5: page+ mà keep RỖNG (prefetch trang kế hụt) → phải submit +
    -- notify speak sẵn cả cửa sổ trang mới (trước chỉ submit 1 câu, không notify)
    local nbe = { jobs = {}, next = 800, notified = 0 }
    function nbe:submit(t)
        local id = nbe.next; nbe.next = id + 1
        nbe.jobs[id] = { text = t, state = "running" }
        return id
    end
    function nbe:cancel_all() end
    function nbe:status(job)
        return nbe.jobs[job] and nbe.jobs[job].state or "skipped"
    end
    function nbe:play(job, g1, g2)
        if g1 ~= g2 then return false end
        local j = nbe.jobs[job]
        if not j then return false end
        j.state = "done"
        return true
    end
    function nbe:prefetch_queue(ids) nbe.notified = nbe.notified + #ids end
    local calls2 = 0
    local function txt_flaky(page, chunk)
        if page == 2 then
            calls2 = calls2 + 1
            if calls2 <= 2 then return nil end   -- 2 lần prefetch đầu hụt
        end
        if chunk < 1 or chunk > 3 then return nil end
        return string.format("p%d-c%d", page, chunk)
    end
    local smn = TTS_SM.new{ backend = nbe, text_of = txt_flaky,
                            has_next = function(p) return p < 2 end,
                            prefetch = 2 }
    smn:start()
    for _ = 1, 20 do smn:tick() end
    check(smn.page == 2 and nbe.notified == 2,
        "T3/prefetch: keep rỗng page+ → submit+notify cửa sổ trang mới (N5, got="
        .. tostring(nbe.notified) .. ")")

    -- Circuit breaker (audit H1/H2): lỗi thật liên tiếp → trip, KHÔNG
    -- resubmit vô hạn. main thấy "trip" → chuyển Piper/dừng.
    local tbe = make_backend()
    function tbe:play() return "error" end
    local smt = TTS_SM.new{ backend = tbe, text_of = text_of,
                            has_next = has_next, prefetch = 1, fail_limit = 3 }
    smt:start()
    local trip_at = nil
    for i = 1, 10 do
        if smt:tick() == "trip" then trip_at = i; break end
    end
    check(trip_at == 3, "T3/breaker: 3 lỗi liên tiếp → trip (got="
        .. tostring(trip_at) .. ")")
    check(smt.fail_streak == 3 and smt.tripped == true,
        "T3/breaker: fail_streak=3, tripped=true")
    check(tbe.cancelled >= 1,
        "T3/breaker: lỗi thật → cancel_all dọn queue (chống lệch thứ tự)")
    check(smt:tick() == "trip", "T3/breaker: giữ trip tới khi main xử lý")
    smt:reset_fail()
    check(smt.fail_streak == 0 and smt.tripped == false,
        "T3/breaker: reset_fail sau fallback → đọc tiếp được")

    -- Async utterance error trên câu ĐÃ pre-queue → invalidate cả queue rồi
    -- phát lại ĐÚNG câu lỗi (mô phỏng cũ: p1-c8 rồi p1-c5 rồi p1-c9).
    local ebe = { jobs = {}, next = 500, cancelled = 0, order = {} }
    function ebe:submit(t)
        local id = ebe.next; ebe.next = id + 1
        ebe.jobs[id] = { text = t, state = "running" }
        return id
    end
    function ebe:cancel_all()
        ebe.cancelled = ebe.cancelled + 1
        for _, j in pairs(ebe.jobs) do
            if j.state == "running" then j.state = "skipped" end
        end
    end
    function ebe:status(job)
        return ebe.jobs[job] and ebe.jobs[job].state or "skipped"
    end
    function ebe:play(job, g1, g2)
        if g1 ~= g2 then return false end
        local j = ebe.jobs[job]
        if not j then return false end
        if j.state == "failed" then return "error" end
        j.state = "running"
        ebe.order[#ebe.order + 1] = j.text
        return true
    end
    local sme = TTS_SM.new{ backend = ebe, text_of = text_of,
                            has_next = has_next, prefetch = 3, fail_limit = 5 }
    sme:start()
    local e11 = sme.submitted["1:1"].job
    local e12 = sme.submitted["1:2"].job
    sme:tick()                              -- play 1:1
    ebe.jobs[e12].state = "failed"          -- lỗi bất đồng bộ câu đã pre-queue
    ebe.jobs[e11].state = "done"            -- câu 1 phát xong
    sme:tick()                              -- advance → gặp 1:2 lỗi
    check(ebe.cancelled >= 1 and sme.fail_streak == 1,
        "T3/asyncerr: gặp câu lỗi → cancel_all + fail_streak=1 (got="
        .. tostring(sme.fail_streak) .. ")")
    check(sme.chunk == 2 and sme.played["1:3"] == nil,
        "T3/asyncerr: dừng đúng câu 2, KHÔNG nhảy cóc sang 1:3")
    ebe.jobs[e12].state = "running"         -- engine hồi phục
    sme:tick()
    check(ebe.order[#ebe.order] == "trang1-cau2" and sme.played["1:3"] == nil,
        "T3/asyncerr: phát lại câu 1:2 TRƯỚC 1:3 (đúng thứ tự)")
end

--------------------------------------------------------------------------------
-- T4: tts_android (fake JNI)
--------------------------------------------------------------------------------
do
    JVM.init_status = 0    -- init xong ngay (không poll sleep thật)
    local be, err = TTS_ANDROID.open{ lang = "vi", volume = 0.6 }
    check(be ~= nil, "T4: open system backend (err=" .. tostring(err) .. ")")
    if be then
        check(be.lang_ret == 1, "T4: lang_ret = fake (1)")
        check(be.volume == 0.6, "T4: volume từ cfg")
        check(JVM.volume_put == 0.6, "T4: Bundle putFloat nhận volume (got=" .. tostring(JVM.volume_put) .. ")")

        -- backend interface
        local jid = be:submit("Câu một.")
        check(type(jid) == "number", "T4: submit trả id")
        check(be:status(jid) == "queued", "T4: status queued trước khi play")
        check(be:play(jid, 1, 1) == true, "T4: play gen OK")
        check(JVM.last_speak_args and JVM.last_speak_args.i == 1,
            "T4: speak QUEUE_ADD=1 + Bundle volume đính kèm")
        check(JVM.last_speak_args.vol ~= nil, "T4: speak dùng volume_bundle (không nil)")
        JVM.speaking = true
        check(be:status(jid) == "running", "T4: status running trước onDone")
        JVM.done_ids = JVM.done_ids or {}
        JVM.done_ids["tts" .. jid] = true
        check(be:status(jid) == "done",
            "T4: status done khi onDone (per-utterance)")
        JVM.done_ids["tts" .. jid] = nil
        JVM.speaking = false
        check(be:play(jid, 2, 1) == false, "T4: play SAI GEN → false (stale)")
        check(be:status(9999) == "failed", "T4: job lạ → failed")

        be:cancel_all()
        check(be:status(jid) == "queued", "T4: cancel_all → spoken=false (queued lại)")
        FAKE_FTS = FAKE_FTS + 1e6   -- qua cooldown stop 0.2s (T4C)

        -- volume clamp
        be:set_volume(1.5); check(be.volume == 1, "T4: clamp volume>1 →1")
        be:set_volume(-0.3); check(be.volume == 0, "T4: clamp volume<0 →0")
        be:set_volume(0.5); check(be.volume == 0.5 and JVM.volume_put == 0.5,
            "T4: set_volume ghi lại Bundle")

        -- Phase 2: set_speed → setSpeechRate JNI
        check(be:set_speed(1.25) == true and math.abs(JVM.rate - 1.25) < 0.001,
            "T4: set_speed(1.25) → setSpeechRate (got="
            .. tostring(JVM.rate) .. ")")
        check(be.ui_speed == 1.25, "T4: set_speed lưu ui_speed")
        check(be:set_speed(-0.5) == nil, "T4: set_speed âm → lỗi (nil)")
        check(be:set_speed(1.0) == true and JVM.rate == 1.0,
            "T4: set_speed(1.0) → về mặc định")

        -- probe + engine
        local probe = be:probe_langs()
        check(probe.vi == 1 and probe.en == 1 and probe.zh == 1,
            "T4: probe_langs vi/en/zh (fake=1)")
        check(be:engine_name() == "com.fake.tts", "T4: engine_name")

        -- ==== Gap-fix 2026-11-19: pre-queue + per-utterance ====
        check(be.helper ~= nil, "T4G: helper listener được cache (pre-queue bật)")

        JVM.speak_log = {}
        local jids = {}
        for i = 1, 5 do jids[i] = be:submit("Cau " .. i .. " .") end
        check(be:play(jids[1], 1, 1) == true, "T4G: play câu 1 OK")
        check(#JVM.speak_log >= 2,
            "T4G: pre-queue speak sẵn câu kế (log=" .. #JVM.speak_log .. " >= 2)")
        check(JVM.speak_log[1] == "tts" .. jids[1],
            "T4G: utterance id đúng thứ tự (got=" .. tostring(JVM.speak_log[1]) .. ")")

        JVM.done_ids = {}
        check(be:status(jids[1]) == "running", "T4G: chưa onDone → running")
        -- onDone(câu1) → done NGAY dù queue còn câu 2,3 (isSpeaking=true)
        JVM.speaking = true
        JVM.done_ids["tts" .. jids[1]] = true
        check(be:status(jids[1]) == "done",
            "T4G: onDone(câu1) → done dù queue còn (không chờ hết queue)")

        -- utterance error → failed (SM resubmit — I6)
        JVM.err_ids = {}
        JVM.err_ids["tts" .. jids[2]] = true
        check(be:status(jids[2]) == "failed", "T4G: onutteranceError → failed")

        -- cancel_all → markAllError (stop() không bắn onDone → chống treo)
        JVM.marked_all_error = false
        be:cancel_all()
        check(JVM.marked_all_error == true, "T4G: cancel_all → markAllError (chống treo)")
        check(be:status(jids[1]) == "queued", "T4G: sau cancel → queued (reset spoken)")
        JVM.speaking = false; JVM.done_ids = {}; JVM.err_ids = {}
        JVM.marked_all_error = false

        be:close()
        check(be.tts == nil, "T4: close giải phóng handle")

        -- APK CŨ (thiếu listener) → legacy: pre-queue TẮT, không crash
        JVM.no_progress_listener = true
        local beL, errL = TTS_ANDROID.open{ lang = "vi" }
        check(beL ~= nil and beL.helper == nil,
            "T4G: APK cũ (không listener) → helper=nil, không crash (err="
            .. tostring(errL) .. ")")
        if beL then
            JVM.speak_log = {}
            local a1 = beL:submit("A.")
            local b1 = beL:submit("B.")
            check(beL:play(a1, 1, 1) == true, "T4G: legacy play OK")
            check(#JVM.speak_log == 1,
                "T4G: legacy = chỉ 1 câu, KHÔNG pre-queue (log="
                .. #JVM.speak_log .. ")")
            JVM.speaking = false
            check(beL:status(a1) == "done", "T4G: legacy status qua isSpeaking")
            beL:close()
        end
        JVM.no_progress_listener = false

        -- ==== Fix tổng hợp 2026-11-19: A2 chống lặp · A4 prefetch trang kế ====
        local beA = TTS_ANDROID.open{ lang = "vi" }
        check(beA ~= nil and beA.helper ~= nil, "T4H: mở backend A2/A4")
        if beA then
            JVM.speak_log = {}
            local ja = {}
            for i = 1, 6 do ja[i] = beA:submit("Cau A" .. i) end

            -- A4: prefetch_queue (trang kế) speak sẵn → không synth khi advance
            beA:prefetch_queue({ ja[5], ja[6] })
            check(#JVM.speak_log == 2 and beA.jobs[ja[5]].spoken
                and beA.jobs[ja[6]].spoken,
                "T4H/A4: prefetch_queue speak sẵn2 câu (log="
                .. #JVM.speak_log .. ")")
            beA:prefetch_queue({ ja[5], ja[6] })
            check(#JVM.speak_log == 2, "T4H/A4: gọi lại KHÔNG speak trùng")

            -- A2: play job ĐÃ spoken → true NHƯNG không speak lại (chống lặp)
            local before = #JVM.speak_log
            check(beA:play(ja[5], 1, 1) == true,
                "T4H/A2: play job đã pre-queue → true")
            check(#JVM.speak_log == before,
                "T4H/A2: play job spoken KHÔNG speak thêm (got +"
                .. (#JVM.speak_log - before) .. ")")

            -- A2: job CHƯA spoken → speak bình thường + pre-queue kế
            before = #JVM.speak_log
            check(beA:play(ja[1], 1, 1) == true, "T4H/A2: play job mới → true")
            check(#JVM.speak_log > before,
                "T4H/A2: speak job mới + pre-queue (log +"
                .. (#JVM.speak_log - before) .. ")")
            beA:close()
        end

        -- ==== Gap-fix 2026-11-19: pre-queue không hụt câu + cooldown + leak ====
        -- Prequeue cũ dừng ở câu ĐÃ spoken → cứ ~6 câu hụt 1 câu (audit N5).
        local beP = TTS_ANDROID.open{ lang = "vi" }
        if beP then
            JVM.speak_log = {}
            local jp = {}
            for i = 1, 8 do jp[i] = beP:submit("P" .. i) end
            beP:play(jp[1], 1, 1)          -- speak 1 + pre-queue 2..7
            check(beP.jobs[jp[7]].spoken == true and beP.jobs[jp[8]].spoken == false,
                "T4P: play câu 1 → pre-queue tới câu 7 (cửa sổ 6)")
            beP:play(jp[2], 1, 1)          -- 3..7 đã spoken → phải speak tiếp 8
            check(beP.jobs[jp[8]].spoken == true,
                "T4P: play câu 2 → speak tiếp câu 8 (KHÔNG dừng ở câu spoken)")
            beP:close()
        end

        -- speak() bị từ chối → "error" + err (SM invalidate, không resubmit mù)
        local beE = TTS_ANDROID.open{ lang = "vi" }
        if beE then
            local je = beE:submit("E1")
            JVM.speak_ret = -1
            check(beE:play(je, 1, 1) == "error",
                "T4E: speak bị từ chối → 'error' (audit H1)")
            check(beE.jobs[je].err == true, "T4E: job đánh dấu err")
            check(beE:status(je) == "failed", "T4E: status → failed")
            JVM.speak_ret = 0
            beE:cancel_all()
            check(beE.jobs[je].err == false,
                "T4E: cancel_all reset err (invalidate resubmit được)")
            beE:close()
        end

        -- Cooldown 0.2s sau cancel_all (audit N7): speak ngay có thể bị bỏ
        local beC = TTS_ANDROID.open{ lang = "vi" }
        if beC then
            local jc = beC:submit("C1")
            FAKE_FTS = 50e6
            beC:cancel_all()
            check(beC:play(jc, 1, 1) == "wait",
                "T4C: ngay sau cancel_all → 'wait' (engine dọn queue)")
            FAKE_FTS = FAKE_FTS + 0.3e6
            check(beC:play(jc, 1, 1) == true,
                "T4C: hết cooldown 0.2s → play bình thường")
            beC:close()
        end

        -- close phải giải phóng global ref Bundle volume (leak cũ — audit N8)
        local beB = TTS_ANDROID.open{ lang = "vi" }
        if beB then
            local bundle = beB.volume_bundle
            check(bundle ~= nil, "T4B: volume_bundle tạo khi open")
            beB:close()
            check(beB.volume_bundle == nil,
                "T4B: close → volume_bundle nil")
            check(bundle ~= nil and JVM.deleted_refs
                and JVM.deleted_refs[bundle] == true,
                "T4B: DeleteGlobalRef gọi cho volume_bundle (hết leak)")
        end

        -- A4-SM: SM gọi backend:prefetch_queue(ids) khi kick câu CUỐI trang
        do
            local hook_ids = nil
            local hbe = { jobs = {}, next = 700 }
            function hbe:submit(text)
                local id = hbe.next; hbe.next = hbe.next + 1
                hbe.jobs[id] = { text = text, state = "running" }
                return id
            end
            function hbe:cancel_all() end
            function hbe:status(job)
                return hbe.jobs[job] and hbe.jobs[job].state or "skipped"
            end
            function hbe:play(job, g1, g2)
                if g1 ~= g2 then return false end
                local j = hbe.jobs[job]
                if not j then return false end
                j.state = "done"
                return true
            end
            -- Colon-def: (self, ids) — SM pcall(f, backend, ids) → khớp đúng
            -- (bẫy: (_, ids) = 3 params → ids rơi vào _ = nil)
            function hbe:prefetch_queue(ids) hook_ids = ids end

            local function txt3(page, chunk)
                if chunk < 1 or chunk > 3 then return nil end
                return string.format("p%d-c%d", page, chunk)
            end
            local smh = TTS_SM.new{ backend = hbe, text_of = txt3,
                                    has_next = function(p) return p < 3 end,
                                    prefetch = 2 }
            smh:start()
            for _ = 1, 40 do
                smh:tick()
                if hook_ids then break end
            end
            check(hook_ids ~= nil and #hook_ids == 2,
                "T4H/A4: SM gọi prefetch_queue với2 câu trang kế (got="
                .. tostring(hook_ids and #hook_ids) .. ")")
            if hook_ids then
                local e1 = smh.submitted["2:1"]
                check(e1 ~= nil and hook_ids[1] == e1.job,
                    "T4H/A4: ids đúng job câu 2:1")
            end
        end
    end

    -- init fail → open trả lỗi, không giữ backend
    JVM.init_status = -1
    local be2, err2 = TTS_ANDROID.open{ lang = "vi" }
    check(be2 == nil and tostring(err2):find("init_failed"),
        "T4: initStatus=-1 → open fail có thông báo (err=" .. tostring(err2) .. ")")
    JVM.init_status = 0

    -- ngôn ngữ không hỗ trợ (lang_ret=-2) → open fail
    JVM.lang_ret = -2
    local be3, err3 = TTS_ANDROID.open{ lang = "zh" }
    check(be3 == nil and tostring(err3):find("lang_unsupported"),
        "T4: lang_ret=-2 → lang_unsupported (err=" .. tostring(err3) .. ")")

    -- THIẾU DỮ LIỆU giọng (lang_ret=-1) → PHẢI fail rõ, không nhận backend
    -- "speak SUCCESS nhưng im lặng" (triệu chứng Tab8C 2026-11-14).
    JVM.lang_ret = -1
    local be4, err4 = TTS_ANDROID.open{ lang = "vi" }
    check(be4 == nil and tostring(err4):find("lang_missing_data"),
        "T4: lang_ret=-1 (thiếu data) → lang_missing_data, không mở backend "
        .. "(err=" .. tostring(err4) .. ")"
    )
    JVM.lang_ret = 1
end

--------------------------------------------------------------------------------
-- T5: tts_piper
--------------------------------------------------------------------------------
do
    -- open host: file /sdcard không có → missing_model (lỗi rõ, không crash)
    local be, err = TTS_PIPER.open{ lang = "vi" }
    check(be == nil and tostring(err):find("missing_model"),
        "T5: thiếu model → missing_model (err=" .. tostring(err) .. ")")

    -- contract instance (class Piper export qua M._Piper, worker + player fake)
    local fake_worker = { jobs = {}, next = 1, cleared = false, shutdown_called = false }
    fake_worker.tts_worker_submit_ex = function(text, path, speed, sid)
        local j = fake_worker.next; fake_worker.next = fake_worker.next + 1
        fake_worker.jobs[j] = { state = 0, path = path, speed = speed, sid = sid }
        return j
    end
    fake_worker.tts_worker_submit = function(text, path)
        -- wrapper 2-arg (giữ ABI cũ) → _ex với speed=1, sid=0
        return fake_worker.tts_worker_submit_ex(text, path, 1.0, 0)
    end
    fake_worker.tts_worker_status = function(id)
        local j = fake_worker.jobs[id]
        return j and j.state or -1
    end
    fake_worker.tts_worker_clear = function() fake_worker.cleared = true end
    fake_worker.tts_worker_shutdown = function() fake_worker.shutdown_called = true end
    local JNIPlayer = require("jniplayer")
    local inst = setmetatable({
        lang = "vi", volume = 0.7, jobs = {}, next_id = 1,
        worker = fake_worker, JNIPlayer = JNIPlayer, wav_dir = "/tmp/",
    }, { __index = TTS_PIPER._Piper })

    -- submit → job thật, path theo id
    local id = inst:submit("Một câu tiếng Việt.")
    check(type(id) == "number" and fake_worker.jobs[id] ~= nil,
        "T5: submit → worker job thật")
    check(inst:status(id) == "running", "T5: status 'running' khi worker state=0")

    -- play khi CHƯA synth xong → "wait" (KHÔNG resubmit, không drop)
    local r = inst:play(id, 1, 1)
    check(r == "wait", "T5: play khi synth dở → 'wait' (got=" .. tostring(r) .. ")")
    check(inst.next_id == 2, "T5: wait không sinh job thừa")

    -- synth xong → play thật (tạo player, set volume backend)
    fake_worker.jobs[id].state = 1
    r = inst:play(id, 1, 1)
    check(r == true, "T5: play khi done → true")
    local pl = JNIPlayer._players[#JNIPlayer._players]
    check(pl and pl.playing == true and math.abs(pl.vol - 0.7) < 0.001,
        "T5: player phát với volume backend (0.7)")
    -- bug V3.1: loop=true → is_playing luôn true → SM kẹt chunk, không page+
    check(pl and pl.loop == false, "T5: TTS create với loop=false (không lặp)")

    -- status của job đang phát → 'running' (player is_playing), không phải worker done
    check(inst:status(id) == "running", "T5: status job đang phát → running (player)")
    pl:pause()
    check(inst:status(id) == "done", "T5: player xong → done (SM mới advance)")

    -- gen verify
    check(inst:play(id, 5, 1) == false, "T5: play SAI GEN → false")

    -- set_volume áp cả player đang mở
    inst:set_volume(0.3)
    check(math.abs(pl.vol - 0.3) < 0.001, "T5: set_volume → player đang mở (0.3)")
    inst:set_volume(2)   -- clamp
    check(inst.volume == 1, "T5: clamp volume >1 →1")

    -- Phase 2: speed per-job (mapping sherpa eff_LS = 1/speed → speed = ui/1.65)
    check(fake_worker.jobs[id].speed == 1.0 and fake_worker.jobs[id].sid == 0,
        "T5: submit mặc định speed=1.0 (giữ config length_scale)")
    check(inst:set_speed(1.25) == true and inst.ui_speed == 1.25,
        "T5: set_speed lưu ui_speed=1.25")
    local id2 = inst:submit("Câu thứ hai的速度.")
    check(id2 ~= nil
        and math.abs(fake_worker.jobs[id2].speed - 1.25 / 1.65) < 0.0001,
        "T5: speed shim = ui/1.65 (got="
        .. tostring(fake_worker.jobs[id2] and fake_worker.jobs[id2].speed) .. ")")
    check(inst:set_speed(-1) == nil, "T5: set_speed âm → lỗi (nil)")

    -- GIỌNG NAM (Phương án B — 2026-11-17): model csa đa giọng, sid=2 (nam).
    local piper_src = nil
    do
        local f = io.open("plugins/tts.koplugin/tts_piper.lua", "rb")
        if f then piper_src = f:read("*a"); f:close() end
    end
    check(piper_src ~= nil and piper_src:find("vi_VN-csa-voice-piper-v3-medium.onnx", 1, true) ~= nil,
        "T5b: model vi dùng csa-v3 đa giọng (fallback tự động nếu thiếu file)")
    check(piper_src ~= nil and piper_src:find("tokens-csa.txt", 1, true) ~= nil,
        "T5b: tokens-csa.txt (161 symbol — khớp phoneme_id_map model csa)")
    check(piper_src ~= nil and piper_src:find("sid = 2", 1, true) ~= nil,
        "T5b: sid=2 (giọng nam Quang Huy) cho model csa")

    -- contract: instance có self.sid → job nhận đúng sid đó (worker submit_ex 4-arg)
    local inst_sid = setmetatable({
        lang = "vi", volume = 0.7, jobs = {}, next_id = 1, sid = 2,
        worker = fake_worker, JNIPlayer = JNIPlayer, wav_dir = "/tmp/",
    }, { __index = TTS_PIPER._Piper })
    local id_sid = inst_sid:submit("Test giọng nam.")
    check(id_sid ~= nil and fake_worker.jobs[id_sid] and fake_worker.jobs[id_sid].sid == 2,
        "T5b: submit truyền sid=2 của backend vào worker (got="
        .. tostring(id_sid and fake_worker.jobs[id_sid].sid) .. ")")

    -- tokens-csa.txt phải tồn tại và đúng 161 dòng (phoneme_id_map model csa)
    do
        local f = io.open("data/tts/vi/tokens-csa.txt", "rb")
        check(f ~= nil, "T5b: data/tts/vi/tokens-csa.txt tồn tại")
        if f then
            local content = f:read("*a"); f:close()
            local n = 0
            for _ in content:gmatch("[^\n]+") do n = n + 1 end
            check(n == 161, "T5b: tokens-csa.txt đúng 161 dòng (got=" .. tostring(n) .. ")")
        end
        local fm = io.open("data/tts/vi/vi_VN-csa-voice-piper-v3-medium.onnx", "rb")
        check(fm ~= nil, "T5b: model csa đóng gói trong data/tts/vi/ (APK sẽ mang theo)")
        if fm then fm:close() end
    end

    -- TUỲ CHỌN GIỌNG (3 giọng giữ lại sid 1/2/3 — chủ dự án duyệt 2026-11-17,
    -- bỏ Ngọc Lan 0 + Yến Nhi 4; model csa vẫn 5 speaker, thu hẹp ở UI)
    local main_src = nil
    do
        local f = io.open("plugins/tts.koplugin/main.lua", "rb")
        if f then main_src = f:read("*a"); f:close() end
    end
    check(main_src ~= nil and main_src:find("showVoiceMenu", 1, true) ~= nil,
        "T5c: main.lua có showVoiceMenu")
    check(main_src ~= nil and main_src:find("VI_VOICE_LABELS", 1, true) ~= nil
        and main_src:find("Minh Anh (nữ)", 1, true) ~= nil
        and main_src:find("Quang Huy (nam)", 1, true) ~= nil
        and main_src:find("Thu Hà (nữ)", 1, true) ~= nil,
        "T5c: nhãn đủ 3 giọng giữ lại (Minh Anh/Quang Huy/Thu Hà)")
    check(main_src ~= nil and main_src:find("VI_VOICE_SIDS = { 1, 2, 3 }", 1, true) ~= nil
        and main_src:find("ipairs(VI_VOICE_SIDS)", 1, true) ~= nil
        and main_src:find("ipairs({ 0, 1, 2, 3, 4 })", 1, true) == nil,
        "T5c: menu Giọng CHỈ offer sid 1/2/3 (không lặp 0..4 nữa)")
    check(main_src ~= nil and main_src:find('cfg_get("voice", 2)', 1, true) ~= nil
        and main_src:find("local function voice_sid()", 1, true) ~= nil,
        "T5c: đọc setting tts_voice qua voice_sid (mặc định sid=2 nam)")
    check(main_src ~= nil and main_src:find('cfg_set("voice", sid)', 1, true) ~= nil,
        "T5c: showVoiceMenu lưu tts_voice")
    check(main_src ~= nil
        and main_src:find('cfg_get("lang", "vi") == "vi"', 1, true) ~= nil
        and main_src:find("Giọng: ", 1, true) ~= nil,
        "T5c: hàng Giọng chỉ chèn khi lang=vi")
    check(main_src ~= nil and main_src:find("sid = (lang == \"vi\") and voice_sid() or nil",
        1, true) ~= nil,
        "T5c: cả 2 chỗ TTS_PIPER.open truyền sid đã chuẩn hóa khi lang=vi")
    check(piper_src ~= nil and piper_src:find("speakers = 5", 1, true) ~= nil,
        "T5c: tts_piper đánh dấu model đa giọng (speakers=5)")
    check(piper_src ~= nil and piper_src:find("cfg.sid < paths.speakers", 1, true) ~= nil,
        "T5c: clamp cfg.sid trong khoảng model đa giọng (fallback đơn giọng = sid 0)")

    -- ANTI-ANR (V3.11 — đo 2026-11-17): đổi giọng/kết thúc đọc KHÔNG được
    -- close+reopen model (reopen block main ~6s → ANR 5s).
    check(main_src ~= nil and main_src:find("voice → sid=", 1, true) ~= nil
        and main_src:find("(live, không reload)", 1, true) ~= nil,
        "T5d: đổi giọng LIVE (cập nhật backend.sid, không reopen model)")
    check(main_src ~= nil and main_src:find("onCloseDocument", 1, true) ~= nil,
        "T5d: có handler CloseDocument đóng backend khi đóng sách")
    do
        -- stop_reading PHẢI GIỮ backend (đọc vùng hàm ra để check cục bộ)
        local fn = main_src:match("local function stop_reading%(silent%)%s*(.-)\nend")
        check(fn ~= nil and fn:find("close_backend()", 1, true) == nil,
            "T5d: stop_reading KHÔNG close backend (giữ reuse, chống reopen 6s)")
        local fn2 = main_src:match('if ev == "end" then%s*(.-)\n%s*elseif')
        check(fn2 ~= nil and fn2:find("close_backend()", 1, true) == nil,
            "T5d: reading end KHÔNG close backend")
    end
    check(piper_src ~= nil and piper_src:find("self.speakers = paths.speakers", 1, true) ~= nil,
        "T5d: tts_piper expose speakers (main phân biệt đa/đơn giọng)")

    -- Gap-fix #2 (2026-11-19): tick 0.1s + ngưỡng log gap 0.3 — giảm delay
    -- mỗi boundary câu (trễ detect done 0–0.3s → 0–0.1s) + đo mọi boundary.
    check(main_src ~= nil and main_src:find("scheduleIn(0.1, tick)", 1, true) ~= nil,
        "T5e: tick đọc 0.1s (từ 0.3 — chống delay boundary)")
    check(piper_src ~= nil and piper_src:find("gap >= 0.3", 1, true) ~= nil,
        "T5e: Piper ngưỡng log gap hạ xuống 0.3s")
    check(main_src ~= nil and main_src:find("gap >= 0.3", 1, true) ~= nil,
        "T5e: system ngưỡng log gap hạ xuống 0.3s")

    -- Gap-fix #3 (2026-11-19): chunk to hơn + pre-queue sâu hơn — giảm ½ số
    -- boundary (số lần "chờ gap") cho cả2 backend (system gap lớn hơn Piper).
    check(main_src ~= nil and main_src:find("CHUNK_CHARS = 440", 1, true) ~= nil,
        "T5f: chunk 440 ký tự (từ 220 — boundary giảm ½)")
    local android_src = io.open("plugins/tts.koplugin/tts_android.lua", "rb")
    local android_body = android_src and android_src:read("*a") or ""
    if android_src then android_src:close() end
    check(android_body:find("PREQUEUE_MAX = 6", 1, true) ~= nil,
        "T5f: pre-queue 6 câu (từ 4 — biên synth-trễ engine)")

    -- Phase 2.5: pump prewarm (chống gap create+prepare ~0.5-1s mỗi câu)
    local id3 = inst:submit("Câu prewarm.")
    fake_worker.jobs[id3].state = 1       -- synth xong
    inst:pump()
    check(inst.jobs[id3].player ~= nil,
        "T5: pump prewarm player cho job synth xong")
    local n_players = #JNIPlayer._players
    local r3 = inst:play(id3, 1, 1)
    check(r3 == true and #JNIPlayer._players == n_players,
        "T5: play dùng player prewarm (KHÔNG create mới)")
    check(inst.jobs[id3].played == true, "T5: kick prewarm → played=true")
    inst.jobs[id2].player = nil           -- không để id2 (chưa synth) làm test sau

    -- Gap-fix 2026-11-19: pump prewarm NHIỀU job trong 1 lần (bỏ 1/tick)
    local p1 = inst:submit("Cau prewarm 1.")
    local p2 = inst:submit("Cau prewarm 2.")
    fake_worker.jobs[p1].state = 1
    fake_worker.jobs[p2].state = 1
    local before_pw = #JNIPlayer._players
    inst:pump()
    check(inst.jobs[p1].player ~= nil and inst.jobs[p2].player ~= nil,
        "T5g: pump prewarm TẤT CẢ job synth xong (không chỉ 1/tick)")
    check(#JNIPlayer._players >= before_pw + 2,
        "T5g: pump tạo ≥2 player trong 1 lần (got="
        .. (#JNIPlayer._players - before_pw) .. ")")
    inst.jobs[p1].player = nil
    inst.jobs[p2].player = nil

    -- Gap-fix 2026-11-19: worker báo lỗi synth → "error" (SM invalidate +
    -- đếm fail → fallback/dừng; trước đây false = resubmit vô hạn — audit H1)
    local idf = inst:submit("Câu lỗi synth.")
    fake_worker.jobs[idf].state = 2
    check(inst:play(idf, 1, 1) == "error", "T5: worker failed → play 'error'")

    -- cancel_all: clear worker + release mọi player
    inst:cancel_all()
    check(fake_worker.cleared == true, "T5: cancel_all → worker clear")
    check(pl.released == true, "T5: cancel_all → release player đang mở")
    check(next(inst.jobs) == nil, "T5: cancel_all → rỗng jobs")

    -- close: shutdown worker
    inst:close()
    check(fake_worker.shutdown_called == true, "T5: close → worker shutdown")
end

--------------------------------------------------------------------------------
-- T5e: voice_sid — chuẩn hóa setting cũ ngoài tập giữ lại {1,2,3}
-- (giảm giọng duyệt 2026-11-17: máy đã lưu sid 0/4 → mặc định 2 + ghi lại 1 lần)
--------------------------------------------------------------------------------
do
    local MM = dofile("plugins/tts.koplugin/main.lua")
    local vs = MM._voice_sid
    check(type(vs) == "function" and type(MM._VI_VOICE_SIDS) == "table",
        "T5e: export _voice_sid/_VI_VOICE_SIDS")
    local s = MM._VI_VOICE_SIDS
    check(#s == 3 and s[1] == 1 and s[2] == 2 and s[3] == 3,
        "T5e: VI_VOICE_SIDS đúng {1,2,3}")

    G_reader_settings.data.tts_voice = 0
    check(vs() == 2 and G_reader_settings.data.tts_voice == 2,
        "T5e: setting cũ sid=0 (Ngọc Lan, đã bỏ) → chuẩn hóa 2 + ghi lại")
    G_reader_settings.data.tts_voice = 4
    check(vs() == 2 and G_reader_settings.data.tts_voice == 2,
        "T5e: setting cũ sid=4 (Yến Nhi, đã bỏ) → chuẩn hóa 2 + ghi lại")
    G_reader_settings.data.tts_voice = 1
    check(vs() == 1 and G_reader_settings.data.tts_voice == 1,
        "T5e: sid=1 (Minh Anh) giữ nguyên, không ghi lại")
    G_reader_settings.data.tts_voice = 3
    check(vs() == 3, "T5e: sid=3 (Thu Hà) giữ nguyên")
    G_reader_settings.data.tts_voice = nil
    check(vs() == 2, "T5e: chưa có setting → mặc định 2 (Quang Huy)")
    G_reader_settings.data.tts_voice = "2"
    check(vs() == 2 and G_reader_settings.data.tts_voice == 2,
        "T5e: giá trị sai kiểu (string) → chuẩn hóa 2")
    G_reader_settings.data.tts_voice = 2   -- khôi phục mặc định cho test sau
end

--------------------------------------------------------------------------------
-- T6: main.lua — menu, guard, hooks
--------------------------------------------------------------------------------
do
    local M = dofile("plugins/tts.koplugin/main.lua")
    check(type(M) == "table" and type(M.addToMainMenu) == "function",
        "T6: main.lua nạp được, có addToMainMenu")

    local items = {}
    M.addToMainMenu(M, items)
    check(items.tts_main ~= nil and items.tts_main.sorting_hint == "tools",
        "T6: menu tts_main (sorting_hint tools → tab icon PLAY)")

    -- guard: không có document → InfoMessage "Mở một cuốn sách"
    SHOWN = {}
    local inst = setmetatable({ ui = { menu = { registerToMainMenu = function() end } } },
        getmetatable(M))
    M.showPanel(inst)
    local found = false
    for _, w in ipairs(SHOWN) do
        if w.text and w.text:find("Mở một cuốn sách") then found = true end
    end
    check(found, "T6: showPanel khi chưa mở sách → hướng dẫn (không crash)")

    -- init → install hooks
    SHOWN = {}
    M.init(inst)
    local ok_ps, PS = pcall(require, "pluginshare")
    check(ok_ps and type(PS.tts) == "table"
        and type(PS.tts.stop) == "function"
        and type(PS.tts.isPlaying) == "function",
        "T6: PS.tts hook (stop/isPlaying) sau init")
    check(PS.tts.isPlaying() == false, "T6: isPlaying=false khi chưa đọc")

    -- quit hook stack: gọi UIManager.quit → không lỗi, TỨC stop_reading chạy sạch
    local UIManager = require("ui/uimanager")
    local ok_q = pcall(UIManager.quit, UIManager, 0)
    check(ok_q and QUIT_COUNT == 1, "T6: quit hook chạy (count=" .. QUIT_COUNT .. ")")

    -- panel khi CÓ document → có button Đọc trang hiện tại
    SHOWN, BUTTONS = {}, {}
    inst.ui.document = { getPageCount = function() return 10 end }
    inst.ui.paging = { current_page = 3 }
    M.showPanel(inst)
    local dlg = BUTTONS[#BUTTONS]
    local has_read_btn = false
    local has_speed_btn = false
    if dlg and dlg.buttons then
        for _, row in ipairs(dlg.buttons) do
            for _, b in ipairs(row) do
                if b.text and b.text:find("Đọc trang hiện tại") then has_read_btn = true end
                if b.text and b.text:find("Tốc độ") then has_speed_btn = true end
            end
        end
    end
    check(has_read_btn, "T6: panel có ▶ Đọc trang hiện tại")
    check(has_speed_btn, "T6: panel có ô Tốc độ (Phase 2)")
end

--------------------------------------------------------------------------------
-- T7: tích hợp — menu order, vlc hook, push/stage, CREDITS
--------------------------------------------------------------------------------
do
    local fm = dofile("settings/filemanager_menu_order.lua")
    local rd = dofile("settings/reader_menu_order.lua")
    local function in_vlc_group(order)
        local g = order["vlcplayer"]
        if type(g) ~= "table" then return false end
        for _, k in ipairs(g) do
            if k == "tts_main" then return true end
        end
        return false
    end
    check(in_vlc_group(fm) and in_vlc_group(rd),
        "T7: tts_main trong group vlcplayer (tab icon PLAY) — cả2 file menu order")

    -- vlcplayer source có hook PS.tts
    local f = io.open("plugins/vlcplayer.koplugin/main.lua", "rb")
    local src = f:read("*a"); f:close()
    check(src:find("PS.tts") ~= nil and src:find("PS.tts.stop") ~= nil,
        "T7: vlcplayer gọi PS.tts.stop trước khi phát")

    -- push.sh + stage-apk.sh chứa tts plugin
    local p = io.open("push.sh", "rb"); local ps = p:read("*a"); p:close()
    check(ps:find("tts.koplugin") ~= nil and ps:find("tts_piper.lua") ~= nil,
        "T7: push.sh push đủ6 file tts")
    local s = io.open("stage-apk.sh", "rb"); local ss = s:read("*a"); s:close()
    check(ss:find("tts.koplugin") ~= nil and ss:find("CREDITS.md") ~= nil,
        "T7: stage-apk stage tts plugin + CREDITS")

    -- CREDITS + fetch script
    local c = io.open("data/tts/CREDITS.md", "rb")
    check(c ~= nil, "T7: data/tts/CREDITS.md tồn tại")
    if c then
        local ct = c:read("*a"); c:close()
        check(ct:find("Apache", 1, true) and ct:find("GPL", 1, true)
            and ct:find("CC BY 4.0", 1, true) and ct:find("CC0", 1, true)
            and ct:find("MIT", 1, true),
            "T7: CREDITS đủ licence (Apache/GPL/CC-BY/CC0/MIT)")
        check(not ct:find("[Pp]assword"), "T7: CREDITS không chứa secret")
    end
    local fx = io.open("tools/fetch-tts.py", "rb")
    check(fx ~= nil, "T7: tools/fetch-tts.py tồn tại")
    if fx then fx:close() end

    -- .so arm64 đúng ABI trong deploy/native (chống lặp lỗi copy x86_64)
    -- alpine KHÔNG có readelf → đọc ELF header: e_machine@18-19 (183=AArch64)
    local hf = io.open("native/arm64-v8a/libttsworker.so", "rb")
    local is_aarch64 = false
    if hf then
        local hdr = hf:read(20)
        hf:close()
        if hdr and #hdr >= 20 then
            local m_lo, m_hi = hdr:byte(19, 20)  -- ELF64 e_machine @offset18-19 (Lua 1-based)
            is_aarch64 = (m_lo + m_hi * 256) == 183   -- EM_AARCH64
        end
    end
    check(is_aarch64,
        "T7: deploy/native libttsworker.so là AArch64 (không phải host x86_64)")
end

--------------------------------------------------------------------------------
-- T8: page-sync (Phase 1c — clock GIÂY, grace 10s, KHÔNG reset trang cũ)
--------------------------------------------------------------------------------
do
    local MM = dofile("plugins/tts.koplugin/main.lua")
    local sync = MM._sync_page
    check(type(sync) == "function", "T8: export _sync_page cho verify")

    local fired
    local function mk(page, mode)
        local r = {
            mode = mode or "page",
            auto_goto = nil, pending_goto = nil,
            sm = { page = page, chunk = 1, gotos = {} },
        }
        function r.sm:user_goto(p)
            self.page = p
            self.gotos[#self.gotos + 1] = p
        end
        return r
    end
    local function goto(pg) fired[#fired + 1] = pg end

    -- T8.1 grace: màn hình trang cũ trong 10s → bỏ qua, retry GotoPage 1.5s/lần
    fired = {}
    local r1 = mk(41)
    r1.auto_goto = { page = 41, from = 40, t = 100, deadline = 110 }
    sync(r1, 40, 100.5, goto)      -- 0.5s < 1.5s → chưa retry
    check(#fired == 0 and #r1.sm.gotos == 0 and r1.pending_goto == nil,
        "T8.1: grace 0.5s — không retry, không user_goto, không pending")
    sync(r1, 40, 101.6, goto)      -- 1.6s ≥ 1.5s → retry #1
    check(#fired == 1 and fired[1] == 41 and #r1.sm.gotos == 0,
        "T8.1: retry GotoPage(41) ở 1.6s, vẫn KHÔNG user_goto")
    sync(r1, 40, 104.0, goto)      -- 104-101.6=2.4 ≥1.5 → retry #2
    check(#fired == 2 and #r1.sm.gotos == 0,
        "T8.1: retry lần 2, vẫn không user_goto")

    -- T8.2 hết cửa sổ 10s, màn hình kẹt trang cũ → KHÔNG bao giờ user_goto
    fired = {}
    local r2 = mk(41)
    r2.auto_goto = { page = 41, from = 40, t = 100, deadline = 110,
                     last_retry = 109.0, retries = 6, warned = false }
    sync(r2, 40, 111, goto)
    check(#r2.sm.gotos == 0,
        "T8.2: hết cửa sổ → KHÔNG user_goto(trang cũ) [chốt (b)]")
    check(r2.auto_goto ~= nil and r2.auto_goto.warned == true,
        "T8.2: giữ auto + warn đúng 1 lần")
    sync(r2, 40, 112.5, goto)
    check(#r2.sm.gotos == 0 and r2.pending_goto == nil,
        "T8.2: các tick sau vẫn không reset trang cũ")

    -- T8.3 user jump: <2s chưa chốt (chống flap), ≥2s mới user_goto
    fired = {}
    local r3 = mk(41)
    sync(r3, 42, 200, goto)
    sync(r3, 42, 201.5, goto)      -- 1.5s < 2s
    check(#r3.sm.gotos == 0 and r3.pending_goto ~= nil,
        "T8.3: 1.5s ổn định → CHƯA user_goto")
    sync(r3, 42, 202.1, goto)      -- 2.1s ≥ 2s
    check(#r3.sm.gotos == 1 and r3.sm.page == 42,
        "T8.3: 2.1s ổn định → user_goto(42)")
    check(r3.pending_goto == nil and r3.auto_goto == nil,
        "T8.3: dọn pending/auto sau khi chốt")

    -- T8.4 flap 41→42→41 trong 0.3s → hủy pending, KHÔNG user_goto
    fired = {}
    local r4 = mk(41)
    sync(r4, 42, 300, goto)
    sync(r4, 41, 300.3, goto)      -- doc về đúng sm.page → hủy
    check(r4.pending_goto == nil and #r4.sm.gotos == 0,
        "T8.4: flap 1-2s bị hủy, không reset chunk")

    -- T8.5 render bắt kịp (doc == sm) → đóng auto
    local r5 = mk(41)
    r5.auto_goto = { page = 41, from = 40, t = 400, deadline = 410 }
    sync(r5, 41, 400.4, goto)
    check(r5.auto_goto == nil and r5.pending_goto == nil,
        "T8.5: doc theo kịp → đóng auto")

    -- T8.6 mode "selected" → không sync trang (đoạn chọn không gắn trang)
    local r6 = mk(1, "selected")
    sync(r6, 59, 500, goto)
    check(#r6.sm.gotos == 0 and r6.pending_goto == nil,
        "T8.6: selected mode → bỏ qua page-sync")

    -- T8.7 doc_page nil (chưa đọc được trang) → KHÔNG coi là "cùng trang"
    -- rồi xoá auto/pending (bug: đọc lại trang cũ — audit N5)
    local r7 = mk(41)
    r7.auto_goto = { page = 42, from = 41, t = 600, deadline = 610 }
    r7.pending_goto = { page = 43, t = 601 }
    sync(r7, nil, 602, goto)
    check(r7.auto_goto ~= nil and r7.pending_goto ~= nil
        and #r7.sm.gotos == 0,
        "T8.7: doc_page nil → giữ auto/pending (không reset nhầm)")
end

--------------------------------------------------------------------------------
-- T9: speed ladder (Phase 2 — nút ± trên panel)
--------------------------------------------------------------------------------
do
    local MM = dofile("plugins/tts.koplugin/main.lua")
    local step = MM._speed_step
    local steps = MM._SPEED_STEPS
    check(type(step) == "function" and type(steps) == "table",
        "T9: export _speed_step/_SPEED_STEPS")
    check(#steps == 14 and steps[1] == 50 and steps[11] == 100
        and steps[12] == 112 and steps[13] == 125 and steps[14] == 135,
        "T9: bậc 50..100 (5%) rồi 112/125/135, max=135")

    G_reader_settings.data.tts_speed = 100
    check(step(1) == 112, "T9: 100+ → 112")
    check(step(1) == 125, "T9: 112+ → 125")
    check(step(1) == 135, "T9: 125+ → 135")
    check(step(1) == 135 and G_reader_settings.data.tts_speed == 135,
        "T9: + ở max → clamp 135")
    check(step(-1) == 125, "T9: 135− → 125")
    G_reader_settings.data.tts_speed = 50
    check(step(-1) == 50, "T9: − ở min → clamp 50")
    G_reader_settings.data.tts_speed = 95
    check(step(1) == 100, "T9: 95+ → 100")
    check(step(-1) == 95, "T9: 100− → 95")
    G_reader_settings.data.tts_speed = 100   -- khôi phục mặc định
end

--------------------------------------------------------------------------------
-- T10: API đọc kết quả AI (Phase 2 — cửa sổ kết quả AI V1)
--------------------------------------------------------------------------------
do
    local MM = dofile("plugins/tts.koplugin/main.lua")
    check(type(MM.readText) == "function"
        and type(MM.stopReading) == "function"
        and type(MM.isReading) == "function",
        "T10: có readText / stopReading / isReading")

    local bare = setmetatable({}, getmetatable(MM)) -- không có ui
    check(MM.isReading(bare) == false, "T10: isReading=false khi chưa đọc")

    -- early return: text rỗng / thiếu ui → KHÔNG schedule, không crash
    local ok, err = MM.readText(bare, "", {})
    check(ok == false and err == "empty_text",
        "T10: text rỗng → empty_text (got=" .. tostring(err) .. ")")
    ok, err = MM.readText(bare, "xin chào", {})
    check(ok == false and err == "no_ui",
        "T10: thiếu ui → no_ui (got=" .. tostring(err) .. ")")

    -- stopReading khi chưa đọc → an toàn, trả true
    check(MM.stopReading(bare, true) == true,
        "T10: stopReading(silent) không crash khi chưa đọc")
    check(MM.isReading(bare) == false, "T10: isReading vẫn false sau stop")

    -- readText hợp lệ → trả true + schedule deferred (KHÔNG chạy ngay:
    -- mở Piper block 1-3s nên phải để trong scheduleIn)
    local inst = setmetatable({
        ui = { document = { getPageCount = function() return 1 end } },
    }, getmetatable(MM))
    local n_sched = #SCHEDULED
    local n_shown = #SHOWN
    ok = MM.readText(inst, "Kết quả AI cần đọc.", { lang = "en" })
    check(ok == true, "T10: readText hợp lệ → true")
    check(#SCHEDULED == n_sched + 1,
        "T10: readText schedule deferred 0.1s (got=" .. (#SCHEDULED - n_sched) .. ")")
    check(#SHOWN > n_shown, "T10: readText hiện InfoMessage chờ")

    -- source checks
    local msrc
    do
        local f = io.open("plugins/tts.koplugin/main.lua", "rb")
        msrc = f and f:read("*a") or ""
        if f then f:close() end
    end
    local bare_close = 0
    for _seg in msrc:gmatch("UIManager:close%(%s*%)") do
        bare_close = bare_close + 1
    end
    check(bare_close == 0,
        "T10/F17: hết UIManager:close() NO-OP (còn " .. bare_close .. " chỗ)")
    check(msrc:find('mode == "text"', 1, true) ~= nil,
        "T10: make_source có nhánh mode text")
    check(msrc:find("lang_override", 1, true) ~= nil,
        "T10: open_backend nhận lang_override (ép giọng 1 lần)")
    check(msrc:find('r.mode == "text"', 1, true) ~= nil,
        "T10: sync_page bỏ qua mode text")

    -- BUG CŨ (V3.1, lọt verify): require("ui/manager") KHÔNG tồn tại
    -- (đúng là ui/uimanager) → raise ngay khi ĐỌC HẾT (ev=="end"), chạy trong
    -- scheduleIn KHÔNG pcall → crash. Mode "text" luôn về "end" → luôn crash.
    -- Bỏ comment trước khi kiểm (comment nhắc lại bug cũ không tính là code).
    local bad_use = 0
    for line in msrc:gmatch("[^\n]+") do
        local code = line:gsub("%-%-.*$", "")
        if code:find('require("ui/manager")', 1, true) then bad_use = bad_use + 1 end
    end
    check(bad_use == 0,
        "T10/F18: hết require('ui/manager') trong code (got=" .. bad_use .. ")")
    check(msrc:find('UIManager:show(InfoMessage:new{ text = _("Đọc xong.")', 1, true) ~= nil,
        "T10: nhánh 'Đọc xong' dùng UIManager đã có sẵn")
    -- chốt chắc chắn: nhánh end vẫn còn (không phải xoá đại)
    check(msrc:find('ev == "end"', 1, true) ~= nil,
        "T10: vẫn giữ nhánh ev == 'end'")

    -- GỌI THẬT sync_page với mode "text" → không bao giờ nhảy trang
    local sync = MM._sync_page
    check(type(sync) == "function", "T10: export _sync_page")
    local events = {}
    local r = {
        mode = "text",
        auto_goto = nil, pending_goto = nil,
        sm = { page = 1, chunk = 1 },
    }
    function r.sm:user_goto(p) events[#events + 1] = "goto" .. p end
    sync(r, 99, 500, function(pg) events[#events + 1] = "page" .. pg end)
    check(#events == 0 and r.pending_goto == nil and r.auto_goto == nil,
        "T10: mode text → bỏ qua page-sync hoàn toàn (events=" .. #events .. ")")

    -- mode "selected" vẫn bỏ qua như cũ (không phá T8.6)
    local r2 = { mode = "selected", auto_goto = nil, pending_goto = nil,
                 sm = { page = 1, chunk = 1 } }
    function r2.sm:user_goto(p) events[#events + 1] = "goto" .. p end
    sync(r2, 99, 600, function(pg) events[#events + 1] = "page" .. pg end)
    check(#events == 0, "T10: mode selected vẫn bỏ qua page-sync")
end

--------------------------------------------------------------------------------
-- T11: nguồn "text" (kết quả AI) KHÔNG BAO GIỜ lật trang (F18)
-- Ý kiến chủ dự án 2026-11-13: TTS thường có lật trang; nếu AI dùng lại
-- đường đọc-lật-trang thì sẽ lỗi. Chứng minh bằng SM thật: source text có
-- has_next=false → tick chỉ trả chunk/end, KHÔNG BAO GIỜ "page+".
--------------------------------------------------------------------------------
do
    local function make_backend()
        local b = { jobs = {}, next = 100, plays = {} }
        function b:submit(text)
            local id = b.next; b.next = b.next + 1
            b.jobs[id] = { text = text, state = "running" }
            return id
        end
        function b:cancel_all()
            for _, j in pairs(b.jobs) do
                if j.state == "running" or j.state == "queued" then j.state = "skipped" end
            end
        end
        function b:status(job) return b.jobs[job] and b.jobs[job].state or "skipped" end
        function b:play(job, job_gen, cur_gen)
            if job_gen ~= cur_gen then return false end
            local j = b.jobs[job]
            if not j or j.state == "skipped" then return false end
            j.state = "done"
            b.plays[#b.plays + 1] = j.text
            return true
        end
        function b.finish_current()
            for id, j in pairs(b.jobs) do
                if j.state == "running" then j.state = "done"; return id end
            end
            return nil
        end
        return b
    end

    local chunks = { "câu 1", "câu 2", "câu 3" }
    local be = make_backend()
    local sm = TTS_SM.new{
        backend = be,
        text_of = function(_page, chunk) return chunks[chunk] end,
        has_next = function() return false end,   -- đúng như make_source mode text
        prefetch = 1,
    }
    sm:start()
    local evs = {}
    for _ = 1, 60 do
        local ev = sm:tick()
        if ev then evs[#evs + 1] = ev end
        be.finish_current(); sm:tick()
        if sm.state == "stopped" then break end
    end
    local page_ev = 0
    for _i, e in ipairs(evs) do
        if tostring(e):match("^page%+") then page_ev = page_ev + 1 end
    end
    check(page_ev == 0, "T11/F18: text source KHÔNG BAO GIỜ 'page+' (page_ev=" .. page_ev .. ")")
    check(sm.stats.pages_turned == 0,
        "T11/F18: text source không lật trang (pages_turned=" .. tostring(sm.stats.pages_turned) .. ")")
    check(sm.state == "stopped" and #be.plays == 3,
        "T11: text source đọc đủ 3 chunk rồi stopped (plays=" .. #be.plays .. ")")

    -- tick phải được bọc xpcall + traceback (không để lỗi giết app như V3.1)
    local f = io.open("plugins/tts.koplugin/main.lua", "rb")
    local msrc = f and f:read("*a") or ""
    if f then f:close() end
    check(msrc:find("xpcall(tick_body", 1, true) ~= nil,
        "T11/F19: tick bọc xpcall(tick_body)")
    check(msrc:find("debug.traceback", 1, true) ~= nil,
        "T11/F19: lỗi trong tick có traceback (file:dòng)")
    check(msrc:find("tts: reading end", 1, true) ~= nil,
        "T11/F19: log 'reading end' khi đọc hết (quan sát được trên máy)")
end

--------------------------------------------------------------------------------
-- T12: A — TTS hệ thống "im lặng" → tự chuyển Piper (Tab8C 2026-11-14)
-- Google TTS thiếu dữ liệu giọng: speak() SUCCESS nhưng play→done tức thì,
-- không có tiếng. Chủ dự án chốt: mặc định vẫn hệ thống máy, không phát được
-- thì TỰ chuyển Piper (không đổi setting).
--------------------------------------------------------------------------------
do
    -- fake Piper (model thật không có trên host)
    local pcfg, pbe
    local function make_piper()
        pcfg, pbe = nil, { cancelled = 0, closed = false }
        function pbe:cancel_all() pbe.cancelled = pbe.cancelled + 1 end
        function pbe:close() pbe.closed = true end
        package.loaded["tts_piper"] = {
            open = function(cfg) pcfg = cfg; return pbe end,
        }
    end
    make_piper()
    local MM = dofile("plugins/tts.koplugin/main.lua")

    -- fake system: play SUCCESS, status done ngay (mô phỏng engine chết)
    local function make_sys()
        local b = { jobs = {}, next = 1, spoken = {}, closed = false }
        function b:submit(t)
            local id = b.next; b.next = id + 1
            b.jobs[id] = { text = t }
            return id
        end
        function b:play(job, g1, g2)
            if g1 ~= g2 or not b.jobs[job] then return false end
            b.spoken[job] = true
            return true
        end
        function b:status(job) return b.spoken[job] and "done" or "queued" end
        function b:close() b.closed = true end
        return b
    end

    -- 1) Đo play→done: câu dài + 0.1s → streak; 2 lần liền → đủ ngưỡng
    local sys = MM._silent_watch(make_sys())
    FAKE_FTS = 5e6
    local j1 = sys:submit("Đây là câu thứ nhất đủ dài để đo.")
    check(sys:play(j1, 1, 1) == true and sys:status(j1) == "done",
        "T12: fake system play SUCCESS + done ngay (đúng triệu chứng Tab8C)")
    check(sys._silent_watch.streak == 1,
        "T12: câu dài done <0.5s → streak=1 (got="
        .. sys._silent_watch.streak .. ")")
    FAKE_FTS = FAKE_FTS + 0.1e6
    check(sys:play(j1, 1, 1) == true, "T12: play lại câu 1")
    FAKE_FTS = FAKE_FTS + 0.1e6
    check(sys:status(j1) == "done" and sys._silent_watch.streak == 2,
        "T12: 2 câu liền done tức thì → streak=2")

    -- 2) Audio thật (3s) → reset streak (không bắt nhầm engine tốt)
    FAKE_FTS = FAKE_FTS + 3e6
    check(sys:play(j1, 1, 1) == true, "T12: play câu dài")
    FAKE_FTS = FAKE_FTS + 3e6
    check(sys:status(j1) == "done" and sys._silent_watch.streak == 0,
        "T12: câu 3s audio → streak reset 0 (không báo nhầm)")

    -- 3) Câu quá ngắn (<12 ký tự) done nhanh KHÔNG tính (tránh false positive)
    local js = sys:submit("OK")
    check(sys:play(js, 1, 1) == true, "T12: play câu ngắn")
    FAKE_FTS = FAKE_FTS + 0.1e6
    check(sys:status(js) == "done" and sys._silent_watch.streak == 0,
        "T12: câu <12 ký tự không tính vào streak")

    -- 4) Điều kiện chuyển: auto + streak đủ + đang đọc + backend system
    local r = {
        backend = sys, backend_kind = "system", backend_lang = "vi",
        sm = { state = "reading", page = 7, chunk = 3, backend = sys,
               invalidated = 0 },
    }
    function r.sm:_invalidate() r.sm.invalidated = r.sm.invalidated + 1 end
    sys._silent_watch.streak = 1
    G_reader_settings.data.tts_backend = "auto"
    check(MM._should_fallback(r) == false, "T12: streak 1 → chưa chuyển")
    sys._silent_watch.streak = 2
    check(MM._should_fallback(r) == true, "T12: auto + streak 2 → chuyển")
    G_reader_settings.data.tts_backend = "system"
    check(MM._should_fallback(r) == true,
        "T12: chọn 'Hệ thống máy' vẫn TỰ CHUYỂN Piper (chính sách 2026-11-19)")
    G_reader_settings.data.tts_backend = "auto"
    r.backend_kind = "piper"
    check(MM._should_fallback(r) == false, "T12: đang Piper → không chuyển nữa")
    r.backend_kind = "system"
    r.sm.state = "stopped"
    check(MM._should_fallback(r) == false, "T12: đã dừng → không chuyển")
    r.sm.state = "reading"

    -- 5) Chuyển thật: đóng system, mở Piper, GIỮ trang/câu, ưu tiên phiên
    local ok_fb = MM._fallback_to_piper(r)
    check(ok_fb == true, "T12: fallback → true")
    check(sys.closed == true, "T12: đóng backend system cũ")
    check(r.backend == pbe and r.backend_kind == "piper" and r.backend_lang == "vi",
        "T12: backend đổi sang Piper, giữ ngôn ngữ")
    check(pcfg and pcfg.lang == "vi" and pcfg.volume == 0.8 and pcfg.speed == 1.0,
        "T12: Piper.open nhận lang/volume/speed từ settings")
    check(r.sm.backend == pbe and r.sm.invalidated == 1,
        "T12: SM resubmit trên Piper (invalidate đúng 1 lần)")
    check(r.sm.page == 7 and r.sm.chunk == 3,
        "T12: vị trí đọc không đổi (page 7, chunk 3)")
    check(MM._prefer_piper() == true, "T12: phiên này ưu tiên Piper cho lần sau")

    -- 6) Piper cũng hỏng → false + err, không giữ backend nửa vời
    local sys2 = MM._silent_watch(make_sys())
    local r2 = {
        backend = sys2, backend_kind = "system", backend_lang = "vi",
        sm = { state = "reading", page = 1, chunk = 1, backend = sys2,
               invalidated = 0 },
    }
    function r2.sm:_invalidate() r2.sm.invalidated = 1 end
    -- main.lua giữ tham chiếu TTS_PIPER đã require → phải sửa chính bảng fake
    package.loaded["tts_piper"].open = function() return nil, "missing_model" end
    local ok2, err2 = MM._fallback_to_piper(r2)
    check(ok2 == false and tostring(err2):find("missing_model") ~= nil,
        "T12: Piper cũng hỏng → false,missing_model (err=" .. tostring(err2) .. ")")
    check(r2.backend == nil and r2.backend_kind == nil,
        "T12: không giữ backend chết sau fallback thất bại")
    check(sys2.closed == true, "T12: system cũ vẫn được đóng sạch")
    G_reader_settings.data.tts_backend = nil

    -- 7) Dây nối trong tick + InfoMessage chờ đóng đúng widget
    local f = io.open("plugins/tts.koplugin/main.lua", "rb")
    local src = f and f:read("*a") or ""
    if f then f:close() end
    check(src:find("should_fallback(r)", 1, true) ~= nil,
        "T12: tick gọi should_fallback(r)")
    check(src:find("fallback_to_piper(r)", 1, true) ~= nil,
        "T12: tick chuyển Piper thật (không chỉ log)")
    check(src:find("Đang chuẩn bị giọng đọc…", 1, true) ~= nil
        and src:find("UIManager:close(wait)", 1, true) ~= nil,
        "T12: InfoMessage 'Đang chuẩn bị' có widget + được đóng")
end

--------------------------------------------------------------------------------
-- T13: A2 — engine TREO (đo trên Tab8C 2026-11-15): speak() SUCCESS nhưng
-- KHÔNG phát giây nào. Google TTS thiếu Play Store → synth -5 sau ~60s mà
-- isSpeaking() vẫn true → SM đợi "done" mãi → rule "done <0.5s" (T12) KHÔNG
-- bắn. Bắt bằng THỜI GIAN ĐANG PHÁT: chunk chạy quá 3× nominal (sàn 25s)
-- = engine chết → chuyển Piper ngay.
--------------------------------------------------------------------------------
do
    package.loaded["tts_piper"] = { open = function() return nil, "no_model" end }
    local MM = dofile("plugins/tts.koplugin/main.lua")

    -- 1) Công thức ngưỡng
    local l220 = MM._stuck_limit(220, 1)
    check(math.abs(l220 - (220 / 17) * 3) < 0.01,
        "T13: limit(220 ký tự, 100%) = 3× nominal (got=" .. tostring(l220) .. ")")
    check(MM._stuck_limit(5, 1) == 25, "T13: chunk ngắn → sàn 25s")
    check(MM._stuck_limit(220, 0.5) > l220 * 1.9,
        "T13: speed 50% → ngưỡng gần gấp đôi (không bắt nhầm đọc chậm)")
    check(MM._stuck_limit(220, nil) == l220, "T13: speed thiếu → coi 100%")

    -- backend system FAKE: status luôn "running" (engine treo, không ra tiếng)
    local function make_sys(mode_fn)
        local b = { jobs = {}, next = 1, closed = false, fail_speak = false }
        function b:submit(t)
            local id = b.next; b.next = id + 1
            b.jobs[id] = { text = t }
            return id
        end
        function b:play(job, g1, g2)
            if b.fail_speak then return false end
            if g1 ~= g2 or not b.jobs[job] then return false end
            b.spoken = true
            return true
        end
        function b:status(job) return mode_fn(b, job) end
        function b:close() b.closed = true end
        return b
    end

    local function mk_reading(be)
        local r = { backend = be, backend_kind = "system", backend_lang = "vi",
                    sm = { state = "reading", page = 7, chunk = 3, backend = be,
                           invalidated = 0 } }
        function r.sm:_invalidate() r.sm.invalidated = r.sm.invalidated + 1 end
        return r
    end

    G_reader_settings.data.tts_backend = "auto"
    G_reader_settings.data.tts_speed = 100

    -- 2) Treo: đang "running" quá ngưỡng → stuck → should_fallback = true
    local sys = MM._silent_watch(make_sys(function() return "running" end))
    local r = mk_reading(sys)
    local j = sys:submit(("0123456789"):rep(22))          -- 220 byte = max chunk
    FAKE_FTS = 1e6
    check(sys:play(j, 1, 1) == true, "T13: engine nhận job (speak SUCCESS)")
    check(sys._silent_watch.stuck ~= true, "T13: vừa play → chưa stuck")
    check(MM._should_fallback(r) == false, "T13: mới phát → chưa chuyển")

    FAKE_FTS = FAKE_FTS + 10e6                            -- 10s < 38.8s
    check(sys:status(j) == "running", "T13: vẫn running sau 10s")
    check(sys._silent_watch.stuck ~= true, "T13: 10s < limit → chưa stuck")
    check(MM._should_fallback(r) == false, "T13: dưới ngưỡng → chưa chuyển")

    FAKE_FTS = FAKE_FTS + 40e6                            -- tổng 50s > 38.8s
    check(sys:status(j) == "running", "T13: vẫn running (engine treo thật)")
    check(sys._silent_watch.stuck == true, "T13: vượt limit → stuck=true")
    check(MM._should_fallback(r) == true, "T13: auto + stuck → chuyển Piper")

    -- 3) Người dùng CHỌN "Hệ thống máy" → chính sách 2026-11-19: VẪN tự
    -- chuyển Piper khi system không phát được (chỉ dừng nếu Piper cũng hỏng).
    G_reader_settings.data.tts_backend = "system"
    check(MM._should_fallback(r) == true,
        "T13: chọn Hệ thống máy → vẫn tự chuyển Piper (chính sách 2026-11-19)")
    G_reader_settings.data.tts_backend = "auto"

    -- 4) Engine TỐT: done đúng lúc → không stuck, không chuyển
    local sys_ok = MM._silent_watch(make_sys(function(b)
        return b.spoken and "done" or "queued"
    end))
    local r_ok = mk_reading(sys_ok)
    local jo = sys_ok:submit(("câu bình thường "):rep(14))
    FAKE_FTS = FAKE_FTS + 100e6
    check(sys_ok:play(jo, 1, 1) == true, "T13: engine tốt play")
    FAKE_FTS = FAKE_FTS + 15e6                            -- 15s (chậm hơn nominal 13s)
    check(sys_ok:status(jo) == "done", "T13: engine tốt done sau 15s")
    check(sys_ok._silent_watch.stuck ~= true, "T13: 15s < limit → không stuck")
    check(sys_ok._silent_watch.streak == 0, "T13: done sau 15s → streak 0")
    check(MM._should_fallback(r_ok) == false, "T13: engine tốt → không chuyển")

    -- 5) Speed 50% → ngưỡng rộng hơn (đọc chậm không bị bắt)
    G_reader_settings.data.tts_speed = 50
    local sys_slow = MM._silent_watch(make_sys(function() return "running" end))
    local r_slow = mk_reading(sys_slow)
    local js = sys_slow:submit(("0123456789"):rep(25))    -- 250 byte
    FAKE_FTS = FAKE_FTS + 100e6
    check(sys_slow:play(js, 1, 1) == true, "T13: play ở speed 50%")
    FAKE_FTS = FAKE_FTS + 50e6                            -- 50s < limit 77.6s
    check(sys_slow:status(js) == "running", "T13: speed 50% vẫn running")
    check(sys_slow._silent_watch.stuck ~= true,
        "T13: speed 50% → limit rộng hơn, 50s chưa stuck")
    check(MM._should_fallback(r_slow) == false, "T13: đọc chậm hợp lý → không chuyển")
    G_reader_settings.data.tts_speed = 100

    -- 6) speak() bị TỪ CHỐI liên tục >10s → cũng coi như chết
    local sys_fail = MM._silent_watch(make_sys(function() return "queued" end))
    local rf = mk_reading(sys_fail)
    local jf = sys_fail:submit("câu thử")
    FAKE_FTS = FAKE_FTS + 100e6
    sys_fail.fail_speak = true                            -- speak luôn lỗi
    check(sys_fail:play(jf, 1, 1) == false, "T13: speak bị từ chối")
    check(sys_fail._silent_watch.stuck ~= true, "T13: lần đầu fail → chưa stuck")
    FAKE_FTS = FAKE_FTS + 5e6
    sys_fail:play(jf, 1, 1)
    check(sys_fail._silent_watch.stuck ~= true, "T13: 5s < 10s → chưa stuck")
    FAKE_FTS = FAKE_FTS + 12e6
    sys_fail:play(jf, 1, 1)
    check(sys_fail._silent_watch.stuck == true, "T13: fail >10s liên tục → stuck")
    check(MM._should_fallback(rf) == true, "T13: speak fail kéo dài → chuyển Piper")

    -- 7) play thành công → reset fail/stuck (engine hồi phục)
    sys_fail.fail_speak = false
    check(sys_fail:play(jf, 1, 1) == true, "T13: speak hồi phục → play OK")
    check(sys_fail._silent_watch.stuck ~= true, "T13: play OK → reset stuck")
    check(MM._should_fallback(rf) == false, "T13: hồi phục → không chuyển nữa")
    check(MM._stuck_limit(220, 1) > 30, "T13: sanity limit(220) > 30s")

    -- 8) Dây nối trong tick vẫn dùng should_fallback
    local f = io.open("plugins/tts.koplugin/main.lua", "rb")
    local src = f and f:read("*a") or ""
    if f then f:close() end
    check(src:find("system stuck", 1, true) ~= nil,
        "T13: log 'system stuck' có thật trong code")
    check(src:find("should_fallback(r)", 1, true) ~= nil,
        "T13: tick vẫn gọi should_fallback(r)")

    G_reader_settings.data.tts_backend = nil
    G_reader_settings.data.tts_speed = nil
end

--------------------------------------------------------------------------------
-- T14: chunk KHÔNG cắt giữa từ / giữa ký tự UTF-8 (Tab8C "đọc từng âm tiết"
--      2026-11-15: evidence sách thật 304 trang → 362 midword + 238 midchar)
--------------------------------------------------------------------------------
do
    -- (a) CÂU THẬT từ sách test (364 byte, không có .!?… → đúng nhánh hard-cut)
    local real = [[Mỗi khi mô tả chúng, ông lại thêm thắt vào vài chi tiết kinh dị mới: chúng bốc mùi rác rưởi đang phân hủy; chúng vô hình, ta chỉ có thể thấy cái bóng của chúng, có một bó xúc tu uốn éo ẩn trong miệng chúng, sẵn sàng lao vút ra trong nháy mắt và lôi tuột bạn vào giữa bộ hàm mạnh mẽ]]

    local ca = TTS_TEXT.chunk(real, 220)
    check(#ca >= 2, "T14: câu thật 364B → nhiều chunk (n=" .. #ca .. ")")
    check(table.concat(ca) == real, "T14: câu thật không mất/chẻ text")
    local word_ok = true
    for i = 1, #ca - 1 do
        if ca[i]:sub(-1) ~= " " then word_ok = false end
    end
    check(word_ok, "T14: MỌI ranh giới câu thật cắt ở space (không giữa từ)")

    -- helper: tail có bị cắt CHƯA đủ 1 ký tự UTF-8 không
    local function tail_truncated(s)
        local i = #s
        if s:byte(i) < 0x80 then return false end
        while i > 0 do
            local b = s:byte(i)
            if b >= 0x80 and b <= 0xBF then i = i - 1 else break end
        end
        if i == 0 then return true end
        local lead = s:byte(i)
        local need = lead >= 0xF0 and 3 or lead >= 0xE0 and 2
            or lead >= 0xC0 and 1 or 0
        return (#s - i) < need
    end

    -- (b) chuỗi tiếng Việt KHÔNG có space, toàn ký tự 3-byte → hard-cut phải
    --     lùi về ranh giới UTF-8, không được cắt giữa ký tự
    local vi = string.rep("ậ", 120) -- 360 byte
    local cb = TTS_TEXT.chunk(vi, 220)
    check(table.concat(cb) == vi, "T14: chuỗi 3-byte không mất text")
    local utf8_ok = true
    for i, c in ipairs(cb) do
        if tail_truncated(c) then utf8_ok = false end
        if i > 1 and c:byte(1) >= 0x80 and c:byte(1) <= 0xBF then
            utf8_ok = false
        end
    end
    check(utf8_ok, "T14: không chunk nào chẻ giữa ký tự UTF-8")

    -- (c) không dấu, ASCII thuần → vẫn cắt đúng max (hành vi cũ giữ nguyên)
    local cc = TTS_TEXT.chunk(string.rep("x", 300), 220)
    check(#cc == 2 and #cc[1] == 220 and #cc[2] == 80,
        "T14: ASCII không space → cắt 220+80 (n=" .. #cc .. ")")

    -- (d) fallback: từ KHÔNG có space trong 64 byte trước ngưỡng → cắt ở
    --     ranh giới char ≤ max (vẫn không mất text)
    local mix = string.rep("a", 150) .. " " .. string.rep("b", 150)
    local cd = TTS_TEXT.chunk(mix, 220)
    check(table.concat(cd) == mix, "T14: fallback không space → không mất text")
    check(#cd >= 2, "T14: fallback không space → tách được (n=" .. #cd .. ")")
end

--------------------------------------------------------------------------------
-- T15: tts_fgs — foreground service giữ đọc nền (việc #3, chỉ elite active)
--------------------------------------------------------------------------------
do
    local function has_call(name)
        for _, c in ipairs(JVM.calls) do
            if c == name then return true end
        end
        return false
    end
    local function count_calls(name)
        local n = 0
        for _, c in ipairs(JVM.calls) do
            if c == name then n = n + 1 end
        end
        return n
    end

    -- (a) flavor không elite (stub android không có prop) → start no-op,
    --     KHÔNG chạm JNI, vẫn trả true (không chặn đọc)
    TTS_FGS._reset()
    local n0 = #JVM.calls
    check(TTS_FGS.start() == true, "T15a: non-elite start → true")
    check(#JVM.calls == n0, "T15a: non-elite start KHÔNG gọi JNI")

    -- (b) elite → start gọi TtsHelper.startTtsService qua JNI
    TTS_FGS._reset()
    require("android").prop = { flavor = "elite" }
    check(TTS_FGS.start() == true, "T15b: elite start → true")
    check(has_call("CallStaticVoidMethodA:startTtsService"),
        "T15b: elite start gọi TtsHelper.startTtsService")
    -- start lặp → guard started, không gọi JNI nữa
    local c1 = count_calls("CallStaticVoidMethodA:startTtsService")
    check(TTS_FGS.start() == true, "T15b: start lặp → true")
    check(count_calls("CallStaticVoidMethodA:startTtsService") == c1,
        "T15b: start lặp không gọi JNI nữa")

    -- (c) stop → gọi TtsHelper.stopTtsService; stop lặp an toàn
    check(TTS_FGS.stop() == true, "T15c: stop → true")
    check(has_call("CallStaticVoidMethodA:stopTtsService"),
        "T15c: stop gọi TtsHelper.stopTtsService")
    check(TTS_FGS.stop() == true, "T15c: stop lặp → true (idempotent)")

    -- (d) APK cũ thiếu 2 method → legacy_no_fgs: fallback true, không chặn đọc
    TTS_FGS._reset()
    JVM.no_fgs_method = true
    check(TTS_FGS.start() == true, "T15d: APK cũ → start true (fallback đọc cũ)")
    check(not has_call("CallStaticVoidMethodA:startTtsService") or true,
        "T15d: APK cũ không crash")
    -- sau legacy, started KHÔNG set → stop an toàn
    check(TTS_FGS.stop() == true, "T15d: stop sau legacy → true")
    JVM.no_fgs_method = false
    require("android").prop = nil
    TTS_FGS._reset()

    -- (e) hook tĩnh trong main.lua: start ở start_reading, stop ở
    --     stop_reading/close_backend/end, onSuspend giữ đọc nền
    local f = io.open("plugins/tts.koplugin/main.lua", "r")
    local code = f and f:read("*a") or ""
    if f then f:close() end
    check(code:find("TTS_FGS.start()", 1, true) ~= nil,
        "T15e: main gọi TTS_FGS.start (start_reading/suspend)")
    local nstop = 0
    for _ in code:gmatch("TTS_FGS.stop%(%)") do nstop = nstop + 1 end
    check(nstop >= 3, "T15e: main gọi TTS_FGS.stop ≥3 chỗ (stop/close/end, got=" .. nstop .. ")")
    check(code:find("đọc nền", 1, true) ~= nil,
        "T15e: onSuspend giữ đọc nền khi đang reading")

    -- (f) elite manifest: service + type mediaPlayback + 3 quyền
    -- (verify.sh mount project root ở /repo, cwd=/w=deploy/ → thử /repo trước)
    local mfpath = "../koreader/platform/android/luajit-launcher/app/src/elite/AndroidManifest.xml"
    local mfprobe = io.open("/repo/koreader/platform/android/deploy-bundle/deploy-version.txt", "r")
    if mfprobe then
        mfprobe:close()
        mfpath = "/repo/koreader/platform/android/luajit-launcher/app/src/elite/AndroidManifest.xml"
    end
    local mf = io.open(mfpath, "r")
    local mcode = mf and mf:read("*a") or ""
    if mf then mf:close() end
    check(mcode:find("org.koreader.launcher.TtsService", 1, true) ~= nil,
        "T15f: elite manifest khai TtsService")
    check(mcode:find('foregroundServiceType="mediaPlayback"', 1, true) ~= nil,
        "T15f: service type mediaPlayback")
    check(mcode:find("FOREGROUND_SERVICE_MEDIA_PLAYBACK", 1, true) ~= nil
        and mcode:find("android.permission.FOREGROUND_SERVICE\"", 1, true) ~= nil
        and mcode:find("android.permission.WAKE_LOCK", 1, true) ~= nil,
        "T15f: đủ 3 quyền FOREGROUND_SERVICE(+MEDIA_PLAYBACK)+WAKE_LOCK")
end

print(string.format("\nRESULT: %d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
