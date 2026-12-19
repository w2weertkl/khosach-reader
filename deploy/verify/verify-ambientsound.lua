--[[--
Verify logic plugin ambientsound (chạy bằng lua5.1 host, không cần thiết bị).

Bao phủ:
- jniplayer: create/play/pause/isPlaying/setVolume (clamp)/release (idempotent),
  xử lý exception Java (không treo JNI), thiếu method, path rỗng.
- main: guard Android, panel (đủ dòng), toggle on/off, mixer nhiều kênh,
  volume chung áp mọi kênh, sleep timer (schedule/unschedule/fire),
  preset (lưu/tải/xoá/giới hạn 8/backup theo ngày), state chia sẻ 2 instance,
  hook quit (dừng audio khi thoát), hook vlcplayer (dừng ambient khi phát video),
  menu order 2 file có ambient_main/ambient_timer.

Chạy (gộp trong Verify của AGENTS.md):
  docker run --rm -v <repo>/deploy:/w -v /tmp/opencode:/t -w /w alpine:latest \
    sh -c 'apk add --no-cache lua5.1 >/dev/null && lua5.1 /w/verify/verify-ambientsound.lua'
]]

local passed, failed = 0, 0
local function check(cond, name)
    if cond then
        passed = passed + 1
        print("PASS " .. name)
    else
        failed = failed + 1
        print("FAIL " .. name)
    end
end

local TMP = "/tmp/opencode/ambient_test"
os.execute("rm -rf " .. TMP .. " && mkdir -p " .. TMP .. "/data/ambient")

--------------------------------------------------------------------------------
-- Fake JVM (ghi nhận mọi lệnh JNI để assert)
--------------------------------------------------------------------------------

local JVM = {
    calls = {},           -- { "MethodName", args_snapshot? }
    pending = 0,          -- exception đang pending (0/1)
    clears = 0,           -- số lần ExceptionClear thực sự dọn exception
    fail_at = nil,        -- tên lệnh Java sẽ ném exception
    fail_method = nil,    -- tên method không tìm được
}

local function snap(args)
    local a = args and args[0]
    if not a then return {} end
    local out = { z = a.z, i = a.i, f = a.f, l = a.l }
    -- B3 (stereo fix 2026-11-19): chụp thêm kênh PHẢI (args[1]) — setVolume
    -- (FF)V nhận left+right; snap cũ chỉ thấy left → không bắt được bug
    -- "kênh phải = rác" (nhảy kênh loa1↔loa2 + nhỏ đi).
    local b = args[1]
    if b then out.f2 = b.f end
    return out
end

local function rec(name, args)
    JVM.calls[#JVM.calls + 1] = { name, args and snap(args) or nil }
end

local ENV = {}
function ENV.FindClass(_, name)
    rec("FindClass", nil)
    JVM.calls[#JVM.calls][2] = name
    if JVM.fail_at == "FindClass" then JVM.pending = 1 end
    return { kind = "class", name = name }
end
function ENV.ExceptionCheck() return JVM.pending end
function ENV.ExceptionClear()
    if JVM.pending ~= 0 then
        JVM.pending = 0
        JVM.clears = JVM.clears + 1
    end
    return 0
end
function ENV.GetMethodID(_, _, name, _sig)
    rec("GetMethodID", nil)
    JVM.calls[#JVM.calls][2] = name
    if JVM.fail_method == name then
        JVM.pending = 1
        return nil
    end
    return name -- jmethodID giả = chính tên method
end
function ENV.NewObjectA(_, _, mid, _args)
    rec("NewObjectA", nil)
    JVM.calls[#JVM.calls][2] = mid
    if JVM.fail_at == "NewObjectA" then JVM.pending = 1; return nil end
    return { kind = "mediaplayer" }
end
function ENV.NewStringUTF(_, s)
    rec("NewStringUTF", nil)
    JVM.calls[#JVM.calls][2] = s
    return { kind = "jstring", s = s }
end
function ENV.CallVoidMethodA(_, obj, mid, args)
    rec(mid, args)
    if JVM.fail_at == mid then JVM.pending = 1 end
    if mid == "start" then obj.playing = true end
    if mid == "pause" then obj.playing = false end
    if mid == "release" then obj.released = true end
end
function ENV.CallBooleanMethodA(_, obj, mid, args)
    rec(mid, args)
    if JVM.fail_at == mid then JVM.pending = 1; return 0 end
    return (obj.playing and 1) or 0
end
function ENV.NewGlobalRef(_, obj)
    rec("NewGlobalRef", nil)
    return { kind = "gref", inner = obj }
end
function ENV.DeleteLocalRef() rec("DeleteLocalRef", nil) end
function ENV.DeleteGlobalRef() rec("DeleteGlobalRef", nil) end

local function find_calls(name)
    local out = {}
    for _, c in ipairs(JVM.calls) do
        if c[1] == name then out[#out + 1] = c end
    end
    return out
end
local function last_call(name)
    local all = find_calls(name)
    return all[#all]
end

--------------------------------------------------------------------------------
-- Stub ffi + android (JVM giả) + môi trường KOReader
--------------------------------------------------------------------------------

local IS_ANDROID = true
local LAST_SHOWN, LAST_BUTTON_DIALOG, LAST_INPUT, LAST_SPIN, LAST_TEXTVIEWER
local LAST_PLAY_MEDIA
local FAKE_FS = {}
local SCHEDULED, UNSCHEDULED = {}, {}
local QUIT_COUNT = 0
local orig_quit_called = false

package.preload["ffi"] = function()
    return {
        C = { JNI_VERSION_1_6 = 0x00010006 },
        new = function(t)
            -- Mô phỏng cấu trúc THẬT: JNIEnv*[1] → [0] = JNIEnv* (= JNINativeInterface**)
            -- → [0] = struct JNINativeInterface (nơi chứa FindClass, ...).
            -- Sai cấu trúc này từng làm verify PASS trong khi máy THẬT crash:
            -- 'JNINativeInterface **' has no member named 'FindClass'.
            if t == "JNIEnv*[1]" then return { [0] = { [0] = ENV } } end
            -- jvalue[2] = bản fix stereo 2026-11-19 (setVolume (FF)V cần
            -- a[0]=left + a[1]=right — mảng [1] cũ tràn biên = rác kênh phải)
            if t == "jvalue[1]" then return { [0] = {} } end
            if t == "jvalue[2]" then return { [0] = {}, [1] = {} } end
            error("ffi.new chưa stub: " .. tostring(t))
        end,
        cast = function(_, v) return v end,
        typeof = function() error("ffi.typeof chưa stub") end,
    }
end

local fake_vm = { [0] = {} }
fake_vm[0] = {
    GetEnv = function(_, _env, _ver) return 0 end,
    AttachCurrentThread = function(_, _env, _ud) return 0 end,
    DetachCurrentThread = function(_) return 0 end,
}

package.preload["android"] = function()
    return {
        app = { activity = { vm = fake_vm } },
        playMedia = function(path) LAST_PLAY_MEDIA = path; return true end,
    }
end

package.preload["gettext"] = function()
    return function(s) return s end
end
package.preload["logger"] = function()
    return { warn = function() end, dbg = function() end, info = function() end, err = function() end }
end
package.preload["util"] = function()
    return {
        trim = function(s)
            return (s:gsub("^%s+", ""):gsub("%s+$", ""))
        end,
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
package.preload["device"] = function()
    return {
        isAndroid = function() return IS_ANDROID end,
        screen = {
            getWidth = function() return 1080 end,
            getHeight = function() return 2400 end,
        },
    }
end
package.preload["datastorage"] = function()
    return { getDataDir = function() return TMP end }
end
package.preload["libs/libkoreader-lfs"] = function()
    return {
        attributes = function(path, what)
            if what == "mode" then
                -- FakeFS trước (file âm thanh ảo), sau đó probe file thật
                -- (file preset được ghi bằng io.open trong test).
                if FAKE_FS[path] then return "file" end
                local f = io.open(path, "rb")
                if f then
                    f:close()
                    return "file"
                end
            end
            return nil
        end,
        dir = function(path)
            -- liệt kê tên file trong FAKE_FS có tiền tố path.."/" (chuẩn hoá trailing /)
            local prefix = path:gsub("/+$", "") .. "/"
            local names = {}
            for p in pairs(FAKE_FS) do
                if p:sub(1, #prefix) == prefix then
                    names[#names + 1] = p:sub(#prefix + 1)
                end
            end
            table.sort(names)
            local i = 0
            -- Giống LuaFileSystem THẬT: trả (iterator, dir_obj) — dir_obj là state
            -- của generic for (thiếu nó → crash "directory metatable expected")
            local dirobj = setmetatable({ __is_dir = true }, {
                __index = { next = function() end },
            })
            return function(state)
                if type(state) ~= "table" then
                    error("bad argument #1 to '(for generator)' (directory metatable expected, got "
                        .. type(state) .. ")")
                end
                i = i + 1
                return names[i]
            end, dirobj
        end,
    }
end
package.preload["pluginshare"] = function()
    return {}
end
package.preload["ui/widget/infomessage"] = function()
    return { new = function(_, t) LAST_SHOWN = t; return t end }
end
package.preload["ui/widget/textviewer"] = function()
    return { new = function(_, t) LAST_TEXTVIEWER = t; return t end }
end
package.preload["ui/widget/buttondialog"] = function()
    return { new = function(_, t) LAST_BUTTON_DIALOG = t; return t end }
end
package.preload["ui/widget/inputdialog"] = function()
    return { new = function(_, t) LAST_INPUT = t; return t end }
end
package.preload["ui/widget/spinwidget"] = function()
    return { new = function(_, t) LAST_SPIN = t; return t end }
end
package.preload["ui/widget/container/widgetcontainer"] = function()
    local C = {}
    function C:extend(obj)
        local class = obj or {}
        setmetatable(class, { __index = C })
        return class
    end
    return C
end
package.preload["ui/uimanager"] = function()
    return {
        show = function(_, w) LAST_SHOWN = w end,
        close = function(_, w) LAST_CLOSED = w end,
        scheduleIn = function(_, sec, action) SCHEDULED[action] = sec end,
        unschedule = function(_, action)
            UNSCHEDULED[action] = true
            SCHEDULED[action] = nil
        end,
        quit = function(_, _code, _implicit) orig_quit_called = true end,
    }
end

--------------------------------------------------------------------------------
-- Load plugin
--------------------------------------------------------------------------------

package.path = "plugins/ambientsound.koplugin/?.lua;" .. package.path
local Ambient = dofile("plugins/ambientsound.koplugin/main.lua")
check(type(Ambient) == "table", "plugin trả về class")

local function newInstance()
    return setmetatable({ ui = { menu = { registerToMainMenu = function() end } } },
        { __index = Ambient })
end

local inst = newInstance()
inst:init()
check(type(package.loaded["pluginshare"].ambientsound) == "table",
    "init: đăng ký hook pluginshare (cho vlcplayer)")

--------------------------------------------------------------------------------
-- Menu + menu order
--------------------------------------------------------------------------------

local items = {}
inst:addToMainMenu(items)
check(items.ambient_main ~= nil and items.ambient_main.text == "Âm thanh",
    "menu ambient_main đăng ký đúng")
check(items.ambient_timer ~= nil and items.ambient_timer.text == "Hẹn giờ ngủ",
    "menu ambient_timer đăng ký đúng")

local function has(t, v)
    for _, x in ipairs(t) do if x == v then return true end end
    return false
end
local fm_order = dofile("settings/filemanager_menu_order.lua")
local rd_order = dofile("settings/reader_menu_order.lua")
check(has(fm_order.vlcplayer, "ambient_main") and has(fm_order.vlcplayer, "ambient_timer")
    and has(fm_order.vlcplayer, "vlcplayer_help"),
    "menu order FM: có ambient_main/timer + giữ nguyên mục V1")
check(has(rd_order.vlcplayer, "ambient_main") and has(rd_order.vlcplayer, "ambient_timer")
    and has(rd_order.vlcplayer, "vlcplayer_help"),
    "menu order Reader: có ambient_main/timer + giữ nguyên mục V1")

--------------------------------------------------------------------------------
-- Guard không phải Android
--------------------------------------------------------------------------------

IS_ANDROID = false
LAST_SHOWN, LAST_BUTTON_DIALOG = nil, nil
inst:toggleSound("rain")
check(inst:active_count() == 0 and LAST_SHOWN ~= nil
    and tostring(LAST_SHOWN.text):find("Android") ~= nil,
    "không phải Android: toggle → báo Android, không phát")
inst:showPanel()
check(LAST_BUTTON_DIALOG == nil, "không phải Android: showPanel → không mở dialog")
IS_ANDROID = true

--------------------------------------------------------------------------------
-- Panel
--------------------------------------------------------------------------------

inst:showPanel()
check(LAST_BUTTON_DIALOG ~= nil, "showPanel mở ButtonDialog")
local b = LAST_BUTTON_DIALOG.buttons
check(#b == 10, "panel đủ 10 dòng (5 âm + vol + timer + preset + nguồn + dừng)")
check(b[1][1].text == "○ Mưa", "dòng Mưa hiển thị trạng thái tắt")
check(tostring(b[6][1].text):find("70") ~= nil, "dòng âm lượng = 70% (mặc định)")
check(tostring(b[7][1].text):find("Hẹn giờ ngủ: tắt") ~= nil, "dòng hẹn giờ = tắt")
check(#b[8] == 2, "dòng preset 2 nút (Tải/Lưu)")
check(b[9][1].text == "Nguồn âm thanh…", "dòng Nguồn âm thanh (credits) có mặt")
check(#b[10] == 2, "dòng dừng tất cả/đóng 2 nút")

--------------------------------------------------------------------------------
-- jniplayer: create / play / pause / volume / release
--------------------------------------------------------------------------------

local JNIPlayer = require("jniplayer")
local p, err = JNIPlayer.create("/x/y.ogg")
check(p ~= nil and p:is_valid(), "jniplayer: create OK")
check(last_call("setDataSource") ~= nil, "gọi setDataSource")
local loop_call = last_call("setLooping")
check(loop_call ~= nil and loop_call[2] ~= nil and loop_call[2].z == 1,
    "setLooping(true) lúc create (loop vô hạn)")
check(p:is_playing() == false, "mới create → chưa phát")
check(p:play() == true and p:is_playing() == true, "play → isPlaying true")
check(p:pause() == true and p:is_playing() == false, "pause → isPlaying false")
check(p:play() == true, "resume (play sau pause)")

check(p:set_volume(1.5) == true and p.volume == 1
    and last_call("setVolume")[2].f == 1, "volume clamp >1 → 1")
check(p:set_volume(-0.2) == true and p.volume == 0, "volume clamp <0 → 0")

-- B3 (stereo fix 2026-11-19): setVolume (FF)V PHẢI điền CẢ 2 kênh
-- (left = right = v) — mảng [1] cũ tràn biên → kênh phải = rác →
-- "âm thanh nhảy kênh loa1↔loa2 + nhỏ đi".
do
    local ok_sv = p:set_volume(0.6)
    local sv = last_call("setVolume")
    local arr = sv and sv[2]
    local l = arr and arr.f
    local r = arr and arr.f2
    check(ok_sv == true and l ~= nil and r ~= nil
        and math.abs(l - 0.6) < 0.001 and math.abs(r - 0.6) < 0.001,
        "B3: setVolume left==right==0.6 cả2 kênh (got l="
        .. tostring(l) .. " r=" .. tostring(r) .. ")")
end

check(p:release() == true and not p:is_valid(), "release → giải phóng")
check(#find_calls("DeleteGlobalRef") >= 1, "DeleteGlobalRef được gọi")
check(p:release() == true, "release lần 2 → idempotent")
check(p:play() == nil, "play sau release → nil (không crash)")

-- Exception Java: setDataSource ném → trả lỗi + clear (không treo JNI)
JVM.fail_at = "setDataSource"
local clears_before = JVM.clears
local p2, err2 = JNIPlayer.create("/bad.ogg")
check(p2 == nil and err2 == "java_error:setDataSource", "setDataSource lỗi → java_error")
check(JVM.pending == 0, "exception đã clear (không để pending treo JNI)")
check(JVM.clears > clears_before, "ExceptionClear được gọi khi có lỗi")
JVM.fail_at = nil

JVM.fail_method = "prepare"
local p3, err3 = JNIPlayer.create("/x.ogg")
check(p3 == nil and err3 == "no_method:prepare", "thiếu method → no_method:prepare")
check(JVM.pending == 0, "exception từ GetMethodID cũng được clear")
JVM.fail_method = nil

local p4, err4 = JNIPlayer.create("")
check(p4 == nil and err4 == "bad_path", "path rỗng → bad_path")

--------------------------------------------------------------------------------
-- Toggle on/off + trạng thái panel + thiếu file
--------------------------------------------------------------------------------

local RAIN = TMP .. "/data/ambient/rain.ogg"
local FOREST = TMP .. "/data/ambient/forest.ogg"
local SEA = TMP .. "/data/ambient/sea.ogg"
FAKE_FS[RAIN] = true

LAST_BUTTON_DIALOG = nil
check(inst:toggleSound("rain") == true and inst:is_playing("rain")
    and inst:active_count() == 1, "bật Mưa → đang phát")
check(LAST_BUTTON_DIALOG ~= nil and tostring(LAST_BUTTON_DIALOG.buttons[1][1].text):find("▶ Mưa") ~= nil,
    "panel cập nhật ▶ Mưa — đang phát")
local vol = last_call("setVolume")
check(vol ~= nil and math.abs(vol[2].f - 0.49) < 0.001,
    "volume kênh Mưa = gain(0.7) × master(0.7) = 0.49")

LAST_SHOWN = nil
check(inst:toggleSound("stream") == false and not inst:is_playing("stream"),
    "thiếu file → không bật")
check(LAST_SHOWN ~= nil and tostring(LAST_SHOWN.text):find("Thiếu file") ~= nil,
    "thiếu file → báo đúng (dẫn cài lại APK)")

--------------------------------------------------------------------------------
-- Mixer: 3 âm cùng lúc + volume chung
--------------------------------------------------------------------------------

FAKE_FS[FOREST] = true
FAKE_FS[SEA] = true
check(inst:toggleSound("forest") == true and inst:toggleSound("sea") == true,
    "bật thêm Rừng + Biển")
check(inst:active_count() == 3, "mixer: 3 âm phát cùng lúc")

check(inst:setMaster(0.5) and inst:getMaster() == 0.5, "setMaster 0.5")
local vols = find_calls("setVolume")
local last3 = { vols[#vols - 2], vols[#vols - 1], vols[#vols] }
local got = {}
for _, v in ipairs(last3) do
    got[string.format("%.3f", v[2].f)] = true
end
check(got["0.350"] and got["0.300"] and got["0.425"],
    "setMaster áp cả 3 kênh (gain × 0.5)")
check(inst:setMaster(5) and inst:getMaster() == 1, "setMaster clamp >1")
check(inst:setMaster(-1) and inst:getMaster() == 0, "setMaster clamp <0")
inst:setMaster(0.6)

--------------------------------------------------------------------------------
-- Sleep timer
--------------------------------------------------------------------------------

check(tostring(inst:timer_text()):find("tắt") ~= nil, "timer ban đầu = tắt")
check(inst:startTimer(0) == false, "startTimer(0) → false")
check(inst:startTimer(30) == true, "startTimer(30) → true")
local action, secs
for a, s in pairs(SCHEDULED) do action, secs = a, s end
check(action ~= nil and secs == 1800, "scheduleIn 1800s (30 phút)")
check(tostring(inst:timer_text()):find("30") ~= nil, "timer_text = còn 30 phút")

LAST_SHOWN = nil
action() -- bắn tay (giống hết hẹn giờ)
check(inst:active_count() == 0, "hết hẹn giờ → dừng tất cả")
check(LAST_SHOWN ~= nil and tostring(LAST_SHOWN.text):find("hết hẹn giờ") ~= nil,
    "hết hẹn giờ → có thông báo")
check(tostring(inst:timer_text()):find("tắt") ~= nil, "xong → timer tắt")

inst:startTimer(15)
local action2
for a in pairs(SCHEDULED) do action2 = a end
inst:cancelTimer()
check(UNSCHEDULED[action2] == true, "cancelTimer → unschedule action")
check(tostring(inst:timer_text()):find("tắt") ~= nil, "cancel → timer_text tắt")

--------------------------------------------------------------------------------
-- Preset
--------------------------------------------------------------------------------

check(inst:toggleSound("rain") == true and inst:toggleSound("forest") == true,
    "bật Mưa + Rừng (cho preset)")
inst:setMaster(0.6)
check(inst:savePreset("Đêm mưa") == true, "savePreset ghi file")
local pf = io.open(TMP .. "/data/ambient_presets.lua", "rb")
local content = pf and pf:read("*a")
if pf then pf:close() end
check(content ~= nil and content:find("Đêm mưa", 1, true) ~= nil
    and content:find("master = 0.60", 1, true) ~= nil
    and content:find('["rain"] = true', 1, true) ~= nil,
    "file preset đúng (tên + master + set on)")
check(inst:savePreset("   ") == nil, "tên rỗng → nil (empty)")

-- Đọc LẠI file vừa ghi bằng dofile — bắt lỗi "},," (double comma) từng làm
-- file sai cú pháp → mất preset sau khi app restart (host substring-check lọt).
local ok_reload, data2 = pcall(dofile, TMP .. "/data/ambient_presets.lua")
check(ok_reload and type(data2) == "table" and type(data2.presets) == "table",
    "file preset ghi ra dofile lại được (không double comma)")
if ok_reload then
    local rp = data2.presets["Đêm mưa"]
    check(rp ~= nil and rp.master == 0.6 and type(rp.on) == "table"
        and rp.on.rain == true and rp.on.forest == true,
        "preset đọc lại đúng (master + set on rain/forest)")
end

inst:stopAll()
check(inst:active_count() == 0, "stopAll → tắt hết")
check(inst:loadPreset("Đêm mưa") == true, "loadPreset OK")
check(inst:active_count() == 2 and inst:is_playing("rain") and inst:is_playing("forest"),
    "loadPreset bật lại đúng 2 âm")
check(inst:getMaster() == 0.6, "loadPreset áp lại master 0.6")

check(inst:deletePreset("Đêm mưa") == true, "deletePreset")
check(next(inst:listPresets()) == nil, "danh sách rỗng sau xoá")

for i = 1, 8 do
    check(inst:savePreset("P" .. i) == true, "savePreset P" .. i .. "/8")
end
check(inst:savePreset("P9") == nil, "đủ 8 cấu hình → từ chối (full)")
local bak = TMP .. "/data/ambient_presets.bak-" .. os.date("%Y%m%d")
local bf = io.open(bak, "rb")
check(bf ~= nil, "backup file theo ngày tồn tại")
if bf then bf:close() end

--------------------------------------------------------------------------------
-- State chia sẻ giữa 2 instance (FileManager + Reader)
--------------------------------------------------------------------------------

local inst2 = newInstance()
check(inst2:active_count() == inst:active_count(),
    "state chia sẻ giữa 2 instance (chuyển trang vẫn phát)")
check(inst2:getMaster() == inst:getMaster(), "master chia sẻ")

--------------------------------------------------------------------------------
-- Hook vlcplayer: phát video → dừng ambient (không hỏng V1)
--------------------------------------------------------------------------------

local VlcPlayer = dofile("plugins/vlcplayer.koplugin/main.lua")
check(type(VlcPlayer) == "table", "vlcplayer vẫn load được (verify chung không vỡ)")
local PS = package.loaded["pluginshare"]
check(PS.ambientsound.isPlaying() == true, "ambient đang phát trước khi mở video")

local vinst = setmetatable({ ui = { menu = { registerToMainMenu = function() end } } },
    { __index = VlcPlayer })
local ok_play = vinst:play("https://tv.example/live.m3u8")
check(ok_play == true and LAST_PLAY_MEDIA == "https://tv.example/live.m3u8",
    "vlcplay play() vẫn hoạt động (V1 không hỏng)")
check(PS.ambientsound.isPlaying() == false, "mở video → vlcplay dừng ambient (không chồng nguồn)")

--------------------------------------------------------------------------------
-- Hook quit: thoát KOReader → dừng audio
--------------------------------------------------------------------------------

inst:toggleSound("sea")
check(inst:active_count() >= 1, "có âm đang phát trước khi thoát")
local UIM = require("ui/uimanager")
UIM:quit(0)
check(inst:active_count() == 0, "UIManager:quit → dừng toàn bộ audio")
check(orig_quit_called == true, "gọi tiếp orig quit (không nuốt hành vi gốc)")

--------------------------------------------------------------------------------

--------------------------------------------------------------------------------
-- File người dùng tự bỏ vào data/ambient/ (discovery) + Nguồn âm thanh (credits)
--------------------------------------------------------------------------------

FAKE_FS[TMP .. "/data/ambient/tui_thu.ogg"] = true
LAST_BUTTON_DIALOG = nil
inst:showPanel()
local b2 = LAST_BUTTON_DIALOG.buttons
check(#b2 == 11, "panel thêm 1 dòng khi phát hiện file extra (11 dòng)")
local found_extra
for _, row in ipairs(b2) do
    if type(row[1].text) == "string" and row[1].text:find("tui thu", 1, true) then
        found_extra = row[1]
    end
end
check(found_extra ~= nil, "file extra hiện ở panel với nhãn từ tên file (tui thu)")
check(inst:toggleSound("tui_thu") == true and inst:is_playing("tui_thu") == true,
    "bật được file extra qua JNI")
check(inst:active_count() >= 1, "extra đang phát")
inst:stopAll()
check(inst:active_count() == 0, "stopAll tắt cả extra")

-- Credits (CREDITS.md — bắt buộc với file CC-BY)
local cf = io.open(TMP .. "/data/ambient/CREDITS.md", "w")
cf:write("- `rain.ogg` ← Rain on leaves — CC BY 4.0 — https://example.test/x\n")
cf:close()
LAST_TEXTVIEWER = nil
inst:showCredits()
check(LAST_TEXTVIEWER ~= nil
    and tostring(LAST_TEXTVIEWER.text):find("CC BY 4.0", 1, true) ~= nil,
    "showCredits mở TextViewer với nội dung CREDITS.md")
os.remove(TMP .. "/data/ambient/CREDITS.md")
LAST_TEXTVIEWER, LAST_SHOWN = nil, nil
inst:showCredits()
check(LAST_TEXTVIEWER == nil and LAST_SHOWN ~= nil
    and tostring(LAST_SHOWN.text):find("Chưa có file", 1, true) ~= nil,
    "thiếu CREDITS → báo thân thiện (không lỗi)")

--------------------------------------------------------------------------------

--------------------------------------------------------------------------------
-- Regression máy thật: biến "_" trong for shadow gettext "_" → "attempt to call
-- local '_' (a number value)" (main.lua showTimerDialog/showPresets — bắt trên
-- máy với CrashReportActivity, host fail nếu tái diễn)
--------------------------------------------------------------------------------

LAST_BUTTON_DIALOG = nil
local ok_td = pcall(function() inst:showTimerDialog() end)
check(ok_td and LAST_BUTTON_DIALOG ~= nil
    and #LAST_BUTTON_DIALOG.buttons == 2,
    "showTimerDialog mở được (regression _ shadow — từng crash máy thật)")
if LAST_BUTTON_DIALOG then
    local texts = {}
    for _, r in ipairs(LAST_BUTTON_DIALOG.buttons[1]) do
        texts[#texts + 1] = r.text
    end
    check(table.concat(texts, "|"):find("15 phút", 1, true) ~= nil,
        "dòng lựa chọn '15 phút' đúng nhãn")
end
if inst.timer_dialog then
    require("ui/uimanager"):close(inst.timer_dialog)
    inst.timer_dialog = nil
end

LAST_BUTTON_DIALOG = nil
local ok_pp = pcall(function() inst:showPresets() end)
check(ok_pp and LAST_BUTTON_DIALOG ~= nil,
    "showPresets mở được (regression _ shadow — P1..P8 đã lưu từ trước)")
check(LAST_BUTTON_DIALOG ~= nil and #LAST_BUTTON_DIALOG.buttons >= 9,
    "presets list đủ 8 dòng + Đóng")
if inst.presets_dialog then
    require("ui/uimanager"):close(inst.presets_dialog)
    inst.presets_dialog = nil
end

--------------------------------------------------------------------------------

print(string.format("AMBIENT_VERIFY: passed=%d failed=%d", passed, failed))
if failed == 0 then
    print("AMBIENT_VERIFY_OK")
    os.exit(0)
end
os.exit(1)
