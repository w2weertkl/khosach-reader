--[[--
record.lua — ghi âm mic 16kHz mono PCM16 qua Android AudioRecord (JNI thuần
từ Lua, theo khuôn tts_android.lua) + VAD năng lượng RMS (thuần, host test).

- KHÔNG block main: đọc bằng readMode READ_NON_BLOCKING (API 23+) mỗi tick
  0.1s do main.lua scheduleIn — fallback read blocking (API<23) nếu thiếu method.
- VAD: hysteresis 2 ngưỡng (TH_ON/TH_OFF) + min-speech 0.5s + im lặng 1.2s
  → dừng · cap 20s → dừng cưỡng bức (plan §2.2). Ngưỡng là RMS trên mẫu
  đã chuẩn hóa [-1,1] (int16/32768).
- Buffer đọc tối đa 4800 mẫu (0.3s) — nuốt trễ tick mà không tràn internal
  buffer AudioRecord (~1s).

@module record
]]

local ffi = require("ffi")
local logger = require("logger")

local M = {}

M.SAMPLE_RATE = 16000
M.BUFFER_MAX = 4800 -- mẫu tối đa mỗi lượt read (0.3s)

-- Tham số VAD (export cho verify + chỉnh sau khi đo máy thật)
M.VAD = {
    TH_ON = 0.02,        -- RMS ≥ → bắt đầu coi là "đang nói"
    TH_OFF = 0.01,       -- RMS < → ngừng nói (hysteresis: giữ trạng thái giữa 2 ngưỡng)
    MIN_SPEECH_S = 0.5,  -- phải có ≥0.5s tiếng thì im lặng mới được phép dừng
    SILENCE_S = 1.2,     -- im lặng liên tục đủ lâu sau khi đủ tiếng → dừng
    MAX_S = 20,          -- cap an toàn: ghi tối đa 20s
}

-- AudioRecord constants (android.media.AudioRecord)
local VOICE_RECOGNITION = 6
local CHANNEL_IN_MONO = 16
local AUDIO_FORMAT_PCM_16BIT = 2
local STATE_INITIALIZED = 1
local READ_NON_BLOCKING = 1

local SIGS = {
    startRecording      = { "startRecording", "()V" },
    stop                = { "stop", "()V" },
    release             = { "release", "()V" },
    getState            = { "getState", "()I" },
    getRecordingState   = { "getRecordingState", "()I" },
}
-- read có 2 overload: 4 tham số (API 23+, non-blocking) và 3 (cũ, blocking)
local READ_SIG_4 = { "read", "([SIII)I" }
local READ_SIG_3 = { "read", "([SII)I" }

local state -- { ref=GlobalRef AudioRecord, mids={...}, read4=bool } | nil
local buf   -- int16_t[?] persistent (dùng cho GetShortArrayRegion)

--------------------------------------------------------------------------------
-- JNI glue (mô-tuýp tts_android.lua:67-172 — KHÔNG tách jniutil, plan §2.1)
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
        logger.warn("voiceinput record: lua error", tostring(res))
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

--- jvalue array đúng cỡ (bẫy AGENTS: [1] tràn biên khi đọc a[1])
local function jv(n)
    return ffi.new("jvalue[" .. tostring(n or 1) .. "]")
end

local function get_mids(env, clazz, sigs)
    local mids = {}
    for k, sig in pairs(sigs) do
        env[0].ExceptionClear(env)
        mids[k] = env[0].GetMethodID(env, clazz, sig[1], sig[2])
        if mids[k] == nil or env[0].ExceptionCheck(env) ~= 0 then
            env[0].ExceptionClear(env)
            return nil, "no_method:" .. sig[1]
        end
    end
    return mids
end

--- Thử methodID; lỗi → clear exception + trả nil (không fail cả bundle).
local function try_method(env, clazz, name, sig)
    env[0].ExceptionClear(env)
    local mid = env[0].GetMethodID(env, clazz, name, sig)
    if mid == nil or env[0].ExceptionCheck(env) ~= 0 then
        env[0].ExceptionClear(env)
        return nil
    end
    return mid
end

--------------------------------------------------------------------------------
-- VAD (thuần — host test, không JNI)
--------------------------------------------------------------------------------

--- RMS của n mẫu (buf: cdata int16 0-based, hoặc table Lua 0-based).
-- Trả 0 nếu n < 1 (an toàn chia hết).
function M.rms(buf, n)
    if not buf or not n or n < 1 then return 0 end
    local sum = 0
    for i = 0, n - 1 do
        local v = buf[i] / 32768
        sum = sum + v * v
    end
    return math.sqrt(sum / n)
end

--- Tạo state VAD mới.
function M.vad_new()
    return {
        speaking = false,
        speech_s = 0,   -- tổng thời gian coi là "đang nói"
        silence_s = 0,  -- im lặng liên tục SAU lần nói (reset khi nói)
        total_s = 0,    -- tổng thời gian đã feed
    }
end

--- Feed 1 mẫu RMS + dt (giây). Trả nil = tiếp tục, "stop" = dừng ghi.
function M.vad_feed(v, rms, dt)
    if not v then return nil end
    dt = dt or 0
    v.total_s = v.total_s + dt
    -- hysteresis: giữa TH_OFF và TH_ON giữ nguyên trạng thái cũ
    if rms >= M.VAD.TH_ON then
        v.speaking = true
    elseif rms < M.VAD.TH_OFF then
        v.speaking = false
    end
    if v.speaking then
        v.speech_s = v.speech_s + dt
        v.silence_s = 0
    else
        v.silence_s = v.silence_s + dt
    end
    -- cap an toàn (dù chưa nói gì cũng dừng ở 20s)
    if v.total_s >= M.VAD.MAX_S then
        return "stop"
    end
    -- đủ tiếng rồi mà im lặng đủ lâu → dừng
    if v.speech_s >= M.VAD.MIN_SPEECH_S and v.silence_s >= M.VAD.SILENCE_S then
        return "stop"
    end
    -- câu RẤT NGẮN (< MIN_SPEECH) đã nói mà im ≥3s → dừng (không đợi cap 20s)
    if v.speech_s > 0 and v.silence_s >= M.VAD.SILENCE_S * 2.5 then
        return "stop"
    end
    return nil
end

--------------------------------------------------------------------------------
-- AudioRecord lifecycle
--------------------------------------------------------------------------------

--- Mở mic + startRecording. Trả true hoặc nil, err.
function M.start()
    if state then M.stop() end
    local created, err = jni_context(function(env, android)
        local cls = env[0].FindClass(env, "android/media/AudioRecord")
        if cls == nil or env[0].ExceptionCheck(env) ~= 0 then
            env[0].ExceptionClear(env)
            return nil, "no_class"
        end

        -- bufferSize = max(getMinBufferSize(16k,mono,pcm16), 1s) — lỗi (<0) → dùng 1s
        -- LƯU Ý: getMinBufferSize là STATIC → GetStaticMethodID (không phải GetMethodID)
        local minbuf = 0
        env[0].ExceptionClear(env)
        local gmid = env[0].GetStaticMethodID(env, cls, "getMinBufferSize", "(III)I")
        if gmid ~= nil and env[0].ExceptionCheck(env) == 0 then
            local a = jv(3)
            a[0].i = M.SAMPLE_RATE
            a[1].i = CHANNEL_IN_MONO
            a[2].i = AUDIO_FORMAT_PCM_16BIT
            local v = env[0].CallStaticIntMethodA(env, cls, gmid, a)
            if env[0].ExceptionCheck(env) == 0 and type(v) == "number" and v > 0 then
                minbuf = v
            else
                env[0].ExceptionClear(env)
            end
        end
        local bufsize = math.max(minbuf, M.SAMPLE_RATE * 2) -- ≥1s samples

        local ctor = try_method(env, cls, "<init>", "(IIIII)V")
        if not ctor then
            env[0].DeleteLocalRef(env, cls)
            return nil, "no_ctor"
        end
        local b = jv(5)
        b[0].i = VOICE_RECOGNITION
        b[1].i = M.SAMPLE_RATE
        b[2].i = CHANNEL_IN_MONO
        b[3].i = AUDIO_FORMAT_PCM_16BIT
        b[4].i = bufsize
        local obj = env[0].NewObjectA(env, cls, ctor, b)
        local ok1, e1 = no_exception(env, "AudioRecord.<init>")
        if not ok1 or obj == nil then
            env[0].DeleteLocalRef(env, cls)
            return nil, e1 or "ctor_null"
        end

        local mids, e2 = get_mids(env, cls, SIGS)
        if not mids then
            env[0].DeleteLocalRef(env, obj)
            env[0].DeleteLocalRef(env, cls)
            return nil, e2
        end

        -- getState == STATE_INITIALIZED? (mic bận app khác → -1/GC)
        local st = env[0].CallIntMethod(env, obj, mids.getState)
        if env[0].ExceptionCheck(env) ~= 0 or st ~= STATE_INITIALIZED then
            env[0].ExceptionClear(env)
            pcall(function() env[0].CallVoidMethod(env, obj, mids.release) end)
            env[0].ExceptionClear(env)
            env[0].DeleteLocalRef(env, obj)
            env[0].DeleteLocalRef(env, cls)
            return nil, "not_initialized:" .. tostring(st)
        end

        -- read overload: 4 tham số (non-blocking, API 23+) → fallback 3 (blocking)
        local read4 = try_method(env, cls, READ_SIG_4[1], READ_SIG_4[2])
        local read_mid = read4
        if not read4 then
            read_mid = try_method(env, cls, READ_SIG_3[1], READ_SIG_3[2])
            if not read_mid then
                pcall(function() env[0].CallVoidMethod(env, obj, mids.release) end)
                env[0].ExceptionClear(env)
                env[0].DeleteLocalRef(env, obj)
                env[0].DeleteLocalRef(env, cls)
                return nil, "no_read"
            end
            logger.warn("voiceinput record: fallback blocking read (API<23?)")
        end
        mids.read = read_mid

        env[0].CallVoidMethod(env, obj, mids.startRecording)
        local ok3, e3 = no_exception(env, "startRecording")
        if not ok3 then
            pcall(function() env[0].CallVoidMethod(env, obj, mids.release) end)
            env[0].ExceptionClear(env)
            env[0].DeleteLocalRef(env, obj)
            env[0].DeleteLocalRef(env, cls)
            return nil, e3
        end

        local gref = env[0].NewGlobalRef(env, obj)
        env[0].DeleteLocalRef(env, obj)
        env[0].DeleteLocalRef(env, cls)
        if gref == nil then return nil, "globalref_failed" end
        return { ref = gref, mids = mids, read4 = read4 ~= nil }
    end)
    if not created then return nil, err end
    state = created
    if not buf then
        buf = ffi.new("int16_t[?]", M.BUFFER_MAX)
    end
    logger.info("voiceinput record: started (read4=" .. tostring(state.read4) .. ")")
    return true
end

--- Đọc tối đa BUFFER_MAX mẫu vào M.buf (persistent).
-- Trả n (số mẫu, có thể 0) hoặc nil, err.
function M.read_chunk()
    if not state then return nil, "not_started" end
    return jni_context(function(env, android)
        local n = M.BUFFER_MAX
        local arr = env[0].NewShortArray(env, n)
        if arr == nil or env[0].ExceptionCheck(env) ~= 0 then
            env[0].ExceptionClear(env)
            return nil, "no_array"
        end
        local args, got
        if state.read4 then
            args = jv(4)
            args[0].l = arr
            args[1].i = 0
            args[2].i = n
            args[3].i = READ_NON_BLOCKING
            got = env[0].CallIntMethodA(env, state.ref, state.mids.read, args)
        else
            args = jv(3)
            args[0].l = arr
            args[1].i = 0
            args[2].i = n
            got = env[0].CallIntMethodA(env, state.ref, state.mids.read, args)
        end
        local ok, e = no_exception(env, "AudioRecord.read")
        if not ok then
            env[0].DeleteLocalRef(env, arr)
            return nil, e
        end
        got = tonumber(got) or 0
        if got <= 0 then
            env[0].DeleteLocalRef(env, arr)
            return 0
        end
        if got > n then got = n end
        env[0].GetShortArrayRegion(env, arr, 0, got, buf)
        local ok2, e2 = no_exception(env, "GetShortArrayRegion")
        env[0].DeleteLocalRef(env, arr)
        if not ok2 then return nil, e2 end
        return got
    end)
end

--- Dừng + giải phóng mic. Idempotent, không lỗi khi chưa start/đóng app.
function M.stop()
    local st = state
    if not st then return true end
    state = nil
    jni_context(function(env, android)
        pcall(function() env[0].CallVoidMethod(env, st.ref, st.mids.stop) end)
        env[0].ExceptionClear(env)
        pcall(function() env[0].CallVoidMethod(env, st.ref, st.mids.release) end)
        env[0].ExceptionClear(env)
        env[0].DeleteGlobalRef(env, st.ref)
    end)
    logger.info("voiceinput record: stopped")
    return true
end

--- Đang ghi không (cho verify/lifecycle).
function M.is_recording()
    return state ~= nil
end

-- buffer đọc (cdata int16 0-based) — main.lua copy sau mỗi read_chunk
M.get_buf = function() return buf end

return M
