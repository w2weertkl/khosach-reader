--[[--
tts_android.lua — backend "system": Android TextToSpeech qua JNI.

- Tạo qua TtsHelper (listener thật — null listener CRASH Android 16, đã chứng
  minh bằng spike) + poll initStatus.
- Giọng theo ngôn ngữ: setLanguage(vi/en/zh) — spike: ret>=0 có voice,
  -1 thiếu data, -2 không hỗ trợ.
- Âm lượng RIÊNG: Bundle {KEY_PARAM_VOLUME} (0..1) đính kèm mỗi speak()
  — độc lập với MediaPlayer.setVolume của ambient (cùng STREAM_MUSIC mix).
- Backend interface cho tts_sm: submit / play / status / cancel_all / close.
- submit CHỈ lưu text; play() speak câu cần + PRE-QUEUE tối đa 6 câu kế tiếp
  đã submit (queue engine synth nối tiếp → không còn delay mỗi dấu "." —
  gap-fix 2026-11-19, máy-agnostic). Trạng thái per-utterance qua
  TtsHelper.isDone/isError (UtteranceProgressListener). APK CŨ thiếu listener
  → self.helper=nil → legacy 1 câu/lúc (isSpeaking), không crash.
- isSpeaking = whole-queue (chỉ còn dùng khi fallback legacy).

Mọi đường JNI: pcall + ExceptionCheck/ExceptionClear (pitfall AGENTS).
@module tts_android
]]

local ffi = require("ffi")
local logger = require("logger")

local M = {}

-- Số câu KẾ TIẾP speak sẵn cùng lúc với câu hiện tại (kèm câu hiện tại = 6).
-- Gap-fix 2026-11-19: tăng từ 4 — engine system synth INSIDE queue (không đảm
-- bảo đã xong khi đến lượt) → biên sâu hơn, queue không chạm đáy khi synth-trễ.
local PREQUEUE_MAX = 6

-- Cooldown sau stop() (audit N7): engine Android cần vài chục ms dọn queue;
-- speak() ngay lập tức có thể bị bỏ. 0.2s = 2 tick — không ảnh hưởng cảm nhận.
local STOP_COOLDOWN_S = 0.2

--- Giây thật (fts µs → s). Dùng UIManager như main; host verify trả FAKE_FTS.
local function now_s()
    local ok, UIManager = pcall(require, "ui/uimanager")
    if ok and UIManager and UIManager.getElapsedTimeSinceBoot then
        local t = UIManager:getElapsedTimeSinceBoot()
        if type(t) == "number" then return t / 1e6 end
    end
    return os.clock()
end

local SIGS = {
    setLanguage  = { "setLanguage", "(Ljava/util/Locale;)I" },
    isLangAvail  = { "isLanguageAvailable", "(Ljava/util/Locale;)I" },
    speak        = { "speak", "(Ljava/lang/CharSequence;ILandroid/os/Bundle;Ljava/lang/String;)I" },
    isSpeaking   = { "isSpeaking", "()Z" },
    stop         = { "stop", "()I" },
    shutdown     = { "shutdown", "()V" },
    getDefaultEngine = { "getDefaultEngine", "()Ljava/lang/String;" },
    setSpeechRate = { "setSpeechRate", "(F)I" },   -- Phase 2: tốc độ đọc
}

local LANGS = {
    vi = { "vi", "VN" },
    en = { "en", "US" },
    zh = { "zh", "CN" },
}

--------------------------------------------------------------------------------
-- JNI glue (mô-tuýp jniplayer)
--------------------------------------------------------------------------------

local function jni_context(fn)
    local ok_android, android = pcall(require, "android")
    if not ok_android or type(android) ~= "table"
        or not android.app or not android.app.activity
        or not android.app.activity.vm then
        return nil, "not_android"
    end
    local vm = android.app.activity.vm
    local env = ffi.new("JNIEnv*[1]")
    vm[0].GetEnv(vm, ffi.cast("void**", env), ffi.C.JNI_VERSION_1_6)
    if vm[0].AttachCurrentThread(vm, env, nil) == -1 then
        return nil, "attach_failed"
    end
    local ok, res, err = pcall(fn, env[0], android)
    vm[0].DetachCurrentThread(vm)
    if not ok then
        logger.warn("tts_android: lua error", tostring(res))
        return nil, "lua_error"
    end
    return res, err
end

local function no_exception(env, what)
    if env[0].ExceptionCheck(env) ~= 0 then
        env[0].ExceptionClear(env)
        return nil, "java_error:" .. (what or "?")
    end
    return true
end

local function jv()
    return ffi.new("jvalue[1]")
end

-- FindClass app class từ native thread: phải qua ClassLoader của Activity
-- (FindClass chỉ thấy boot classloader — spike B đã bắt lỗi này).
local function find_app_class(env, android, name)
    local act = android.app.activity.clazz
    local acls = env[0].GetObjectClass(env, act)
    if acls == nil or env[0].ExceptionCheck(env) ~= 0 then
        env[0].ExceptionClear(env)
        return nil, "no_activity_class"
    end
    local gcl = env[0].GetMethodID(env, acls, "getClassLoader", "()Ljava/lang/ClassLoader;")
    local loader = gcl and env[0].CallObjectMethod(env, act, gcl)
    local lcls = loader and env[0].GetObjectClass(env, loader)
    local lc = lcls and env[0].GetMethodID(env, lcls, "loadClass", "(Ljava/lang/String;)Ljava/lang/Class;")
    local jname = lc and env[0].NewStringUTF(env, name)
    local cls = lc and env[0].CallObjectMethod(env, loader, lc, jname)
    local ok, err = no_exception(env, "loadClass " .. name)
    env[0].DeleteLocalRef(env, acls)
    if not ok then return nil, err end
    if cls == nil then return nil, "class_null:" .. name end
    return cls
end

-- java.lang.String → lua string (GetStringUTFChars + Release)
local function jstring_to_lua(env, jstr)
    if jstr == nil then return nil end
    local chars = env[0].GetStringUTFChars(env, jstr, nil)
    if chars == nil then return nil end
    local s = ffi.string(chars)
    env[0].ReleaseStringUTFChars(env, jstr, chars)
    return s
end

local function get_mids(env, clazz)
    local mids = {}
    for k, sig in pairs(SIGS) do
        env[0].ExceptionClear(env)
        mids[k] = env[0].GetMethodID(env, clazz, sig[1], sig[2])
        if mids[k] == nil or env[0].ExceptionCheck(env) ~= 0 then
            env[0].ExceptionClear(env)
            return nil, "no_method:" .. sig[1]
        end
    end
    return mids
end

--------------------------------------------------------------------------------
-- Backend
--------------------------------------------------------------------------------

local Sys = {}
Sys.__index = Sys

--- Gap-fix: cache class TtsHelper + methodIDs per-utterance (1 lần khi open).
-- APK mới: isDone/isError/markAllError có → self.helper (pre-queue bật).
-- APK cũ (push plugin lên máy chưa build lại): thiếu → nil + legacy (1 câu).
local function cache_helper(env, android)
    local cls, e = find_app_class(env, android, "org.koreader.launcher.TtsHelper")
    if not cls then return nil, e end
    env[0].ExceptionClear(env)
    local m_done = env[0].GetStaticMethodID(env, cls, "isDone", "(Ljava/lang/String;)Z")
    local m_err = env[0].GetStaticMethodID(env, cls, "isError", "(Ljava/lang/String;)Z")
    local m_mark = env[0].GetStaticMethodID(env, cls, "markAllError", "()V")
    if env[0].ExceptionCheck(env) ~= 0 then env[0].ExceptionClear(env) end
    if m_done == nil or m_err == nil or m_mark == nil then
        env[0].DeleteLocalRef(env, cls)
        return nil, "legacy_no_listener"
    end
    local g = env[0].NewGlobalRef(env, cls)
    env[0].DeleteLocalRef(env, cls)
    if g == nil then return nil, "gref_failed" end
    return { cls = g, isDone = m_done, isError = m_err, markAllError = m_mark }
end

-- Trả: true = utterance xong · false = chưa · nil + err = JNI lỗi/utterance_error
function Sys:_poll_utterance(uid)
    if not self.helper then return nil, "legacy" end
    return jni_context(function(env)
        local jstr = env[0].NewStringUTF(env, uid)
        if jstr == nil or env[0].ExceptionCheck(env) ~= 0 then
            env[0].ExceptionClear(env); return nil, "jni_error"
        end
        local args = ffi.new("jvalue[1]")
        args[0].l = jstr
        -- jboolean JNI = số 0/1 — 0 trong Lua là TRUTHY → PHẢI so ~= 0
        local is_err = env[0].CallStaticBooleanMethodA(env, self.helper.cls,
            self.helper.isError, args) ~= 0
        local is_done = false
        if not is_err then
            is_done = env[0].CallStaticBooleanMethodA(env, self.helper.cls,
                self.helper.isDone, args) ~= 0
        end
        env[0].DeleteLocalRef(env, jstr)
        if env[0].ExceptionCheck(env) ~= 0 then
            env[0].ExceptionClear(env); return nil, "jni_error"
        end
        if is_err then return false, "utterance_error" end
        return is_done, nil
    end)
end

--- Tạo backend system. Trả self hoặc nil, err.
-- cfg: { lang = "vi"|"en"|"zh", volume = 0..1 }
function M.open(cfg)
    cfg = cfg or {}
    local self = setmetatable({}, Sys)
    self.jobs = {}          -- id -> {text=, spoken=}
    self.next_id = 1
    self.volume = cfg.volume or 0.8
    self.lang = cfg.lang or "vi"
    self.ui_speed = 1.0
    self.gen_alive = true

    local created, err = jni_context(function(env, android)
        local helper, e = find_app_class(env, android, "org.koreader.launcher.TtsHelper")
        if not helper then return nil, e end
        local cmid = env[0].GetStaticMethodID(env, helper, "create",
            "(Landroid/content/Context;)Landroid/speech/tts/TextToSpeech;")
        if cmid == nil or env[0].ExceptionCheck(env) ~= 0 then
            env[0].ExceptionClear(env)
            env[0].DeleteLocalRef(env, helper)
            return nil, "no_helper_create"
        end
        local a = jv()
        a[0].l = android.app.activity.clazz
        local obj = env[0].CallStaticObjectMethodA(env, helper, cmid, a)
        local ok, e2 = no_exception(env, "TtsHelper.create")
        if not ok or obj == nil then
            env[0].DeleteLocalRef(env, helper)
            return nil, e2 or "create_null"
        end
        local tcls = env[0].FindClass(env, "android/speech/tts/TextToSpeech")
        local mids
        if tcls and env[0].ExceptionCheck(env) == 0 then
            mids = get_mids(env, tcls)
            env[0].DeleteLocalRef(env, tcls)
        end
        if not mids then
            env[0].DeleteLocalRef(env, helper)
            env[0].DeleteLocalRef(env, obj)
            return nil, "no_mids"
        end
        local gref = env[0].NewGlobalRef(env, obj)
        env[0].DeleteLocalRef(env, obj)
        env[0].DeleteLocalRef(env, helper)
        if gref == nil then return nil, "globalref_failed" end
        return { ref = gref, mids = mids }
    end)
    if not created then return nil, err end
    self.tts = created

    -- poll initStatus (0=SUCCESS, -1=ERROR, MIN_VALUE=đang init) — tối đa 10s
    local st, tries = nil, 0
    while tries < 50 do
        tries = tries + 1
        st = jni_context(function(env, android)
            local helper, e = find_app_class(env, android, "org.koreader.launcher.TtsHelper")
            if not helper then return nil, e end
            local mid = env[0].GetStaticMethodID(env, helper, "initStatus", "()I")
            if mid == nil or env[0].ExceptionCheck(env) ~= 0 then
                env[0].ExceptionClear(env)
                env[0].DeleteLocalRef(env, helper)
                return nil, "no_initStatus"
            end
            local r = env[0].CallStaticIntMethodA(env, helper, mid, jv())
            env[0].DeleteLocalRef(env, helper)
            if env[0].ExceptionCheck(env) ~= 0 then
                env[0].ExceptionClear(env)
                return nil, "java_error"
            end
            return r
        end)
        if st == 0 or st == -1 or st == nil then break end
        os.execute("sleep 0.2")
    end
    if st ~= 0 then
        self:close()
        return nil, "init_failed:" .. tostring(st)
    end

    -- setLanguage: 0 = LANG_AVAILABLE, 1/2 = country/variant available,
    -- -1 = LANG_MISSING_DATA, -2 = LANG_NOT_SUPPORTED.
    -- -1 KHÔNG được coi là mở thành công: engine sẽ nhận speak() trả SUCCESS
    -- nhưng không có dữ liệu giọng → im lặng (đúng triệu chứng Tab8C 2026-11-14
    -- với Google TTS chỉ có voice server). Báo lỗi cụ thể để UI hướng dẫn.
    local lang_ret = self:_set_language(self.lang)
    if lang_ret == nil then
        self:close()
        return nil, "lang_error:" .. tostring(self.lang)
    elseif lang_ret == -1 then
        self:close()
        return nil, "lang_missing_data:" .. tostring(self.lang)
    elseif lang_ret < -1 then
        self:close()
        return nil, "lang_unsupported:" .. tostring(self.lang)
    end
    self.lang_ret = lang_ret
    -- Chẩn đoán khi test máy: tên engine mặc định + ret (KHÔNG log nội dung đọc)
    local ok_e, engine = pcall(function() return self:engine_name() end)
    logger.info("tts_android: ready lang=" .. self.lang .. " ret=" .. tostring(lang_ret)
        .. " engine=" .. tostring(ok_e and engine or "?"))

    -- Bundle volume (tạo1 lần, tái dùng mọi speak)
    local ok_b, berr = jni_context(function(env)
        local bcls = env[0].FindClass(env, "android/os/Bundle")
        if bcls == nil or env[0].ExceptionCheck(env) ~= 0 then
            env[0].ExceptionClear(env); return nil, "no_bundle_class"
        end
        local init = env[0].GetMethodID(env, bcls, "<init>", "()V")
        local putf = env[0].GetMethodID(env, bcls, "putFloat", "(Ljava/lang/String;F)V")
        if init == nil or putf == nil or env[0].ExceptionCheck(env) ~= 0 then
            env[0].ExceptionClear(env)
            env[0].DeleteLocalRef(env, bcls)
            return nil, "no_bundle_mids"
        end
        local zero = jv()
        local b = env[0].NewObjectA(env, bcls, init, zero)
        local key = env[0].NewStringUTF(env, "volume")
        local args = ffi.new("jvalue[2]")
        args[0].l = key
        args[1].f = self.volume
        env[0].CallVoidMethodA(env, b, putf, args)
        local ok2, e = no_exception(env, "putFloat")
        local gref = ok2 and env[0].NewGlobalRef(env, b) or nil
        env[0].DeleteLocalRef(env, bcls)
        env[0].DeleteLocalRef(env, b)
        env[0].DeleteLocalRef(env, key)
        if not ok2 then return nil, e end
        if gref == nil then return nil, "bundle_gref_failed" end
        return gref
    end)
    if not ok_b then
        self:close()
        return nil, berr
    end
    self.volume_bundle = ok_b

    -- tốc độ từ settings (Phase 2) — non-fatal nếu engine từ chối
    if type(cfg.speed) == "number" and cfg.speed > 0 and cfg.speed ~= 1 then
        local ok_s, e_s = self:set_speed(cfg.speed)
        if not ok_s then
            logger.warn("tts_android: set_speed(open) fail", tostring(e_s))
        end
    end

    -- Gap-fix: cache listener per-utterance (pre-queue). APK cũ → legacy.
    -- jni_context trả (res, err) — KHÔNG gán nhầm ok/err (bẫy T4G).
    local helper, herr = jni_context(function(env, android)
        return cache_helper(env, android)
    end)
    if helper then
        self.helper = helper
        logger.info("tts_android: per-utterance listener sẵn → pre-queue bật")
    else
        self.helper = nil
        logger.warn("tts_android: thiếu listener (APK cũ?) → legacy 1 câu: "
            .. tostring(herr))
    end
    return self
end

function Sys:_set_language(lang)
    local pair = LANGS[lang]
    if not pair then return nil end
    return jni_context(function(env)
        local lc = env[0].FindClass(env, "java/util/Locale")
        if lc == nil or env[0].ExceptionCheck(env) ~= 0 then
            env[0].ExceptionClear(env); return nil, "no_locale"
        end
        local mid = env[0].GetMethodID(env, lc, "<init>", "(Ljava/lang/String;Ljava/lang/String;)V")
        local args = ffi.new("jvalue[2]")
        args[0].l = env[0].NewStringUTF(env, pair[1])
        args[1].l = env[0].NewStringUTF(env, pair[2])
        local loc = env[0].NewObjectA(env, lc, mid, args)
        env[0].DeleteLocalRef(env, lc)
        if loc == nil or env[0].ExceptionCheck(env) ~= 0 then
            env[0].ExceptionClear(env); return nil, "no_locale_obj"
        end
        local a = jv()
        a[0].l = loc
        local r = env[0].CallIntMethodA(env, self.tts.ref, self.tts.mids.setLanguage, a)
        env[0].DeleteLocalRef(env, loc)
        if env[0].ExceptionCheck(env) ~= 0 then
            env[0].ExceptionClear(env); return nil, "java_error"
        end
        return r
    end)
end

--- Đổi ngôn ngữ khi đang mở. Trả ret (>=0 OK) hoặc nil, err.
function Sys:set_lang(lang)
    local r = self:_set_language(lang)
    if r == nil then return nil, "jni_error" end
    if r < -1 then return nil, "unsupported" end
    self.lang = lang
    self.lang_ret = r
    return r
end

-- ==== backend interface cho tts_sm ====

function Sys:submit(text)
    if type(text) ~= "string" or text == "" then return nil end
    local id = self.next_id
    self.next_id = self.next_id + 1
    self.jobs[id] = { text = text, spoken = false }
    return id
end

--- Speak 1 utterance (id) vào queue. true = SUCCESS.
function Sys:_speak_one(job)
    if not self.tts then return false end
    local j = self.jobs[job]
    if not j then return false end
    local ok, err = jni_context(function(env)
        local args = ffi.new("jvalue[4]")
        args[0].l = env[0].NewStringUTF(env, j.text)
        args[1].i = 1     -- QUEUE_ADD
        args[2].l = self.volume_bundle
        args[3].l = env[0].NewStringUTF(env, "tts" .. job)
        local r = env[0].CallIntMethodA(env, self.tts.ref, self.tts.mids.speak, args)
        if env[0].ExceptionCheck(env) ~= 0 then
            env[0].ExceptionClear(env)
            return nil, "java_error"
        end
        return r
    end)
    return ok == 0    -- 0 = SUCCESS
end

--- Speak sẵn tối đa PREQUEUE_MAX câu kế tiếp ĐÃ submit (id tăng liên tục).
-- Dùng bởi play() (pre-queue cùng trang) và prefetch_queue (trang kế).
-- Gap-fix 2026-11-19 (audit N5): KHÔNG dừng ở câu đã spoken — bỏ qua và
-- tiếp tục tới câu CHƯA speak trong cửa sổ (bug cũ: cứ ~6 câu hụt 1 câu).
-- Chỉ dừng khi: hết job đã submit · gặp job lỗi · speak fail (đánh dấu err).
function Sys:_prequeue_after(job)
    if not self.helper or not self.tts then return 0 end
    local n = 0
    for id = job + 1, job + PREQUEUE_MAX do
        local jj = self.jobs[id]
        if not jj then break end        -- hết câu đã submit
        if jj.err then break end        -- câu lỗi: dừng, SM sẽ invalidate
        if not jj.spoken then
            if self:_speak_one(id) then
                jj.spoken = true
                n = n + 1
            else
                jj.err = true
                logger.warn("tts_android: pre-queue speak fail id=" .. tostring(id))
                break
            end
        end
    end
    return n
end

--- Prefetch-trang-kế (A3, gap-fix giữa 2 trang): speak sẵn các câu ĐÃ submit
-- của trang KẾ khi SM vừa prefetch → khi advance, utterance đã nằm trong queue
-- → engine KHÔNG phải synth lúc đó = hết delay giữa trang (máy-agnostic).
-- Piper: KHÔNG cần (đã synth + prewarm) — không định nghĩa method này.
function Sys:prefetch_queue(ids)
    if not self.helper or not self.tts or type(ids) ~= "table" then return end
    for _, id in ipairs(ids) do
        local j = self.jobs[id]
        if j and not j.spoken and not j.err then
            if self:_speak_one(id) then
                j.spoken = true
            else
                j.err = true    -- SM sẽ invalidate thay vì bỏ sót câu
                logger.warn("tts_android: prefetch_queue speak fail id="
                    .. tostring(id))
            end
        end
    end
end

--- Gap-fix 2026-11-19: speak câu cần + PRE-QUEUE tối đa PREQUEUE_MAX câu kế
-- tiếp ĐÃ submit (id tăng = thứ tự chunk). Engine Android synth queue nối
-- tiếp → không còn delay mỗi dấu "." trên mọi máy (máy-agnostic); pause tự
-- nhiên giữa câu do engine giữ (vừa phải — yêu cầu admin).
-- APK cũ (self.helper=nil): legacy = chỉ 1 câu (isSpeaking whole-queue).
-- CHỐNG LẶP (bug 2026-11-19): job ĐÃ spoken (pre-queue/prefetch từ trước)
-- → KHÔNG speak lại (utterance trùng trong queue = đọc lại đoạn văn bản).
function Sys:play(job, job_gen, cur_gen)
    if job_gen ~= cur_gen then return false end
    if not self.tts then return "error" end     -- backend đã close
    local j = self.jobs[job]
    if not j then return false end
    if j.err then return "error" end

    if j.spoken then
        -- đã sẵn trong queue → chỉ pre-queue thêm câu thiếu, báo true
        self:_prequeue_after(job)
        return true
    end

    -- Cooldown sau cancel_all/stop (audit N7): chờ engine dọn queue.
    if self._stop_t and (now_s() - self._stop_t) < STOP_COOLDOWN_S then
        return "wait"
    end

    if not self:_speak_one(job) then
        -- câu chính bị engine từ chối → "error" (SM invalidate + đếm fail
        -- → fallback Piper; audit H1: trước đây resubmit vô hạn)
        j.err = true
        return "error"
    end
    j.spoken = true
    self:_prequeue_after(job)
    return true
end

function Sys:status(job)
    local j = self.jobs[job]
    if not j then return "failed" end
    if j.err then return "failed" end
    if not self.tts then return "failed" end   -- backend đã close
    if not j.spoken then return "queued" end

    -- Gap-fix: per-utterance qua listener (biết chính xác câu NÀO xong →
    -- pre-queue không thể làm SM advance nhầm).
    local done, e = self:_poll_utterance("tts" .. job)
    if done == true then return "done" end
    if e == "utterance_error" then
        j.err = true
        return "failed"
    end
    if done == false then return "running" end
    -- done == nil: JNI lỗi tạm thời → failed (như cũ) — HOẶC legacy (APK cũ):
    -- rơi về isSpeaking whole-queue như trước đây.
    if e == "legacy" then
        local sp = jni_context(function(env)
            local a = jv()
            local r = env[0].CallBooleanMethodA(env, self.tts.ref, self.tts.mids.isSpeaking, a)
            if env[0].ExceptionCheck(env) ~= 0 then
                env[0].ExceptionClear(env); return nil
            end
            return r ~= 0
        end)
        if sp == nil then return "failed" end
        return sp and "running" or "done"
    end
    return "failed"
end

function Sys:cancel_all()
    if not self.tts then return end          -- đã close (reader đóng giữa chừng)
    -- Gap-fix: đánh dấu mọi utterance theo dõi là error — stop() KHÔNG bắn
    -- onDone cho utterance đang dở → nếu không, status treo "running" vĩnh viễn.
    if self.helper then
        jni_context(function(env)
            env[0].CallStaticVoidMethodA(env, self.helper.cls,
                self.helper.markAllError, jv())
            if env[0].ExceptionCheck(env) ~= 0 then env[0].ExceptionClear(env) end
            return true
        end)
    end
    jni_context(function(env)
        local zero = jv()
        env[0].CallVoidMethodA(env, self.tts.ref, self.tts.mids.stop, zero)
        env[0].ExceptionClear(env)  -- stop có thể ném trạng thái bất thường → bỏ qua
        return true
    end)
    -- Cooldown: speak ngay sau stop() có thể bị engine bỏ (audit N7).
    self._stop_t = now_s()
    -- mọi job spoken → reset (không ai play lại vì gen đổi)
    for _, j in pairs(self.jobs) do
        j.spoken = false
        j.err = false
    end
end

function Sys:set_volume(v)
    if type(v) ~= "number" then return nil, "bad_volume" end
    if v < 0 then v = 0 elseif v > 1 then v = 1 end
    if not self.tts or not self.volume_bundle then return nil, "closed" end
    local ok, err = jni_context(function(env)
        local bcls = env[0].FindClass(env, "android/os/Bundle")
        if bcls == nil then return nil, "no_bundle" end
        local putf = env[0].GetMethodID(env, bcls, "putFloat", "(Ljava/lang/String;F)V")
        local key = env[0].NewStringUTF(env, "volume")
        local args = ffi.new("jvalue[2]")
        args[0].l = key
        args[1].f = v
        env[0].CallVoidMethodA(env, self.volume_bundle, putf, args)
        env[0].DeleteLocalRef(env, bcls)
        env[0].DeleteLocalRef(env, key)
        if env[0].ExceptionCheck(env) ~= 0 then
            env[0].ExceptionClear(env); return nil, "java_error"
        end
        return true
    end)
    if ok then self.volume = v end
    return ok, err
end

--- Đổi tốc độ đọc (Phase 2). rate = bội số (1.0 = mặc định engine).
-- Android áp cho lần speak KẾ TIẾP (engine synth khi nhận utterance) —
-- câu đang phát/đã xếp hàng không bị cắt.
function Sys:set_speed(rate)
    if type(rate) ~= "number" or rate ~= rate or rate <= 0 then
        return nil, "bad_rate"
    end
    if not self.tts then return nil, "closed" end
    local ret, err = jni_context(function(env)
        local args = ffi.new("jvalue[1]")
        args[0].f = rate
        local r = env[0].CallIntMethodA(env, self.tts.ref,
            self.tts.mids.setSpeechRate, args)
        if env[0].ExceptionCheck(env) ~= 0 then
            env[0].ExceptionClear(env)
            return nil, "java_error"
        end
        return r
    end)
    if ret == nil then return nil, err or "jni_error" end
    if ret < 0 then return nil, "rate_error:" .. tostring(ret) end
    self.ui_speed = rate
    logger.info("tts_android: set_speed rate=" .. string.format("%.2f", rate))
    return true
end

function Sys:probe_langs()
    -- isLanguageAvailable cho 3 ngôn ngữ: >=0 có voice | -1 thiếu data | -2 không hỗ trợ
    local out = {}
    for _, lang in ipairs({ "vi", "en", "zh" }) do
        local pair = LANGS[lang]
        out[lang] = jni_context(function(env)
            local lc = env[0].FindClass(env, "java/util/Locale")
            if lc == nil or env[0].ExceptionCheck(env) ~= 0 then
                env[0].ExceptionClear(env); return nil
            end
            local mid = env[0].GetMethodID(env, lc, "<init>", "(Ljava/lang/String;Ljava/lang/String;)V")
            local args = ffi.new("jvalue[2]")
            args[0].l = env[0].NewStringUTF(env, pair[1])
            args[1].l = env[0].NewStringUTF(env, pair[2])
            local loc = env[0].NewObjectA(env, lc, mid, args)
            env[0].DeleteLocalRef(env, lc)
            if loc == nil or env[0].ExceptionCheck(env) ~= 0 then
                env[0].ExceptionClear(env); return nil
            end
            local a = jv()
            a[0].l = loc
            local r = env[0].CallIntMethodA(env, self.tts.ref, self.tts.mids.isLangAvail, a)
            env[0].DeleteLocalRef(env, loc)
            if env[0].ExceptionCheck(env) ~= 0 then
                env[0].ExceptionClear(env); return nil
            end
            return r
        end)
    end
    -- khôi phục language đang dùng
    self:_set_language(self.lang)
    return out
end

function Sys:engine_name()
    return jni_context(function(env)
        local zero = jv()
        local s = env[0].CallObjectMethodA(env, self.tts.ref, self.tts.mids.getDefaultEngine, zero)
        if env[0].ExceptionCheck(env) ~= 0 then
            env[0].ExceptionClear(env); return nil
        end
        local out = jstring_to_lua(env, s)
        if s ~= nil then env[0].DeleteLocalRef(env, s) end
        return out
    end)
end

function Sys:close()
    if self.helper then
        jni_context(function(env)
            env[0].DeleteGlobalRef(env, self.helper.cls)
            return true
        end)
        self.helper = nil
    end
    if self.tts then
        jni_context(function(env)
            local zero = jv()
            env[0].CallVoidMethodA(env, self.tts.ref, self.tts.mids.shutdown, zero)
            env[0].ExceptionClear(env)
            env[0].DeleteGlobalRef(env, self.tts.ref)
            return true
        end)
        self.tts = nil
    end
    -- Leak cũ: Bundle volume là global ref, chưa từng được giải phóng (audit N8).
    if self.volume_bundle then
        jni_context(function(env)
            env[0].DeleteGlobalRef(env, self.volume_bundle)
            return true
        end)
        self.volume_bundle = nil
    end
    self.jobs = {}
    return true
end

return M
