--[[--
jniplayer.lua — wrapper `android.media.MediaPlayer` gọi thẳng qua JNI từ Lua.

Phục vụ V2 "Âm thanh trí tuệ": phát âm thanh nền (không Activity, không build APK),
nhiều kênh (mixer), loop vô hạn, âm lượng từng kênh.

Thiết kế (xem planv2.md — Giai đoạn 1):
- Dùng biến thể `CallXxxMethodA` + union `jvalue` — KHÔNG dùng varargs `CallXxxMethod`,
  vì LuaJIT đẩy number thành double trong varargs → JNI đọc `va_arg(float)` sẽ ra số rác.
- Vòng đời jobject: mọi tham chiếu sống giữa các lượt JNI phải là **global ref**
  (`NewGlobalRef`) — local ref bị giải phóng khi `DetachCurrentThread`.
- Sau MỌI lệnh Java: `ExceptionCheck` → nếu có lỗi → `ExceptionClear` + trả lỗi
  thân thiện cho Lua → không bao giờ để exception treo luồng JNI (tránh crash app).
- `setLooping(...)` theo `opts.loop` (ambient true · TTS false).

Chỉ chạy trên Android (require "android" có vm). Verify host stub được bằng fake ffi/android.

@module jniplayer
--]]

local ffi = require("ffi")
local logger = require("logger")

local M = {}

-- ------------------------------------------------------------------ JNI glue

-- Gọi fn(env) trong 1 lượt attach JVM (pattern copy từ assets/android.lua).
-- Trả: fn(...) thành công, hoặc nil + err.
local function jni_context(fn)
    local ok_android, android = pcall(require, "android")
    if not ok_android or not android or type(android) ~= "table"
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
    local ok, res, err = pcall(fn, env[0])
    vm[0].DetachCurrentThread(vm)
    if not ok then
        logger.warn("jniplayer: lua error", tostring(res))
        return nil, "lua_error"
    end
    return res, err
end

-- Kiểm tra exception Java pending; có thì clear + trả false.
local function no_exception(env, what)
    if env[0].ExceptionCheck(env) ~= 0 then
        env[0].ExceptionClear(env)
        return nil, "java_error:" .. (what or "?")
    end
    return true
end

local function jvalue_new()
    -- [2] đủ cho signature nhiều tham số nhất ((FF)V setVolume): mảng [1]
    -- TRÀN BIÊN khi đọc a[1] = rác tùy lúc → kênh phải bị set 0/lớn →
    -- "âm thanh nhảy kênh loa1↔loa2 + nhỏ đi" (bug 2026-11-19). Method
    -- 0-1 tham số không bị ảnh hưởng (JNI chỉ đọc N phần tử, phần dư = 0).
    return ffi.new("jvalue[2]")
end

-- ------------------------------------------------------------------- Player

local Player = {}
Player.__index = Player

local SIG = {
    init = { "<init>", "()V" },
    setDataSource = { "setDataSource", "(Ljava/lang/String;)V" },
    setAudioStreamType = { "setAudioStreamType", "(I)V" },
    prepare = { "prepare", "()V" },
    setLooping = { "setLooping", "(Z)V" },
    setVolume = { "setVolume", "(FF)V" },
    start = { "start", "()V" },
    pause = { "pause", "()V" },
    release = { "release", "()V" },
    isPlaying = { "isPlaying", "()Z" },
    reset = { "reset", "()V" },
}

-- Lấy method IDs cho class MediaPlayer (1 lần / lượt context, IDs sống lâu dài).
local function get_mids(env, clazz)
    local mids = {}
    for k, sig in pairs(SIG) do
        env[0].ExceptionClear(env) -- dọn trước (GetMethodID có thể ném)
        mids[k] = env[0].GetMethodID(env, clazz, sig[1], sig[2])
        if mids[k] == nil or env[0].ExceptionCheck(env) ~= 0 then
            env[0].ExceptionClear(env)
            return nil, "no_method:" .. sig[1]
        end
    end
    return mids
end

--- Tạo MediaPlayer đã prepare sẵn. Trả Player hoặc nil + err.
-- err: not_android | bad_path | java_error:* | no_method:* | lua_error
-- opts: { loop = bool } — mặc định true (ambient: loop vô hạn).
--   TTS truyền { loop = false }: file WAV phát 1 lần rồi done → SM advance
--   (loop=true làm is_playing() luôn true → SM kẹt chunk vĩnh viễn — bug V3.1).
function M.create(path, opts)
    if type(path) ~= "string" or path == "" then
        return nil, "bad_path"
    end
    local loop = true
    if type(opts) == "table" and opts.loop == false then loop = false end
    return jni_context(function(env)
        local clazz = env[0].FindClass(env, "android/media/MediaPlayer")
        local ok, err = no_exception(env, "FindClass")
        if not ok then return nil, err end
        if clazz == nil then return nil, "no_class" end

        local mids
        mids, err = get_mids(env, clazz)
        if not mids then
            env[0].DeleteLocalRef(env, clazz)
            return nil, err
        end

        local zero = jvalue_new()
        local obj = env[0].NewObjectA(env, clazz, mids.init, zero)
        ok, err = no_exception(env, "new MediaPlayer")
        if not ok or obj == nil then
            env[0].DeleteLocalRef(env, clazz)
            return nil, err or "new_failed"
        end

        -- setDataSource(path)
        local jpath = env[0].NewStringUTF(env, path)
        local a_str = jvalue_new()
        a_str[0].l = jpath
        env[0].CallVoidMethodA(env, obj, mids.setDataSource, a_str)
        env[0].DeleteLocalRef(env, jpath)
        ok, err = no_exception(env, "setDataSource")
        if not ok then
            env[0].CallVoidMethodA(env, obj, mids.release, zero)
            env[0].DeleteLocalRef(env, obj)
            env[0].DeleteLocalRef(env, clazz)
            return nil, err
        end

        -- stream type = STREAM_MUSIC (3) — trước prepare
        local a_int = jvalue_new()
        a_int[0].i = 3
        env[0].CallVoidMethodA(env, obj, mids.setAudioStreamType, a_int)
        no_exception(env, "setAudioStreamType")

        -- prepare đồng bộ (file local ~300KB → nhanh)
        env[0].CallVoidMethodA(env, obj, mids.prepare, zero)
        ok, err = no_exception(env, "prepare")
        if not ok then
            env[0].CallVoidMethodA(env, obj, mids.release, zero)
            env[0].DeleteLocalRef(env, obj)
            env[0].DeleteLocalRef(env, clazz)
            return nil, err
        end

        -- loop theo opts (ambient: true — mặc định; TTS: false)
        local a_bool = jvalue_new()
        a_bool[0].z = loop and 1 or 0
        env[0].CallVoidMethodA(env, obj, mids.setLooping, a_bool)
        no_exception(env, "setLooping")

        -- global ref để sống qua detach
        local gref = env[0].NewGlobalRef(env, obj)
        env[0].DeleteLocalRef(env, obj)
        env[0].DeleteLocalRef(env, clazz)
        if gref == nil then
            return nil, "globalref_failed"
        end

        return setmetatable({
            ref = gref,
            mids = mids,
            path = path,
            volume = 1,
            playing = false,
        }, Player)
    end)
end

function Player:is_valid()
    return self.ref ~= nil
end

function Player:_call(method, args)
    if not self.ref then
        return nil, "released"
    end
    local ref, mids = self.ref, self.mids
    return jni_context(function(env)
        local a = args or jvalue_new()
        env[0].CallVoidMethodA(env, ref, mids[method], a)
        local ok, err = no_exception(env, method)
        if not ok then return nil, err end
        return true
    end)
end

--- Phát (từ đầu nếu đã end — MediaPlayer loop nên hiếm khi end).
function Player:play()
    local ok, err = self:_call("start")
    if ok then self.playing = true end
    return ok, err
end

function Player:pause()
    local ok, err = self:_call("pause")
    if ok then self.playing = false end
    return ok, err
end

--- Âm lượng 0..1 (setVolume nhận 2 float left/right — PHẢI điền CẢ 2 kênh;
-- chỉ điền a[0] với mảng thiếu = a[1] rác → stereo lệch/nhảy kênh, bug 2026-11-19).
function Player:set_volume(v)
    if type(v) ~= "number" then return nil, "bad_volume" end
    if v < 0 then v = 0 elseif v > 1 then v = 1 end
    if not self.ref then return nil, "released" end
    local ref, mids = self.ref, self.mids
    local ok, err = jni_context(function(env)
        local a = jvalue_new()
        a[0].f = v
        a[1].f = v
        env[0].CallVoidMethodA(env, ref, mids.setVolume, a)
        local ok2, err2 = no_exception(env, "setVolume")
        if not ok2 then return nil, err2 end
        return true
    end)
    if ok then self.volume = v end
    return ok, err
end

--- Đang phát không? (trả true/false), lỗi → nil + err.
function Player:is_playing()
    if not self.ref then return nil, "released" end
    local ref, mids = self.ref, self.mids
    local res, err = jni_context(function(env)
        local zero = jvalue_new()
        local r = env[0].CallBooleanMethodA(env, ref, mids.isPlaying, zero)
        local ok, e = no_exception(env, "isPlaying")
        if not ok then return nil, e end
        return r ~= 0
    end)
    if res == true then self.playing = true elseif res == false then self.playing = false end
    return res, err
end

--- Giải phóng (pause + release + delete global ref). Idempotent.
function Player:release()
    if not self.ref then
        return true
    end
    local ref, mids = self.ref, self.mids
    self.ref = nil
    self.playing = false
    local ok, err = jni_context(function(env)
        local zero = jvalue_new()
        -- release() an toàn ở mọi trạng thái; pause trước để chắc chắn tắt tiếng
        env[0].CallVoidMethodA(env, ref, mids.pause, zero)
        env[0].ExceptionClear(env) -- pause có thể ném nếu chưa start — bỏ qua
        env[0].CallVoidMethodA(env, ref, mids.release, zero)
        local ok2, err2 = no_exception(env, "release")
        env[0].DeleteGlobalRef(env, ref)
        if not ok2 then return nil, err2 end
        return true
    end)
    if not ok then
        logger.warn("jniplayer: release err", tostring(err))
    end
    return true -- ref đã xoá ở Lua → coi như xong dù Java báo lỗi
end

return M
