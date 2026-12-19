--[[--
tts_fgs.lua — cầu foreground service giữ TTS đọc nền (việc #3, 07/12/2026).

- start(): gọi TtsHelper.startTtsService(activity) → TtsService foreground
  (mediaPlayback) + PARTIAL_WAKE_LOCK → system TTS + Piper đọc tiếp khi tắt
  màn hình / app background (elite targetSdk 36).
- stop(): gọi TtsHelper.stopTtsService(activity).
- CHỈ kích hoạt khi flavor=="elite" (FULL/LITE manifest không có service →
  no-op, hành vi cũ nguyên). Mọi đường JNI: pcall + ExceptionCheck/Clear
  (pitfall AGENTS). APK cũ thiếu 2 method → methodID nil → no-op "legacy_no_fgs".
@module tts_fgs
]]

local ffi = require("ffi")
local logger = require("logger")

local M = {}

local started = false   -- service đang giữ (tránh start lặp)
local logged_legacy = false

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
    -- JNI 3 tầng (đúng tts_android): env là JNIEnv** → fn nhận env[0]
    -- (JNIEnv*) rồi gọi env[0].X (= JNINativeInterface). Detach sau mỗi lần
    -- gọi để không leak thread attach trên máy thật.
    local ok, res, err = pcall(fn, env[0], android)
    vm[0].DetachCurrentThread(vm)
    if not ok then
        logger.warn("tts_fgs: lua error", tostring(res))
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

--- FindClass app class từ native thread: phải qua ClassLoader của Activity
--- (copy pattern tts_android.lua — FindClass trực tiếp không thấy app class).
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
    if not ok or cls == nil then return nil, err or "class_not_found" end
    return cls
end

-- Cache methodIDs start/stop 1 lần (giống cache_helper của tts_android).
local cached = nil
local function cache_methods(env, android)
    if cached then return cached end
    local cls, e = find_app_class(env, android, "org.koreader.launcher.TtsHelper")
    if not cls then return nil, e end
    env[0].ExceptionClear(env)
    local m_start = env[0].GetStaticMethodID(env, cls, "startTtsService",
        "(Landroid/content/Context;)V")
    local m_stop = env[0].GetStaticMethodID(env, cls, "stopTtsService",
        "(Landroid/content/Context;)V")
    if env[0].ExceptionCheck(env) ~= 0 then env[0].ExceptionClear(env) end
    if m_start == nil or m_stop == nil then
        env[0].DeleteLocalRef(env, cls)
        return nil, "legacy_no_fgs"
    end
    local g = env[0].NewGlobalRef(env, cls)
    env[0].DeleteLocalRef(env, cls)
    if g == nil then return nil, "gref_failed" end
    cached = { cls = g, start = m_start, stop = m_stop }
    return cached
end

local function call_void(mid_name)
    return jni_context(function(env, android)
        local c, e = cache_methods(env, android)
        if not c then return nil, e end
        local mid = mid_name == "start" and c.start or c.stop
        local a = jv()
        a[0].l = android.app.activity.clazz
        env[0].CallStaticVoidMethodA(env, c.cls, mid, a)
        local ok, err = no_exception(env, "TtsHelper." .. mid_name)
        if not ok then return nil, err end
        return true
    end)
end

--- Bắt đầu giữ foreground (đọc nền). Trả true (đã giữ/không cần) | false, err.
function M.start()
    -- CHỈ elite: FULL/LITE manifest không khai service → no-op.
    local ok_android, android = pcall(require, "android")
    local flavor = ok_android and android and android.prop and android.prop.flavor
    if flavor ~= "elite" then return true end
    if started then return true end
    local ok, ret = pcall(call_void, "start")
    if ok and ret == true then
        started = true
        logger.info("tts_fgs: foreground service started (đọc nền)")
        return true
    end
    local why = (not ok and tostring(ret)) or tostring(ret)
    if why == "legacy_no_fgs" then
        if not logged_legacy then
            logged_legacy = true
            logger.info("tts_fgs: APK cũ thiếu TtsService (legacy_no_fgs) — đọc foreground như cũ")
        end
        return true   -- không phải lỗi chặn đọc: fallback hành vi cũ
    end
    logger.warn("tts_fgs: start fail (" .. why .. ") — đọc foreground như cũ")
    return true       -- KHÔNG chặn đọc: foreground vẫn đọc được khi mở màn hình
end

--- Thả foreground. Luôn trả true (idempotent, không chặn dừng).
function M.stop()
    if not started then return true end
    started = false
    local ok, err = pcall(call_void, "stop")
    if not ok then
        logger.warn("tts_fgs: stop pcall fail (" .. tostring(err) .. ")")
        return true
    end
    if err ~= true then
        logger.warn("tts_fgs: stop JNI fail (" .. tostring(err) .. ")")
    else
        logger.info("tts_fgs: foreground service stopped")
    end
    return true
end

--- Test/reset trạng thái (verify host).
function M._reset()
    started = false
    cached = nil
    logged_legacy = false
end

return M
