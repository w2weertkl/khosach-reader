--[[--
Plugin vlcplayer: phát video / audio / stream bằng VLC (libvlc được nhúng
trong APK KOReader tự build, gọi qua bridge `android.playMedia`).

Cách dùng:
- Bấm giữ file media trong FileManager → nút "Phát bằng VLC".
- Menu "VLC: Phát stream URL…" (FileManager lẫn Reader) → nhập URL.

Chỉ hoạt động trên APK có nhúng libvlc. APK chính thức chưa có
`android.playMedia` → hiện hướng dẫn thay vì lỗi.

@module vlcplayer
--]]

local Device = require("device")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local logger = require("logger")
local util = require("util")
local template = require("ffi/util").template
local _ = require("gettext")

-- Phần mở rộng VLC nhận diện được (video + audio).
local VIDEO_EXTS = {
    mp4 = true, mkv = true, avi = true, mov = true, webm = true, flv = true,
    wmv = true, mpg = true, mpeg = true, m4v = true, m4p = true, ["3gp"] = true,
    ["3g2"] = true, ts = true, m2ts = true, mts = true, rm = true, rmvb = true,
    ogv = true, vob = true, divx = true, f4v = true, mxf = true, str = true,
}
local AUDIO_EXTS = {
    mp3 = true, flac = true, ogg = true, oga = true, opus = true, m4a = true,
    aac = true, wma = true, wav = true, ape = true, ac3 = true, eac3 = true,
    mka = true, ra = true, aiff = true, au = true, caf = true, wv = true,
}

local VlcPlayer = WidgetContainer:extend{
    name = "vlcplayer",
    is_doc_only = false, -- menu stream dùng được cả FileManager lẫn Reader
}

-- Lấy module android nếu APK có android.playMedia; ngược lại trả nil.
function VlcPlayer:getAndroid()
    if not Device:isAndroid() then
        return nil, "not_android"
    end
    local ok, android = pcall(require, "android")
    if not ok or not android or type(android.playMedia) ~= "function" then
        return nil, "no_vlc"
    end
    return android
end

function VlcPlayer:isMediaFile(file)
    if type(file) ~= "string" then
        return false
    end
    local ext = file:match("%.([^.\\/]+)$")
    if not ext then
        return false
    end
    ext = ext:lower()
    return VIDEO_EXTS[ext] == true or AUDIO_EXTS[ext] == true
end

-- Phát path/URL; báo lỗi thân thiện nếu không chạy được.
function VlcPlayer:play(target)
    local android, err = self:getAndroid()
    if not android then
        local msg
        if err == "not_android" then
            msg = _("Tính năng này chỉ chạy trên Android.")
        else
            msg = _("APK này chưa có VLC.\nCần cài bản APK KOReader tự build (đã nhúng libvlc) — APK chính thức chưa hỗ trợ.")
        end
        UIManager:show(InfoMessage:new{ text = msg, timeout = 8 })
        return false
    end
    -- V2: dừng âm thanh nền (plugin ambientsound) trước khi phát video/live
    -- để không bị 2 nguồn âm thanh chồng nhau (pluginshare = bảng chung).
    local ok_ps, PS = pcall(require, "pluginshare")
    if ok_ps and type(PS) == "table"
        and type(PS.ambientsound) == "table"
        and type(PS.ambientsound.stopAll) == "function" then
        local ok_stop, err = pcall(PS.ambientsound.stopAll)
        if not ok_stop then
            logger.warn("vlcplayer: stop ambient failed", tostring(err))
        end
    end
    -- V3: dừng đọc TTS trước khi phát video/live (cùng pattern với ambient)
    if ok_ps and type(PS) == "table"
        and type(PS.tts) == "table"
        and type(PS.tts.stop) == "function" then
        local ok_tts, err = pcall(PS.tts.stop)
        if not ok_tts then
            logger.warn("vlcplayer: stop tts failed", tostring(err))
        end
    end
    local ok, result = pcall(android.playMedia, target)
    if not ok or not result then
        logger.warn("vlcplayer: playMedia failed", tostring(result))
        UIManager:show(InfoMessage:new{
            text = template(_("Không mở được: %1"), tostring(target)),
            timeout = 6,
        })
        return false
    end
    return true
end

--------------------------------------------------------------------------------
-- Nút trong dialog file (bấm giữ file trong FileManager / History / ...)
--------------------------------------------------------------------------------

function VlcPlayer:registerFileDialogButton()
    local ok, FileManager = pcall(require, "apps/filemanager/filemanager")
    if not ok or not FileManager or type(FileManager.addFileDialogButtons) ~= "function" then
        return
    end
    FileManager:addFileDialogButtons("vlcplayer", function(file, is_file)
        if not is_file or not self:isMediaFile(file) then
            return nil
        end
        if not Device:isAndroid() then
            return nil
        end
        return {
            {
                text = _("Phát bằng VLC"),
                callback = function()
                    local fm = FileManager.instance
                    if fm and fm.file_chooser and fm.file_chooser.file_dialog then
                        UIManager:close(fm.file_chooser.file_dialog)
                    end
                    self:play(file)
                end,
            },
        }
    end)
end

--------------------------------------------------------------------------------
-- Stream URL
--------------------------------------------------------------------------------

function VlcPlayer:showStreamDialog()
    local dialog
    dialog = InputDialog:new{
        title = _("VLC: Phát stream"),
        description = _("Nhập URL cần phát: http://, https://, rtsp://, udp://…"),
        input = "",
        buttons = {
            {
                {
                    text = _("Hủy"),
                    id = "close",
                    callback = function()
                        UIManager:close(dialog)
                    end,
                },
                {
                    text = _("Phát"),
                    is_enter_default = true,
                    callback = function()
                        local url = util.trim(dialog:getInputText() or "")
                        UIManager:close(dialog)
                        if url == "" then
                            UIManager:show(InfoMessage:new{
                                text = _("Chưa nhập URL."),
                                timeout = 3,
                            })
                            return
                        end
                        if not url:find("://", 1, true) then
                            UIManager:show(InfoMessage:new{
                                text = _("URL không hợp lệ — cần có dạng vd: https://…/playlist.m3u8"),
                                timeout = 6,
                            })
                            return
                        end
                        self:play(url)
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
end

--------------------------------------------------------------------------------
-- Chọn file để phát (PathChooser có filter riêng → thấy file media
-- kể cả khi FileManager đang ẩn file unsupported)
--------------------------------------------------------------------------------

function VlcPlayer:showFilePicker()
    local ok, PathChooser = pcall(require, "ui/widget/pathchooser")
    if not ok then
        UIManager:show(InfoMessage:new{
            text = _("Không mở được trình chọn file."),
            timeout = 4,
        })
        return
    end
    -- Start path TƯỜNG MINH: không dựa home_dir (fallback "." sẽ ra CWD
    -- app nội bộ /data/... = "data/data" — đã gặp trên máy).
    local lfs = require("libs/libkoreader-lfs")
    local root = "/storage/emulated/0"
    local start_path = root
    if lfs.attributes(root .. "/Download", "mode") == "directory" then
        start_path = root .. "/Download"
    end
    logger.info("vlcplayer: PathChooser start =", start_path)
    UIManager:show(PathChooser:new{
        title = _("Chọn file media để phát (bấm giữ tên file)"),
        path = start_path,
        select_directory = false,
        select_file = true,
        file_filter = function(path)
            return self:isMediaFile(path)
        end,
        onConfirm = function(path)
            self:play(path)
        end,
    })
end

--------------------------------------------------------------------------------
-- Hướng dẫn
--------------------------------------------------------------------------------

local HELP_TEXT = _([[CÁCH DÙNG

1. Phát file media (video/audio):
   • Tab "Chức năng" → "Chọn file để phát…" → bấm giữ tên file → "Phát".
   • Hoặc trong FileManager: bấm giữ file → nút "Phát bằng VLC"
     (cần bật Settings → Show unsupported files để thấy file media).

2. Phát stream (URL):
   Tab "Chức năng" → "Phát stream URL…" → dán URL
   (http://, https://, rtsp://, udp://…) → "Phát".
   Hoặc bấm "Xem live (mặc định)" — đường link đã test:
   yt.mdsboox.shop/tv

3. Khả năng: xem video live (HLS) và kết nối camera RTSP
   (vd: rtsp://192.168.1.10:554/stream).

4. Điều khiển (chạm giữa màn hình để hiện/ẩn, tự ẩn khi đang phát):
   • Phát / Tạm dừng / Phát lại
   • Dừng (đóng player)
   • Thanh seek + giờ hiện tại/tổng (file có thời lượng)
   • "● LIVE" + không seek với stream trực tiếp
   • Tắt tiếng / Bật tiếng (phím âm lượng hệ thống vẫn dùng được)
   • Hết file → "Đã phát xong" → bấm "Phát lại" hoặc Dừng/Back để thoát
   • Video fullscreen, khoá dọc — bấm Back để quay lại KOReader.
   • Tắt màn hình vẫn tiếp tục phát: hoàn thiện ở phiên bản V2.

YÊU CẦU
• Chỉ chạy trên APK KOReader tự build đã nhúng libvlc
  (bản chính thức không có mục này).
• DRM (Netflix…) không phát được.]])

function VlcPlayer:showHelp()
    local ok, TextViewer = pcall(require, "ui/widget/textviewer")
    if not ok then
        return
    end
    local Screen = require("device").screen
    UIManager:show(TextViewer:new{
        title = _("VLC — Hướng dẫn"),
        text = HELP_TEXT,
        text_type = "lookup",
        width = math.floor(Screen:getWidth() * 0.85),
        height = math.floor(Screen:getHeight() * 0.80),
        add_default_buttons = true,
    })
end

--------------------------------------------------------------------------------
-- Menu chính
--------------------------------------------------------------------------------

function VlcPlayer:init()
    logger.info("vlcplayer: init, ui.menu=", tostring(self.ui and self.ui.menu))
    self:registerFileDialogButton()
    if self.ui.menu then
        self.ui.menu:registerToMainMenu(self)
        logger.info("vlcplayer: registered to main menu")
    else
        logger.warn("vlcplayer: NO ui.menu — cannot register")
    end
end

function VlcPlayer:addToMainMenu(menu_items)
    logger.info("vlcplayer: addToMainMenu called")
    -- Tab "Chức năng": cần file order override
    -- (settings/filemanager_menu_order.lua + reader_menu_order.lua).
    -- sorting_hint = "tools" chỉ là fallback khi file order chưa push.
    menu_items.vlcplayer = {
        text = _("Chức năng"),
        icon = "play",
    }
    menu_items.vlcplayer_pick = {
        text = _("Chọn file để phát…"),
        sorting_hint = "tools",
        callback = function()
            self:showFilePicker()
        end,
    }
    menu_items.vlcplayer_stream = {
        text = _("Phát stream URL…"),
        sorting_hint = "tools",
        callback = function()
            self:showStreamDialog()
        end,
    }
    -- Nút live mặc định — đường link đã test (V1).
    menu_items.vlcplayer_live = {
        text = _("Xem live (mặc định)"),
        sorting_hint = "tools",
        callback = function()
            self:play("https://yt.mdsboox.shop/tv")
        end,
    }
    menu_items.vlcplayer_help = {
        text = _("Hướng dẫn"),
        sorting_hint = "tools",
        callback = function()
            self:showHelp()
        end,
    }
end

return VlcPlayer
