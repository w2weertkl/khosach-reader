--[[--
    Brand splash — hiện logo + tên thương hiệu khi khởi động KOReader.

    Ưu tiên "2" (late): chạy sau khi UIManager sẵn sàng (reader.lua:189).
    Logo đọc từ <data>/logo.png  (Android: /sdcard/koreader/logo.png).

    ⚠️ KHÔNG dùng delay cố định:
       - start_with = filemanager  → UI dựng trong ~0.3s
       - start_with = history      → UI dựng trong ~1s (đo bằng patch debug)
       Show sớm quá thì widget chính (FileManager/History/Reader) được thêm SAU
       và vẽ đè lên splash → mất logo.
       → Thay vào đó: poll UIManager._window_stack, chờ stack có widget và
       ổn định STABLE_CHECKS lần liên tiếp rồi mới show.

    Đổi tên thương hiệu: sửa BRAND_NAME bên dưới.
--]]--

local logger = require("logger")
local DataStorage = require("datastorage")
local lfs = require("libs/libkoreader-lfs")
local _ = require("gettext") -- KHÔNG dùng global "_" — gettext không set global (dòng79 crash V1)

local BRAND_NAME = "Kho Sách"
local SHOW_SECONDS = 3
local LOGO_PATH = DataStorage:getDataDir() .. "/logo.png"

local FIRST_CHECK = 0.8    -- giây: không check trước mốc này
local CHECK_EVERY = 0.1    -- giây
local STABLE_CHECKS = 5    -- stack giữ nguyên ~0.5s → coi là dựng UI xong
local MAX_POLLS = 80       -- ~8s: nếu vẫn bất ổn thì show đại (còn hơn mất logo)

if lfs.attributes(LOGO_PATH, "mode") ~= "file" then
    logger.warn("brand-splash: logo not found at", LOGO_PATH)
    return
end

local ok, err = pcall(function()
    local UIManager = require("ui/uimanager")
    local Screen = require("device").screen
    local Font = require("ui/font")
    local Size = require("ui/size")
    local Blitbuffer = require("ffi/blitbuffer")
    local ImageWidget = require("ui/widget/imagewidget")
    local TextWidget = require("ui/widget/textwidget")
    local VerticalGroup = require("ui/widget/verticalgroup")
    local VerticalSpan = require("ui/widget/verticalspan")
    local CenterContainer = require("ui/widget/container/centercontainer")
    local FrameContainer = require("ui/widget/container/framecontainer")

    local screen_size = Screen:getSize()
    local logo_size = math.floor(math.min(screen_size.w, screen_size.h) * 0.36)

    local function show()
        local splash = CenterContainer:new{
            dimen = screen_size,
            FrameContainer:new{
                background = Blitbuffer.COLOR_WHITE,
                color = Blitbuffer.COLOR_WHITE, -- viền cùng màu nền
                radius = Size.radius.window,
                padding = Size.padding.large,
                VerticalGroup:new{
                    align = "center",
                    ImageWidget:new{
                        file = LOGO_PATH,
                        width = logo_size,
                        height = logo_size,
                        scale_factor = 0, -- giữ tỉ lệ gốc
                        alpha = true,
                    },
                    VerticalSpan:new{ height = Size.span.vertical_large },
                    TextWidget:new{
                        text = BRAND_NAME,
                        -- CHỈ dùng tên font có trong Font.sizemap (infofont, tfont, cfont, …).
                        -- Tên ngoài danh sách → sizemap[name] = nil → Screen:scaleBySize(nil) crash.
                        face = Font:getFace("tfont"),
                        fgcolor = Blitbuffer.COLOR_BLACK,
                    },
                    -- vertical_small KHÔNG tồn tại trong size.lua (chỉ có
                    -- vertical_default=2px, vertical_large=5px). Trước đây dbg tắt
                    -- → metatable trả nil (im lặng); dbg bật → NÉM LỖI ngoài
                    -- pcall của scheduled callback → crash "vừa vào KOReader".
                    VerticalSpan:new{ height = Size.span.vertical_default },
                    TextWidget:new{
                        text = _("Phiên bản V1 cho người dùng"),
                        face = Font:getFace("smallinfofont"),
                        fgcolor = Blitbuffer.COLOR_BLACK,
                    },
                    TextWidget:new{
                        text = _("Biết thêm chi tiết: Menu > Thông tin chung"),
                        face = Font:getFace("xx_smallinfofont"),
                        fgcolor = Blitbuffer.COLOR_DARK_GRAY,
                    },
                },
            },
        }
        UIManager:show(splash)
        logger.info("brand-splash: shown")
        UIManager:scheduleIn(SHOW_SECONDS, function()
            if splash then
                logger.info("brand-splash: closing")
                UIManager:close(splash)
                splash = nil
                logger.info("brand-splash: closed")
            else
                logger.warn("brand-splash: timer fired but splash already nil")
            end
        end)
    end

    local last_n, stable, polls = nil, 0, 0
    local function poll()
        polls = polls + 1
        local n = #(UIManager._window_stack or {})
        if n >= 1 and n == last_n then
            stable = stable + 1
        else
            stable = 0
        end
        last_n = n
        if stable >= STABLE_CHECKS or polls >= MAX_POLLS then
            logger.info("brand-splash: show after ", polls, " polls, stack=", n)
            show()
        else
            UIManager:scheduleIn(CHECK_EVERY, poll)
        end
    end
    UIManager:scheduleIn(FIRST_CHECK, poll)
end)

if not ok then
    -- Không làm hỏng KOReader: chỉ ghi log, app vẫn chạy bình thường.
    logger.warn("brand-splash failed:", err)
end
