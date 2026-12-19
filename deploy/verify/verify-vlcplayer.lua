--[[--
Verify logic plugin vlcplayer (chạy bằng lua5.1, không cần thiết bị/KOReader).

Bao phủ: isMediaFile, getAndroid (guard Android + APK cũ), play (báo lỗi),
stream URL validation, nút file dialog (đăng ký + hiện/ẩn theo media/Android).

Chạy:
  docker run --rm -v <repo>/deploy:/w -w /w alpine:latest \
    sh -c 'apk add --no-cache lua5.1 >/dev/null && lua5.1 /w/verify/verify-vlcplayer.lua'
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

--------------------------------------------------------------------------------
-- Stub môi trường KOReader
--------------------------------------------------------------------------------

local IS_ANDROID = false
local LAST_SHOWN -- InfoMessage gần nhất (UIManager:show)
local LAST_DIALOG -- InputDialog gần nhất
local ADDED_ROW -- { row_id, row_func } đăng ký bởi file dialog

local function spy()
    local s = { calls = {} }
    return s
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
    return { isAndroid = function() return IS_ANDROID end }
end
package.preload["ui/widget/infomessage"] = function()
    return { new = function(_, t) return t end }
end
package.preload["ui/widget/inputdialog"] = function()
    return {
        new = function(_, t)
            LAST_DIALOG = t
            return t
        end,
    }
end
package.preload["ui/uimanager"] = function()
    return {
        show = function(_, w) LAST_SHOWN = w end,
        close = function() end,
    }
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
package.preload["apps/filemanager/filemanager"] = function()
    local FM = {}
    function FM:addFileDialogButtons(row_id, row_func)
        ADDED_ROW = { row_id, row_func }
    end
    FM.instance = nil
    return FM
end
package.preload["libs/libkoreader-lfs"] = function()
    -- attributes trả nil (không có /storage/emulated/0/Download) → start = root
    return { attributes = function() return nil end }
end

local VlcPlayer = dofile("plugins/vlcplayer.koplugin/main.lua")
check(type(VlcPlayer) == "table", "plugin trả về class")

local function newInstance()
    return setmetatable({ ui = { menu = { registerToMainMenu = function() end } } },
        { __index = VlcPlayer })
end

--------------------------------------------------------------------------------
-- isMediaFile
--------------------------------------------------------------------------------

local inst = newInstance()
local cases = {
    { "/sdcard/movies/film.mp4", true, "mp4 thường" },
    { "/sdcard/MOVIES/PHIM.MKV", true, "MKV hoa" },
    { "/sdcard/song.flac", true, "flac" },
    { "/sdcard/a.3gp", true, "3gp (key bracket)" },
    { "/sdcard/book.epub", false, "epub không phải media" },
    { "/sdcard/noext", false, "không có phần mở rộng" },
    { "/sdcard/archive.tar.gz", false, "gz không phải media" },
    { "clip.webm", true, "webm tương đối" },
    { nil, false, "nil" },
    { "", false, "chuỗi rỗng" },
}
for _, c in ipairs(cases) do
    check(inst:isMediaFile(c[1]) == c[2], "isMediaFile " .. c[3])
end

--------------------------------------------------------------------------------
-- getAndroid: không phải Android / APK cũ / APK có VLC
--------------------------------------------------------------------------------

IS_ANDROID = false
local a, err = inst:getAndroid()
check(a == nil and err == "not_android", "getAndroid: không phải Android → not_android")

IS_ANDROID = true -- không có module android trong stub → APK cũ
a, err = inst:getAndroid()
check(a == nil and err == "no_vlc", "getAndroid: thiếu android.playMedia → no_vlc")

package.preload["android"] = function()
    return { playMedia = function() return true end }
end
a, err = inst:getAndroid()
check(type(a) == "table" and type(a.playMedia) == "function" and err == nil,
    "getAndroid: có playMedia → trả android")

--------------------------------------------------------------------------------
-- play: lỗi thân thiện khi thiếu VLC
--------------------------------------------------------------------------------

package.loaded["android"] = nil
package.preload["android"] = nil -- xoá để vào nhánh lỗi
IS_ANDROID = false
LAST_SHOWN = nil
local ok = inst:play("/x/y.mp4")
check(ok == false, "play: trả false khi không chạy được")
check(LAST_SHOWN and LAST_SHOWN.text:find("Android"), "play: báo lỗi đúng (không phải Android)")

IS_ANDROID = true
LAST_SHOWN = nil
ok = inst:play("/x/y.mp4")
check(ok == false, "play: trả false với APK cũ")
check(LAST_SHOWN and LAST_SHOWN.text:find("chưa có VLC"), "play: báo hướng dẫn APK có VLC")

--------------------------------------------------------------------------------
-- Stream URL dialog validation
--------------------------------------------------------------------------------

local CALLED -- target của play() thật (spy)
inst.play = function(_, target)
    CALLED = target
    return true
end

inst:showStreamDialog()
check(LAST_DIALOG ~= nil, "showStreamDialog: mở InputDialog")
local btn_play = LAST_DIALOG.buttons[1][2]
check(btn_play and LAST_DIALOG.buttons[1][1].id == "close", "dialog có nút Hủy + Phát")

-- URL thiếu scheme
CALLED = nil
LAST_SHOWN = nil
LAST_DIALOG.getInputText = function() return "  khong-phai-url  " end
btn_play.callback()
check(CALLED == nil, "URL thiếu :// → không gọi play")
check(LAST_SHOWN and LAST_SHOWN.text:find("không hợp lệ"), "URL thiếu :// → báo lỗi")

-- URL rỗng
CALLED = nil
LAST_SHOWN = nil
LAST_DIALOG.getInputText = function() return "   " end
btn_play.callback()
check(CALLED == nil and LAST_SHOWN and LAST_SHOWN.text:find("Chưa nhập URL"),
    "URL rỗng → báo chưa nhập")

-- URL hợp lệ (kể cả khoảng trắng quanh)
CALLED = nil
LAST_DIALOG.getInputText = function() return "  https://tv.example/live.m3u8  " end
btn_play.callback()
check(CALLED == "https://tv.example/live.m3u8", "URL hợp lệ → play đúng (đã trim)")

--------------------------------------------------------------------------------
-- Nút file dialog
--------------------------------------------------------------------------------

local inst2 = newInstance()
inst2:init() -- gọi registerFileDialogButton + registerToMainMenu
check(ADDED_ROW ~= nil and ADDED_ROW[1] == "vlcplayer", "đăng ký file dialog row_id=vlcplayer")

local row_func = ADDED_ROW[2]
IS_ANDROID = true
check(row_func("/sdcard/film.mkv", true) ~= nil, "media + Android → có nút")
check(row_func("/sdcard/film.mkv", true)[1].text == "Phát bằng VLC", "nút đúng nhãn")
check(row_func("/sdcard/sach.epub", true) == nil, "không phải media → ẩn nút")
check(row_func("/sdcard", false) == nil, "thư mục → ẩn nút")
IS_ANDROID = false
check(row_func("/sdcard/film.mkv", true) == nil, "không phải Android → ẩn nút")

-- nút play file: bấm → đóng dialog (FM.instance=nil nên bỏ qua) + gọi play
IS_ANDROID = true
inst2.play = function(_, target) -- spy trên inst2 (row_func self = inst2)
    CALLED = target
    return true
end
CALLED = nil
local row = row_func("/sdcard/film.mkv", true)
row[1].callback()
check(CALLED == "/sdcard/film.mkv", "bấm nút → play đúng file")

--------------------------------------------------------------------------------
-- Menu chính
--------------------------------------------------------------------------------

local items = {}
inst2:addToMainMenu(items)
check(items.vlcplayer ~= nil
    and items.vlcplayer.text == "Chức năng"
    and items.vlcplayer.icon == "play",
    "tab Chức năng đăng ký đúng (text + icon)")
check(items.vlcplayer_stream ~= nil
    and items.vlcplayer_stream.text == "Phát stream URL…",
    "menu stream đăng ký đúng")
check(items.vlcplayer_pick ~= nil
    and items.vlcplayer_pick.text == "Chọn file để phát…",
    "menu chọn file đăng ký đúng")
check(items.vlcplayer_help ~= nil
    and items.vlcplayer_help.text == "Hướng dẫn",
    "menu hướng dẫn đăng ký đúng")
check(items.vlcplayer_live ~= nil
    and items.vlcplayer_live.text == "Xem live (mặc định)",
    "menu Xem live (mặc định) đăng ký đúng")

-- PathChooser (chọn file): stub module, kiểm tra cấu hình filter
local CAPTURED_PATHCHOOSER
package.preload["ui/widget/pathchooser"] = function()
    return {
        new = function(_, t)
            CAPTURED_PATHCHOOSER = t
            return t
        end,
    }
end
CAPTURED_PATHCHOOSER = nil
inst2:showFilePicker()
check(CAPTURED_PATHCHOOSER ~= nil, "showFilePicker: mở PathChooser")
check(CAPTURED_PATHCHOOSER.select_file == true
    and CAPTURED_PATHCHOOSER.select_directory == false,
    "PathChooser: chỉ chọn file")
check(CAPTURED_PATHCHOOSER.file_filter("/a/b.mp4") == true
    and CAPTURED_PATHCHOOSER.file_filter("/a/b.epub") == false,
    "PathChooser: filter media đúng")
CALLED = nil
CAPTURED_PATHCHOOSER.onConfirm("/a/b.mkv")
check(CALLED == "/a/b.mkv", "PathChooser: onConfirm → play đúng file")

--------------------------------------------------------------------------------

print(string.format("VLCPLAYER_VERIFY: passed=%d failed=%d", passed, failed))
if failed == 0 then
    print("VLCPLAYER_VERIFY_OK")
    os.exit(0)
end
os.exit(1)
