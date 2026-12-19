--[[--
Spike GĐ1 #3 — Xác nhận jniplayer hỗ trợ 2 player ĐỘC LẬP:
  - ref JNI riêng per player · volume độc lập (không cross-talk) · clamp 0..1
  - play/pause 1 player không đụng player kia · release 1 player không giết player kia

Fake JNI theo ĐÚNG cấu trúc của verify-ambientsound (đã qua kiểm chứng 4 bug máy thật).

Chạy (host, không cần thiết bị):
  docker run --rm -v <repo>/deploy:/w -w /w alpine:latest \
    sh -c 'apk add --no-cache lua5.1 >/dev/null && lua5.1 /w/verify/verify-tts-jniplayer-spike.lua'
]]

local passed, failed = 0, 0
local function check(cond, name)
    if cond then passed = passed + 1; print("PASS " .. name)
    else failed = failed + 1; print("FAIL " .. name) end
end

--------------------------------------------------------------------------------
-- Fake JNI: ghi nhận call theo ref để assert volume đi đúng player
--------------------------------------------------------------------------------
local JVM = { vols = {}, live = {}, calls = {}, next_ref = 100 }
local function rec(s) JVM.calls[#JVM.calls + 1] = s end

local ENV = {}
ENV[0] = ENV -- env[0].FindClass(env, ...) → ENV.FindClass(env, ...)
function ENV.FindClass(_, name) rec("FindClass:" .. tostring(name)); return { jname = name } end
function ENV.GetMethodID(_, clazz, name, sig) rec("GetMethodID:" .. tostring(name)); return { name = name } end
function ENV.ExceptionCheck() return 0 end
function ENV.ExceptionClear() end
function ENV.NewObjectA(_, clazz, mid)
    local ref = JVM.next_ref; JVM.next_ref = JVM.next_ref + 1
    JVM.live[ref] = true
    rec("NewObjectA->" .. ref)
    return ref
end
function ENV.NewGlobalRef(_, obj) return obj end
function ENV.DeleteLocalRef() end
function ENV.DeleteGlobalRef(_, ref) rec("DeleteGlobalRef:" .. ref); JVM.live[ref] = nil end
function ENV.NewStringUTF(_, s) return s end
function ENV.CallVoidMethodA(_, ref, mid, args)
    local m = mid and mid.name or "?"
    rec(m .. "@" .. ref)
    if m == "setVolume" and args and args[0] then JVM.vols[ref] = args[0].f end
end
function ENV.CallBooleanMethodA(_, ref, mid)
    local m = mid and mid.name or "?"
    if m == "isPlaying" then return 0 end
    return 0
end

package.preload["ffi"] = function()
    return {
        C = { JNI_VERSION_1_6 = 0x00010006 },
        new = function(t)
            if t == "JNIEnv*[1]" then return { [0] = { [0] = ENV } } end
            if t == "jvalue[1]" then return { [0] = {} } end
            error("ffi.new chưa stub: " .. tostring(t))
        end,
        cast = function(_, v) return v end,
    }
end
local fake_vm = { [0] = {} }
fake_vm[0] = {
    GetEnv = function(_, _e, _v) return 0 end,
    AttachCurrentThread = function(_, _e, _u) return 0 end,
    DetachCurrentThread = function(_) return 0 end,
}
package.preload["android"] = function()
    return { app = { activity = { vm = fake_vm } } }
end
package.preload["logger"] = function()
    return { warn = function() end, dbg = function() end, info = function() end }
end

package.path = "plugins/ambientsound.koplugin/?.lua;" .. package.path
local ok, JNIPlayer = pcall(require, "jniplayer")
check(ok, "load jniplayer" .. (ok and "" or (": " .. tostring(JNIPlayer))))
if not ok then print(string.format("\nRESULT: %d passed, %d failed", passed, failed)); os.exit(1) end

--------------------------------------------------------------------------------
-- 2 player độc lập
--------------------------------------------------------------------------------
local a, ea = JNIPlayer.create("/sdcard/koreader/data/ambient/rain.ogg")
local b, eb = JNIPlayer.create("/sdcard/koreader/data/ambient/sea.ogg")
check(a ~= nil and b ~= nil, "tạo 2 player OK" .. (ea and (" errA=" .. ea) or "") .. (eb and (" errB=" .. eb) or ""))
if not (a and b) then print(string.format("\nRESULT: %d passed, %d failed", passed, failed)); os.exit(1) end

check(a.ref ~= b.ref, ("2 ref KHÁC nhau (%s vs %s)"):format(tostring(a.ref), tostring(b.ref)))
check(a.mids ~= b.mids, "mids table riêng per player")

-- Volume độc lập: set cả 2 rồi đối chiếu JNI call theo ref
check(a:set_volume(0.8) and b:set_volume(0.3), "set_volume A=0.8 B=0.3")
check(a.volume == 0.8 and b.volume == 0.3,
    ("volume Lua độc lập (A=%s B=%s)"):format(tostring(a.volume), tostring(b.volume)))
check(JVM.vols[a.ref] == 0.8 and JVM.vols[b.ref] == 0.3,
    ("JNI setVolume đi đúng ref (A→%s B→%s)"):format(tostring(JVM.vols[a.ref]), tostring(JVM.vols[b.ref])))
check(a:set_volume(1.5) and a.volume == 1, "clamp volume >1 → 1")
check(a:set_volume(-0.2) and a.volume == 0, "clamp volume <0 → 0")
-- set volume A lần nữa không đổi giá trị B
check(a:set_volume(0.5) and b.volume == 0.3, "set A lần 2 không đổi B (B=0.3)")

-- play/pause không cross-talk
check(a:play(), "play A")
check(b:pause(), "pause B không lỗi (B chưa play)")

-- Release 1 player không giết player kia
check(a:release(), "release A")
check(b:is_valid(), "B còn valid sau release A")
check(b:set_volume(0.5) and b.volume == 0.5, "B set volume được sau release A")
check(JVM.live[b.ref] == true, "global ref B còn sống (không bị DeleteGlobalRef oan)")
check(a:release(), "release A lần 2 = idempotent")

print(string.format("\nRESULT: %d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
